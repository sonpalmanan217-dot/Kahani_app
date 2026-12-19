import { createClient, type SupabaseClient } from '@supabase/supabase-js';
import { env, missingRequired, type AppEnv } from '../lib/env';
import { userJwtOnlyFetch } from '../lib/supabaseFetch';
import { parseAnalytics } from '../lib/analytics';
import { istDate } from '../lib/ist';
import { fileExt } from '../lib/validation';
import { isKCodeTaken, normalizeKCode } from '../lib/kcode';
import { normalizeIndianPhone, isUuid } from '../lib/validation';
import type { Agent, AgentScope } from '../lib/agents';
import { episodeSaveRow, seriesSaveRow, shortSaveRow } from '../lib/saveRows';
import { explainError } from './errors';
import {
  ConfigError,
  type AdminRow,
  type AdminSession,
  type AnalyticsReport,
  type Api,
  type DashboardStats,
  type Entitlement,
  type Episode,
  type EpisodeFilter,
  type Genre,
  type JobKind,
  type MediaJob,
  type Profile,
  type PublishInfo,
  type Role,
  type Series,
  type Short,
  type Status,
  type UploadTicket,
  type VideoToken,
} from './types';

export class NotAdminError extends Error {
  constructor(email: string) {
    super(`${email || 'This account'} is not an admin. Ask the owner to add you (Settings › Admins).`);
  }
}

type Res<T> = { data: T | null; error: unknown; count?: number | null };

function must<T>(r: Res<T>): T {
  if (r.error) throw new Error(explainError(r.error));
  return r.data as T;
}

/** Escape a user search term for PostgREST or()/ilike filters. */
function likeTerm(q: string): string {
  return q.replace(/[,()*%\\]/g, ' ').trim();
}

function pickStr(o: Record<string, unknown>, ...keys: string[]): string | undefined {
  for (const k of keys) if (typeof o[k] === 'string' && o[k]) return o[k] as string;
  return undefined;
}

export class SupabaseApi implements Api {
  readonly mode = 'live' as const;
  private client: SupabaseClient | null = null;

  constructor(private readonly cfg: AppEnv = env) {}

  private get sb(): SupabaseClient {
    if (this.client) return this.client;
    const missing = missingRequired(this.cfg).filter((k) => k !== 'VITE_MEDIA_BASE_URL');
    if (missing.length)
      throw new ConfigError(`Not configured: ${missing.join(', ')}. Copy admin/.env.example to .env.local (or set them in Cloudflare Pages) and rebuild.`);
    // Publishable key (sb_publishable_…) in `apikey`; Authorization = the admin's JWT only.
    this.client = createClient(this.cfg.supabaseUrl, this.cfg.supabasePublishableKey, {
      auth: { persistSession: true, autoRefreshToken: true, detectSessionInUrl: true },
      global: { fetch: userJwtOnlyFetch() },
    });
    return this.client;
  }

  // ------------------------------------------------------------------ auth
  private async roleFor(userId: string): Promise<Role | null> {
    const r = await this.sb.from('admins').select('role').eq('user_id', userId).maybeSingle();
    if (!r.error) return (r.data?.role as Role) ?? null;
    // Fall back to the is_admin() RPC when the admins table is not readable.
    const rpc = await this.sb.rpc('is_admin');
    if (rpc.error) throw new Error(explainError(r.error));
    return rpc.data ? 'editor' : null;
  }

  async getSession(): Promise<AdminSession | null> {
    const { data } = await this.sb.auth.getSession();
    const user = data.session?.user;
    if (!user) return null;
    const role = await this.roleFor(user.id);
    if (!role) {
      await this.sb.auth.signOut();
      throw new NotAdminError(user.email ?? '');
    }
    return { userId: user.id, email: user.email ?? user.phone ?? '', role };
  }

  async signInWithPassword(email: string, password: string): Promise<AdminSession> {
    const { error } = await this.sb.auth.signInWithPassword({ email, password });
    if (error) throw new Error(error.message);
    const s = await this.getSession();
    if (!s) throw new Error('Sign-in failed');
    return s;
  }

  async sendMagicLink(email: string): Promise<void> {
    const { error } = await this.sb.auth.signInWithOtp({
      email,
      options: { shouldCreateUser: false, emailRedirectTo: window.location.origin },
    });
    if (error) throw new Error(error.message);
  }

