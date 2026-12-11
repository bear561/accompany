import WebSocket from 'ws';

// 单机联调工具：模拟"另一台手机"加入配对，并打印手机真实上报的状态。
// 用法：node scripts/fake-partner.mjs <6位配对码>

const BASE = process.env.BASE ?? 'http://127.0.0.1:8787';
const code = process.argv[2];
if (!code && !process.env.FAKE_TOKEN) {
  console.error('usage: node scripts/fake-partner.mjs <CODE>  (or set FAKE_TOKEN)');
  process.exit(1);
}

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
  if (!res.ok) throw new Error(`${res.status} ${JSON.stringify(json)}`);
  return json;
}

function localDay() {
  const d = new Date();
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
}

const day = localDay();
let token = process.env.FAKE_TOKEN;
if (!token) {
  const join = await api('/v1/pair/join', {
    method: 'POST',
    body: { code, device_name: '电脑模拟端' },
  });
  token = join.token;
  console.log(`joined pair ${join.pair_id} as ${join.device_id}`);
  console.log(`FAKE_TOKEN=${token}`);
} else {
  console.log('reusing FAKE_TOKEN');
}

const ws = new WebSocket(`${BASE.replace(/^http/, 'ws')}/ws?token=${encodeURIComponent(token)}`);

const presence = {
  online: true,
  screen_on: true,
  foreground_pkg: 'com.xingin.xhs',
  foreground_label: '小红书',
  battery: 66,
  charging: false,
};

function sendPresence() {
  if (ws.readyState !== WebSocket.OPEN) return;
  ws.send(JSON.stringify({ v: 1, type: 'presence', ts: Date.now(), payload: presence }));
}

ws.on('open', () => {
  console.log('websocket connected');
  sendPresence();
});

ws.on('message', (raw) => {
  let msg;
  try { msg = JSON.parse(raw.toString()); } catch { return; }
  if (msg.type === 'hello') return;
  if (msg.type === 'message') {
    console.log(`[chat] ${msg.payload?.name ?? 'phone'}: ${msg.payload?.text}`);
    return;
  }
  console.log(`[ws] ${msg.type} ${JSON.stringify(msg.payload)}`);
});

ws.on('close', () => console.log('websocket closed'));
ws.on('error', (e) => console.error('[ws] error', e.message));

const now = Date.now();
await api('/v1/sync', {
  method: 'POST',
  token,
  body: {
    app_version: 'fake-1.0',
    presence,
    usage_daily: [
      { day, package: 'com.xingin.xhs', label: '小红书', foreground_ms: 45 * 60_000, launch_count: 8, first_at: now - 3 * 3600_000, last_at: now },
      { day, package: 'com.tencent.mm', label: '微信', foreground_ms: 31 * 60_000, launch_count: 22, first_at: now - 2 * 3600_000, last_at: now },
      { day, package: 'com.ss.android.ugc.aweme', label: '抖音', foreground_ms: 22 * 60_000, launch_count: 5, first_at: now - 3600_000, last_at: now },
      { day, package: 'com.zhihu.android', label: '知乎', foreground_ms: 9 * 60_000, launch_count: 3, first_at: now - 1800_000, last_at: now },
    ],
    sessions: [
      { id: `fake-${Date.now()}-1`, package: 'com.xingin.xhs', label: '小红书', started_at: now - 1800_000, ended_at: now - 900_000, duration_ms: 900_000 },
      { id: `fake-${Date.now()}-2`, package: 'com.tencent.mm', label: '微信', started_at: now - 900_000, ended_at: now - 300_000, duration_ms: 600_000 },
    ],
    daily_stats: { day, unlock_count: 27, screen_on_ms: 96 * 60_000, battery_avg: 70 },
  },
});
console.log(`uploaded sample usage for ${day}`);

await api('/v1/messages', { method: 'POST', token, body: { text: '在干嘛呀？放下手机陪我聊会儿～' } });
console.log('sent a chat message to the phone');

setInterval(sendPresence, 30_000);

setInterval(async () => {
  try {
    const today = await api(`/v1/partner/today?day=${day}`, { token });
    const me = await api('/v1/me', { token });
    const p = today.presence;
    const top = (today.usage || [])
      .slice(0, 5)
      .map((u) => `${u.label || u.package} ${Math.round(u.foreground_ms / 60000)}m`)
      .join(' · ');
    console.log(
      `[phone] sharing=${today.partner?.sharing_enabled} ` +
      `online=${p?.online} screen=${p?.screen_on} ` +
      `app=${p?.foreground_label || '-'} battery=${p?.battery ?? '-'} ` +
      `| top: ${top || '-'} | partner_ok=${me.partner ? 'yes' : 'no'}`,
    );
  } catch (e) {
    console.error('[poll]', e.message);
  }
}, 5000);

process.on('SIGINT', () => {
  ws.close();
  process.exit(0);
});