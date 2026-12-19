import type { Agent, AgentScope } from '../lib/agents';

// Row shapes follow backend/supabase/schema.sql (v3 + v4 additions from the
// phase-2 contract). v4 columns are optional so the panel keeps working
// against a database that has not been migrated yet.

export type Status = 'pending_review' | 'published' | 'rejected';
export type Access = 'free' | 'ad' | 'premium';
export type Role = 'owner' | 'editor';

export interface Genre {
  id: string;
  title: string;
  title_en: string;
  art: string;
  sort_order: number;
}

export interface Series {
  id: string;
  genre: string;
  title: string;
  title_en: string;
  description: string;
  description_en: string;
  poster_url: string;
  trailer_url: string;
  total_episodes: number;
  app_only: boolean;
  new_ep_daily: boolean;
  views: number;
  tags: string[];
  sort_order: number;
  created_at?: string;
  // v4: Premium-only series (every episode needs Premium, ads never unlock it)
  exclusive?: boolean;
  hidden?: boolean;
}

export interface Episode {
  id: string;
  series_id: string;
  episode_number: number;
  title: string;
  title_en: string;
  summary: string;
  summary_en: string;
  cliffhanger: string;
  cliffhanger_en: string;
  app_code: string | null;
  part_label: string;
  part_label_en: string;
  access: Access;
  likes: number;
  views?: number;
  video_url: string;
  clip_url: string;
  duration_sec: number;
  poster_url: string;
  aspect_ratio: number;
  tags: string[];
  publish_at: string;
  status: Status;
  source: string;
  created_at?: string;
  updated_at?: string;
  // v4
  media_path?: string | null;
  media_ver?: string | null;
  featured?: boolean;
  todays_pick_date?: string | null;
  instagram_part2?: boolean;
}

export interface Short {
  id: string;
  series_id: string;
  episode_id: string | null;
  title: string;
  title_en: string;
  caption: string;
  caption_en: string;
  video_url: string;
  poster_url: string;
  likes: number;
  duration_sec: number;
  publish_at: string;
  status: Status;
  source: string;
  created_at?: string;
  updated_at?: string;
  media_path?: string | null;
  media_ver?: string | null;
}

export type JobKind = 'episode' | 'short';
export type JobStatus = 'uploading' | 'queued' | 'processing' | 'done' | 'failed' | 'cancelled' | string;

export interface MediaJob {
  id: string;
  kind: JobKind;
  target_id: string;
  incoming_key: string;
  status: JobStatus;
  error: string | null;
  created_at: string;
  updated_at?: string;
  started_at?: string | null;
  attempts?: number;
}

export interface Profile {
  id: string;
  phone: string | null;
  display_name: string | null;
  language: string | null;
  interests: string[] | null;
  created_at: string;
}

export interface Entitlement {
  user_id: string;
  premium_until: string | null;
  source: string | null;
  updated_at: string | null;
}

export interface AdminRow {
  user_id: string;
  role: Role;
  created_at: string;
  email?: string | null;
}

export interface AdminSession {
  userId: string;
  email: string;
  role: Role;
}

export interface PublishInfo {
  published_at: string;
  version?: string | number | null;
  counts?: Record<string, number> | null;
}

export interface DashboardStats {
  publishedEpisodes: number;
  pendingEpisodes: number;
  pendingShorts: number;
  scheduledEpisodes: number;
  series: number;
  shorts: number;
  todaysPick: Episode | null;
  topEpisodes: Episode[];
  recentJobs: MediaJob[];
  lastPublish: PublishInfo | null;
}

/** One IST day of analytics counts: metric name -> count (missing = 0). */
export interface AnalyticsDay {
  day: string;
  [metric: string]: number | string;
}

export interface AnalyticsSeriesPart {
  ep: number;
  starts: number;
  completes: number;
}

