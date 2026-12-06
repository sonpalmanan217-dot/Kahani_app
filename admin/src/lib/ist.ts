// India Standard Time helpers. IST is UTC+05:30 all year (no daylight saving),
// so a fixed offset is exact. The admin types times in IST regardless of the
// browser's own timezone; the database stores timestamptz (UTC).

export const IST_OFFSET_MINUTES = 330;
const OFFSET_MS = IST_OFFSET_MINUTES * 60_000;
const LOCAL_RE = /^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2})(?::(\d{2}))?$/;

function pad(n: number, w = 2): string {
  return String(n).padStart(w, '0');
}

/** "2026-12-06T06:00" typed as IST -> "2026-12-06T00:30:00.000Z". Returns null when invalid. */
export function istLocalToIso(local: string): string | null {
  const m = LOCAL_RE.exec(local.trim());
  if (!m) return null;
  const [y, mo, d, h, mi, s] = [m[1], m[2], m[3], m[4], m[5], m[6] ?? '0'].map(Number);
  if (mo < 1 || mo > 12 || d < 1 || d > 31 || h > 23 || mi > 59 || s > 59) return null;
  const utc = Date.UTC(y, mo - 1, d, h, mi, s) - OFFSET_MS;
  // Reject impossible dates like 31 Feb (Date.UTC would roll them over).
  const back = new Date(utc + OFFSET_MS);
  if (back.getUTCDate() !== d || back.getUTCMonth() !== mo - 1) return null;
  return new Date(utc).toISOString();
}

/** Any ISO timestamp -> "YYYY-MM-DDTHH:mm" in IST, for <input type="datetime-local">. */
export function isoToIstLocal(iso: string | null | undefined): string {
  if (!iso) return '';
  const t = Date.parse(iso);
  if (Number.isNaN(t)) return '';
  const d = new Date(t + OFFSET_MS);
  return `${d.getUTCFullYear()}-${pad(d.getUTCMonth() + 1)}-${pad(d.getUTCDate())}T${pad(d.getUTCHours())}:${pad(d.getUTCMinutes())}`;
}

/** Calendar date (YYYY-MM-DD) in IST for a moment (default: now). */
export function istDate(at: Date | string | number = new Date()): string {
  const t = at instanceof Date ? at.getTime() : typeof at === 'string' ? Date.parse(at) : at;
  return isoToIstLocal(new Date(t).toISOString()).slice(0, 10);
}

const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/** "6 Dec 2026, 6:00 AM IST" */
export function formatIst(iso: string | null | undefined, withZone = true): string {
  const local = isoToIstLocal(iso);
  if (!local) return '—';
  const [date, time] = local.split('T');
  const [y, m, d] = date.split('-').map(Number);
  const [hh, mm] = time.split(':').map(Number);
  const h12 = hh % 12 === 0 ? 12 : hh % 12;
  const ampm = hh < 12 ? 'AM' : 'PM';
  return `${d} ${MONTHS[m - 1]} ${y}, ${h12}:${pad(mm)} ${ampm}${withZone ? ' IST' : ''}`;
}

export type ScheduleState = 'draft' | 'rejected' | 'live' | 'early' | 'scheduled';

/**
 * How the app will treat a row right now:
 * live = everyone sees it; early = only Premium (within 24 h before publish_at);
 * scheduled = nobody yet; draft = pending review; rejected.
 */
export function scheduleState(status: string, publishAt: string | null | undefined, now = Date.now()): ScheduleState {
  if (status === 'rejected') return 'rejected';
  if (status !== 'published') return 'draft';
  const t = publishAt ? Date.parse(publishAt) : now;
  if (Number.isNaN(t) || t <= now) return 'live';
  if (t - now <= 24 * 3600_000) return 'early';
  return 'scheduled';
}

/** Next occurrence of a given IST wall-clock time (e.g. 06:00) as datetime-local text. */
export function nextIstSlot(hour: number, minute = 0, now = Date.now()): string {
  const today = istDate(now);
  let iso = istLocalToIso(`${today}T${pad(hour)}:${pad(minute)}`)!;
  if (Date.parse(iso) <= now) iso = new Date(Date.parse(iso) + 24 * 3600_000).toISOString();
  return isoToIstLocal(iso);
}
