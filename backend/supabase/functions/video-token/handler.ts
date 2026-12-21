// video-token: decides whether the signed-in viewer may play an episode/short and
// returns a short-lived signed media URL (see _shared/token.ts).
//
// POST { kind: "episode" | "short", id: string, offline?: boolean, ad_completed?: boolean,
//        no_fill?: boolean, refresh_premium?: boolean }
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
// Same rules per id as one by one; counts as ids.length against SHORT_TOKEN_PER_HOUR.
//
// Episodes in a batch (the app prefetches tokens before a tap: Home's next parts, a series' parts):
// POST { kind: "episode", ids: ["ep-1", ...] }   (1-30 ids, MAX_EPISODE_BATCH_IDS)
// 200 { kind: "episode", items: [...same item shape...], missing: ["<id>", ...],
//       denied: [{ id, reason: "needs_ad"|"needs_premium" }, ...] }
// Each id gets decideAccess exactly like the single request (admin, Premium, ad unlocks already
// recorded), so free-only rules hold per id. Nothing is unlocked here: no ad claims, no no-fill
// pass, no RevenueCat lookup; a denied part goes through the single request when tapped. ONE hit
// against VIDEO_TOKEN_PER_HOUR per batch (a prefetch must not eat the viewer's tap budget).
// Offline tokens and claim flags (ad_completed / ad_unlocked / no_fill / refresh_premium) are
// never batched (400). The single-id request above is unchanged.
//
// Auth: the user token is checked locally against the project's JWKS (_shared/jwt.ts, ES256)
// when possible; otherwise GET /auth/v1/user as before (LOCAL_JWT_VERIFY=false forces that).
//
// Rate limits (per user, fixed hour): episodes VIDEO_TOKEN_PER_HOUR (300), shorts
// SHORT_TOKEN_PER_HOUR (1500) — Shorts are swiped every few seconds. Once limited,
// repeats on the same instance get 429 with no database query until the hour ends.
// Episode batches also count every id against EPISODE_PREFETCH_IDS_PER_HOUR (1200), so
// one account cannot mint 30 tokens per hit all hour (a refused prefetch only means the
// app asks one by one on tap). Offline (download) tokens: OFFLINE_PER_DAY (20) per user
// per day, admins exempt; 429 { error: "rate_limited", reason: "offline_per_day" }.
// Client ad claims (no SSV callback): off unless ADMOB_SSV_REQUIRED=false; then limited to
// AD_CLAIMS_PER_DAY per user; optionally refused for accounts younger than
// AD_CLAIM_MIN_ACCOUNT_AGE_SEC (default 0 = no wait).
// Episodes of an exclusive series (series.exclusive) need Premium; ad claims don't open them.
// An accepted claim unlocks the same batch as an SSV callback (AD_UNLOCK_EPISODES parts, see
// _shared/ad_unlocks.ts) and counts as ONE claim.
//
// Premium right after a purchase (optional, REVENUECAT_SECRET_API_KEY): entitlements.premium_until
// is written by revenuecat-webhook, which can arrive seconds to minutes after the purchase. When a
// Premium-only part (or a Premium-only download) is refused because premium_until is missing or
// past, video-token asks RevenueCat (GET /v1/subscribers/<user id>, 3 s timeout) and, if the
// entitlement is running, saves it to entitlements and plays. At most REVENUECAT_REFRESH_PER_HOUR
// (default 20) lookups per user per hour, and none for 60 s after RevenueCat said "no" on this
// instance, unless the request carries refresh_premium: true (the app sends it on its retries
// when the store already says Premium, e.g. a purchase made just after a refused tap). With
// refresh_premium: true an 'ad' part refused for needs_ad asks RevenueCat as well (Premium
// opens ad parts); without the flag ad parts never trigger a lookup. Sandbox purchases (App Review, TestFlight) count unless REVENUECAT_ALLOW_SANDBOX=false
// (as in the webhook; it is true on the live project and must stay true).
// Without the secret nothing changes: the webhook alone grants Premium.
//
// No-fill pass (optional, NOFILL_PASS_ENABLED=true; off by default): when AdMob has no rewarded
// ad, the app may send { kind: "episode", id, no_fill: true } for an 'ad' part. It unlocks only
// that one part (never a batch, so it never beats watching the ad), at most NOFILL_PER_DAY
// (default 2) per user per day, for accounts at least AD_CLAIM_MIN_ACCOUNT_AGE_SEC old, logged as
// ad_unlocks.source = 'nofill'. Exclusive and Premium-only parts never open this way.
import { type Access, type ContentRow, decideAccess, type Kind } from "../_shared/access.ts";
import { adUnlockCount } from "../_shared/ad_unlocks.ts";
import { json, preflight, withCors } from "../_shared/cors.ts";
import { boolEnv, type EnvGet, intEnv } from "../_shared/env.ts";
import { AuthUnavailableError, type AuthUser } from "../_shared/rest.ts";
import { lookupRevenueCatPremium, type RcPremium } from "../_shared/revenuecat.ts";
import { OFFLINE_TTL_SEC, PLAYBACK_TTL_SEC, scopesForMediaPath, signToken } from "../_shared/token.ts";

