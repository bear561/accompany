import { randomInt, randomUUID } from 'node:crypto';
import type { FastifyInstance, FastifyReply, FastifyRequest } from 'fastify';
import {
  db,
  activeFocus,
  endFocus,
  getPartner,
  getPresence,
  insertMessage,
  insertSessions,
  listMessages,
  listMessagesAfter,
  logPairEvent,
  partnerSnapshot,
  setFocusAllowed,
  startFocus,
  touchUsageSync,
  upsertDailyStats,
  upsertPresence,
  upsertUsageDaily,
  type DeviceRow,
} from './db.ts';
import { bearerToken, createDevice, deviceByToken } from './auth.ts';
import { apkPath, apkSize, apkStream, loadManifest, pickApk } from './releases.ts';
import { broadcastToPartner, notifyPairDevices } from './hub.ts';
import { isDay, localDay, parseDailyStats, parsePresence, parseSessions, parseUsageDaily } from './validate.ts';

const ALPHABET = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
const CODE_TTL_MS = 10 * 60_000;

function makeCode(): string {
  let code = '';
  for (let i = 0; i < 6; i++) code += ALPHABET[randomInt(ALPHABET.length)];
  return code;
}

function newPairCode(): string {
  for (let i = 0; i < 20; i++) {
    const code = makeCode();
    if (!db.prepare('SELECT 1 FROM pair_invites WHERE code = ?').get(code)) return code;
  }
  throw new Error('could not allocate a pairing code');
}

function auth(req: FastifyRequest, reply: FastifyReply): DeviceRow | null {
  const device = deviceByToken(bearerToken(req.headers.authorization));
  if (!device) {
    reply.code(401).send({ error: 'unauthorized' });
    return null;
  }
  return device;
}

function bodyOf(req: FastifyRequest): Record<string, unknown> {
  return (req.body && typeof req.body === 'object' ? req.body : {}) as Record<string, unknown>;
}

function deviceName(body: Record<string, unknown>): string {
  return typeof body.device_name === 'string' && body.device_name.trim()
    ? body.device_name.trim().slice(0, 60)
    : 'Android';
}

function appVersion(body: Record<string, unknown>): string | null {
  return typeof body.app_version === 'string' ? body.app_version.slice(0, 30) : null;
}

// Pairing codes are only 6 characters; throttle joins per IP so they cannot be brute-forced.
const joinAttempts = new Map<string, number[]>();
function tooManyJoinAttempts(ip: string): boolean {
  const now = Date.now();
  const recent = (joinAttempts.get(ip) ?? []).filter((t) => now - t < 60_000);
  if (recent.length >= 20) return true;
  recent.push(now);
  joinAttempts.set(ip, recent);
  return false;
}

