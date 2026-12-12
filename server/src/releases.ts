import { createReadStream, existsSync, statSync } from 'node:fs';
import { readFile } from 'node:fs/promises';
import { basename, resolve } from 'node:path';

export type ApkEntry = {
  file: string;
  size: number;
  sha256: string;
  // Flutter 的 --split-per-abi 会把 versionCode 编码成 ABI 序号*1000 + 构建号，
  // 客户端比较的是安装包里真实的 versionCode，所以按 ABI 单独存。
  version_code?: number;
};

export type ReleaseManifest = {
  version_code: number;
  version_name: string;
  notes?: string;
  published_at?: number;
  apks: Record<string, ApkEntry>;
};

/** 默认是服务端工作目录下的 releases，可用 RELEASES_DIR 覆盖。 */
export const RELEASES_DIR = resolve(process.env.RELEASES_DIR ?? './releases');

export async function loadManifest(): Promise<ReleaseManifest | null> {
  try {
    const raw = await readFile(resolve(RELEASES_DIR, 'version.json'), 'utf8');
    const parsed = JSON.parse(raw) as ReleaseManifest;
    if (!Number.isInteger(parsed.version_code)) return null;
    if (typeof parsed.version_name !== 'string' || !parsed.version_name) return null;
    if (!parsed.apks || typeof parsed.apks !== 'object') return null;
    return parsed;
  } catch {
    // 没有发布过、文件损坏、权限问题都按"没有版本"处理。
    return null;
  }
}

export function pickApk(manifest: ReleaseManifest, abi: string) {
  if (!abi) return null;
  const entry = manifest.apks[abi];
  return entry ? { abi, entry } : null;
}

/** 只接受清单里的纯文件名，避免路径穿越。 */
export function apkPath(file: string): string | null {
  if (file !== basename(file) || !file.endsWith('.apk')) return null;
  const full = resolve(RELEASES_DIR, file);
  return existsSync(full) && statSync(full).isFile() ? full : null;
}

export function apkSize(file: string): number {
  return statSync(file).size;
}

export function apkStream(file: string) {
  return createReadStream(file);
}