export interface MediaRow extends ContentRow {
  media_path: string | null;
  video_url: string;
}

export interface VideoTokenDb {
  getUser(jwt: string): Promise<AuthUser | null>;
  /**
   * The user as Auth knows it (GET /auth/v1/user), for created_at when getUser
   * answered from the token alone. Optional: without it getUser's user is used.
   */
  fullUser?(jwt: string): Promise<AuthUser | null>;
  isAdmin(userId: string): Promise<boolean>;
  getRow(kind: Kind, id: string): Promise<MediaRow | null>;
  premiumUntil(userId: string): Promise<string | null>;
  hasAdUnlock(userId: string, episodeId: string): Promise<boolean>;
  /** Which of these episodes the user has an ad unlock for (one query). Optional: falls back to hasAdUnlock. */
  adUnlockedIds?(userId: string, episodeIds: string[]): Promise<Set<string>>;
  /** Unlocks the ad batch that starts at `episodeId` (idempotent); returns the unlocked ids. */
  addAdUnlocks(
    userId: string,
    episodeId: string,
    source: "client" | "ssv" | "nofill",
    count: number,
    now: Date,
  ): Promise<string[]>;
  /** Saves Premium confirmed by RevenueCat's API (entitlements upsert). Optional. */
  savePremium?(userId: string, premium: RcPremium, now: Date): Promise<void>;
  /** Counts `weight` hits (default 1) in the window; false once over `max`. */
  rateLimit(userId: string, bucket: string, windowSec: number, max: number, weight?: number): Promise<boolean>;
  /** Several rows in one query (batch requests); missing ids are simply absent. */
  getRows(kind: Kind, ids: string[]): Promise<MediaRow[]>;
}

export interface VideoTokenDeps {
  db: VideoTokenDb;
  env: EnvGet;
  now?: () => Date;
  /** RevenueCat API calls (tests pass a fake). */
  fetchFn?: typeof fetch;
}

/** After RevenueCat says "no Premium" for a user, skip asking again on this instance for this long. */
export const RC_NEGATIVE_CACHE_MS = 60_000;

const ID_RE = /^[A-Za-z0-9_-]{1,120}$/;
/** Most Shorts one batch request may ask for. */
export const MAX_BATCH_IDS = 10;
/** Most episodes one batch request may ask for (a whole series screen). */
export const MAX_EPISODE_BATCH_IDS = 30;
/** Request body cap (a full episode batch of the longest ids is ~3.8 KB). */
export const MAX_BODY_BYTES = 8 * 1024;

