import assert from 'node:assert/strict';
import WebSocket from 'ws';

const BASE = process.env.BASE ?? 'http://127.0.0.1:8787';
const WS = BASE.replace(/^http/, 'ws');

async function api(path, { method = 'GET', token, body } = {}) {
  const res = await fetch(BASE + path, {
    method,
    headers: {
      ...(token ? { Authorization: `Bearer ${token}` } : {}),
      ...(body ? { 'Content-Type': 'application/json' } : {}),
    },
    body: body ? JSON.stringify(body) : undefined,
  });
  const json = await res.json();
  if (!res.ok) throw new Error(`${res.status} ${JSON.stringify(json)}`);
  return json;
}

function connect(token) {
  return new Promise((resolve, reject) => {
    const ws = new WebSocket(`${WS}/ws?token=${encodeURIComponent(token)}`);
    ws.once('open', () => resolve(ws));
    ws.once('error', reject);
  });
}

function nextEvent(ws, type, timeoutMs = 4000) {
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => reject(new Error(`timeout waiting for ${type}`)), timeoutMs);
    const onMsg = (raw) => {
      let m;
      try { m = JSON.parse(raw.toString()); } catch { return; }
      if (m.type !== type) return;
      clearTimeout(timer);
      ws.off('message', onMsg);
      resolve(m.payload);
    };
    ws.on('message', onMsg);
  });
}

const a = await api('/v1/pair/create', { method: 'POST', body: { device_name: 'A' } });
const b = await api('/v1/pair/join', { method: 'POST', body: { code: a.code, device_name: 'B' } });

const meA = await api('/v1/me', { token: a.token });
assert.equal(meA.device.focus_allowed, false);
console.log('ok  focus default off');

await api('/v1/focus-settings', { method: 'POST', token: a.token, body: { allowed: true } });
const meA2 = await api('/v1/me', { token: a.token });
assert.equal(meA2.device.focus_allowed, true);
console.log('ok  focus opt-in');

const wsB = await connect(b.token);
const pStart = nextEvent(wsB, 'focus');
const start = await api('/v1/focus', { method: 'POST', token: a.token, body: { minutes: 30, strict: true } });
const evStart = await pStart;
assert.equal(evStart.action, 'start');
assert.equal(evStart.ends_at, start.session.ends_at);
assert.equal(start.session.strict, 1);
assert.equal(evStart.strict, 1);
console.log('ok  partner receives focus start (strict)');

const active = await api('/v1/focus', { token: a.token });
assert.equal(active.session.id, start.session.id);
console.log('ok  active session');

const pEnd = nextEvent(wsB, 'focus');
await api('/v1/focus/end', { method: 'POST', token: a.token, body: {} });
const evEnd = await pEnd;
assert.equal(evEnd.action, 'end');
const after = await api('/v1/focus', { token: a.token });
assert.equal(after.session, null);
console.log('ok  focus end broadcast + cleared');

await api('/v1/pair', { method: 'DELETE', token: a.token });
wsB.close();
console.log('\nfocus test passed');
process.exit(0);