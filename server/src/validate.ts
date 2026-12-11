import type { DailyStatsInput, PresenceInput, SessionInput, UsageDailyInput } from './db.ts';

export function asString(v: unknown, max = 300): string | null {
  return typeof v === 'string' && v.length > 0 ? v.slice(0, max) : null;
}

export function asInt(v: unknown): number | null {
  return typeof v === 'number' && Number.isFinite(v) ? Math.trunc(v) : null;
}

const DAY_RE = /^\d{4}-\d{2}-\d{2}$/;

export function isDay(v: string | null): v is string {
  return v !== null && DAY_RE.test(v);
}

export function localDay(d = new Date()): string {
  const y = d.getFullYear();
  const m = String(d.getMonth() + 1).padStart(2, '0');
  const day = String(d.getDate()).padStart(2, '0');
  return `${y}-${m}-${day}`;
}

export function parsePresence(v: unknown): PresenceInput | null {
  if (!v || typeof v !== 'object') return null;
  const o = v as Record<string, unknown>;
  const out: PresenceInput = {};
  if (typeof o.online === 'boolean') out.online = o.online;
  if (typeof o.screen_on === 'boolean') out.screen_on = o.screen_on;
  if ('foreground_pkg' in o) out.foreground_pkg = asString(o.foreground_pkg, 200);
  if ('foreground_label' in o) out.foreground_label = asString(o.foreground_label, 100);
  if ('battery' in o) out.battery = asInt(o.battery);
  if (typeof o.charging === 'boolean') out.charging = o.charging;
  return out;
}

export function parseUsageDaily(v: unknown): UsageDailyInput[] {
  if (!Array.isArray(v)) return [];
  const out: UsageDailyInput[] = [];
  for (const item of v.slice(0, 500)) {
    if (!item || typeof item !== 'object') continue;
    const o = item as Record<string, unknown>;
    const day = asString(o.day, 10);
    const pkg = asString(o.package, 200);
    const ms = asInt(o.foreground_ms);
    if (!isDay(day) || !pkg || ms === null) continue;
    out.push({
      day,
      package: pkg,
      label: asString(o.label, 100),
      foreground_ms: ms,
      launch_count: asInt(o.launch_count) ?? 0,
      first_at: asInt(o.first_at),
      last_at: asInt(o.last_at),
    });
  }
  return out;
}

export function parseSessions(v: unknown): SessionInput[] {
  if (!Array.isArray(v)) return [];
  const out: SessionInput[] = [];
  for (const item of v.slice(0, 500)) {
    if (!item || typeof item !== 'object') continue;
    const o = item as Record<string, unknown>;
    const id = asString(o.id, 64);
    const pkg = asString(o.package, 200);
    const startedAt = asInt(o.started_at);
    const endedAt = asInt(o.ended_at);
    const duration = asInt(o.duration_ms);
    if (!id || !pkg || startedAt === null || endedAt === null || duration === null) continue;
    out.push({
      id,
      package: pkg,
      label: asString(o.label, 100),
      started_at: startedAt,
      ended_at: endedAt,
      duration_ms: duration,
    });
  }
  return out;
}

export function parseDailyStats(v: unknown): DailyStatsInput | null {
  if (!v || typeof v !== 'object') return null;
  const o = v as Record<string, unknown>;
  const day = asString(o.day, 10);
  const unlocks = asInt(o.unlock_count);
  const screenOn = asInt(o.screen_on_ms);
  if (!isDay(day) || unlocks === null || screenOn === null) return null;
  return {
    day,
    unlock_count: unlocks,
    screen_on_ms: screenOn,
    battery_avg: asInt(o.battery_avg),
  };
}