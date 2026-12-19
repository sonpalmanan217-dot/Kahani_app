import type { Agent, AgentScope } from '../lib/agents';
import { demoAnalytics } from '../lib/analytics';
import { istDate } from '../lib/ist';
import { isKCodeTaken, normalizeKCode } from '../lib/kcode';
import { renumberPlan } from '../lib/reorder';
import { seriesSaveRow } from '../lib/saveRows';
import { isUuid, normalizeIndianPhone, fileExt } from '../lib/validation';
import { seed } from './demoData';
import type {
  AdminRow,
  AdminSession,
  AnalyticsReport,
  Api,
  DashboardStats,
  Entitlement,
  Episode,
  EpisodeFilter,
  Genre,
  JobKind,
  MediaJob,
  Profile,
  PublishInfo,
  Role,
  Series,
  Short,
  Status,
  UploadTicket,
  VideoToken,
} from './types';

const wait = (ms = 120) => new Promise((r) => setTimeout(r, ms));
const clone = <T,>(v: T): T => JSON.parse(JSON.stringify(v)) as T;
const SESSION_KEY = 'kahani-admin-demo-session';
// Public Apple/Mux test stream so the preview player has something to play in demo mode.
const DEMO_STREAM = 'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8';

function matches(q: string, ...fields: (string | null | undefined)[]) {
  const t = q.trim().toLowerCase();
  return !t || fields.some((f) => (f ?? '').toLowerCase().includes(t));
}

/** In-memory implementation used when VITE_DEMO=1. Data resets on reload. */
export class DemoApi implements Api {
  readonly mode = 'demo' as const;
  private db = seed();
  private listeners = new Set<() => void>();
  private session: AdminSession | null = null;
  private simulated = new Set<string>();

  constructor() {
    try {
      const raw = localStorage.getItem(SESSION_KEY);
      if (raw) this.session = JSON.parse(raw) as AdminSession;
    } catch {
      /* storage unavailable */
    }
  }

  private emit() {
    this.listeners.forEach((l) => l());
  }

  async getSession() {
    await wait(30);
    return this.session;
  }
  async signInWithPassword(email: string): Promise<AdminSession> {
    await wait(300);
    this.session = { userId: '11111111-1111-4111-8111-111111111111', email: email || 'owner@demo.kahani', role: 'owner' };
    try {
      localStorage.setItem(SESSION_KEY, JSON.stringify(this.session));
    } catch {
      /* ignore */
    }
    this.emit();
    return this.session;
  }
  async sendMagicLink(): Promise<void> {
    await wait(300);
  }
  async signOut() {
    this.session = null;
    try {
      localStorage.removeItem(SESSION_KEY);
    } catch {
      /* ignore */
    }
    this.emit();
  }
  onAuthChange(cb: () => void) {
    this.listeners.add(cb);
    return () => void this.listeners.delete(cb);
  }

  // genres
  async listGenres() {
    await wait();
    return clone([...this.db.genres].sort((a, b) => a.sort_order - b.sort_order));
  }
  async saveGenre(g: Genre, isNew: boolean) {
    await wait();
    const i = this.db.genres.findIndex((x) => x.id === g.id);
    if (isNew && i >= 0) throw new Error(`Already exists: genre "${g.id}"`);
    if (i >= 0) this.db.genres[i] = clone(g);
    else this.db.genres.push(clone(g));
    return clone(g);
  }
  async deleteGenre(id: string) {
    await wait();
    if (this.db.series.some((s) => s.genre === id)) throw new Error('Linked record problem: series still use this genre');
    this.db.genres = this.db.genres.filter((g) => g.id !== id);
  }
  async reorderGenres(ids: string[]) {
    await wait();
    ids.forEach((id, i) => {
      const g = this.db.genres.find((x) => x.id === id);
      if (g) g.sort_order = i + 1;
    });
  }

