import { createHash, randomBytes, randomUUID } from 'node:crypto';
import { db, type DeviceRow } from './db.ts';

export function hashToken(raw: string): string {
  return createHash('sha256').update(raw).digest('hex');
}

function newToken(): string {
  return randomBytes(32).toString('base64url');
}

export function createDevice(pairId: string, name: string, appVersion?: string | null) {
  const id = randomUUID();
  const token = newToken();
  db.prepare(`
    INSERT INTO devices (id, pair_id, name, app_version, token_hash, created_at)
    VALUES (?, ?, ?, ?, ?, ?)
  `).run(id, pairId, name, appVersion ?? null, hashToken(token), Date.now());
  return { id, token };
}

export function deviceByToken(raw: string): DeviceRow | undefined {
  if (!raw) return undefined;
  return db.prepare(
    'SELECT * FROM devices WHERE token_hash = ? AND revoked_at IS NULL',
  ).get(hashToken(raw)) as DeviceRow | undefined;
}

export function bearerToken(header: string | undefined): string {
  if (!header) return '';
  const m = /^Bearer\s+(.+)$/i.exec(header.trim());
  return m ? m[1] : '';
}