/** admin_analytics() in schema.sql. */
export interface AnalyticsReport {
  from: string;
  today: string;
  days: AnalyticsDay[];
  /** referrer / clipboard / code / link / organic -> new users */
  sources: Record<string, number>;
  /** insta / part2 / ad / premium -> users who reached the step */
  funnel: Record<string, number>;
  /** share target -> shares */
  shares: Record<string, number>;
  /** per first day: new users and how many came back on day 1 / day 7 */
  retention: { day: string; new_users: number; d1: number; d7: number }[];
  /** top series by starts, with starts/completes per part */
  series: { id: string; title: string; parts: AnalyticsSeriesPart[] }[];
}

export interface UploadTicket {
  uploadUrl: string;
  key: string;
  /** Public URL (posters only), MEDIA_BASE_URL + "/" + key */
  publicUrl?: string;
  headers?: Record<string, string>;
  /** Some deployments let r2-upload-url create the media_jobs row itself. */
  jobId?: string;
}

export interface VideoToken {
  url: string;
  expires_at: string;
  watermark: boolean;
}

export type UploadPurpose = 'video' | 'poster';

export interface EpisodeFilter {
  seriesId?: string;
  status?: Status | 'all';
  search?: string;
}

/** Error that should show a config hint instead of a scary message. */
export class ConfigError extends Error {}

export interface Api {
  readonly mode: 'live' | 'demo';

  // auth
  getSession(): Promise<AdminSession | null>;
  signInWithPassword(email: string, password: string): Promise<AdminSession>;
  sendMagicLink(email: string): Promise<void>;
  signOut(): Promise<void>;
  onAuthChange(cb: () => void): () => void;

  // genres
  listGenres(): Promise<Genre[]>;
  saveGenre(g: Genre, isNew: boolean): Promise<Genre>;
  deleteGenre(id: string): Promise<void>;
  reorderGenres(idsInOrder: string[]): Promise<void>;

  // series
  listSeries(): Promise<Series[]>;
  getSeries(id: string): Promise<Series | null>;
  /** `loaded`: the row as it was loaded into the form (views is only sent when changed). */
  saveSeries(s: Series, isNew: boolean, loaded?: Series | null): Promise<Series>;
  deleteSeries(id: string): Promise<void>;

  // episodes
  listEpisodes(f?: EpisodeFilter): Promise<Episode[]>;
  getEpisode(id: string): Promise<Episode | null>;
  saveEpisode(e: Episode, isNew: boolean): Promise<Episode>;
  deleteEpisode(id: string): Promise<void>;
  setEpisodeStatus(ids: string[], status: Status): Promise<void>;
  renumberEpisodes(seriesId: string, idsInOrder: string[]): Promise<void>;
  listAppCodes(): Promise<{ id: string; app_code: string | null }[]>;
  isAppCodeTaken(code: string, exceptId?: string): Promise<boolean>;

  // shorts
  listShorts(f?: EpisodeFilter): Promise<Short[]>;
  getShort(id: string): Promise<Short | null>;
  saveShort(s: Short, isNew: boolean): Promise<Short>;
  deleteShort(id: string): Promise<void>;
  setShortStatus(ids: string[], status: Status): Promise<void>;

  // media
  requestUpload(args: {
    purpose: UploadPurpose;
    kind: 'episode' | 'short' | 'series' | 'genre';
    id: string;
    file: File;
    /** Posters: content hash used in the key, so the poster and its variants share a name. */
    hash?: string;
    /** Posters: ask for the `<hash>_<variant>.webp` key (needs r2-upload-url with variant support). */
    variant?: 'w240' | 'w720';
  }): Promise<UploadTicket>;
  uploadFile(
    ticket: UploadTicket,
    file: File,
    onProgress: (fraction: number) => void,
    signal?: AbortSignal,
  ): Promise<void>;
  createMediaJob(args: { kind: JobKind; target_id: string; incoming_key: string }): Promise<MediaJob>;
  /** Moves a job created by r2-upload-url ('uploading') to 'queued' after the PUT, or 'cancelled' if it failed. */
  setMediaJobStatus(jobId: string, status: 'queued' | 'cancelled'): Promise<void>;
  listMediaJobs(args?: { targetId?: string; limit?: number }): Promise<MediaJob[]>;
  videoToken(kind: 'episode' | 'short', id: string): Promise<VideoToken>;

