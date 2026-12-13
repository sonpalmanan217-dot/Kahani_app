import { isValidKCode } from './kcode';
import { istLocalToIso } from './ist';

export const ID_RE = /^[a-z0-9][a-z0-9_-]{0,79}$/;
export const ACCESS = ['free', 'ad', 'premium'] as const;
export const STATUSES = ['pending_review', 'published', 'rejected'] as const;
export type Errors = Record<string, string>;

export function isValidId(id: string): boolean {
  return ID_RE.test(id);
}

/** "Karna's Last Gift!" -> "karnas-last-gift" */
export function slugify(s: string): string {
  return s
    .toLowerCase()
    .normalize('NFKD')
    .replace(/[̀-ͯ]/g, '')
    .replace(/['’]/g, '')
    .replace(/[^a-z0-9]+/g, '-')
    .replace(/^-+|-+$/g, '')
    .slice(0, 60);
}

/** Episode id convention: <series-id>-<2-digit number> */
export function suggestEpisodeId(seriesId: string, n: number): string {
  return `${seriesId}-${String(Math.max(0, Math.floor(n))).padStart(2, '0')}`;
}

export function isUuid(s: string): boolean {
  return /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(s.trim());
}

/** Indian mobile -> "+91XXXXXXXXXX" (E.164) or null. Accepts 10 digits, 0/91/+91 prefixes, spaces and dashes. */
export function normalizeIndianPhone(input: string): string | null {
  let d = input.replace(/[\s\-().]/g, '');
  if (d.startsWith('+')) {
    if (!d.startsWith('+91')) return /^\+[1-9][0-9]{7,14}$/.test(d) ? d : null;
    d = d.slice(3);
  } else if (d.length === 12 && d.startsWith('91')) d = d.slice(2);
  else if (d.length === 11 && d.startsWith('0')) d = d.slice(1);
  return /^[6-9][0-9]{9}$/.test(d) ? `+91${d}` : null;
}

export interface GenreDraft {
  id: string;
  title: string;
  title_en: string;
  sort_order: number;
}

export function validateGenre(g: GenreDraft): Errors {
  const e: Errors = {};
  if (!isValidId(g.id)) e.id = 'Lowercase letters, digits, - or _ only';
  if (!g.title.trim()) e.title = 'Hindi title is required';
  if (!g.title_en.trim()) e.title_en = 'English title is required';
  if (!Number.isInteger(g.sort_order)) e.sort_order = 'Whole number';
  return e;
}

export interface SeriesDraft {
  id: string;
  genre: string;
  title: string;
  title_en: string;
  total_episodes: number;
  sort_order: number;
}

export function validateSeries(s: SeriesDraft): Errors {
  const e: Errors = {};
  if (!isValidId(s.id)) e.id = 'Lowercase letters, digits, - or _ only';
  if (!s.genre) e.genre = 'Pick a genre';
  if (!s.title.trim()) e.title = 'Hindi title is required';
  if (!Number.isInteger(s.total_episodes) || s.total_episodes < 0) e.total_episodes = '0 or more';
  if (!Number.isInteger(s.sort_order)) e.sort_order = 'Whole number';
  return e;
}

export interface EpisodeDraft {
  id: string;
  series_id: string;
  episode_number: number;
  title: string;
  app_code: string;
  part_label: string;
  part_label_en: string;
  access: string;
  status: string;
  publish_at_local: string; // IST wall clock, "YYYY-MM-DDTHH:mm"
  duration_sec: number;
  todays_pick_date: string;
  /** The chosen series is Premium exclusive (undefined = not known yet, e.g. series list loading). */
  series_exclusive?: boolean;
  /** The saved row's access and series (undefined for a new episode). */
  stored_access?: string;
  stored_series_id?: string;
}

/** Shown when a Premium-only part is put in a normal series. */
export const PREMIUM_OUTSIDE_EXCLUSIVE =
  'Premium-only parts belong in an Exclusive series. Android has no Premium, so this part would be a hole in the story there: use Ad unlock, or move it to an Exclusive series.';

/**
 * Premium-only in a normal series, judged like the database trigger
 * (schema.sql check_premium_placement): "block" when the part becomes so now (new
 * episode, access changed to premium, or series changed); "warn" for an older row
 * that already was (it can still be edited, e.g. a typo or a new time); else "ok".
 */
export function premiumPlacement(
  ep: Pick<EpisodeDraft, 'access' | 'series_id' | 'series_exclusive' | 'stored_access' | 'stored_series_id'>,
): 'ok' | 'warn' | 'block' {
  if (ep.access !== 'premium' || ep.series_exclusive !== false) return 'ok';
  const unchanged = ep.stored_access === 'premium' && (ep.stored_series_id ?? ep.series_id) === ep.series_id;
  return unchanged ? 'warn' : 'block';
}

export function validateEpisode(ep: EpisodeDraft): Errors {
  const e: Errors = {};
  if (!isValidId(ep.id)) e.id = 'Lowercase letters, digits, - or _ only';
  if (!ep.series_id) e.series_id = 'Pick a series';
  if (!Number.isInteger(ep.episode_number) || ep.episode_number < 1) e.episode_number = 'Episode number must be 1 or more';
  if (!ep.title.trim()) e.title = 'Hindi title is required';
  if (ep.app_code && !isValidKCode(ep.app_code)) e.app_code = 'Format: K + 2–5 digits, e.g. K482';
  if (ep.app_code && !ep.part_label.trim() && !ep.part_label_en.trim())
    e.part_label = 'Add a part label (e.g. भाग 2 / Part 2) so it shows in "From Instagram"';
  if (!(ACCESS as readonly string[]).includes(ep.access)) e.access = 'Choose free, ad or premium';
  else if (premiumPlacement(ep) === 'block') e.access = PREMIUM_OUTSIDE_EXCLUSIVE;
  if (!(STATUSES as readonly string[]).includes(ep.status)) e.status = 'Invalid status';
  if (!ep.publish_at_local || !istLocalToIso(ep.publish_at_local)) e.publish_at = 'Pick a valid date and time (IST)';
  if (!Number.isFinite(ep.duration_sec) || ep.duration_sec < 0) e.duration_sec = '0 or more seconds';
  if (ep.todays_pick_date && !/^\d{4}-\d{2}-\d{2}$/.test(ep.todays_pick_date)) e.todays_pick_date = 'YYYY-MM-DD';
  return e;
}

export interface ShortDraft {
  id: string;
  series_id: string;
  title: string;
  status: string;
  publish_at_local: string;
}

export function validateShort(s: ShortDraft): Errors {
  const e: Errors = {};
  if (!isValidId(s.id)) e.id = 'Lowercase letters, digits, - or _ only';
  if (!s.series_id) e.series_id = 'Pick a series';
  if (!s.title.trim()) e.title = 'Title is required';
  if (!(STATUSES as readonly string[]).includes(s.status)) e.status = 'Invalid status';
  if (!s.publish_at_local || !istLocalToIso(s.publish_at_local)) e.publish_at = 'Pick a valid date and time (IST)';
  return e;
}

// Keep in sync with backend/supabase/functions/r2-upload-url/handler.ts VIDEO_EXT.
const VIDEO_EXT = ['mp4', 'mov', 'm4v', 'webm', 'mkv'];
const IMAGE_EXT = ['jpg', 'jpeg', 'png', 'webp'];

export function fileExt(name: string): string {
  const i = name.lastIndexOf('.');
  return i < 0 ? '' : name.slice(i + 1).toLowerCase();
}

/** Returns an error message or null. */
export function checkUploadFile(file: { name: string; size: number }, kind: 'video' | 'image'): string | null {
  const ext = fileExt(file.name);
  const allowed = kind === 'video' ? VIDEO_EXT : IMAGE_EXT;
  if (!allowed.includes(ext)) return `Use ${allowed.join(', ')} files`;
  const max = kind === 'video' ? 4 * 1024 ** 3 : 15 * 1024 ** 2;
  if (file.size > max) return kind === 'video' ? 'Video is larger than 4 GB' : 'Image is larger than 15 MB';
  if (file.size === 0) return 'File is empty';
  return null;
}