export function createVideoTokenHandler(deps: VideoTokenDeps): (req: Request) => Promise<Response> {
  const { db, env } = deps;
  const now = deps.now ?? (() => new Date());
  const origins = env("ALLOWED_ORIGINS");
  // Users this instance already answered 429 (until their hour window ends):
  // a flood then costs no database work at all.
  const limitedUntil = new Map<string, number>();
  // Users RevenueCat recently said have no Premium (until when, ms).
  const rcNoUntil = new Map<string, number>();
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
      no_fill?: unknown;
      refresh_premium?: unknown;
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
      const claims = body.ad_completed !== undefined || body.ad_unlocked !== undefined ||
        body.no_fill !== undefined || body.refresh_premium !== undefined;
      // A batch names its kind (an id-less body with no kind is not taken as episodes).
      if (body.kind === undefined || !kind || body.offline === true || claims) {
        return json({ error: "bad_request", detail: "batches are for playback only (no offline, no claims)" }, 400);
      }
      const max = kind === "short" ? MAX_BATCH_IDS : MAX_EPISODE_BATCH_IDS;
      if (ids.length === 0 || ids.length > max || !ids.every((x) => typeof x === "string" && ID_RE.test(x))) {
        return json({ error: "bad_request", detail: `ids: 1-${max} ${kind} ids` }, 400);
      }
      return kind === "short" ? await shortBatch(user, ids as string[]) : await episodeBatch(user, ids as string[]);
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

    const [row, admin, storedPremiumUntil, unlocked] = await facts;
    let premiumUntil = storedPremiumUntil;
    // Exclusive series are Premium-only: an ad unlock never opens them.
    const needsUnlockCheck = kind === "episode" && row?.access === ("ad" as Access) && row?.exclusive !== true;
    const hasAdUnlock = needsUnlockCheck ? unlocked : false;
    const t = now();
    let decision = decideAccess(kind, row, { isAdmin: admin, premiumUntil, hasAdUnlock }, t);

    // Premium-only and our copy of Premium is missing or past: maybe the webhook is late.
    // An 'ad' part asks too, but only on the app's post-purchase retry (refresh_premium):
    // Premium opens ad parts, so a new buyer must not wait for the webhook there either.
    if (
      !decision.ok &&
      (decision.reason === "needs_premium" || (decision.reason === "needs_ad" && body.refresh_premium === true))
    ) {
      const fresh = await refreshPremium(user.id, t, body.refresh_premium === true);
      if (fresh) {
        premiumUntil = fresh;
        decision = decideAccess(kind, row, { isAdmin: admin, premiumUntil, hasAdUnlock }, t);
      }
    }

    // No rewarded ad to show (AdMob no-fill): one part, a couple of times a day, if enabled.
    if (
      !decision.ok && decision.reason === "needs_ad" && body.no_fill === true &&
      boolEnv(env, "NOFILL_PASS_ENABLED", false)
    ) {
      const minAgeMs = intEnv(env, "AD_CLAIM_MIN_ACCOUNT_AGE_SEC", 0) * 1000;
      const created = minAgeMs > 0 ? await accountCreated(user, jwt) : NaN;
      if (minAgeMs > 0 && (!Number.isFinite(created) || t.getTime() - created < minAgeMs)) {
        return json({ error: "locked", reason: "needs_ad" }, 403);
      }
      if (!await db.rateLimit(user.id, "nofill", 86400, intEnv(env, "NOFILL_PER_DAY", 2))) {
        return json({ error: "rate_limited", reason: "nofill_per_day" }, 429);
      }
      await db.addAdUnlocks(user.id, id, "nofill", 1, t);
      decision = decideAccess(kind, row, { isAdmin: admin, premiumUntil, hasAdUnlock: true }, t);
    }

    // Rewarded ad finished on the device, but no AdMob SSV callback recorded it:
    // accept the client's word (rate-limited) unless SSV is required.
    if (
      !decision.ok && decision.reason === "needs_ad" &&
      (body.ad_completed === true || body.ad_unlocked === true) &&
      !boolEnv(env, "ADMOB_SSV_REQUIRED", true)
    ) {
      // Optional wait for new accounts (default 0: instant unlocks; the daily cap stays).
      const minAgeMs = intEnv(env, "AD_CLAIM_MIN_ACCOUNT_AGE_SEC", 0) * 1000;
      const created = minAgeMs > 0 ? await accountCreated(user, jwt) : NaN;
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
      if (!await refreshPremium(user.id, t, body.refresh_premium === true)) {
        return json({ error: "locked", reason: "offline_needs_premium" }, 403);
      }
    }
    // Downloads are the cheapest way to copy the catalog: cap them on the server
    // (the app's download slots are only a client rule).
    if (
      offline && !admin &&
      !await db.rateLimit(user.id, "video_token_offline", 86400, intEnv(env, "OFFLINE_PER_DAY", 20))
    ) {
      const retry = 86400 - (Math.floor(t.getTime() / 1000) % 86400);
      return json({ error: "rate_limited", reason: "offline_per_day" }, 429, { "retry-after": String(retry) });
    }
    const minted = await mint(kind, id, r.media_path, user.id, decision.watermark, offline, t);
    if ("error" in minted) return json({ error: "server_misconfigured", detail: minted.error }, 500);
    return json(minted);
  }

  /**
   * Asks RevenueCat for Premium the webhook has not delivered yet. Returns the new
   * premium_until (and saves it) or null: no secret, cooling down, rate-limited,
   * not Premium, or RevenueCat unreachable (the viewer keeps the normal lock).
   */
  async function refreshPremium(userId: string, t: Date, asked: boolean): Promise<string | null> {
    const secret = (env("REVENUECAT_SECRET_API_KEY") ?? "").trim();
    if (!secret) return null;
    const no = rcNoUntil.get(userId);
    if (!asked && no !== undefined && no > t.getTime()) return null;
    if (!await db.rateLimit(userId, "rc_refresh", 3600, intEnv(env, "REVENUECAT_REFRESH_PER_HOUR", 20))) return null;
    const premium = await lookupRevenueCatPremium(
      {
        secret,
        entitlementId: env("REVENUECAT_ENTITLEMENT_ID") || "premium",
        allowSandbox: boolEnv(env, "REVENUECAT_ALLOW_SANDBOX", true),
        fetchFn: deps.fetchFn,
      },
      userId,
      t,
    );
    if (!premium) {
      if (rcNoUntil.size >= 10_000) rcNoUntil.clear(); // bounded memory
      rcNoUntil.set(userId, t.getTime() + RC_NEGATIVE_CACHE_MS);
      return null;
    }
    rcNoUntil.delete(userId);
    try {
      await db.savePremium?.(userId, premium, t);
    } catch (e) {
      // RevenueCat confirmed it: play now; the webhook (or the next lookup) saves it.
      console.warn("video-token: could not save RevenueCat Premium", e instanceof Error ? e.message : e);
    }
    return premium.until;
  }

  /**
   * When the account was made (ms), for the optional account-age wait. A user
   * checked from the token alone has no created_at: ask Auth (rare path, only
   * with AD_CLAIM_MIN_ACCOUNT_AGE_SEC > 0 and a claim). NaN = unknown (refused).
   */
  async function accountCreated(user: AuthUser, jwt: string): Promise<number> {
    if (user.created_at) return Date.parse(user.created_at);
    if (!db.fullUser) return NaN;
    try {
      const full = await db.fullUser(jwt);
      return full?.id === user.id ? Date.parse(full.created_at ?? "") : NaN;
    } catch {
      return NaN;
    }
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

  /**
   * Playback URLs for several episodes in one call (prefetch before a tap).
   * Every id gets the single-id rules (decideAccess with the viewer's admin,
   * Premium and recorded ad unlocks); nothing is unlocked or claimed here.
   * ONE hit against the episode hourly limit for the whole batch, plus every
   * id against the prefetch limit (its own bucket: a refused prefetch never
   * blocks the viewer's taps).
   */
  async function episodeBatch(user: AuthUser, ids: string[]): Promise<Response> {
    const limitKey = `${user.id}|video_token`;
    const prefetchKey = `${user.id}|video_token_prefetch`;
    const early = knownLimited(limitKey) ?? knownLimited(prefetchKey);
    if (early) return early;
    const allowed = db.rateLimit(user.id, "video_token", 3600, intEnv(env, "VIDEO_TOKEN_PER_HOUR", 300));
    const prefetchAllowed = db.rateLimit(
      user.id,
      "video_token_prefetch",
      3600,
      intEnv(env, "EPISODE_PREFETCH_IDS_PER_HOUR", 1200),
      ids.length,
    );
    prefetchAllowed.catch(() => {}); // may be dropped unread (rate limited); errors surface on await below
    const unlockedIds = db.adUnlockedIds
      ? db.adUnlockedIds(user.id, ids)
      : Promise.all(ids.map((id) => db.hasAdUnlock(user.id, id))).then((has) => new Set(ids.filter((_, i) => has[i])));
    const facts = Promise.all([db.getRows("episode", ids), db.isAdmin(user.id), db.premiumUntil(user.id), unlockedIds]);
    facts.catch(() => {}); // may be dropped unread (rate limited)
    if (!await allowed) return limitReached(limitKey);
    if (!await prefetchAllowed) return limitReached(prefetchKey);
    const [rows, admin, premiumUntil, unlocked] = await facts;
    const byId = new Map(rows.map((r) => [r.id, r]));
    const t = now();
    const items: Record<string, unknown>[] = [];
    const missing: string[] = [];
    const denied: { id: string; reason: string }[] = [];
    for (const id of ids) {
      const row = byId.get(id) ?? null;
      // Exclusive series are Premium-only: an ad unlock never opens them (as one by one).
      const hasAdUnlock = row?.access === ("ad" as Access) && row?.exclusive !== true && unlocked.has(id);
      const decision = decideAccess("episode", row, { isAdmin: admin, premiumUntil, hasAdUnlock }, t);
      if (!decision.ok) {
        if (decision.status === 404) missing.push(id);
        else denied.push({ id, reason: decision.reason });
        continue;
      }
      if (!row || (!row.media_path && !row.video_url)) {
        missing.push(id);
        continue;
      }
      if (!row.media_path) {
        items.push(legacyItem("episode", id, row.video_url, decision.watermark));
        continue;
      }
      const minted = await mint("episode", id, row.media_path, user.id, decision.watermark, false, t);
      if ("error" in minted) {
        if (minted.error !== "bad media_path") {
          return json({ error: "server_misconfigured", detail: minted.error }, 500);
        }
        console.error("video-token: bad media_path on episode", id);
        missing.push(id);
        continue;
      }
      items.push(minted);
    }
    return json({ kind: "episode", items, missing, denied });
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
