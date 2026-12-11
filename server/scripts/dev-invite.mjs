import { DatabaseSync } from 'node:sqlite';
import { fileURLToPath } from 'node:url';

// 单机联调：为已有的配对重新生成一个邀请码，并撤销旧的模拟端。
const db = new DatabaseSync(fileURLToPath(new URL('../data/accompany.db', import.meta.url)));
const phone = db.prepare(
  "SELECT * FROM devices WHERE name NOT LIKE '电脑模拟端' AND revoked_at IS NULL LIMIT 1",
).get();
if (!phone) {
  console.error('no paired phone found');
  process.exit(1);
}

const pairId = phone.pair_id;
db.prepare(
  "UPDATE devices SET revoked_at = ? WHERE pair_id = ? AND name = '电脑模拟端' AND revoked_at IS NULL",
).run(Date.now(), pairId);
db.prepare('DELETE FROM pair_invites WHERE pair_id = ?').run(pairId);

const code = 'FAKE01';
const now = Date.now();
db.prepare(
  'INSERT INTO pair_invites (code, pair_id, created_at, expires_at) VALUES (?, ?, ?, ?)',
).run(code, pairId, now, now + 10 * 60_000);

console.log(JSON.stringify({ pair_id: pairId, code }));