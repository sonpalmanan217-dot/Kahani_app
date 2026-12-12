// video-token: decides whether the signed-in viewer may play an episode/short and
// returns a short-lived signed media URL (see _shared/token.ts).
//
// POST { kind: "episode" | "short", id: string, offline?: boolean, ad_completed?: boolean }
// (`ad_unlocked: true` is accepted as an alias of `ad_completed` — the Flutter app sends it.)
// Authorization: Bearer <user access token> (anonymous sessions are fine)
//
// 200 { url, expires_at, expires_in, watermark, protected, kind, id }
// 401 { error: "unauthorized" }        403 { error: "locked", reason: "needs_ad"|"needs_premium"|"offline_needs_premium" }
// 404 { error: "not_found" }           429 { error: "rate_limited" } (+ Retry-After)
// 503 { error: "auth_unavailable" } (+ Retry-After): Supabase Auth is struggling; retry, do not lock.
//
// Rate limits (per user, fixed hour): episodes VIDEO_TOKEN_PER_HOUR (300), shorts
// SHORT_TOKEN_PER_HOUR (1500) — Shorts are swiped every few seconds. Once limited,
// repeats on the same instance get 429 with no database query until the hour ends.
// Client ad claims (no SSV callback): off unless ADMOB_SSV_REQUIRED=false; then limited to
// AD_CLAIMS_PER_DAY per user; optionally refused for accounts younger than
// AD_CLAIM_MIN_ACCOUNT_AGE_SEC (default 0 = no wait).
// Episodes of an exclusive series (series.exclusive) need Premium; ad claims don't open them.
// An accepted claim unlocks the same batch as an SSV callback (AD_UNLOCK_EPISODES parts, see
// _shared/ad_unlocks.ts) and counts as ONE claim.
import { type Access, type ContentRow, decideAccess, type Kind } from "../_shared/access.ts";
import { adUnlockCount } from "../_shared/ad_unlocks.ts";
import { json, preflight, withCors } from "../_shared/cors.ts";
import { boolEnv, type EnvGet, intEnv } from "../_shared/env.ts";
import { AuthUnavailableError, type AuthUser } from "../_shared/rest.ts";
import { OFFLINE_TTL_SEC, PLAYBACK_TTL_SEC, scopesForMediaPath, signToken } from "../_shared/token.ts";

export interface MediaRow extends ContentRow {
  media_path: string | null;
  video_url: string;
}

export interface VideoTokenDb {
  getUser(jwt: string): Promise<AuthUser | null>;
  isAdmin(userId: string): Promise<boolean>;
  getRow(kind: Kind, id: string): Promise<MediaRow | null>;
  premiumUntil(userId: string): Promise<string | null>;
  hasAdUnlock(userId: string, episodeId: string): Promise<boolean>;
  /** Unlocks the ad batch that starts at `episodeId` (idempotent); returns the unlocked ids. */
  addAdUnlocks(
    userId: string,
    episodeId: string,
    source: "client" | "ssv",
    count: number,
    now: Date,
  ): Promise<string[]>;
  rateLimit(userId: string, bucket: string, windowSec: number, max: number): Promise<boolean>;
}

export interface VideoTokenDeps {
  db: VideoTokenDb;
  env: EnvGet;
  now?: () => Date;
}

const ID_RE = /^[A-Za-z0-9_-]{1,120}$/;