  // catalog
  publishCatalog(): Promise<PublishInfo>;
  lastPublish(): Promise<PublishInfo | null>;
  dashboard(): Promise<DashboardStats>;
  /** Admin › Analytics: daily counts for the last `days` IST days (admin_analytics RPC). */
  analytics(days: number): Promise<AnalyticsReport>;

  // users
  findUsers(query: string): Promise<Profile[]>;
  getEntitlement(userId: string): Promise<Entitlement | null>;
  grantPremium(userId: string, untilIso: string): Promise<Entitlement>;
  revokePremium(userId: string): Promise<Entitlement>;

  // Owner-managed Hermes integrations
  listAgents(): Promise<Agent[]>;
  createAgent(name: string, scopes: AgentScope[], days: number): Promise<{ id: string; key: string }>;
  revokeAgent(id: string): Promise<void>;

  // admins
  listAdmins(): Promise<AdminRow[]>;
  addAdmin(userId: string, role: Role): Promise<void>;
  removeAdmin(userId: string): Promise<void>;
}

export function emptyEpisode(seriesId = ''): Episode {
  return {
    id: '',
    series_id: seriesId,
    episode_number: 1,
    title: '',
    title_en: '',
    summary: '',
    summary_en: '',
    cliffhanger: '',
    cliffhanger_en: '',
    app_code: null,
    part_label: '',
    part_label_en: '',
    access: 'free',
    likes: 0,
    video_url: '',
    clip_url: '',
    duration_sec: 0,
    poster_url: '',
    aspect_ratio: 0.5625,
    tags: [],
    publish_at: new Date().toISOString(),
    status: 'pending_review',
    source: 'admin',
    media_path: null,
    media_ver: null,
    featured: false,
    todays_pick_date: null,
    instagram_part2: false,
  };
}

export function emptySeries(): Series {
  return {
    id: '',
    genre: '',
    title: '',
    title_en: '',
    description: '',
    description_en: '',
    poster_url: '',
    trailer_url: '',
    total_episodes: 0,
    app_only: false,
    new_ep_daily: false,
    views: 0,
    tags: [],
    sort_order: 0,
    exclusive: false,
  };
}

export function emptyShort(seriesId = ''): Short {
  return {
    id: '',
    series_id: seriesId,
    episode_id: null,
    title: '',
    title_en: '',
    caption: '',
    caption_en: '',
    video_url: '',
    poster_url: '',
    likes: 0,
    duration_sec: 0,
    publish_at: new Date().toISOString(),
    status: 'pending_review',
    source: 'admin',
    media_path: null,
    media_ver: null,
  };
}

export const TERMINAL_JOB = new Set(['done', 'failed', 'error', 'cancelled', 'complete', 'completed']);
/** r2-upload-url hands out 6 h presigned URLs; an 'uploading' job older than that was abandoned. */
const STALE_UPLOAD_MS = 6 * 3600 * 1000;
/** The packager re-queues a 'processing' job after 1 h (worker crashed or was stopped). */
const STALE_PROCESSING_MS = 3600 * 1000;
export const isJobActive = (j: MediaJob, now: number = Date.now()) => {
  if (TERMINAL_JOB.has(String(j.status))) return false;
  if (j.status === 'uploading') {
    const t = Date.parse(j.created_at);
    if (Number.isFinite(t) && now - t > STALE_UPLOAD_MS) return false;
  }
  if (j.status === 'processing') {
    const t = Date.parse(j.started_at ?? j.updated_at ?? '');
    if (Number.isFinite(t) && now - t > STALE_PROCESSING_MS) return false;
  }
  return true;
};

/** Jobs that block a new upload: the server is already working on a video ('uploading' can be cancelled). */
export const isJobBlocking = (j: MediaJob, now: number = Date.now()) => isJobActive(j, now) && j.status !== 'uploading';
