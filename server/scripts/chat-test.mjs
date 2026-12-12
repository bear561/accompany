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

function nextMessage(ws, timeoutMs = 4000) {
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => reject(new Error('timeout waiting for message')), timeoutMs);
    const onMsg = (raw) => {
      let m;
      try { m = JSON.parse(raw.toString()); } catch { return; }
      if (m.type !== 'message') return;
      clearTimeout(timer);
      ws.off('message', onMsg);
      resolve(m.payload);
    };
    ws.on('message', onMsg);
  });
}

const a = await api('/v1/pair/create', { method: 'POST', body: { device_name: 'A' } });
const b = await api('/v1/pair/join', { method: 'POST', body: { code: a.code, device_name: 'B' } });

const wsA = await connect(a.token);
const wsB = await connect(b.token);

// A -> B
const pB = nextMessage(wsB);
await api('/v1/messages', { method: 'POST', token: a.token, body: { text: '你好呀' } });
const gotB = await pB;
assert.equal(gotB.text, '你好呀');
assert.equal(gotB.sender_device_id, a.device_id);
assert.equal(gotB.name, 'A');
console.log('ok  A -> B broadcast');

// B -> A
const pA = nextMessage(wsA);
await api('/v1/messages', { method: 'POST', token: b.token, body: { text: '在的～' } });
const gotA = await pA;
assert.equal(gotA.text, '在的～');
assert.equal(gotA.sender_device_id, b.device_id);
console.log('ok  B -> A broadcast');

// history
const hist = await api('/v1/messages?limit=10', { token: a.token });
assert.equal(hist.messages.length, 2);
assert.equal(hist.messages[0].text, '你好呀');
assert.equal(hist.messages[1].text, '在的～');
assert.equal(hist.self_device_id, a.device_id);
console.log('ok  history ordered + self id');

// 再发三条，验证 after 过滤 + 返回最新窗口
await new Promise((r) => setTimeout(r, 20));
await api('/v1/messages', { method: 'POST', token: b.token, body: { text: '在忙吗' } });
await new Promise((r) => setTimeout(r, 20));
await api('/v1/messages', { method: 'POST', token: a.token, body: { text: '刚看到' } });
await new Promise((r) => setTimeout(r, 20));
await api('/v1/messages', { method: 'POST', token: b.token, body: { text: '等你' } });

const base = hist.messages[hist.messages.length - 1].created_at;
const incAll = await api(`/v1/messages?after=${base}&limit=10`, { token: a.token });
assert.equal(incAll.messages.length, 3);
assert.deepEqual(incAll.messages.map((m) => m.text), ['在忙吗', '刚看到', '等你']);

const inc = await api(`/v1/messages?after=${base}&limit=2`, { token: a.token });
assert.equal(inc.messages.length, 2);
assert.equal(inc.messages[0].text, '刚看到');
assert.equal(inc.messages[1].text, '等你');
assert.equal(inc.self_device_id, a.device_id);

const bad = await fetch(`${BASE}/v1/messages?after=abc`, {
  headers: { Authorization: `Bearer ${a.token}` },
});
assert.equal(bad.status, 400);

// empty text rejected
let rejected = false;
try {
  await api('/v1/messages', { method: 'POST', token: a.token, body: { text: '   ' } });
} catch { rejected = true; }
assert.ok(rejected);
console.log('ok  empty text rejected');

// unpair clears messages
await api('/v1/pair', { method: 'DELETE', token: a.token });
console.log('ok  unpair');

wsA.close();
wsB.close();
console.log('\nchat test passed');
process.exit(0);