  // series
  async listSeries() {
    await wait();
    return clone([...this.db.series].sort((a, b) => a.sort_order - b.sort_order));
  }
  async getSeries(id: string) {
    await wait();
    return clone(this.db.series.find((s) => s.id === id) ?? null);
  }
  async saveSeries(s: Series, isNew: boolean, loaded?: Series | null) {
    await wait();
    const i = this.db.series.findIndex((x) => x.id === s.id);
    if (isNew && i >= 0) throw new Error(`Already exists: series "${s.id}"`);
    if (i >= 0) this.db.series[i] = { ...this.db.series[i], ...clone(seriesSaveRow(s, isNew, loaded)) };
    else this.db.series.push({ ...clone(s), created_at: new Date().toISOString() });
    return clone(s);
  }
  async deleteSeries(id: string) {
    await wait();
    this.db.series = this.db.series.filter((s) => s.id !== id);
    this.db.episodes = this.db.episodes.filter((e) => e.series_id !== id);
    this.db.shorts = this.db.shorts.filter((e) => e.series_id !== id);
  }

  // episodes
  async listEpisodes(f: EpisodeFilter = {}) {
    await wait();
    let rows = this.db.episodes.filter(
      (e) =>
        (!f.seriesId || e.series_id === f.seriesId) &&
        (!f.status || f.status === 'all' || e.status === f.status) &&
        matches(f.search ?? '', e.title, e.title_en, e.id, e.app_code),
    );
    rows = f.seriesId
      ? rows.sort((a, b) => a.episode_number - b.episode_number)
      : rows.sort((a, b) => b.publish_at.localeCompare(a.publish_at));
    return clone(rows);
  }
  async getEpisode(id: string) {
    await wait();
    return clone(this.db.episodes.find((e) => e.id === id) ?? null);
  }
  async saveEpisode(e: Episode, isNew: boolean) {
    await wait();
    const row = { ...clone(e), app_code: e.app_code ? normalizeKCode(e.app_code) : null, updated_at: new Date().toISOString() };
    const i = this.db.episodes.findIndex((x) => x.id === e.id);
    if (isNew && i >= 0) throw new Error(`Already exists: episode "${e.id}"`);
    if (this.db.episodes.some((x) => x.id !== e.id && x.series_id === e.series_id && x.episode_number === e.episode_number))
      throw new Error(`Already exists: episode ${e.episode_number} in this series`);
    if (row.app_code && isKCodeTaken(row.app_code, this.db.episodes, e.id)) throw new Error(`Already exists: app code ${row.app_code}`);
    if (i >= 0) this.db.episodes[i] = row;
    else this.db.episodes.push({ ...row, created_at: new Date().toISOString() });
    return clone(row);
  }
  async deleteEpisode(id: string) {
    await wait();
    this.db.episodes = this.db.episodes.filter((e) => e.id !== id);
  }
  async setEpisodeStatus(ids: string[], status: Status) {
    await wait(250);
    this.db.episodes.forEach((e) => ids.includes(e.id) && (e.status = status));
  }
  async renumberEpisodes(seriesId: string, ids: string[]) {
    await wait();
    const rows = ids
      .map((id) => this.db.episodes.find((e) => e.id === id && e.series_id === seriesId))
      .filter((e): e is Episode => !!e);
    for (const p of renumberPlan(rows)) {
      const e = this.db.episodes.find((x) => x.id === p.id);
      if (e) e.episode_number = p.to;
    }
  }
  async listAppCodes() {
    await wait(40);
    return this.db.episodes.filter((e) => e.app_code).map((e) => ({ id: e.id, app_code: e.app_code }));
  }
  async isAppCodeTaken(code: string, exceptId?: string) {
    await wait(60);
    return isKCodeTaken(code, this.db.episodes, exceptId);
  }

