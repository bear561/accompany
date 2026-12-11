import { DatabaseSync } from 'node:sqlite';
import { fileURLToPath } from 'node:url';

const dbPath = fileURLToPath(new URL('../data/accompany.db', import.meta.url));
const db = new DatabaseSync(dbPath, { readOnly: true });

console.log('devices:');
console.log(JSON.stringify(db.prepare('SELECT id, name, sharing_enabled, last_seen_at, revoked_at FROM devices').all(), null, 1));

console.log('\ncounts:');
console.log(JSON.stringify({
  presence: db.prepare('SELECT count(*) AS c FROM presence').get().c,
  usage_daily: db.prepare('SELECT count(*) AS c FROM usage_daily').get().c,
  sessions: db.prepare('SELECT count(*) AS c FROM sessions').get().c,
  daily_stats: db.prepare('SELECT count(*) AS c FROM daily_stats').get().c,
  active_pairs: db.prepare('SELECT count(*) AS c FROM pairs WHERE revoked_at IS NULL').get().c,
}, null, 1));

console.log('\npresence:');
console.log(JSON.stringify(db.prepare('SELECT device_id, online, screen_on, foreground_label, battery, updated_at FROM presence').all(), null, 1));

console.log('\nusage (last 7 days):');
console.log(JSON.stringify(
  db.prepare(`
    SELECT device_id, day, package, label, foreground_ms, launch_count
    FROM usage_daily
    ORDER BY day DESC, foreground_ms DESC
    LIMIT 15
  `).all(),
  null,
  1,
));

console.log('\ndaily stats:');
console.log(JSON.stringify(db.prepare('SELECT * FROM daily_stats ORDER BY day DESC LIMIT 5').all(), null, 1));

console.log('\nopen invites:');
console.log(JSON.stringify(
  db.prepare('SELECT code, pair_id, expires_at, used_at FROM pair_invites WHERE used_at IS NULL').all(),
  null,
  1,
));

console.log('\nfocus sessions:');
console.log(JSON.stringify(
  db.prepare('SELECT * FROM focus_sessions ORDER BY started_at DESC LIMIT 5').all(),
  null,
  1,
));