export async function registerRoutes(app: FastifyInstance): Promise<void> {
  app.get('/health', async () => ({ ok: true, ts: Date.now() }));

  // 公开的版本清单：客户端在配对后、甚至未配对时都能检查更新。
  app.get('/v1/version', async (req, reply) => {
    const query = req.query as { abi?: unknown } | undefined;
    const abi = typeof query?.abi === 'string' ? query.abi : '';
    const manifest = await loadManifest();
    const picked = manifest ? pickApk(manifest, abi) : null;
    if (!manifest || !picked) return reply.code(404).send({ error: 'no_release' });
    return {
      version_code: picked.entry.version_code ?? manifest.version_code,
      version_name: manifest.version_name,
      notes: manifest.notes ?? '',
      published_at: manifest.published_at ?? 0,
      apk: {
        abi: picked.abi,
        url: `/releases/${picked.entry.file}`,
        size: picked.entry.size,
        sha256: picked.entry.sha256,
      },
    };
  });

  app.get('/releases/:file', async (req, reply) => {
    const { file } = req.params as { file: string };
    const manifest = await loadManifest();
    const listed = manifest
      ? Object.values(manifest.apks).some((apk) => apk.file === file)
      : false;
    const full = listed ? apkPath(file) : null;
    if (!full) return reply.code(404).send({ error: 'not_found' });
    reply.header('Content-Type', 'application/vnd.android.package-archive');
    reply.header('Content-Length', apkSize(full));
    return reply.send(apkStream(full));
  });

  app.post('/v1/pair/create', async (req) => {
    const body = bodyOf(req);
    const pairId = randomUUID();
    db.prepare('INSERT INTO pairs (id, created_at) VALUES (?, ?)').run(pairId, Date.now());
    const device = createDevice(pairId, deviceName(body), appVersion(body));
    const code = newPairCode();
    const now = Date.now();
    db.prepare('INSERT INTO pair_invites (code, pair_id, created_at, expires_at) VALUES (?, ?, ?, ?)')
      .run(code, pairId, now, now + CODE_TTL_MS);
    logPairEvent(pairId, 'pair_created', { device_id: device.id });
    return {
      pair_id: pairId,
      device_id: device.id,
      token: device.token,
      code,
      code_expires_at: now + CODE_TTL_MS,
    };
  });

  app.post('/v1/pair/join', async (req, reply) => {
    if (tooManyJoinAttempts(req.ip)) return reply.code(429).send({ error: 'too_many_attempts' });
    const body = bodyOf(req);
    const raw = typeof body.code === 'string' ? body.code.toUpperCase().replace(/[^A-Z0-9]/g, '') : '';
    if (raw.length !== 6) return reply.code(400).send({ error: 'invalid_code' });

    const invite = db.prepare('SELECT * FROM pair_invites WHERE code = ?').get(raw) as
      | { code: string; pair_id: string; expires_at: number; used_at: number | null }
      | undefined;
    if (!invite) return reply.code(404).send({ error: 'code_not_found' });
    if (invite.used_at) return reply.code(409).send({ error: 'code_used' });
    if (invite.expires_at < Date.now()) return reply.code(410).send({ error: 'code_expired' });

    const pair = db.prepare('SELECT * FROM pairs WHERE id = ?').get(invite.pair_id) as
      | { id: string; revoked_at: number | null }
      | undefined;
    if (!pair || pair.revoked_at) return reply.code(410).send({ error: 'pair_unavailable' });

    const count = db.prepare('SELECT COUNT(*) AS c FROM devices WHERE pair_id = ? AND revoked_at IS NULL')
      .get(invite.pair_id) as { c: number };
    if (count.c >= 2) return reply.code(409).send({ error: 'pair_full' });

    const device = createDevice(invite.pair_id, deviceName(body), appVersion(body));
    db.prepare('UPDATE pair_invites SET used_at = ? WHERE code = ?').run(Date.now(), invite.code);
    logPairEvent(invite.pair_id, 'paired', { device_id: device.id });
    notifyPairDevices(invite.pair_id, 'paired', { device_id: device.id });

    return { pair_id: invite.pair_id, device_id: device.id, token: device.token };
  });

  app.get('/v1/me', async (req, reply) => {
    const device = auth(req, reply);
    if (!device) return;
    return {
      device: {
        id: device.id,
        name: device.name,
        sharing_enabled: device.sharing_enabled === 1,
        focus_allowed: device.focus_allowed === 1,
      },
      partner: partnerSnapshot(device),
    };
  });

  app.post('/v1/sharing', async (req, reply) => {
    const device = auth(req, reply);
    if (!device) return;
    const body = bodyOf(req);
    if (typeof body.enabled !== 'boolean') return reply.code(400).send({ error: 'enabled_required' });

    const enabled = body.enabled;
    db.prepare('UPDATE devices SET sharing_enabled = ? WHERE id = ?').run(enabled ? 1 : 0, device.id);
    logPairEvent(device.pair_id, enabled ? 'sharing_resumed' : 'sharing_paused', { device_id: device.id });
    broadcastToPartner({ ...device, sharing_enabled: enabled ? 1 : 0 }, 'sharing', {
      device_id: device.id,
      enabled,
    });
    return { ok: true, enabled };
  });

  app.post('/v1/sync', async (req, reply) => {
    const device = auth(req, reply);
    if (!device) return;
    const body = bodyOf(req);
    const now = Date.now();

    const version = appVersion(body);
    if (version) db.prepare('UPDATE devices SET app_version = ? WHERE id = ?').run(version, device.id);
    db.prepare('UPDATE devices SET last_seen_at = ? WHERE id = ?').run(now, device.id);

    const presence = parsePresence(body.presence);
    if (presence) {
      const row = upsertPresence(device.id, presence);
      if (device.sharing_enabled === 1) {
        broadcastToPartner(device, 'presence', {
        ...row,
        device_id: device.id,
        name: device.name,
        sharing_enabled: device.sharing_enabled === 1,
      });
      }
    }

    let accepted = false;
    if (device.sharing_enabled === 1) {
      const usage = parseUsageDaily(body.usage_daily);
      const sessions = parseSessions(body.sessions);
      const stats = parseDailyStats(body.daily_stats);
      if (usage.length) upsertUsageDaily(device.id, usage);
      if (sessions.length) insertSessions(device.id, sessions);
      if (stats) upsertDailyStats(device.id, stats);
      if (usage.length || sessions.length || stats) {
        touchUsageSync(device.id);
        accepted = true;
      }
    }

    return { ok: true, accepted, server_ts: now };
  });

  app.get('/v1/partner/today', async (req, reply) => {
    const device = auth(req, reply);
    if (!device) return;
    const partner = getPartner(device);
    if (!partner) return { partner: null };

    const query = req.query as { day?: string };
    const day = isDay(query.day ?? null) ? query.day! : localDay();

    if (partner.sharing_enabled !== 1) {
      return {
        partner: { id: partner.id, name: partner.name, sharing_enabled: false },
        day,
        presence: null,
        usage: [],
        stats: null,
        last_sync_at: null,
      };
    }

    const usage = db.prepare(`
      SELECT package, label, foreground_ms, launch_count, first_at, last_at
      FROM usage_daily WHERE device_id = ? AND day = ?
      ORDER BY foreground_ms DESC LIMIT 50
    `).all(partner.id, day);

    const stats = db.prepare(
      'SELECT unlock_count, screen_on_ms, battery_avg FROM daily_stats WHERE device_id = ? AND day = ?',
    ).get(partner.id, day) ?? null;

    const sync = db.prepare('SELECT last_usage_sync_at FROM sync_state WHERE device_id = ?')
      .get(partner.id) as { last_usage_sync_at: number | null } | undefined;

    return {
      partner: { id: partner.id, name: partner.name, sharing_enabled: true },
      day,
      presence: getPresence(partner.id) ?? null,
      usage,
      stats,
      last_sync_at: sync?.last_usage_sync_at ?? null,
    };
  });

  app.get('/v1/partner/sessions', async (req, reply) => {
    const device = auth(req, reply);
    if (!device) return;
    const partner = getPartner(device);
    if (!partner) return { sessions: [], sharing_enabled: false };

    const rawLimit = Number((req.query as { limit?: string }).limit ?? 50);
    const limit = Math.min(Math.max(Number.isFinite(rawLimit) ? Math.trunc(rawLimit) : 50, 1), 200);

    if (partner.sharing_enabled !== 1) return { sessions: [], sharing_enabled: false };

    const sessions = db.prepare(`
      SELECT id, package, label, started_at, ended_at, duration_ms
      FROM sessions WHERE device_id = ?
      ORDER BY ended_at DESC LIMIT ?
    `).all(partner.id, limit);

    return { sessions, sharing_enabled: true };
  });

  app.post('/v1/messages', async (req, reply) => {
    const device = auth(req, reply);
    if (!device) return;
    const body = bodyOf(req);
    const text = typeof body.text === 'string' ? body.text.trim() : '';
    if (!text) return reply.code(400).send({ error: 'text_required' });
    if (text.length > 2000) return reply.code(400).send({ error: 'text_too_long' });

    const message = insertMessage(device.pair_id, device.id, text);
    broadcastToPartner(device, 'message', { ...message, name: device.name });
    return { ok: true, message };
  });

  app.get('/v1/messages', async (req, reply) => {
    const device = auth(req, reply);
    if (!device) return;
    const query = req.query as { limit?: string; before?: string; after?: string };
    const limit = Math.min(Math.max(Number(query.limit ?? 100) || 100, 1), 200);

    if (query.after !== undefined) {
      const after = Number(query.after);
      if (!Number.isFinite(after)) return reply.code(400).send({ error: 'invalid_after' });
      const rows = listMessagesAfter(device.pair_id, after, limit);
      return { messages: rows, self_device_id: device.id };
    }

    const before = query.before ? Number(query.before) : undefined;
    const rows = listMessages(device.pair_id, limit, Number.isFinite(before) ? before : undefined);
    return { messages: rows.reverse(), self_device_id: device.id };
  });

  app.post('/v1/focus-settings', async (req, reply) => {
    const device = auth(req, reply);
    if (!device) return;
    const body = bodyOf(req);
    if (typeof body.allowed !== 'boolean') return reply.code(400).send({ error: 'allowed_required' });
    setFocusAllowed(device.id, body.allowed);
    return { ok: true, allowed: body.allowed };
  });

  app.post('/v1/focus', async (req, reply) => {
    const device = auth(req, reply);
    if (!device) return;
    const partner = getPartner(device);
    if (!partner) return reply.code(409).send({ error: 'no_partner' });
    const body = bodyOf(req);
    const minutes = Number(body.minutes ?? 30);
    if (!Number.isFinite(minutes) || minutes < 1 || minutes > 240) {
      return reply.code(400).send({ error: 'invalid_minutes' });
    }
    const strict = body.strict === true;
    const session = startFocus(device.pair_id, device.id, Math.trunc(minutes), strict);
    const payload = { ...session, action: 'start', name: device.name };
    broadcastToPartner(device, 'focus', payload);
    return { ok: true, session };
  });

  app.post('/v1/focus/end', async (req, reply) => {
    const device = auth(req, reply);
    if (!device) return;
    endFocus(device.pair_id);
    // 结束事件要通知双方，发起方本机也要立刻停掉严格模式循环。
    notifyPairDevices(device.pair_id, 'focus', { action: 'end', name: device.name });
    return { ok: true };
  });

  app.get('/v1/focus', async (req, reply) => {
    const device = auth(req, reply);
    if (!device) return;
    return { session: activeFocus(device.pair_id) ?? null };
  });

  app.delete('/v1/pair', async (req, reply) => {
    const device = auth(req, reply);
    if (!device) return;

    const pairId = device.pair_id;
    const now = Date.now();
    db.prepare('UPDATE pairs SET revoked_at = ? WHERE id = ?').run(now, pairId);
    db.prepare('UPDATE devices SET revoked_at = ? WHERE pair_id = ?').run(now, pairId);

    const devices = db.prepare('SELECT id FROM devices WHERE pair_id = ?').all(pairId) as { id: string }[];
    for (const { id } of devices) {
      db.prepare('DELETE FROM presence WHERE device_id = ?').run(id);
      db.prepare('DELETE FROM usage_daily WHERE device_id = ?').run(id);
      db.prepare('DELETE FROM sessions WHERE device_id = ?').run(id);
      db.prepare('DELETE FROM daily_stats WHERE device_id = ?').run(id);
      db.prepare('DELETE FROM sync_state WHERE device_id = ?').run(id);
    }
    db.prepare('DELETE FROM pair_invites WHERE pair_id = ?').run(pairId);
    db.prepare('DELETE FROM messages WHERE pair_id = ?').run(pairId);
    db.prepare('DELETE FROM focus_sessions WHERE pair_id = ?').run(pairId);

    logPairEvent(pairId, 'unpaired', { by: device.id });
    notifyPairDevices(pairId, 'unpaired', { by: device.id }, true);
    return { ok: true };
  });
}