  // shorts
  async listShorts(f: EpisodeFilter = {}) {
    await wait();
    return clone(
      this.db.shorts
        .filter(
          (s) =>
            (!f.seriesId || s.series_id === f.seriesId) &&
            (!f.status || f.status === 'all' || s.status === f.status) &&
            matches(f.search ?? '', s.title, s.title_en, s.id),
        )
        .sort((a, b) => b.publish_at.localeCompare(a.publish_at)),
    );
  }
  async getShort(id: string) {
    await wait();
    return clone(this.db.shorts.find((s) => s.id === id) ?? null);
  }
  async saveShort(s: Short, isNew: boolean) {
    await wait();
    const i = this.db.shorts.findIndex((x) => x.id === s.id);
    if (isNew && i >= 0) throw new Error(`Already exists: short "${s.id}"`);
    if (i >= 0) this.db.shorts[i] = clone(s);
    else this.db.shorts.push(clone(s));
    return clone(s);
  }
  async deleteShort(id: string) {
    await wait();
    this.db.shorts = this.db.shorts.filter((s) => s.id !== id);
  }
  async setShortStatus(ids: string[], status: Status) {
    await wait(250);
    this.db.shorts.forEach((s) => ids.includes(s.id) && (s.status = status));
  }

  // media
  async requestUpload(args: {
    purpose: 'video' | 'poster';
    kind: string;
    id: string;
    file: File;
    hash?: string;
    variant?: 'w240' | 'w720';
  }): Promise<UploadTicket> {
    await wait(200);
    const uuid = crypto.randomUUID();
    const ext = fileExt(args.file.name) || 'bin';
    if (args.purpose === 'video') return { uploadUrl: 'demo://upload', key: `incoming/${uuid}.${ext}` };
    const name = args.hash ?? uuid.slice(0, 12);
    const key = args.variant ? `p/${args.kind}/${args.id}/${name}_${args.variant}.webp` : `p/${args.kind}/${args.id}/${name}.${ext}`;
    // In demo mode the "uploaded" poster is just a local object URL so the preview works.
    return { uploadUrl: 'demo://upload', key, publicUrl: URL.createObjectURL(args.file) };
  }
  async uploadFile(_t: UploadTicket, _f: File, onProgress: (f: number) => void, signal?: AbortSignal) {
    for (let i = 1; i <= 20; i++) {
      if (signal?.aborted) throw new DOMException('Upload cancelled', 'AbortError');
      await wait(90);
      onProgress(i / 20);
    }
  }
  async setMediaJobStatus(jobId: string, status: 'queued' | 'cancelled'): Promise<void> {
    await wait();
    const j = this.db.jobs.find((x) => x.id === jobId);
    if (j && j.status === 'uploading') j.status = status;
  }
  async createMediaJob(args: { kind: JobKind; target_id: string; incoming_key: string }): Promise<MediaJob> {
    await wait();
    const job: MediaJob = {
      id: `job-${Date.now()}`,
      ...args,
      status: 'queued',
      error: null,
      created_at: new Date().toISOString(),
    };
    this.db.jobs.unshift(job);
    this.simulated.add(job.id);
    return clone(job);
  }
  async listMediaJobs(args: { targetId?: string; limit?: number } = {}) {
    await wait(80);
    const now = Date.now();
    // Simulate the packager: queued -> processing after 3 s -> done after 9 s.
    for (const j of this.db.jobs) {
      if (j.status === 'failed' || j.status === 'done') continue;
      const age = now - Date.parse(j.created_at);
      if (this.simulated.has(j.id)) {
        if (age > 9000) {
          j.status = 'done';
          const target =
            j.kind === 'episode'
              ? this.db.episodes.find((e) => e.id === j.target_id)
              : this.db.shorts.find((s) => s.id === j.target_id);
          if (target) {
            target.media_ver = `v${Date.now().toString(36)}`;
            target.media_path = `${j.kind === 'episode' ? 'v' : 's'}/${j.target_id}/${target.media_ver}/master.m3u8`;
          }
        } else if (age > 3000) j.status = 'processing';
      }
    }
    return clone(
      this.db.jobs.filter((j) => !args.targetId || j.target_id === args.targetId).slice(0, args.limit ?? 20),
    );
  }
  async videoToken(): Promise<VideoToken> {
    await wait(200);
    return { url: DEMO_STREAM, expires_at: new Date(Date.now() + 4 * 3600_000).toISOString(), watermark: true };
  }