export function createVideoTokenHandler(deps: VideoTokenDeps): (req: Request) => Promise<Response> {
  const { db, env } = deps;
  const now = deps.now ?? (() => new Date());
  const origins = env("ALLOWED_ORIGINS");
  // Users this instance already answered 429 (until their hour window ends):
  // a flood then costs no database work at all.
  const limitedUntil = new Map<string, number>();
  const rateLimited = (retrySec: number) =>
    json({ error: "rate_limited" }, 429, { "retry-after": String(Math.max(retrySec, 1)) });

  async function handle(req: Request): Promise<Response> {
    if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);
    const jwt = (req.headers.get("authorization") ?? "").replace(/^Bearer\s+/i, "").trim();
    if (!jwt) return json({ error: "unauthorized" }, 401);
    let user: AuthUser | null;
    try {
      user = await db.getUser(jwt);
    } catch (e) {
      if (e instanceof AuthUnavailableError) {
        console.warn("video-token: auth unavailable", e.status);
        return json({ error: "auth_unavailable" }, 503, { "retry-after": "5" });
      }
      throw e;
    }
    if (!user) return json({ error: "unauthorized" }, 401);

    let body: { kind?: unknown; id?: unknown; offline?: unknown; ad_completed?: unknown; ad_unlocked?: unknown };
    try {
      body = await req.json();
    } catch {
      return json({ error: "bad_request", detail: "JSON body required" }, 400);
    }
    const kind = body.kind === "short"
      ? "short"
      : body.kind === "episode" || body.kind === undefined
      ? "episode"
      : null;
    const id = typeof body.id === "string" ? body.id : "";
    if (!kind || !ID_RE.test(id)) return json({ error: "bad_request", detail: "kind and id required" }, 400);
    const offline = body.offline === true;

    const limit = kind === "short"
      ? { bucket: "video_token_short", max: intEnv(env, "SHORT_TOKEN_PER_HOUR", 1500) }
      : { bucket: "video_token", max: intEnv(env, "VIDEO_TOKEN_PER_HOUR", 300) };
    // One round of parallel queries instead of 3 sequential hops (every play start
    // on high-latency 4G waits for this). The rate limit is still decided first:
    // when it says no, the other results are dropped. The ad-unlock lookup runs for
    // every episode (cheap primary-key read) and is used only for 'ad' parts.
    const limitKey = `${user.id}|${limit.bucket}`;
    const until = limitedUntil.get(limitKey);
    if (until !== undefined) {
      const left = Math.ceil((until - now().getTime()) / 1000);
      if (left > 0) return rateLimited(left);
      limitedUntil.delete(limitKey);
    }
    const allowed = db.rateLimit(user.id, limit.bucket, 3600, limit.max);
    const facts = Promise.all([
      db.getRow(kind, id),
      db.isAdmin(user.id),
      db.premiumUntil(user.id),
      kind === "episode" ? db.hasAdUnlock(user.id, id) : Promise.resolve(false),
    ]);
    facts.catch(() => {}); // may be dropped unread (rate limited); errors surface on await below
    if (!await allowed) {
      const retry = 3600 - (Math.floor(now().getTime() / 1000) % 3600);
      if (limitedUntil.size >= 10_000) limitedUntil.clear(); // bounded memory
      limitedUntil.set(limitKey, now().getTime() + retry * 1000);
      return rateLimited(retry);
    }

    const [row, admin, premiumUntil, unlocked] = await facts;
    // Exclusive series are Premium-only: an ad unlock never opens them.
    const needsUnlockCheck = kind === "episode" && row?.access === ("ad" as Access) && row?.exclusive !== true;
    const hasAdUnlock = needsUnlockCheck ? unlocked : false;
    const t = now();
    let decision = decideAccess(kind, row, { isAdmin: admin, premiumUntil, hasAdUnlock }, t);

    // Rewarded ad finished on the device, but no AdMob SSV callback recorded it:
    // accept the client's word (rate-limited) unless SSV is required.
    if (
      !decision.ok && decision.reason === "needs_ad" &&
      (body.ad_completed === true || body.ad_unlocked === true) &&
      !boolEnv(env, "ADMOB_SSV_REQUIRED", true)
    ) {
      // Optional wait for new accounts (default 0: instant unlocks; the daily cap stays).
      const created = Date.parse(user.created_at ?? "");
      const minAgeMs = intEnv(env, "AD_CLAIM_MIN_ACCOUNT_AGE_SEC", 0) * 1000;
      if (minAgeMs > 0 && (!Number.isFinite(created) || t.getTime() - created < minAgeMs)) {
        return json({ error: "locked", reason: "needs_ad" }, 403);
      }
      if (!await db.rateLimit(user.id, "ad_claim", 86400, intEnv(env, "AD_CLAIMS_PER_DAY", 10))) {
        return json({ error: "rate_limited", reason: "ad_claims_per_day" }, 429);
      }
      await db.addAdUnlocks(user.id, id, "client", adUnlockCount(env), t);
      decision = decideAccess(kind, row, { isAdmin: admin, premiumUntil, hasAdUnlock: true }, t);
    }

    if (!decision.ok) {
      if (decision.status === 404) return json({ error: "not_found" }, 404);
      return json({ error: "locked", reason: decision.reason }, 403);
    }
    const r = row!;

    // Legacy/demo rows: public mp4/HLS URL, no token.
    if (!r.media_path) {
      if (!r.video_url) return json({ error: "not_found", detail: "no video yet" }, 404);
      return json({
        kind,
        id,
        url: r.video_url,
        expires_at: null,
        expires_in: null,
        watermark: decision.watermark,
        protected: false,
      });
    }

    if (offline && !decision.premium && !admin && boolEnv(env, "OFFLINE_REQUIRES_PREMIUM", false)) {
      return json({ error: "locked", reason: "offline_needs_premium" }, 403);
    }
    const secret = env("MEDIA_TOKEN_SECRET");
    const base = (env("MEDIA_BASE_URL") ?? "").replace(/\/+$/, "");
    const scopes = scopesForMediaPath(r.media_path);
    if (!secret || !base) {
      return json({ error: "server_misconfigured", detail: "MEDIA_TOKEN_SECRET / MEDIA_BASE_URL" }, 500);
    }
    if (!scopes) return json({ error: "server_misconfigured", detail: "bad media_path" }, 500);

    const ttl = offline ? OFFLINE_TTL_SEC : PLAYBACK_TTL_SEC;
    const exp = Math.floor(t.getTime() / 1000) + ttl;
    const token = await signToken(secret, {
      s: scopes.s,
      k: scopes.k,
      u: user.id,
      exp,
      w: decision.watermark ? 1 : 0,
      ...(offline ? { o: 1 as const } : {}),
    });
    return json({
      kind,
      id,
      url: `${base}/${r.media_path}?t=${token}`,
      expires_at: new Date(exp * 1000).toISOString(),
      expires_in: ttl,
      watermark: decision.watermark,
      protected: true,
      offline,
    });
  }

  return async (req: Request) => {
    const pre = preflight(req, origins);
    if (pre) return pre;
    let res: Response;
    try {
      res = await handle(req);
    } catch (e) {
      console.error("video-token error", e instanceof Error ? e.message : e);
      res = json({ error: "internal" }, 500);
    }
    return withCors(res, req, origins);
  };
}
