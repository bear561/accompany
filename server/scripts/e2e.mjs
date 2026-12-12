import assert from 'node:assert/strict';
import WebSocket from 'ws';

const BASE = process.env.BASE ?? 'http://127.0.0.1:8787';
const WS_BASE = BASE.replace(/^http/, 'ws');

async function api(path, { method = 'GET', token, body } = {}) {
  const res = await fetch(BASE + path, {
    method,
    headers: {
      ...(token ? { Authorization: `Bearer ${token}` } : {}),
      ...(body ? { 'Content-Type': 'application/json' } : {}),
    },
    body: body ? JSON.stringify(body) : undefined,
  });
  const text = await res.text();
  let json;
  try { json = JSON.parse(text); } catch { json = text; }
  return { status: res.status, json };
}

function connect(token) {
  return new Promise((resolve, reject) => {
    const ws = new WebSocket(`${WS_BASE}/ws?token=${encodeURIComponent(token)}`);
    ws.once('open', () => resolve(ws));
    ws.once('error', reject);
  });
}

const inboxes = new WeakMap();
function attachInbox(ws) {
  const queue = [];
  const waiters = [];
  inboxes.set(ws, { queue, waiters });
  ws.on('message', (raw) => {
    let msg;
    try { msg = JSON.parse(raw.toString()); } catch { return; }
    const i = waiters.findIndex((w) => w.type === msg.type && (!w.where || w.where(msg.payload)));
    if (i >= 0) {
      const w = waiters.splice(i, 1)[0];
      clearTimeout(w.timer);
      w.resolve(msg.payload);
    } else {
      queue.push(msg);
    }
  });
}

function waitFor(ws, type, { timeoutMs = 4000, where = null } = {}) {
  const { queue, waiters } = inboxes.get(ws);
  const matches = (m) => m.type === type && (!where || where(m.payload));
  const i = queue.findIndex(matches);
  if (i >= 0) return Promise.resolve(queue.splice(i, 1)[0].payload);
  return new Promise((resolve, reject) => {
    const waiter = {
      type,
      where,
      resolve,
      timer: setTimeout(() => {
        const j = waiters.indexOf(waiter);
        if (j >= 0) waiters.splice(j, 1);
        reject(new Error(`timeout waiting for "${type}"`));
      }, timeoutMs),
    };
    waiters.push(waiter);
  });
}

function drain(ws, type) {
  const { queue } = inboxes.get(ws);
  for (let i = queue.length - 1; i >= 0; i--) {
    if (queue[i].type === type) queue.splice(i, 1);
  }
}

const openSockets = [];

const DAY = '2026-12-10';
const steps = [];
async function step(name, fn) {
  await fn();
  steps.push(name);
  console.log(`  ok  ${name}`);
}