  // catalog
  async publishCatalog(): Promise<PublishInfo> {
    await wait(900);
    this.db.lastPublish = new Date().toISOString();
    return this.lastPublishSync();
  }
  private lastPublishSync(): PublishInfo {
    const now = Date.now();
    const published = this.db.episodes.filter(
      (e) => e.status === 'published' && Date.parse(e.publish_at) <= now + 24 * 3600_000,
    ).length;
    return {
      published_at: this.db.lastPublish,
      version: 'v1',
      counts: {
        genres: this.db.genres.length,
        series: this.db.series.length,
        episodes: published,
        shorts: this.db.shorts.filter((s) => s.status === 'published').length,
      },
    };
  }
  async lastPublish() {
    await wait(60);
    return this.lastPublishSync();
  }
  async dashboard(): Promise<DashboardStats> {
    await wait(150);
    const now = Date.now();
    const eps = this.db.episodes;
    const today = istDate();
    return clone({
      publishedEpisodes: eps.filter((e) => e.status === 'published').length,
      pendingEpisodes: eps.filter((e) => e.status === 'pending_review').length,
      pendingShorts: this.db.shorts.filter((s) => s.status === 'pending_review').length,
      scheduledEpisodes: eps.filter((e) => e.status === 'published' && Date.parse(e.publish_at) > now).length,
      series: this.db.series.length,
      shorts: this.db.shorts.length,
      todaysPick: eps.find((e) => e.todays_pick_date === today) ?? null,
      topEpisodes: eps
        .filter((e) => e.status === 'published')
        .sort((a, b) => b.likes - a.likes)
        .slice(0, 5),
      recentJobs: await this.listMediaJobs({ limit: 6 }),
      lastPublish: this.lastPublishSync(),
    });
  }

  async analytics(days: number): Promise<AnalyticsReport> {
    await wait(180);
    return demoAnalytics(days, istDate(), this.db.series.map((s) => ({ id: s.id, title: s.title_en || s.title })));
  }

  // users
  async findUsers(query: string): Promise<Profile[]> {
    await wait(200);
    const q = query.trim();
    if (!q) return [];
    if (isUuid(q)) return clone(this.db.profiles.filter((p) => p.id === q));
    const phone = normalizeIndianPhone(q);
    if (!phone) throw new Error('Enter a 10-digit mobile number (or +country code), or a user id.');
    return clone(this.db.profiles.filter((p) => (p.phone ?? '').endsWith(phone.slice(-10))));
  }
  async getEntitlement(userId: string) {
    await wait(80);
    return clone(this.db.entitlements.find((e) => e.user_id === userId) ?? null);
  }
  private putEnt(userId: string, until: string): Entitlement {
    const row: Entitlement = { user_id: userId, premium_until: until, source: 'admin', updated_at: new Date().toISOString() };
    this.db.entitlements = [...this.db.entitlements.filter((e) => e.user_id !== userId), row];
    return clone(row);
  }
  async grantPremium(userId: string, untilIso: string) {
    await wait(250);
    return this.putEnt(userId, untilIso);
  }
  async revokePremium(userId: string) {
    await wait(250);
    return this.putEnt(userId, new Date().toISOString());
  }

  private agents: Agent[] = [];
  async listAgents() {
    return clone(this.agents);
  }
  async createAgent(name: string, scopes: AgentScope[], days: number) {
    const id = crypto.randomUUID();
    this.agents.unshift({
      id, name, scopes: [...scopes], created_at: new Date().toISOString(),
      expires_at: new Date(Date.now() + days * 86400000).toISOString(),
      revoked_at: null, last_action: null, last_used_at: null,
    });
    return { id, key: 'demo-only-' + id };
  }
  async revokeAgent(id: string) {
    const agent = this.agents.find((a) => a.id === id);
    if (agent) agent.revoked_at = new Date().toISOString();
  }

  // admins
  async listAdmins(): Promise<AdminRow[]> {
    await wait();
    return clone(this.db.admins);
  }
  async addAdmin(userId: string, role: Role) {
    await wait();
    this.db.admins = [
      ...this.db.admins.filter((a) => a.user_id !== userId),
      { user_id: userId, role, created_at: new Date().toISOString() },
    ];
  }
  async removeAdmin(userId: string) {
    await wait();
    this.db.admins = this.db.admins.filter((a) => a.user_id !== userId);
  }
}
