// 验证版本清单与 APK 下载接口。用法：node scripts/update-test.mjs
import { spawn } from 'node:child_process';
import { createHash } from 'node:crypto';
import { mkdtemp, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

const PORT = 18787;
const BASE = `http://127.0.0.1:${PORT}`;

function assert(condition, message) {
  if (!condition) throw new Error(message);
  console.log(`ok  ${message}`);
}

function stop(child) {
  return new Promise((resolve) => {
    if (child.exitCode !== null) return resolve();
    child.once('exit', resolve);
    child.kill();
    setTimeout(resolve, 3000);
  });
}

async function waitForHealth() {
  for (let i = 0; i < 50; i++) {
    try {
      const res = await fetch(`${BASE}/health`);
      if (res.ok) return;
    } catch {
      // 服务还没起来
    }
    await new Promise((r) => setTimeout(r, 200));
  }
  throw new Error('server did not start in time');
}

async function main() {
  const dir = await mkdtemp(join(tmpdir(), 'accompany-releases-'));
  const dbPath = join(dir, 'test.db');
  const apkName = 'app-arm64-v8a.apk';
  const apkBytes = Buffer.from('fake apk payload for update-test');
  const sha256 = createHash('sha256').update(apkBytes).digest('hex');

  await writeFile(join(dir, apkName), apkBytes);
  await writeFile(
    join(dir, 'version.json'),
    JSON.stringify({
      version_code: 7,
      version_name: '9.9.9',
      notes: 'test release',
      published_at: 1765500000000,
      apks: {
        'arm64-v8a': { file: apkName, version_code: 7002, size: apkBytes.length, sha256 },
      },
    }),
  );

  const child = spawn(process.execPath, ['src/index.ts'], {
    env: {
      ...process.env,
      PORT: String(PORT),
      HOST: '127.0.0.1',
      DB_PATH: dbPath,
      RELEASES_DIR: dir,
      LOG_LEVEL: 'error',
    },
    stdio: 'ignore',
  });

  try {
    await waitForHealth();

    const version = await fetch(`${BASE}/v1/version?abi=arm64-v8a`);
    assert(version.ok, 'version endpoint returns 200');
    const body = await version.json();
    assert(body.version_code === 7002, 'per-abi version_code is returned');
    assert(body.apk.url === `/releases/${apkName}`, 'apk url is relative to server');
    assert(body.apk.sha256 === sha256, 'sha256 is returned');

    const unknownAbi = await fetch(`${BASE}/v1/version?abi=armeabi-v7a`);
    assert(unknownAbi.status === 404, 'unknown abi returns 404');

    const noAbi = await fetch(`${BASE}/v1/version`);
    assert(noAbi.status === 404, 'missing abi returns 404');

    const download = await fetch(`${BASE}/releases/${apkName}`);
    assert(download.ok, 'apk download returns 200');
    assert(
      download.headers.get('content-type') === 'application/vnd.android.package-archive',
      'apk content-type is correct',
    );
    assert(
      download.headers.get('content-length') === String(apkBytes.length),
      'content-length matches file size',
    );
    const downloaded = Buffer.from(await download.arrayBuffer());
    assert(downloaded.equals(apkBytes), 'downloaded bytes match the file');

    const traversal = await fetch(`${BASE}/releases/..%2Fversion.json`);
    assert(traversal.status === 404, 'path traversal is rejected');

    const unlisted = await fetch(`${BASE}/releases/something-else.apk`);
    assert(unlisted.status === 404, 'unlisted apk file is rejected');
  } finally {
    await stop(child);
    // Windows 上 SQLite 句柄可能晚一点释放，多试几次。
    await rm(dir, { recursive: true, force: true, maxRetries: 10, retryDelay: 200 });
  }
}

main().catch((err) => {
  console.error(`FAIL ${err.message}`);
  process.exitCode = 1;
});