async function main() {
  console.log(`e2e against ${BASE}`);

  let a;
  let b;
  let wsA;
  let wsB;

  await step('A creates a pairing code', async () => {
    const r = await api('/v1/pair/create', {
      method: 'POST',
      body: { device_name: 'Phone A', app_version: '0.1.0' },
    });
    assert.equal(r.status, 200);
    assert.equal(typeof r.json.code, 'string');
    assert.equal(r.json.code.length, 6);
    assert.ok(r.json.token);
    a = r.json;
  });

  await step('B joins with the code', async () => {
    const r = await api('/v1/pair/join', {
      method: 'POST',
      body: { code: a.code, device_name: 'Phone B', app_version: '0.1.0' },
    });
    assert.equal(r.status, 200);
    assert.equal(r.json.pair_id, a.pair_id);
    assert.ok(r.json.token);
    b = r.json;
  });

  await step('each side sees the other in /v1/me', async () => {
    const meA = await api('/v1/me', { token: a.token });
    const meB = await api('/v1/me', { token: b.token });
    assert.equal(meA.json.partner.id, b.device_id);
    assert.equal(meB.json.partner.id, a.device_id);
    assert.equal(meA.json.partner.sharing_enabled, true);
  });

  await step('B presence reaches A over websocket', async () => {
    wsA = await connect(a.token);
    attachInbox(wsA);
    openSockets.push(wsA);
    wsB = await connect(b.token);
    attachInbox(wsB);
    openSockets.push(wsB);
    await waitFor(wsA, 'hello');
    drain(wsA, 'presence'); // ignore the connect-time online snapshots

    wsB.send(JSON.stringify({
      v: 1,
      type: 'presence',
      payload: {
        online: true,
        screen_on: true,
        foreground_pkg: 'com.tencent.mm',
        foreground_label: '微信',
        battery: 80,
        charging: false,
      },
    }));

    const presence = await waitFor(wsA, 'presence', {
      where: (p) => p.foreground_pkg === 'com.tencent.mm',
    });
    assert.equal(presence.foreground_pkg, 'com.tencent.mm');
    assert.equal(presence.foreground_label, '微信');
    assert.equal(presence.battery, 80);
    assert.equal(presence.online, 1);
    assert.equal(presence.sharing_enabled, true);
  });

  await step('reconnect carries partner presence in hello', async () => {
    wsA.close();
    wsA = await connect(a.token);
    attachInbox(wsA);
    openSockets.push(wsA);
    const hello = await waitFor(wsA, 'hello');
    assert.equal(hello.partner.name, 'Phone B');
    assert.equal(hello.partner.sharing_enabled, true);
    assert.equal(hello.partner_presence.online, 1);
    assert.equal(hello.partner_presence.foreground_label, '微信');
  });

  const usagePayload = {
    presence: { online: true, screen_on: true, foreground_pkg: 'com.tencent.mm', foreground_label: '微信', battery: 79 },
    usage_daily: [
      { day: DAY, package: 'com.tencent.mm', label: '微信', foreground_ms: 3_600_000, launch_count: 12, first_at: 1_766_000_000_000, last_at: 1_766_003_000_000 },
      { day: DAY, package: 'com.ss.android.ugc.aweme', label: '抖音', foreground_ms: 5_400_000, launch_count: 4, first_at: 1_766_000_100_000, last_at: 1_766_004_000_000 },
    ],
    sessions: [
      { id: 'sess-1', package: 'com.tencent.mm', label: '微信', started_at: 1_766_000_000_000, ended_at: 1_766_000_600_000, duration_ms: 600_000 },
    ],
    daily_stats: { day: DAY, unlock_count: 42, screen_on_ms: 9_000_000, battery_avg: 76 },
  };

  await step('A uploads usage and B reads it back', async () => {
    const up = await api('/v1/sync', { method: 'POST', token: a.token, body: usagePayload });
    assert.equal(up.status, 200);
    assert.equal(up.json.accepted, true);

    const today = await api(`/v1/partner/today?day=${DAY}`, { token: b.token });
    assert.equal(today.status, 200);
    assert.equal(today.json.usage.length, 2);
    assert.equal(today.json.usage[0].package, 'com.ss.android.ugc.aweme'); // ranked by foreground_ms
    assert.equal(today.json.usage[0].foreground_ms, 5_400_000);
    assert.equal(today.json.stats.unlock_count, 42);
    assert.ok(today.json.last_sync_at);

    const sessions = await api('/v1/partner/sessions?limit=10', { token: b.token });
    assert.equal(sessions.json.sessions.length, 1);
    assert.equal(sessions.json.sessions[0].id, 'sess-1');
  });

  await step('re-upload is idempotent (max, not sum)', async () => {
    await api('/v1/sync', { method: 'POST', token: a.token, body: usagePayload });
    const today = await api(`/v1/partner/today?day=${DAY}`, { token: b.token });
    const douyin = today.json.usage.find((u) => u.package === 'com.ss.android.ugc.aweme');
    assert.equal(douyin.foreground_ms, 5_400_000);
    const sessions = await api('/v1/partner/sessions?limit=10', { token: b.token });
    assert.equal(sessions.json.sessions.length, 1);
  });

  await step('pausing sharing hides data from the partner', async () => {
    const pause = await api('/v1/sharing', { method: 'POST', token: a.token, body: { enabled: false } });
    assert.equal(pause.status, 200);
    const pauseEvent = await waitFor(wsB, 'sharing');
    assert.equal(pauseEvent.enabled, false);

    const today = await api(`/v1/partner/today?day=${DAY}`, { token: b.token });
    assert.equal(today.json.partner.sharing_enabled, false);
    assert.deepEqual(today.json.usage, []);
    assert.equal(today.json.presence, null);
  });

  await step('paused partner shows null presence in hello', async () => {
    wsB.close();
    wsB = await connect(b.token);
    attachInbox(wsB);
    openSockets.push(wsB);
    const hello = await waitFor(wsB, 'hello');
    assert.equal(hello.partner_presence, null);
  });

  await step('resuming restores it', async () => {
    await api('/v1/sharing', { method: 'POST', token: a.token, body: { enabled: true } });
    const today = await api(`/v1/partner/today?day=${DAY}`, { token: b.token });
    assert.equal(today.json.partner.sharing_enabled, true);
    assert.equal(today.json.usage.length, 2);
  });

  await step('unpair revokes both tokens', async () => {
    const del = await api('/v1/pair', { method: 'DELETE', token: a.token });
    assert.equal(del.status, 200);
    const meA = await api('/v1/me', { token: a.token });
    const meB = await api('/v1/me', { token: b.token });
    assert.equal(meA.status, 401);
    assert.equal(meB.status, 401);
  });

  wsA?.close();
  wsB?.close();
  console.log(`\n${steps.length} steps passed`);
}

main().catch((err) => {
  console.error('\nFAILED:', err.message);
  for (const ws of openSockets) {
    try { ws.terminate(); } catch { /* already closed */ }
  }
  setTimeout(() => process.exit(1), 100);
});