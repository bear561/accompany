import { WebSocketServer } from 'ws';
import type { WebSocket } from 'ws';
import type { Server } from 'node:http';
import { db, getPartner, getPresence, upsertPresence, type DeviceRow } from './db.ts';
import { deviceByToken } from './auth.ts';
import { parsePresence } from './validate.ts';

const sockets = new Map<string, WebSocket>();
const lastSeen = new WeakMap<WebSocket, number>();
const offlineTimers = new Map<string, NodeJS.Timeout>();
const HEARTBEAT_MS = 25_000;
const STALE_MS = 75_000;
const OFFLINE_GRACE_MS = 10_000;

function envelope(type: string, payload: unknown): string {
  return JSON.stringify({ v: 1, type, ts: Date.now(), payload });
}

function send(ws: WebSocket, type: string, payload: unknown): void {
  if (ws.readyState === ws.OPEN) ws.send(envelope(type, payload));
}

export function sendToDevice(deviceId: string, type: string, payload: unknown): void {
  const ws = sockets.get(deviceId);
  if (ws) send(ws, type, payload);
}

export function broadcastToPartner(device: DeviceRow, type: string, payload: unknown): void {
  const partner = getPartner(device);
  if (partner) sendToDevice(partner.id, type, payload);
}

export function notifyPairDevices(pairId: string, type: string, payload: unknown, close = false): void {
  const rows = db.prepare('SELECT id FROM devices WHERE pair_id = ?').all(pairId) as { id: string }[];
  for (const row of rows) {
    const ws = sockets.get(row.id);
    if (!ws) continue;
    send(ws, type, payload);
    if (close) {
      sockets.delete(row.id);
      try { ws.close(4001, 'unpaired'); } catch { /* already closed */ }
    }
  }
}

function markOffline(device: DeviceRow): void {
  const row = upsertPresence(device.id, { online: false });
  db.prepare('UPDATE devices SET last_seen_at = ? WHERE id = ?').run(Date.now(), device.id);
  broadcastToPartner(device, 'presence', { ...row, device_id: device.id, name: device.name, sharing_enabled: device.sharing_enabled === 1 });
}

function scheduleOffline(device: DeviceRow, ws: WebSocket): void {
  const existing = offlineTimers.get(device.id);
  if (existing) clearTimeout(existing);
  const timer = setTimeout(() => {
    offlineTimers.delete(device.id);
    if (sockets.get(device.id) !== ws) return; // reconnected meanwhile
    sockets.delete(device.id);
    markOffline(device);
  }, OFFLINE_GRACE_MS);
  offlineTimers.set(device.id, timer);
}

function onConnection(ws: WebSocket, device: DeviceRow): void {
  console.log('[ws] open', device.id);
  const pending = offlineTimers.get(device.id);
  if (pending) {
    clearTimeout(pending);
    offlineTimers.delete(device.id);
  }

  const previous = sockets.get(device.id);
  if (previous && previous !== ws && previous.readyState === previous.OPEN) {
    try { previous.close(4002, 'replaced'); } catch { /* already closed */ }
  }
  sockets.set(device.id, ws);
  lastSeen.set(ws, Date.now());

  const presence = upsertPresence(device.id, { online: true });
  db.prepare('UPDATE devices SET last_seen_at = ? WHERE id = ?').run(Date.now(), device.id);
  if (device.sharing_enabled === 1) {
    broadcastToPartner(device, 'presence', {
      ...presence,
      device_id: device.id,
      name: device.name,
      sharing_enabled: true,
    });
  }

  const partner = getPartner(device);
  const partnerPresence =
    partner && partner.sharing_enabled === 1 ? getPresence(partner.id) ?? null : null;

  send(ws, 'hello', {
    device_id: device.id,
    pair_id: device.pair_id,
    partner: partner
      ? { id: partner.id, name: partner.name, sharing_enabled: partner.sharing_enabled === 1 }
      : null,
    partner_presence: partnerPresence,
    server_ts: Date.now(),
  });

  const hb = setInterval(() => {
    const seen = lastSeen.get(ws) ?? 0;
    if (Date.now() - seen > STALE_MS) {
      try { ws.terminate(); } catch { /* already gone */ }
      return;
    }
    try { ws.ping(); } catch { /* already gone */ }
  }, HEARTBEAT_MS);

  ws.on('pong', () => lastSeen.set(ws, Date.now()));

  ws.on('message', (raw) => {
    lastSeen.set(ws, Date.now());
    let msg: unknown;
    try { msg = JSON.parse(raw.toString()); } catch { return; }
    if (!msg || typeof msg !== 'object') return;
    const m = msg as Record<string, unknown>;
    const type = typeof m.type === 'string' ? m.type : '';

    if (type === 'presence') {
      const input = parsePresence(m.payload ?? m);
      if (!input) return;
      const row = upsertPresence(device.id, { ...input, online: true });
      db.prepare('UPDATE devices SET last_seen_at = ? WHERE id = ?').run(Date.now(), device.id);
      if (device.sharing_enabled === 1) {
        broadcastToPartner(device, 'presence', { ...row, device_id: device.id, name: device.name, sharing_enabled: true });
      }
    } else if (type === 'ping') {
      send(ws, 'pong', {});
    }
  });

  ws.on('close', (code, reason) => {
    console.log('[ws] close', device.id, code, reason.toString());
    clearInterval(hb);
    if (sockets.get(device.id) === ws) scheduleOffline(device, ws);
  });

  ws.on('error', (err) => {
    console.log('[ws] error', device.id, err.message);
  });
}

export function attachWebSocket(server: Server): WebSocketServer {
  const wss = new WebSocketServer({ noServer: true });

  server.on('upgrade', (req, socket, head) => {
    let token = '';
    try {
      const url = new URL(req.url ?? '/', 'http://localhost');
      if (url.pathname !== '/ws') {
        socket.destroy();
        return;
      }
      token = url.searchParams.get('token') ?? '';
    } catch {
      socket.destroy();
      return;
    }

    const device = deviceByToken(token);
    if (!device) {
      socket.write('HTTP/1.1 401 Unauthorized\r\nConnection: close\r\n\r\n');
      socket.destroy();
      return;
    }

    wss.handleUpgrade(req, socket, head, (ws) => {
      console.log('[ws] upgrade', device.id);
      onConnection(ws, device);
    });
  });

  return wss;
}

/** Test hook: current size of the live connection map. */
export function connectionCount(): number {
  return sockets.size;
}