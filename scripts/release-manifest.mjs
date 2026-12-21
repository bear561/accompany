import { createHash } from 'node:crypto';
import { copyFileSync, existsSync, mkdirSync, readFileSync, statSync, writeFileSync } from 'node:fs';
import { join, resolve } from 'node:path';

// 根据已构建的 split APK 生成发布目录（三个 ABI 的 APK + version.json）。
// 用法：VERSION_CODE=10 VERSION_NAME=1.0.9 NOTES="更新说明" node scripts/release-manifest.mjs
// 可选 APK_DIR、OUT_DIR 覆盖默认目录。

const versionCode = Number(process.env.VERSION_CODE);
const versionName = (process.env.VERSION_NAME ?? '').trim();
const notes = (process.env.NOTES ?? '').trim();

if (!Number.isInteger(versionCode) || versionCode <= 0 || !versionName) {
  console.error('VERSION_CODE (positive integer) and VERSION_NAME are required');
  process.exit(1);
}

const apkDir = resolve(process.env.APK_DIR ?? 'build/app/outputs/flutter-apk');
const outDir = resolve(process.env.OUT_DIR ?? 'server/releases');

// Flutter 分包 APK 的 versionCode = ABI 序号 * 1000 + 构建号。
const ABI_CODES = { 'arm64-v8a': 2, 'armeabi-v7a': 1, 'x86_64': 4 };
const apks = {};

mkdirSync(outDir, { recursive: true });

for (const [abi, abiCode] of Object.entries(ABI_CODES)) {
  const file = `app-${abi}-release.apk`;
  const src = join(apkDir, file);
  if (!existsSync(src)) {
    console.error(`missing APK: ${src}`);
    process.exit(1);
  }
  const dest = join(outDir, file);
  copyFileSync(src, dest);
  const size = statSync(dest).size;
  const sha256 = createHash('sha256').update(readFileSync(dest)).digest('hex');
  apks[abi] = {
    file,
    version_code: abiCode * 1000 + versionCode,
    size,
    sha256,
  };
  console.log(`${abi.padEnd(12)} ${size.toLocaleString('en-US').padStart(10)} bytes  ${sha256}`);
}

const manifest = {
  version_code: versionCode,
  version_name: versionName,
  notes: notes || `版本 ${versionName}`,
  published_at: Date.now(),
  apks,
};

writeFileSync(join(outDir, 'version.json'), `${JSON.stringify(manifest, null, 2)}\n`);
console.log(`已生成 ${join(outDir, 'version.json')}`);
