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
// 413 { error: "too_large" } (body over 8 KB)
//
// Shorts in a batch (the app fetches the next ~10 Shorts' tokens in one call):
// POST { kind: "short", ids: ["sh-1", "sh-2", ...] }   (1-10 ids, MAX_BATCH_IDS)
// 200 { kind: "short", items: [{ url, expires_at, expires_in, watermark, protected, kind, id, offline }],
//       missing: ["<id>", ...] }   (missing = not found / not published / not out yet / hidden series)
// Same rules per id as one by one; counts as ids.length against SHORT_TOKEN_PER_HOUR. Episodes
// and offline tokens are never batched (400). The single-id request above is unchanged.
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
  /** Counts `weight` hits (default 1) in the window; false once over `max`. */
  rateLimit(userId: string, bucket: string, windowSec: number, max: number, weight?: number): Promise<boolean>;
  /** Several rows in one query (batch requests); missing ids are simply absent. */
  getRows(kind: Kind, ids: string[]): Promise<MediaRow[]>;
}

export interface VideoTokenDeps {
  db: VideoTokenDb;
  env: EnvGet;
  now?: () => Date;
}

const ID_RE = /^[A-Za-z0-9_-]{1,120}$/;
/** Most Shorts one batch request may ask for. */
export const MAX_BATCH_IDS = 10;
/** Request body cap (a full batch is ~1.4 KB). */
export const MAX_BODY_BYTES = 8 * 1024;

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

    let body: {
      kind?: unknown;
      id?: unknown;
      ids?: unknown;
      offline?: unknown;
      ad_completed?: unknown;
      ad_unlocked?: unknown;
    };
    if (Number(req.headers.get("content-length") ?? "0") > MAX_BODY_BYTES) {
      return json({ error: "too_large" }, 413);
    }
    try {
      const text = await req.text();
      if (text.length > MAX_BODY_BYTES) return json({ error: "too_large" }, 413);
      body = JSON.parse(text);
      if (!body || typeof body !== "object" || Array.isArray(body)) throw new Error("not an object");
    } catch {
      return json({ error: "bad_request", detail: "JSON body required" }, 400);
    }
    const kind = body.kind === "short"
      ? "short"
      : body.kind === "episode" || body.kind === undefined
      ? "episode"
      : null;
    if (body.ids !== undefined) {
      const ids = Array.isArray(body.ids) ? [...new Set(body.ids)] : [];
      if (kind !== "short" || body.offline === true) {
        return json({ error: "bad_request", detail: "batches are for shorts playback only" }, 400);
      }
      if (ids.length === 0 || ids.length > MAX_BATCH_IDS || !ids.every((x) => typeof x === "string" && ID_RE.test(x))) {
        return json({ error: "bad_request", detail: `ids: 1-${MAX_BATCH_IDS} short ids` }, 400);
      }
      return await shortBatch(user, ids as string[]);
    }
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
    const early = knownLimited(limitKey);
    if (early) return early;
    const allowed = db.rateLimit(user.id, limit.bucket, 3600, limit.max);
    const facts = Promise.all([
      db.getRow(kind, id),
      db.isAdmin(user.id),
      db.premiumUntil(user.id),
      kind === "episode" ? db.hasAdUnlock(user.id, id) : Promise.resolve(false),
    ]);
    facts.catch(() => {}); // may be dropped unread (rate limited); errors surface on await below
    if (!await allowed) return limitReached(limitKey);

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
      return json(legacyItem(kind, id, r.video_url, decision.watermark));
    }

    if (offline && !decision.premium && !admin && boolEnv(env, "OFFLINE_REQUIRES_PREMIUM", false)) {
      return json({ error: "locked", reason: "offline_needs_premium" }, 403);
    }
    const minted = await mint(kind, id, r.media_path, user.id, decision.watermark, offline, t);
    if ("error" in minted) return json({ error: "server_misconfigured", detail: minted.error }, 500);
    return json(minted);
  }

  /** Answers 429 at once for a user this instance already limited (no database work). */
  function knownLimited(limitKey: string): Response | null {
    const until = limitedUntil.get(limitKey);
    if (until === undefined) return null;
    const left = Math.ceil((until - now().getTime()) / 1000);
    if (left > 0) return rateLimited(left);
    limitedUntil.delete(limitKey);
    return null;
  }

  function limitReached(limitKey: string): Response {
    const retry = 3600 - (Math.floor(now().getTime() / 1000) % 3600);
    if (limitedUntil.size >= 10_000) limitedUntil.clear(); // bounded memory
    limitedUntil.set(limitKey, now().getTime() + retry * 1000);
    return rateLimited(retry);
  }

  function legacyItem(kind: Kind, id: string, url: string, watermark: boolean) {
    return { kind, id, url, expires_at: null, expires_in: null, watermark, protected: false };
  }

  /** Signed playback URL for one HLS row, or what is misconfigured. */
  async function mint(
    kind: Kind,
    id: string,
    mediaPath: string,
    userId: string,
    watermark: boolean,
    offline: boolean,
    t: Date,
  ) {
    const secret = env("MEDIA_TOKEN_SECRET");
    const base = (env("MEDIA_BASE_URL") ?? "").replace(/\/+$/, "");
    if (!secret || !base) return { error: "MEDIA_TOKEN_SECRET / MEDIA_BASE_URL" } as const;
    const scopes = scopesForMediaPath(mediaPath);
    if (!scopes) return { error: "bad media_path" } as const;
    const ttl = offline ? OFFLINE_TTL_SEC : PLAYBACK_TTL_SEC;
    const exp = Math.floor(t.getTime() / 1000) + ttl;
    const token = await signToken(secret, {
      s: scopes.s,
      k: scopes.k,
      u: userId,
      exp,
      w: watermark ? 1 : 0,
      ...(offline ? { o: 1 as const } : {}),
    });
    return {
      kind,
      id,
      url: `${base}/${mediaPath}?t=${token}`,
      expires_at: new Date(exp * 1000).toISOString(),
      expires_in: ttl,
      watermark,
      protected: true,
      offline,
    };
  }

  /**
   * Playback URLs for several Shorts in one call. Every id gets the single-id
   * rules (decideAccess: published, out already, series not hidden; admins see
   * anything) and counts against the Shorts hourly limit.
   */
  async function shortBatch(user: AuthUser, ids: string[]): Promise<Response> {
    const max = intEnv(env, "SHORT_TOKEN_PER_HOUR", 1500);
    const limitKey = `${user.id}|video_token_short`;
    const early = knownLimited(limitKey);
    if (early) return early;
    const allowed = db.rateLimit(user.id, "video_token_short", 3600, max, ids.length);
    const facts = Promise.all([db.getRows("short", ids), db.isAdmin(user.id)]);
    facts.catch(() => {}); // may be dropped unread (rate limited)
    if (!await allowed) return limitReached(limitKey);
    const [rows, admin] = await facts;
    const byId = new Map(rows.map((r) => [r.id, r]));
    const t = now();
    const items: Record<string, unknown>[] = [];
    const missing: string[] = [];
    for (const id of ids) {
      const row = byId.get(id) ?? null;
      const decision = decideAccess("short", row, { isAdmin: admin, premiumUntil: null, hasAdUnlock: false }, t);
      if (!decision.ok || !row || (!row.media_path && !row.video_url)) {
        missing.push(id);
        continue;
      }
      if (!row.media_path) {
        items.push(legacyItem("short", id, row.video_url, decision.watermark));
        continue;
      }
      const minted = await mint("short", id, row.media_path, user.id, decision.watermark, false, t);
      if ("error" in minted) {
        if (minted.error !== "bad media_path") {
          return json({ error: "server_misconfigured", detail: minted.error }, 500);
        }
        console.error("video-token: bad media_path on short", id);
        missing.push(id);
        continue;
      }
      items.push(minted);
    }
    return json({ kind: "short", items, missing });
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
