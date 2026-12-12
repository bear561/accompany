import { DatabaseSync } from 'node:sqlite';
import { mkdirSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { randomUUID } from 'node:crypto';

const dbPath = process.env.DB_PATH ?? resolve(process.cwd(), 'data', 'accompany.db');
mkdirSync(dirname(dbPath), { recursive: true });

export const db = new DatabaseSync(dbPath);

db.exec(`
  PRAGMA journal_mode = WAL;
  PRAGMA foreign_keys = ON;
  PRAGMA busy_timeout = 5000;

  CREATE TABLE IF NOT EXISTS pairs (
    id            TEXT PRIMARY KEY,
    created_at    INTEGER NOT NULL,
    revoked_at    INTEGER,
    settings_json TEXT NOT NULL DEFAULT '{}'
  );

  CREATE TABLE IF NOT EXISTS devices (
    id              TEXT PRIMARY KEY,
    pair_id         TEXT NOT NULL REFERENCES pairs(id),
    name            TEXT NOT NULL,
    app_version     TEXT,
    token_hash      TEXT NOT NULL UNIQUE,
    created_at      INTEGER NOT NULL,
    revoked_at      INTEGER,
    last_seen_at    INTEGER,
    sharing_enabled INTEGER NOT NULL DEFAULT 1
  );
  CREATE INDEX IF NOT EXISTS idx_devices_pair ON devices(pair_id);

  CREATE TABLE IF NOT EXISTS pair_invites (
    code       TEXT PRIMARY KEY,
    pair_id    TEXT NOT NULL REFERENCES pairs(id),
    created_at INTEGER NOT NULL,
    expires_at INTEGER NOT NULL,
    used_at    INTEGER
  );

  CREATE TABLE IF NOT EXISTS presence (
    device_id        TEXT PRIMARY KEY REFERENCES devices(id),
    online           INTEGER NOT NULL DEFAULT 0,
    screen_on        INTEGER NOT NULL DEFAULT 0,
    foreground_pkg   TEXT,
    foreground_label TEXT,
    battery          INTEGER,
    charging         INTEGER,
    updated_at       INTEGER NOT NULL
  );

  CREATE TABLE IF NOT EXISTS usage_daily (
    device_id     TEXT NOT NULL REFERENCES devices(id),
    day           TEXT NOT NULL,
    package       TEXT NOT NULL,
    label         TEXT,
    foreground_ms INTEGER NOT NULL DEFAULT 0,
    launch_count  INTEGER NOT NULL DEFAULT 0,
    first_at      INTEGER,
    last_at       INTEGER,
    PRIMARY KEY (device_id, day, package)
  );
  CREATE INDEX IF NOT EXISTS idx_usage_day ON usage_daily(device_id, day, foreground_ms DESC);

  CREATE TABLE IF NOT EXISTS sessions (
    id          TEXT PRIMARY KEY,
    device_id   TEXT NOT NULL REFERENCES devices(id),
    package     TEXT NOT NULL,
    label       TEXT,
    started_at  INTEGER NOT NULL,
    ended_at    INTEGER NOT NULL,
    duration_ms INTEGER NOT NULL,
    created_at  INTEGER NOT NULL
  );
  CREATE INDEX IF NOT EXISTS idx_sessions_device ON sessions(device_id, ended_at DESC);

  CREATE TABLE IF NOT EXISTS daily_stats (
    device_id     TEXT NOT NULL REFERENCES devices(id),
    day           TEXT NOT NULL,
    unlock_count  INTEGER NOT NULL DEFAULT 0,
    screen_on_ms  INTEGER NOT NULL DEFAULT 0,
    battery_avg   INTEGER,
    PRIMARY KEY (device_id, day)
  );

  CREATE TABLE IF NOT EXISTS sync_state (
    device_id           TEXT PRIMARY KEY REFERENCES devices(id),
    last_usage_sync_at  INTEGER,
    last_presence_at    INTEGER
  );

  CREATE TABLE IF NOT EXISTS pair_events (
    id         INTEGER PRIMARY KEY AUTOINCREMENT,
    pair_id    TEXT NOT NULL REFERENCES pairs(id),
    type       TEXT NOT NULL,
    payload    TEXT NOT NULL DEFAULT '{}',
    created_at INTEGER NOT NULL
  );

  CREATE TABLE IF NOT EXISTS messages (
    id               TEXT PRIMARY KEY,
    pair_id          TEXT NOT NULL REFERENCES pairs(id),
    sender_device_id TEXT NOT NULL REFERENCES devices(id),
    text             TEXT NOT NULL,
    created_at       INTEGER NOT NULL
  );
  CREATE INDEX IF NOT EXISTS idx_messages_pair ON messages(pair_id, created_at);

  CREATE TABLE IF NOT EXISTS focus_sessions (
    id                 TEXT PRIMARY KEY,
    pair_id            TEXT NOT NULL REFERENCES pairs(id),
    initiator_device_id TEXT NOT NULL REFERENCES devices(id),
    started_at         INTEGER NOT NULL,
    ends_at            INTEGER NOT NULL,
    strict             INTEGER NOT NULL DEFAULT 0,
    ended_at           INTEGER
  );
  CREATE INDEX IF NOT EXISTS idx_focus_pair ON focus_sessions(pair_id, started_at);
`);

// 旧库迁移：devices 增加 focus_allowed（默认关闭，需本人手动开启）。
const deviceCols = db.prepare('PRAGMA table_info(devices)').all() as { name: string }[];
if (!deviceCols.some((c) => c.name === 'focus_allowed')) {
  db.exec('ALTER TABLE devices ADD COLUMN focus_allowed INTEGER NOT NULL DEFAULT 0');
}

const focusCols = db.prepare('PRAGMA table_info(focus_sessions)').all() as { name: string }[];
if (!focusCols.some((c) => c.name === 'strict')) {
  db.exec('ALTER TABLE focus_sessions ADD COLUMN strict INTEGER NOT NULL DEFAULT 0');
}

export interface DeviceRow {
  id: string;
  pair_id: string;
  name: string;
  app_version: string | null;
  token_hash: string;
  created_at: number;
  revoked_at: number | null;
  last_seen_at: number | null;
  sharing_enabled: number;
  focus_allowed: number;
}

export interface PresenceRow {
  device_id: string;
  online: number;
  screen_on: number;
  foreground_pkg: string | null;
  foreground_label: string | null;
  battery: number | null;
  charging: number | null;
  updated_at: number;
}

export interface PresenceInput {
  online?: boolean;
  screen_on?: boolean;
  foreground_pkg?: string | null;
  foreground_label?: string | null;
  battery?: number | null;
  charging?: boolean | null;
}

export function getDevice(deviceId: string): DeviceRow | undefined {
  return db.prepare('SELECT * FROM devices WHERE id = ?').get(deviceId) as DeviceRow | undefined;
}

export function getPartner(device: DeviceRow): DeviceRow | undefined {
  return db.prepare(
    'SELECT * FROM devices WHERE pair_id = ? AND id <> ? AND revoked_at IS NULL LIMIT 1',
  ).get(device.pair_id, device.id) as DeviceRow | undefined;
}

export function getPresence(deviceId: string): PresenceRow | undefined {
  return db.prepare('SELECT * FROM presence WHERE device_id = ?').get(deviceId) as PresenceRow | undefined;
}

/** Presence is a partial update: omitted fields keep their previous value. */
export function upsertPresence(deviceId: string, input: PresenceInput): PresenceRow {
  const cur = getPresence(deviceId);
  const online = input.online ?? (cur ? cur.online === 1 : false);
  const screenOn = input.screen_on ?? (cur ? cur.screen_on === 1 : false);
  const foregroundPkg = input.foreground_pkg !== undefined ? input.foreground_pkg : (cur?.foreground_pkg ?? null);
  const foregroundLabel = input.foreground_label !== undefined ? input.foreground_label : (cur?.foreground_label ?? null);
  const battery = input.battery !== undefined ? input.battery : (cur?.battery ?? null);
  const charging = input.charging !== undefined ? (input.charging === null ? null : Number(input.charging)) : (cur?.charging ?? null);
  const updatedAt = Date.now();

  db.prepare(`
    INSERT INTO presence (device_id, online, screen_on, foreground_pkg, foreground_label, battery, charging, updated_at)
    VALUES (?, ?, ?, ?, ?, ?, ?, ?)
    ON CONFLICT(device_id) DO UPDATE SET
      online = excluded.online,
      screen_on = excluded.screen_on,
      foreground_pkg = excluded.foreground_pkg,
      foreground_label = excluded.foreground_label,
      battery = excluded.battery,
      charging = excluded.charging,
      updated_at = excluded.updated_at
  `).run(deviceId, Number(online), Number(screenOn), foregroundPkg, foregroundLabel, battery, charging, updatedAt);

  db.prepare(`
    INSERT INTO sync_state (device_id, last_presence_at) VALUES (?, ?)
    ON CONFLICT(device_id) DO UPDATE SET last_presence_at = excluded.last_presence_at
  `).run(deviceId, updatedAt);

  return getPresence(deviceId)!;
}

export interface UsageDailyInput {
  day: string;
  package: string;
  label?: string | null;
  foreground_ms: number;
  launch_count?: number;
  first_at?: number | null;
  last_at?: number | null;
}

export function upsertUsageDaily(deviceId: string, rows: UsageDailyInput[]): void {
  const stmt = db.prepare(`
    INSERT INTO usage_daily (device_id, day, package, label, foreground_ms, launch_count, first_at, last_at)
    VALUES (?, ?, ?, ?, ?, ?, ?, ?)
    ON CONFLICT(device_id, day, package) DO UPDATE SET
      label = COALESCE(excluded.label, usage_daily.label),
      foreground_ms = MAX(usage_daily.foreground_ms, excluded.foreground_ms),
      launch_count = MAX(usage_daily.launch_count, excluded.launch_count),
      first_at = MIN(COALESCE(usage_daily.first_at, excluded.first_at), COALESCE(excluded.first_at, usage_daily.first_at)),
      last_at = MAX(COALESCE(usage_daily.last_at, excluded.last_at), COALESCE(excluded.last_at, usage_daily.last_at))
  `);
  for (const r of rows) {
    stmt.run(
      deviceId, r.day, r.package, r.label ?? null,
      Math.max(0, Math.trunc(r.foreground_ms)),
      Math.max(0, Math.trunc(r.launch_count ?? 0)),
      r.first_at ?? null, r.last_at ?? null,
    );
  }
}

export interface SessionInput {
  id: string;
  package: string;
  label?: string | null;
  started_at: number;
  ended_at: number;
  duration_ms: number;
}

/** Session IDs are generated on the phone, so retries are naturally idempotent. */
export function insertSessions(deviceId: string, rows: SessionInput[]): void {
  const stmt = db.prepare(`
    INSERT OR IGNORE INTO sessions (id, device_id, package, label, started_at, ended_at, duration_ms, created_at)
    VALUES (?, ?, ?, ?, ?, ?, ?, ?)
  `);
  const now = Date.now();
  for (const r of rows) {
    stmt.run(r.id, deviceId, r.package, r.label ?? null, r.started_at, r.ended_at, Math.max(0, Math.trunc(r.duration_ms)), now);
  }
}

export interface DailyStatsInput {
  day: string;
  unlock_count: number;
  screen_on_ms: number;
  battery_avg?: number | null;
}

export function upsertDailyStats(deviceId: string, s: DailyStatsInput): void {
  db.prepare(`
    INSERT INTO daily_stats (device_id, day, unlock_count, screen_on_ms, battery_avg)
    VALUES (?, ?, ?, ?, ?)
    ON CONFLICT(device_id, day) DO UPDATE SET
      unlock_count = MAX(daily_stats.unlock_count, excluded.unlock_count),
      screen_on_ms = MAX(daily_stats.screen_on_ms, excluded.screen_on_ms),
      battery_avg = COALESCE(excluded.battery_avg, daily_stats.battery_avg)
  `).run(deviceId, s.day, Math.max(0, Math.trunc(s.unlock_count)), Math.max(0, Math.trunc(s.screen_on_ms)), s.battery_avg ?? null);
}

export function touchUsageSync(deviceId: string): void {
  db.prepare(`
    INSERT INTO sync_state (device_id, last_usage_sync_at) VALUES (?, ?)
    ON CONFLICT(device_id) DO UPDATE SET last_usage_sync_at = excluded.last_usage_sync_at
  `).run(deviceId, Date.now());
}

export function logPairEvent(pairId: string, type: string, payload: unknown = {}): void {
  db.prepare('INSERT INTO pair_events (pair_id, type, payload, created_at) VALUES (?, ?, ?, ?)')
    .run(pairId, type, JSON.stringify(payload), Date.now());
}

export function partnerSnapshot(device: DeviceRow) {
  const partner = getPartner(device);
  if (!partner) return null;
  const sharing = partner.sharing_enabled === 1;
  const presence = sharing ? getPresence(partner.id) ?? null : null;
  return {
    id: partner.id,
    name: partner.name,
    app_version: partner.app_version,
    sharing_enabled: sharing,
    focus_allowed: partner.focus_allowed === 1,
    last_seen_at: partner.last_seen_at,
    presence,
  };
}

// ---- 简单对话 ----

export interface MessageRow {
  id: string;
  pair_id: string;
  sender_device_id: string;
  text: string;
  created_at: number;
}

export function insertMessage(pairId: string, senderDeviceId: string, text: string): MessageRow {
  const id = randomUUID();
  const createdAt = Date.now();
  db.prepare(
    'INSERT INTO messages (id, pair_id, sender_device_id, text, created_at) VALUES (?, ?, ?, ?, ?)',
  ).run(id, pairId, senderDeviceId, text, createdAt);
  return { id, pair_id: pairId, sender_device_id: senderDeviceId, text, created_at: createdAt };
}

export function listMessages(pairId: string, limit = 100, before?: number): MessageRow[] {
  if (before !== undefined) {
    return db.prepare(
      'SELECT * FROM messages WHERE pair_id = ? AND created_at < ? ORDER BY created_at DESC LIMIT ?',
    ).all(pairId, before, limit) as unknown as MessageRow[];
  }
  return db.prepare(
    'SELECT * FROM messages WHERE pair_id = ? ORDER BY created_at DESC LIMIT ?',
  ).all(pairId, limit) as unknown as MessageRow[];
}

/** 增量拉取：返回 after 之后最新的 limit 条，按时间升序。 */
export function listMessagesAfter(pairId: string, after: number, limit = 100): MessageRow[] {
  return db.prepare(`
    SELECT * FROM (
      SELECT * FROM messages
      WHERE pair_id = ? AND created_at > ?
      ORDER BY created_at DESC
      LIMIT ?
    ) ORDER BY created_at ASC
  `).all(pairId, after, limit) as unknown as MessageRow[];
}

// ---- 一起专注（自愿互锁） ----

export interface FocusRow {
  id: string;
  pair_id: string;
  initiator_device_id: string;
  started_at: number;
  ends_at: number;
  strict: number;
  ended_at: number | null;
}

export function setFocusAllowed(deviceId: string, allowed: boolean): void {
  db.prepare('UPDATE devices SET focus_allowed = ? WHERE id = ?').run(allowed ? 1 : 0, deviceId);
}

export function activeFocus(pairId: string): FocusRow | undefined {
  return db.prepare(
    'SELECT * FROM focus_sessions WHERE pair_id = ? AND ended_at IS NULL AND ends_at > ? ORDER BY started_at DESC LIMIT 1',
  ).get(pairId, Date.now()) as FocusRow | undefined;
}

export function startFocus(pairId: string, initiatorDeviceId: string, durationMinutes: number, strict = false): FocusRow {
  // 同一时间只保留一个进行中的专注。
  db.prepare('UPDATE focus_sessions SET ended_at = ? WHERE pair_id = ? AND ended_at IS NULL')
    .run(Date.now(), pairId);
  const id = randomUUID();
  const startedAt = Date.now();
  const endsAt = startedAt + durationMinutes * 60_000;
  db.prepare(
    'INSERT INTO focus_sessions (id, pair_id, initiator_device_id, started_at, ends_at, strict) VALUES (?, ?, ?, ?, ?, ?)',
  ).run(id, pairId, initiatorDeviceId, startedAt, endsAt, strict ? 1 : 0);
  return {
    id,
    pair_id: pairId,
    initiator_device_id: initiatorDeviceId,
    started_at: startedAt,
    ends_at: endsAt,
    strict: strict ? 1 : 0,
    ended_at: null,
  };
}

export function endFocus(pairId: string): void {
  db.prepare('UPDATE focus_sessions SET ended_at = ? WHERE pair_id = ? AND ended_at IS NULL')
    .run(Date.now(), pairId);
}