  async signOut(): Promise<void> {
    await this.sb.auth.signOut();
  }

  onAuthChange(cb: () => void): () => void {
    try {
      const { data } = this.sb.auth.onAuthStateChange((event) => {
        if (event === 'SIGNED_IN' || event === 'SIGNED_OUT') cb();
      });
      return () => data.subscription.unsubscribe();
    } catch {
      return () => undefined;
    }
  }

  private async accessToken(): Promise<string> {
    const { data } = await this.sb.auth.getSession();
    const t = data.session?.access_token;
    if (!t) throw new Error('Session expired — please sign in again.');
    return t;
  }

  private async fn<T = Record<string, unknown>>(name: string, body: unknown): Promise<T> {
    if (!this.cfg.functionsUrl) throw new ConfigError('VITE_FUNCTIONS_URL / VITE_SUPABASE_URL is not set.');
    const token = await this.accessToken();
    let res: Response;
    try {
      res = await fetch(`${this.cfg.functionsUrl}/${name}`, {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${token}`, // the signed-in admin's JWT
          apikey: this.cfg.supabasePublishableKey,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify(body ?? {}),
      });
    } catch {
      throw new Error(`Could not reach the "${name}" Edge Function. Deploy it with: supabase functions deploy ${name}`);
    }
    const text = await res.text();
    let json: Record<string, unknown> = {};
    try {
      json = text ? JSON.parse(text) : {};
    } catch {
      /* not JSON */
    }
    if (!res.ok) {
      const base = pickStr(json, 'error', 'message', 'msg') ?? (text.slice(0, 200) || res.statusText);
      const detail = pickStr(json, 'detail');
      const m = detail === 'ext' ? `${base}: this video format is not supported (use mp4, mov, m4v, webm or mkv)` : detail ? `${base}: ${detail}` : base;
      if (res.status === 404 && !pickStr(json, 'error')) throw new Error(`Edge Function "${name}" not found (404). Deploy it with: supabase functions deploy ${name}`);
      throw new Error(`${name}: ${m} (HTTP ${res.status})`);
    }
    return json as T;
  }

  // ---------------------------------------------------------------- genres
  async listGenres(): Promise<Genre[]> {
    return must(await this.sb.from('genres').select('*').order('sort_order').order('id')) as Genre[];
  }
  async saveGenre(g: Genre, isNew: boolean): Promise<Genre> {
    const q = isNew ? this.sb.from('genres').insert(g) : this.sb.from('genres').update(g).eq('id', g.id);
    return must(await q.select().single()) as Genre;
  }
  async deleteGenre(id: string): Promise<void> {
    must(await this.sb.from('genres').delete().eq('id', id));
  }
  async reorderGenres(ids: string[]): Promise<void> {
    must(await this.sb.rpc('admin_reorder', { p_ids: ids, p_series_id: null }));
  }

  // ---------------------------------------------------------------- series
  async listSeries(): Promise<Series[]> {
    return must(await this.sb.from('series').select('*').order('sort_order').order('id')) as Series[];
  }
  async getSeries(id: string): Promise<Series | null> {
    return must(await this.sb.from('series').select('*').eq('id', id).maybeSingle()) as Series | null;
  }
  async saveSeries(s: Series, isNew: boolean, loaded?: Series | null): Promise<Series> {
    const row = seriesSaveRow(s, isNew, loaded);
    const q = isNew ? this.sb.from('series').insert(row) : this.sb.from('series').update(row).eq('id', s.id);
    return must(await q.select().single()) as Series;
  }
  async deleteSeries(id: string): Promise<void> {
    must(await this.sb.from('series').delete().eq('id', id));
  }

  // -------------------------------------------------------------- episodes
  async listEpisodes(f: EpisodeFilter = {}): Promise<Episode[]> {
    let q = this.sb.from('episodes').select('*');
    if (f.seriesId) q = q.eq('series_id', f.seriesId);
    if (f.status && f.status !== 'all') q = q.eq('status', f.status);
    const term = likeTerm(f.search ?? '');
    if (term) q = q.or(`title.ilike.*${term}*,title_en.ilike.*${term}*,id.ilike.*${term}*,app_code.ilike.*${term}*`);
    q = f.seriesId ? q.order('episode_number') : q.order('publish_at', { ascending: false });
    return must(await q.limit(1000)) as Episode[];
  }
  async getEpisode(id: string): Promise<Episode | null> {
    return must(await this.sb.from('episodes').select('*').eq('id', id).maybeSingle()) as Episode | null;
  }
  async saveEpisode(e: Episode, isNew: boolean): Promise<Episode> {
    // Packager / counter columns are never overwritten with a stale copy (see lib/saveRows.ts).
    const row = episodeSaveRow(e, isNew, normalizeKCode);
    const q = isNew ? this.sb.from('episodes').insert(row) : this.sb.from('episodes').update(row).eq('id', e.id);
    return must(await q.select().single()) as Episode;
  }
  async deleteEpisode(id: string): Promise<void> {
    must(await this.sb.from('episodes').delete().eq('id', id));
  }
  async setEpisodeStatus(ids: string[], status: Status): Promise<void> {
    if (!ids.length) return;
    must(await this.sb.rpc('admin_review', { p_kind: 'episode', p_ids: ids, p_status: status }));
  }
  async renumberEpisodes(seriesId: string, ids: string[]): Promise<void> {
    must(await this.sb.rpc('admin_reorder', { p_ids: ids, p_series_id: seriesId }));
  }
  async listAppCodes(): Promise<{ id: string; app_code: string | null }[]> {
    return must(await this.sb.from('episodes').select('id, app_code').not('app_code', 'is', null)) as {
      id: string;
      app_code: string | null;
    }[];
  }
  async isAppCodeTaken(code: string, exceptId?: string): Promise<boolean> {
    return isKCodeTaken(code, await this.listAppCodes(), exceptId);
  }

  // ---------------------------------------------------------------- shorts
  async listShorts(f: EpisodeFilter = {}): Promise<Short[]> {
    let q = this.sb.from('shorts').select('*');
    if (f.seriesId) q = q.eq('series_id', f.seriesId);
    if (f.status && f.status !== 'all') q = q.eq('status', f.status);
    const term = likeTerm(f.search ?? '');
    if (term) q = q.or(`title.ilike.*${term}*,title_en.ilike.*${term}*,id.ilike.*${term}*`);
    return must(await q.order('publish_at', { ascending: false }).limit(1000)) as Short[];
  }
  async getShort(id: string): Promise<Short | null> {
    return must(await this.sb.from('shorts').select('*').eq('id', id).maybeSingle()) as Short | null;
  }
  async saveShort(s: Short, isNew: boolean): Promise<Short> {
    const row = shortSaveRow(s, isNew);
    const q = isNew ? this.sb.from('shorts').insert(row) : this.sb.from('shorts').update(row).eq('id', s.id);
    return must(await q.select().single()) as Short;
  }
  async deleteShort(id: string): Promise<void> {
    must(await this.sb.from('shorts').delete().eq('id', id));
  }
  async setShortStatus(ids: string[], status: Status): Promise<void> {
    if (!ids.length) return;
    must(await this.sb.rpc('admin_review', { p_kind: 'short', p_ids: ids, p_status: status }));
  }

  // ----------------------------------------------------------------- media
  async requestUpload(args: {
    purpose: 'video' | 'poster';
    kind: string;
    id: string;
    file: File;
    hash?: string;
    variant?: 'w240' | 'w720';
  }): Promise<UploadTicket> {
    const ext = fileExt(args.file.name) || (args.purpose === 'video' ? 'mp4' : 'webp');
    const r = await this.fn<Record<string, unknown>>('r2-upload-url', {
      purpose: args.purpose,
      kind: args.kind,
      target_id: args.id,
      id: args.id,
      ext,
      content_type: args.file.type || (args.purpose === 'video' ? 'video/mp4' : 'image/webp'),
      size: args.file.size,
      ...(args.purpose === 'poster' && args.hash ? { hash: args.hash } : {}),
      ...(args.purpose === 'poster' && args.variant ? { variant: args.variant } : {}),
    });
    const uploadUrl = pickStr(r, 'url', 'upload_url', 'uploadUrl');
    const key = pickStr(r, 'key', 'path', 'object_key');
    if (!uploadUrl || !key) throw new Error('r2-upload-url returned no upload URL');
    let publicUrl = pickStr(r, 'public_url', 'publicUrl');
    if (!publicUrl && args.purpose === 'poster' && this.cfg.mediaBaseUrl) publicUrl = `${this.cfg.mediaBaseUrl}/${key}`;
    return {
      uploadUrl,
      key,
      publicUrl,
      headers: (r.headers as Record<string, string>) ?? undefined,
      jobId: pickStr(r, 'job_id', 'jobId'),
    };
  }

  uploadFile(ticket: UploadTicket, file: File, onProgress: (f: number) => void, signal?: AbortSignal): Promise<void> {
    return new Promise((resolve, reject) => {
      const xhr = new XMLHttpRequest();
      xhr.open('PUT', ticket.uploadUrl);
      const headers = { 'Content-Type': file.type || 'application/octet-stream', ...(ticket.headers ?? {}) };
      for (const [k, v] of Object.entries(headers)) xhr.setRequestHeader(k, v);
      xhr.upload.onprogress = (ev) => ev.lengthComputable && onProgress(ev.loaded / ev.total);
      xhr.onload = () =>
        xhr.status >= 200 && xhr.status < 300
          ? (onProgress(1), resolve())
          : reject(new Error(`Upload failed (HTTP ${xhr.status}). Check the R2 bucket CORS rule allows PUT from this site.`));
      xhr.onerror = () => reject(new Error('Upload failed (network/CORS). Add this site to the R2 bucket CORS AllowedOrigins.'));
      xhr.onabort = () => reject(new DOMException('Upload cancelled', 'AbortError'));
      signal?.addEventListener('abort', () => xhr.abort(), { once: true });
      xhr.send(file);
    });
  }

  async createMediaJob(args: { kind: JobKind; target_id: string; incoming_key: string }): Promise<MediaJob> {
    return must(await this.sb.from('media_jobs').insert({ ...args, status: 'queued' }).select().single()) as MediaJob;
  }
  async setMediaJobStatus(jobId: string, status: 'queued' | 'cancelled'): Promise<void> {
    must(await this.sb.from('media_jobs').update({ status }).eq('id', jobId).eq('status', 'uploading'));
  }
  async listMediaJobs(args: { targetId?: string; limit?: number } = {}): Promise<MediaJob[]> {
    let q = this.sb.from('media_jobs').select('*');
    if (args.targetId) q = q.eq('target_id', args.targetId);
    return must(await q.order('created_at', { ascending: false }).limit(args.limit ?? 20)) as MediaJob[];
  }
  async videoToken(kind: 'episode' | 'short', id: string): Promise<VideoToken> {
    const r = await this.fn<Record<string, unknown>>('video-token', { kind, id });
    const url = pickStr(r, 'url');
    if (!url) throw new Error('video-token returned no URL');
    return { url, expires_at: pickStr(r, 'expires_at') ?? '', watermark: !!r.watermark };
  }

  // --------------------------------------------------------------- catalog
  async publishCatalog(): Promise<PublishInfo> {
    const r = await this.fn<Record<string, unknown>>('publish-catalog', {});
    return {
      published_at: pickStr(r, 'published_at', 'generated_at') ?? new Date().toISOString(),
      version: (r.version as string | number | undefined) ?? null,
      counts: (r.counts as Record<string, number> | undefined) ?? null,
    };
  }

  async lastPublish(): Promise<PublishInfo | null> {
    let r = await this.sb.from('catalog_publish_log').select('*').eq('ok', true).order('created_at', { ascending: false }).limit(1);
    if (r.error) r = await this.sb.from('catalog_publish_log').select('*').eq('ok', true).order('published_at', { ascending: false }).limit(1);
    if (r.error) return null;
    const row = (r.data?.[0] ?? null) as Record<string, unknown> | null;
    if (!row) return null;
    return {
      published_at: pickStr(row, 'published_at', 'created_at', 'generated_at') ?? '',
      version: (row.version as string | number | undefined) ?? null,
      counts: (row.counts as Record<string, number> | undefined) ?? null,
    };
  }

  async dashboard(): Promise<DashboardStats> {
    const now = new Date().toISOString();
    const head = (table: string) => this.sb.from(table).select('*', { count: 'exact', head: true });
    const cnt = async (p: PromiseLike<{ count: number | null; error: unknown }>) => {
      const r = await p;
      if (r.error) throw new Error(explainError(r.error));
      return r.count ?? 0;
    };
    const soft = async <T,>(p: Promise<T>, fallback: T) => {
      try {
        return await p;
      } catch {
        return fallback;
      }
    };
    const today = istDate();
    const [publishedEpisodes, pendingEpisodes, pendingShorts, scheduledEpisodes, series, shorts, pick, top, jobs, last] =
      await Promise.all([
        cnt(head('episodes').eq('status', 'published')),
        cnt(head('episodes').eq('status', 'pending_review')),
        cnt(head('shorts').eq('status', 'pending_review')),
        cnt(head('episodes').eq('status', 'published').gt('publish_at', now)),
        cnt(head('series')),
        cnt(head('shorts')),
        soft(
          (async () =>
            (must(await this.sb.from('episodes').select('*').eq('todays_pick_date', today).limit(1)) as Episode[])[0] ??
            null)(),
          null,
        ),
        soft(
          (async () =>
            must(
              await this.sb.from('episodes').select('*').eq('status', 'published').order('likes', { ascending: false }).limit(5),
            ) as Episode[])(),
          [] as Episode[],
        ),
        soft(this.listMediaJobs({ limit: 6 }), [] as MediaJob[]),
        soft(this.lastPublish(), null),
      ]);
    return {
      publishedEpisodes,
      pendingEpisodes,
      pendingShorts,
      scheduledEpisodes,
      series,
      shorts,
      todaysPick: pick,
      topEpisodes: top,
      recentJobs: jobs,
      lastPublish: last,
    };
  }

  async analytics(days: number): Promise<AnalyticsReport> {
    return parseAnalytics(must(await this.sb.rpc('admin_analytics', { p_days: days })));
  }

  // ----------------------------------------------------------------- users
  async findUsers(query: string): Promise<Profile[]> {
    const q = query.trim();
    if (!q) return [];
    if (isUuid(q)) return must(await this.sb.from('profiles').select('*').eq('id', q)) as Profile[];
    const phone = normalizeIndianPhone(q);
    if (!phone) throw new Error('Enter a 10-digit mobile number (or +country code), or a user id.');
    const last = phone.slice(-10);
    return must(await this.sb.from('profiles').select('*').ilike('phone', `%${last}`).limit(20)) as Profile[];
  }
  async getEntitlement(userId: string): Promise<Entitlement | null> {
    return must(await this.sb.from('entitlements').select('*').eq('user_id', userId).maybeSingle()) as Entitlement | null;
  }
  async grantPremium(userId: string, untilIso: string): Promise<Entitlement> {
    const row = { user_id: userId, premium_until: untilIso, source: 'admin', updated_at: new Date().toISOString() };
    return must(await this.sb.from('entitlements').upsert(row, { onConflict: 'user_id' }).select().single()) as Entitlement;
  }
  async revokePremium(userId: string): Promise<Entitlement> {
    const row = { user_id: userId, premium_until: new Date().toISOString(), source: 'admin', updated_at: new Date().toISOString() };
    return must(await this.sb.from('entitlements').upsert(row, { onConflict: 'user_id' }).select().single()) as Entitlement;
  }

  // ---------------------------------------------------------------- admins
  async listAgents(): Promise<Agent[]> {
    return must(await this.sb.rpc('admin_list_agents'));
  }
  async createAgent(name: string, scopes: AgentScope[], days: number): Promise<{ id: string; key: string }> {
    return must(await this.sb.rpc('admin_create_agent', { p_name: name, p_scopes: scopes, p_days: days }));
  }
  async revokeAgent(id: string): Promise<void> {
    must(await this.sb.rpc('admin_revoke_agent', { p_id: id }));
  }

  async listAdmins(): Promise<AdminRow[]> {
    return must(await this.sb.from('admins').select('*').order('created_at')) as AdminRow[];
  }
  async addAdmin(userId: string, role: Role): Promise<void> {
    must(await this.sb.from('admins').upsert({ user_id: userId, role }, { onConflict: 'user_id' }));
  }
  async removeAdmin(userId: string): Promise<void> {
    must(await this.sb.from('admins').delete().eq('user_id', userId));
  }
}
