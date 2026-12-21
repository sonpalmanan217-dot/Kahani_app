import { assert, assertEquals } from "./assert.ts";
import { createVideoTokenHandler, type MediaRow, type VideoTokenDb } from "../video-token/handler.ts";
import { verifyToken } from "../_shared/token.ts";
import { AuthUnavailableError } from "../_shared/rest.ts";
import { envOf } from "./fakes.ts";
import { fakeRest, USERS } from "./fakes.ts";
import { supabaseVideoTokenDb } from "../video-token/db.ts";
import { adUnlockBatch, type BatchEpisode } from "../_shared/ad_unlocks.ts";
import { premiumFromSubscriber } from "../_shared/revenuecat.ts";
import { LIFETIME } from "../revenuecat-webhook/logic.ts";

const NOW = new Date("2026-12-05T12:00:00Z");
const NOW_S = NOW.getTime() / 1000;
const SECRET = "s3cret";
const ENV_VARS = { MEDIA_TOKEN_SECRET: SECRET, MEDIA_BASE_URL: "https://media.kahani.app/", AD_CLAIMS_PER_DAY: "2" };
const ENV = envOf(ENV_VARS);
const CLAIMS_ON = envOf({ ...ENV_VARS, ADMOB_SSV_REQUIRED: "false" });
const ago = (h: number) => new Date(NOW.getTime() - h * 3600_000).toISOString();

const ROWS: Record<string, MediaRow> = {
  free: {
    id: "free",
    status: "published",
    publish_at: ago(5),
    access: "free",
    media_path: "v/free/a1/master.m3u8",
    video_url: "",
  },
  ad: {
    id: "ad",
    status: "published",
    publish_at: ago(5),
    access: "ad",
    media_path: "v/ad/a1/master.m3u8",
    video_url: "",
  },
  prem: {
    id: "prem",
    status: "published",
    publish_at: ago(5),
    access: "premium",
    media_path: "v/prem/b2/master.m3u8",
    video_url: "",
  },
  legacy: {
    id: "legacy",
    status: "published",
    publish_at: ago(5),
    access: "free",
    media_path: null,
    video_url: "https://x/y.mp4",
  },
  pending: {
    id: "pending",
    status: "pending_review",
    publish_at: ago(5),
    access: "free",
    media_path: "v/pending/a/master.m3u8",
    video_url: "",
  },
  ad7: {
    id: "ad7",
    status: "published",
    publish_at: ago(5),
    access: "ad",
    media_path: "v/ad7/a1/master.m3u8",
    video_url: "",
  },
  sh: { id: "sh", status: "published", publish_at: ago(1), media_path: "s/sh/v1/master.m3u8", video_url: "" },
  // Parts of an exclusive (Premium-only) series.
  exFree: {
    id: "exFree",
    status: "published",
    publish_at: ago(5),
    access: "free",
    media_path: "v/exFree/a1/master.m3u8",
    video_url: "",
    exclusive: true,
  },
  exAd: {
    id: "exAd",
    status: "published",
    publish_at: ago(5),
    access: "ad",
    media_path: "v/exAd/a1/master.m3u8",
    video_url: "",
    exclusive: true,
  },
  hiddenEp: {
    id: "hiddenEp",
    status: "published",
    publish_at: ago(5),
    access: "free",
    media_path: "v/hiddenEp/a1/master.m3u8",
    video_url: "",
    series_hidden: true,
  },
  // Shorts for the batch request.
  sh2: { id: "sh2", status: "published", publish_at: ago(2), media_path: "s/sh2/v1/master.m3u8", video_url: "" },
  shLegacy: { id: "shLegacy", status: "published", publish_at: ago(3), media_path: null, video_url: "https://x/s.mp4" },
  shPending: {
    id: "shPending",
    status: "pending_review",
    publish_at: ago(1),
    media_path: "s/shPending/v1/master.m3u8",
    video_url: "",
  },
  shSoon: {
    id: "shSoon",
    status: "published",
    publish_at: ago(-1),
    media_path: "s/shSoon/v1/master.m3u8",
    video_url: "",
  },
  shHidden: {
    id: "shHidden",
    status: "published",
    publish_at: ago(1),
    media_path: "s/shHidden/v1/master.m3u8",
    video_url: "",
    series_hidden: true,
  },
  shNoVideo: { id: "shNoVideo", status: "published", publish_at: ago(1), media_path: null, video_url: "" },
  soon: {
    id: "soon",
    status: "published",
    publish_at: ago(-2),
    access: "free",
    media_path: "v/soon/a1/master.m3u8",
    video_url: "",
  },
};

// The series of "ad" (part 5): 6 is free, 7-9 need an ad, 10 is Premium, 11 is not out yet.
const SERIES: BatchEpisode[] = [
  {
    id: "ad",
    episode_number: 5,
    access: "ad",
    status: "published",
    publish_at: ago(5),
    media_path: "v/x/1/master.m3u8",
  },
  {
    id: "free6",
    episode_number: 6,
    access: "free",
    status: "published",
    publish_at: ago(5),
    media_path: "v/x/1/master.m3u8",
  },
  {
    id: "ad7",
    episode_number: 7,
    access: "ad",
    status: "published",
    publish_at: ago(5),
    media_path: "v/x/1/master.m3u8",
  },
  {
    id: "ad8",
    episode_number: 8,
    access: "ad",
    status: "published",
    publish_at: ago(5),
    media_path: "v/x/1/master.m3u8",
  },
  {
    id: "ad9",
    episode_number: 9,
    access: "ad",
    status: "published",
    publish_at: ago(5),
    media_path: "v/x/1/master.m3u8",
  },
  {
    id: "prem10",
    episode_number: 10,
    access: "premium",
    status: "published",
    publish_at: ago(5),
    media_path: "v/x/1/master.m3u8",
  },
  {
    id: "ad11",
    episode_number: 11,
    access: "ad",
    status: "published",
    publish_at: ago(-5),
    media_path: "v/x/1/master.m3u8",
  },
];

function fakeDb(
  o: {
    premiumUntil?: string | null;
    unlocked?: boolean;
    admin?: boolean;
    limit?: number;
    createdAt?: string;
    authDown?: boolean;
  } = {},
) {
  const unlocks: string[] = [];
  const hits: Record<string, number> = {};
  const queries: { single: number; batch: string[][] } = { single: 0, batch: [] };
  const db: VideoTokenDb = {
    getUser: (jwt) =>
      o.authDown
        ? Promise.reject(new AuthUnavailableError(503))
        : Promise.resolve(jwt === "good" ? { id: "u-1", created_at: o.createdAt ?? ago(24) } : null),
    isAdmin: () => Promise.resolve(o.admin ?? false),
    getRow: (_k, id) => {
      queries.single++;
      return Promise.resolve(ROWS[id] ?? null);
    },
    getRows: (_k, ids) => {
      queries.batch.push(ids);
      return Promise.resolve(ids.flatMap((id) => ROWS[id] ? [ROWS[id]] : []));
    },
    premiumUntil: () => Promise.resolve(o.premiumUntil ?? null),
    hasAdUnlock: (_u, e) => Promise.resolve((o.unlocked ?? false) || unlocks.includes(e)),
    addAdUnlocks: (_u, e, _s, count, now) => {
      const tapped = SERIES.find((x) => x.id === e) ?? { id: e, episode_number: 0 };
      const ids = adUnlockBatch(tapped, SERIES, count, now);
      for (const id of ids) if (!unlocks.includes(id)) unlocks.push(id);
      return Promise.resolve(ids);
    },
    rateLimit: (_u, bucket, _w, max, weight = 1) => {
      hits[bucket] = (hits[bucket] ?? 0) + weight;
      return Promise.resolve(hits[bucket] <= Math.min(max, o.limit ?? max));
    },
  };
  return { db, unlocks, hits, queries };
}

function call(db: VideoTokenDb, body: unknown, auth = "Bearer good", env = ENV) {
  const h = createVideoTokenHandler({ db, env, now: () => NOW });
  return h(
    new Request("https://fn/video-token", {
      method: "POST",
      headers: { authorization: auth, "content-type": "application/json" },
      body: JSON.stringify(body),
    }),
  );
}

Deno.test("video-token: free episode -> signed URL that the Worker check accepts", async () => {
  const res = await call(fakeDb().db, { kind: "episode", id: "free" });
  assertEquals(res.status, 200);
  const j = await res.json();
  assert(j.url.startsWith("https://media.kahani.app/v/free/a1/master.m3u8?t="), j.url);
  assertEquals(j.protected, true);
  assertEquals(j.watermark, false);
  assertEquals(j.expires_in, 4 * 3600);
  assertEquals(j.expires_at, new Date((NOW_S + 4 * 3600) * 1000).toISOString());
  const t = new URL(j.url).searchParams.get("t")!;
  const p = await verifyToken(SECRET, t, "/v/free/a1/720p/seg_00001.ts", NOW_S + 60);
  assertEquals(p?.u, "u-1");
  assertEquals(p?.k, "k/free/a1/");
  assert(await verifyToken(SECRET, t, "/k/free/a1/key.bin", NOW_S + 60));
  assertEquals(await verifyToken(SECRET, t, "/v/prem/b2/master.m3u8", NOW_S + 60), null);
});

Deno.test("video-token: auth + validation", async () => {
  assertEquals((await call(fakeDb().db, { kind: "episode", id: "free" }, "")).status, 401);
  assertEquals((await call(fakeDb().db, { kind: "episode", id: "free" }, "Bearer bad")).status, 401);
  assertEquals((await call(fakeDb().db, { kind: "movie", id: "free" })).status, 400);
  assertEquals((await call(fakeDb().db, { kind: "episode", id: "../x" })).status, 400);
  assertEquals((await call(fakeDb().db, { kind: "episode", id: "nope" })).status, 404);
  assertEquals((await call(fakeDb().db, { kind: "episode", id: "pending" })).status, 404);
  const h = createVideoTokenHandler({ db: fakeDb().db, env: ENV });
  assertEquals((await h(new Request("https://fn/", { method: "GET" }))).status, 405);
});

Deno.test("video-token: ad episode locked, unlocks via SSV row or rate-limited client claim", async () => {
  let res = await call(fakeDb().db, { kind: "episode", id: "ad" });
  assertEquals(res.status, 403);
  assertEquals(await res.json(), { error: "locked", reason: "needs_ad" });
  assertEquals((await call(fakeDb({ unlocked: true }).db, { kind: "episode", id: "ad" })).status, 200);

  // Default: SSV required -> a client claim alone unlocks nothing.
  const d = fakeDb();
  res = await call(d.db, { kind: "episode", id: "ad", ad_completed: true });
  assertEquals(res.status, 403);
  assertEquals(d.unlocks, []);

  // Fallback mode (ADMOB_SSV_REQUIRED=false): client claims, limited.
  const f = fakeDb();
  res = await call(f.db, { kind: "episode", id: "ad", ad_completed: true }, "Bearer good", CLAIMS_ON);
  assertEquals(res.status, 200);
  assertEquals(f.unlocks, ["ad", "ad7", "ad8"], "one ad = the next 3 'ad' parts (free part 6 skipped)");
  assertEquals(f.hits["ad_claim"], 1, "counted as one claim");
  // claims are capped per day (AD_CLAIMS_PER_DAY=2)
  const g = fakeDb();
  g.hits["ad_claim"] = 2;
  res = await call(g.db, { kind: "episode", id: "ad", ad_completed: true }, "Bearer good", CLAIMS_ON);
  assertEquals(res.status, 429);
  // default: no account-age wait, a brand-new account unlocks right away
  const fresh = fakeDb({ createdAt: new Date(NOW.getTime() - 60_000).toISOString() });
  res = await call(fresh.db, { kind: "episode", id: "ad", ad_completed: true }, "Bearer good", CLAIMS_ON);
  assertEquals(res.status, 200);
  assertEquals(fresh.unlocks, ["ad", "ad7", "ad8"]);
  // optional wait (AD_CLAIM_MIN_ACCOUNT_AGE_SEC > 0): too-new accounts cannot claim
  const waitEnv = envOf({ ...ENV_VARS, ADMOB_SSV_REQUIRED: "false", AD_CLAIM_MIN_ACCOUNT_AGE_SEC: "600" });
  const young = fakeDb({ createdAt: new Date(NOW.getTime() - 60_000).toISOString() });
  res = await call(young.db, { kind: "episode", id: "ad", ad_completed: true }, "Bearer good", waitEnv);
  assertEquals(res.status, 403);
  assertEquals(young.unlocks, []);
  assertEquals(
    (await call(fakeDb().db, { kind: "episode", id: "ad", ad_completed: true }, "Bearer good", waitEnv)).status,
    200,
  );
});

Deno.test("video-token: one accepted ad claim opens the following parts without new claims", async () => {
  const f = fakeDb();
  assertEquals((await call(f.db, { kind: "episode", id: "ad7" })).status, 403);
  const res = await call(f.db, { kind: "episode", id: "ad", ad_unlocked: true }, "Bearer good", CLAIMS_ON);
  assertEquals(res.status, 200);
  // The app sends ad_unlocked for every part it unlocked locally; those already
  // recorded play without another claim.
  assertEquals(
    (await call(f.db, { kind: "episode", id: "ad7", ad_unlocked: true }, "Bearer good", CLAIMS_ON)).status,
    200,
  );
  assertEquals(f.hits["ad_claim"], 1);

  const one = fakeDb();
  const env1 = envOf({ ...ENV_VARS, ADMOB_SSV_REQUIRED: "false", AD_UNLOCK_EPISODES: "1" });
  assertEquals(
    (await call(one.db, { kind: "episode", id: "ad", ad_completed: true }, "Bearer good", env1)).status,
    200,
  );
  assertEquals(one.unlocks, ["ad"]);
});

Deno.test("ad batch: next 'ad' parts that are out, in order, tapped one first", () => {
  const now = NOW;
  const tapped = SERIES[0];
  assertEquals(adUnlockBatch(tapped, SERIES, 3, now), ["ad", "ad7", "ad8"]);
  assertEquals(adUnlockBatch(tapped, SERIES, 1, now), ["ad"]);
  // Premium part 10 and unreleased 11 are never included.
  assertEquals(adUnlockBatch(tapped, SERIES, 10, now), ["ad", "ad7", "ad8", "ad9"]);
  assertEquals(adUnlockBatch(SERIES[4], SERIES, 3, now), ["ad9"], "last 'ad' part");
  // Order comes from episode_number, not from the list order.
  assertEquals(adUnlockBatch(tapped, [...SERIES].reverse(), 3, now), ["ad", "ad7", "ad8"]);
  // Unpublished parts are skipped.
  const pending = SERIES.map((e) => e.id === "ad7" ? { ...e, status: "pending_review" } : e);
  assertEquals(adUnlockBatch(tapped, pending, 3, now), ["ad", "ad8", "ad9"]);
  // Parts with no video yet are not in the catalog, so the app skips them too.
  const noVideo = SERIES.map((e) => e.id === "ad7" ? { ...e, media_path: null, video_url: "" } : e);
  assertEquals(adUnlockBatch(tapped, noVideo, 3, now), ["ad", "ad8", "ad9"]);
  const legacy = SERIES.map((e) => e.id === "ad7" ? { ...e, media_path: null, video_url: "https://cdn/x.mp4" } : e);
  assertEquals(adUnlockBatch(tapped, legacy, 3, now), ["ad", "ad7", "ad8"]);
});

Deno.test("ad batch: AD_UNLOCK_EPISODES (default 3, bad values fall back, capped)", async () => {
  const { adUnlockCount } = await import("../_shared/ad_unlocks.ts");
  assertEquals(adUnlockCount(envOf({})), 3);
  assertEquals(adUnlockCount(envOf({ AD_UNLOCK_EPISODES: "5" })), 5);
  assertEquals(adUnlockCount(envOf({ AD_UNLOCK_EPISODES: "0" })), 3);
  assertEquals(adUnlockCount(envOf({ AD_UNLOCK_EPISODES: "abc" })), 3);
  assertEquals(adUnlockCount(envOf({ AD_UNLOCK_EPISODES: "1000" })), 50);
});

Deno.test("video-token: premium episode + watermark; offline needs premium", async () => {
  assertEquals((await call(fakeDb().db, { kind: "episode", id: "prem" })).status, 403);
  const db = fakeDb({ premiumUntil: "2027-01-01T00:00:00Z" }).db;
  const res = await call(db, { kind: "episode", id: "prem", offline: true });
  assertEquals(res.status, 200);
  const j = await res.json();
  assertEquals(j.watermark, true);
  assertEquals(j.expires_in, 24 * 3600);
  const p = await verifyToken(
    SECRET,
    new URL(j.url).searchParams.get("t")!,
    "/v/prem/b2/480p/index.m3u8",
    NOW_S + 86400 - 60,
  );
  assertEquals(p?.o, 1);
  assertEquals(p?.w, 1);
  // Default: free viewers may download what they may watch (5 slots in the app).
  assertEquals((await call(fakeDb().db, { kind: "episode", id: "free", offline: true })).status, 200);
  assertEquals((await call(fakeDb().db, { kind: "episode", id: "prem", offline: true })).status, 403);
  const premOnly = envOf({ ...ENV_VARS, OFFLINE_REQUIRES_PREMIUM: "true" });
  const r2 = await call(fakeDb().db, { kind: "episode", id: "free", offline: true }, "Bearer good", premOnly);
  assertEquals(r2.status, 403);
  assertEquals((await r2.json()).reason, "offline_needs_premium");
});

Deno.test("video-token: exclusive series needs Premium, even with an ad claim or SSV unlock", async () => {
  for (const id of ["exFree", "exAd"]) {
    // Plain request, recorded SSV unlock, and an accepted-mode client claim: all refused.
    for (
      const [o, body, env] of [
        [{}, { kind: "episode", id }, ENV],
        [{ unlocked: true }, { kind: "episode", id }, ENV],
        [{}, { kind: "episode", id, ad_completed: true }, CLAIMS_ON],
        [{}, { kind: "episode", id, ad_unlocked: true, offline: true }, CLAIMS_ON],
      ] as const
    ) {
      const f = fakeDb(o);
      const res = await call(f.db, body, "Bearer good", env);
      assertEquals(res.status, 403, id);
      assertEquals(await res.json(), { error: "locked", reason: "needs_premium" });
      assertEquals(f.unlocks, [], "no ad unlock recorded");
      assertEquals(f.hits["ad_claim"], undefined, "no ad claim spent");
    }
    const ok = await call(fakeDb({ premiumUntil: "2027-01-01T00:00:00Z" }).db, { kind: "episode", id });
    assertEquals(ok.status, 200);
    assertEquals((await ok.json()).watermark, true);
    assertEquals((await call(fakeDb({ admin: true }).db, { kind: "episode", id })).status, 200);
  }
});

Deno.test("video-token: legacy rows return the public video_url; shorts work; admin previews", async () => {
  const j = await (await call(fakeDb().db, { kind: "episode", id: "legacy" })).json();
  assertEquals(j.url, "https://x/y.mp4");
  assertEquals(j.protected, false);
  const s = await (await call(fakeDb().db, { kind: "short", id: "sh" })).json();
  assert(s.url.startsWith("https://media.kahani.app/s/sh/v1/master.m3u8?t="));
  assertEquals((await call(fakeDb({ admin: true }).db, { kind: "episode", id: "pending" })).status, 200);
});

Deno.test("video-token: hidden series is invisible except to admins", async () => {
  assertEquals((await call(fakeDb().db, { kind: "episode", id: "hiddenEp" })).status, 404);
  assertEquals((await call(fakeDb({ admin: true }).db, { kind: "episode", id: "hiddenEp" })).status, 200);
});

Deno.test("video-token: not out yet is 404 for everyone, Premium included (no early access)", async () => {
  const premiumUntil = new Date(NOW.getTime() + 30 * 86400_000).toISOString();
  assertEquals((await call(fakeDb().db, { kind: "episode", id: "soon" })).status, 404);
  assertEquals((await call(fakeDb({ premiumUntil }).db, { kind: "episode", id: "soon" })).status, 404);
  assertEquals((await call(fakeDb({ admin: true }).db, { kind: "episode", id: "soon" })).status, 200, "admin preview");
});

Deno.test("video-token: Auth outage is 503 + Retry-After, not 401", async () => {
  const res = await call(fakeDb({ authDown: true }).db, { kind: "episode", id: "free" });
  assertEquals(res.status, 503);
  assertEquals(res.headers.get("retry-after"), "5");
});

Deno.test("video-token: shorts have their own, larger hourly bucket", async () => {
  const f = fakeDb();
  f.hits["video_token"] = 300; // episodes used up
  assertEquals((await call(f.db, { kind: "episode", id: "free" })).status, 429);
  assertEquals((await call(f.db, { kind: "short", id: "sh" })).status, 200);
  assertEquals(f.hits["video_token_short"], 1);
});

Deno.test("video-token: rate limit and misconfiguration", async () => {
  const limited = await call(fakeDb({ limit: 0 }).db, { kind: "episode", id: "free" });
  assertEquals(limited.status, 429);
  assert(Number(limited.headers.get("retry-after")) > 0);
  const res = await call(fakeDb().db, { kind: "episode", id: "free" }, "Bearer good", envOf({}));
  assertEquals(res.status, 500);
});

Deno.test("video-token: CORS preflight", async () => {
  const h = createVideoTokenHandler({ db: fakeDb().db, env: envOf({ ALLOWED_ORIGINS: "https://admin.kahani.app" }) });
  const ok = await h(
    new Request("https://fn/", { method: "OPTIONS", headers: { origin: "https://admin.kahani.app" } }),
  );
  assertEquals(ok.status, 204);
  assertEquals(ok.headers.get("access-control-allow-origin"), "https://admin.kahani.app");
  const bad = await h(new Request("https://fn/", { method: "OPTIONS", headers: { origin: "https://evil.example" } }));
  assertEquals(bad.headers.get("access-control-allow-origin"), null);
});

Deno.test("video-token db: Supabase REST queries", async () => {
  const { rest, calls } = fakeRest((c) => {
    if (c.path === "/rest/v1/episodes" && c.query.includes("select=id,series_id,episode_number")) {
      return [{ id: "ad", series_id: "s1", episode_number: 5 }];
    }
    if (c.path === "/rest/v1/episodes" && c.query.includes("series_id=eq.s1")) {
      return [
        {
          id: "ad7",
          episode_number: 7,
          access: "ad",
          status: "published",
          publish_at: ago(5),
          media_path: "v/a/1/m.m3u8",
        },
      ];
    }
    if (c.path === "/rest/v1/episodes") {
      return [{ ...ROWS.prem, series: { app_only: true, hidden: false, exclusive: true } }];
    }
    if (c.path === "/rest/v1/rpc/hit_rate_limit") return true;
    if (c.path === "/rest/v1/entitlements") return [{ premium_until: "2027-01-01T00:00:00Z" }];
    return [];
  });
  const db = supabaseVideoTokenDb(rest);
  assertEquals((await db.getUser("jwt-viewer"))?.id, USERS["jwt-viewer"].id);
  assertEquals(await db.getUser("nope"), null);
  const row = await db.getRow("episode", "prem");
  assertEquals(row?.app_only, true);
  assertEquals(row?.series_hidden, false);
  assertEquals(row?.exclusive, true);
  assert(calls.at(-1)!.query.includes("series(app_only,hidden,exclusive)"));
  assertEquals(await db.premiumUntil("u"), "2027-01-01T00:00:00Z");
  assertEquals(await db.rateLimit("u", "video_token", 3600, 300), true);
  assertEquals(calls.at(-1)!.body, { p_user: "u", p_bucket: "video_token", p_window_seconds: 3600, p_max: 300 });
  assertEquals(await db.addAdUnlocks("u", "ad", "client", 3, NOW), ["ad", "ad7"]);
  const next = calls.at(-2)!;
  assert(next.query.includes("series_id=eq.s1&episode_number=gt.5&access=eq.ad&status=eq.published"), next.query);
  assert(next.query.includes(`publish_at=lte.${NOW.toISOString()}&order=episode_number.asc&limit=2`), next.query);
  assert(next.query.includes("&or=(media_path.like._*,video_url.like._*)"), next.query);
  assertEquals(calls.at(-1)!.prefer, "return=minimal,resolution=ignore-duplicates");
  assert(calls.at(-1)!.query.includes("on_conflict=user_id,episode_id"));
  assertEquals(calls.at(-1)!.body, [
    { user_id: "u", episode_id: "ad", source: "client" },
    { user_id: "u", episode_id: "ad7", source: "client" },
  ]);
  assertEquals(await db.isAdmin("00000000-0000-0000-0000-000000000002"), true);
});

Deno.test("rest.getUser: 401 -> null, 5xx/429/network -> AuthUnavailableError", async () => {
  const { Rest } = await import("../_shared/rest.ts");
  const mk = (r: () => Promise<Response>) => new Rest("https://p.supabase.co", "k", r as unknown as typeof fetch);
  assertEquals(await mk(() => Promise.resolve(new Response("{}", { status: 401 }))).getUser("x"), null);
  for (const status of [500, 503, 429]) {
    let threw = false;
    try {
      await mk(() => Promise.resolve(new Response("", { status }))).getUser("x");
    } catch (e) {
      threw = e instanceof AuthUnavailableError;
    }
    assert(threw, `status ${status}`);
  }
  let netThrew = false;
  try {
    await mk(() => Promise.reject(new TypeError("net"))).getUser("x");
  } catch (e) {
    netThrew = e instanceof AuthUnavailableError;
  }
  assert(netThrew, "network error");
});

Deno.test("video-token: rate limit + lookups run as one parallel round", async () => {
  const started: string[] = [];
  let release!: () => void;
  const gate = new Promise<void>((r) => release = r);
  const base = fakeDb({ unlocked: true }).db;
  const wrap = <A extends unknown[], R>(name: string, f: (...a: A) => Promise<R>) => async (...a: A) => {
    started.push(name);
    await gate;
    return f(...a);
  };
  const db: VideoTokenDb = {
    ...base,
    rateLimit: wrap("rateLimit", base.rateLimit),
    getRow: wrap("getRow", base.getRow),
    isAdmin: wrap("isAdmin", base.isAdmin),
    premiumUntil: wrap("premiumUntil", base.premiumUntil),
    hasAdUnlock: wrap("hasAdUnlock", base.hasAdUnlock),
  };
  const pending = call(db, { kind: "episode", id: "ad" });
  await new Promise((r) => setTimeout(r, 0));
  assertEquals(started.sort(), ["getRow", "hasAdUnlock", "isAdmin", "premiumUntil", "rateLimit"]);
  release();
  assertEquals((await pending).status, 200, "unlocked 'ad' part plays");

  // Shorts never look up ad unlocks; an unlock row does not open a free/Premium decision.
  started.length = 0;
  assertEquals((await call(db, { kind: "short", id: "sh" })).status, 200);
  assert(!started.includes("hasAdUnlock"));
  assertEquals((await call(db, { kind: "episode", id: "prem" })).status, 403);
  assertEquals((await call(db, { kind: "episode", id: "exAd" })).status, 403, "exclusive: unlock ignored");
});

Deno.test("video-token: rate limited wins even when a lookup fails", async () => {
  const d = fakeDb({ limit: 0 });
  const db: VideoTokenDb = { ...d.db, getRow: () => Promise.reject(new Error("db down")) };
  const res = await call(db, { kind: "episode", id: "free" });
  assertEquals(res.status, 429);
  assert(res.headers.get("retry-after"));
  // not rate limited: the failed lookup is a 500, as before
  const ok = fakeDb();
  assertEquals(
    (await call({ ...ok.db, getRow: () => Promise.reject(new Error("x")) }, { kind: "episode", id: "free" })).status,
    500,
  );
});

Deno.test("video-token: once limited, repeats cost no database query until the hour ends", async () => {
  let clock = NOW;
  const d = fakeDb({ limit: 0 });
  const calls: string[] = [];
  const db: VideoTokenDb = {
    ...d.db,
    rateLimit: (...a) => (calls.push("rateLimit"), d.db.rateLimit(...a)),
    getRow: (...a) => (calls.push("getRow"), d.db.getRow(...a)),
    isAdmin: (...a) => (calls.push("isAdmin"), d.db.isAdmin(...a)),
    premiumUntil: (...a) => (calls.push("premiumUntil"), d.db.premiumUntil(...a)),
    hasAdUnlock: (...a) => (calls.push("hasAdUnlock"), d.db.hasAdUnlock(...a)),
  };
  const h = createVideoTokenHandler({ db, env: ENV, now: () => clock });
  const req = (kind = "episode") =>
    h(
      new Request("https://fn/video-token", {
        method: "POST",
        headers: { authorization: "Bearer good", "content-type": "application/json" },
        body: JSON.stringify({ kind, id: kind === "short" ? "sh" : "free" }),
      }),
    );
  assertEquals((await req()).status, 429);
  const first = calls.length;
  const again = await req();
  assertEquals(again.status, 429);
  assert(Number(again.headers.get("retry-after")) >= 1);
  assertEquals(calls.length, first, "no query for a known-limited user");
  // another bucket is checked normally
  await req("short");
  assert(calls.length > first);
  // the hour window ended: asked again
  const n = calls.length;
  clock = new Date(NOW.getTime() + 3600_000);
  await req();
  assert(calls.slice(n).includes("rateLimit"));
});

// ---------------------------------------------------------------- Shorts batch

Deno.test("video-token batch: one call signs every playable short, same scope rules as one by one", async () => {
  const f = fakeDb();
  const ids = ["sh", "sh2", "shLegacy", "shPending", "shSoon", "shHidden", "shNoVideo", "nope"];
  const res = await call(f.db, { kind: "short", ids });
  assertEquals(res.status, 200);
  const j = await res.json();
  assertEquals(j.kind, "short");
  assertEquals(j.items.map((i: { id: string }) => i.id), ["sh", "sh2", "shLegacy"]);
  assertEquals(j.missing, ["shPending", "shSoon", "shHidden", "shNoVideo", "nope"]);
  assertEquals(f.queries, { single: 0, batch: [ids] }, "one query for all rows");
  for (const id of ["sh", "sh2"]) {
    const item = j.items.find((i: { id: string }) => i.id === id);
    assertEquals([item.kind, item.protected, item.watermark, item.offline], ["short", true, false, false]);
    assertEquals(item.expires_in, 4 * 3600);
    assertEquals(item.expires_at, new Date((NOW_S + 4 * 3600) * 1000).toISOString());
    const url = new URL(item.url);
    assertEquals(url.origin + url.pathname, `https://media.kahani.app/s/${id}/v1/master.m3u8`);
    const p = await verifyToken(SECRET, url.searchParams.get("t")!, `/s/${id}/v1/480p/seg_00001.ts`, NOW_S + 60);
    assertEquals([p?.u, p?.w, p?.o], ["u-1", 0, undefined]);
    // a token is good for its own short only
    const other = id === "sh" ? "sh2" : "sh";
    assertEquals(await verifyToken(SECRET, url.searchParams.get("t")!, `/s/${other}/v1/master.m3u8`, NOW_S + 60), null);
  }
  const legacy = j.items.find((i: { id: string }) => i.id === "shLegacy");
  assertEquals([legacy.url, legacy.protected, legacy.expires_at], ["https://x/s.mp4", false, null]);
});

Deno.test("video-token batch: the same answer as the single-id request for each short", async () => {
  const batch = await (await call(fakeDb().db, { kind: "short", ids: ["sh", "sh2"] })).json();
  for (const item of batch.items) {
    const single = await (await call(fakeDb().db, { kind: "short", id: item.id })).json();
    assertEquals(single, item);
  }
  // the single-id request (older apps) still works and is not a batch
  const f = fakeDb();
  const one = await call(f.db, { kind: "short", id: "sh" });
  assertEquals(one.status, 200);
  assertEquals("items" in await one.json(), false);
  assertEquals(f.queries.batch.length, 0);
});

Deno.test("video-token batch: admins get pending / scheduled / hidden shorts too (preview)", async () => {
  const j = await (await call(fakeDb({ admin: true }).db, {
    kind: "short",
    ids: ["shPending", "shSoon", "shHidden", "nope"],
  })).json();
  assertEquals(j.items.map((i: { id: string }) => i.id), ["shPending", "shSoon", "shHidden"]);
  assertEquals(j.missing, ["nope"]);
});

Deno.test("video-token batch: counts every id against the Shorts hourly limit", async () => {
  const f = fakeDb();
  const ten = ["sh", "sh2", "shLegacy", "a1", "a2", "a3", "a4", "a5", "a6", "a7"];
  assertEquals((await call(f.db, { kind: "short", ids: ten })).status, 200);
  assertEquals(f.hits.video_token_short, 10);
  assertEquals((await call(f.db, { kind: "short", id: "sh" })).status, 200);
  assertEquals(f.hits.video_token_short, 11, "singles and batches share the bucket");
  assertEquals(f.hits.video_token ?? 0, 0, "episodes keep their own budget");
  // duplicates are signed and counted once
  await call(f.db, { kind: "short", ids: ["sh", "sh", "sh2"] });
  assertEquals(f.hits.video_token_short, 13);

  const tight = fakeDb({ limit: 15 });
  const env = envOf({ ...ENV_VARS, SHORT_TOKEN_PER_HOUR: "15" });
  const h = createVideoTokenHandler({ db: tight.db, env, now: () => NOW });
  const post = (body: unknown) =>
    h(
      new Request("https://fn/video-token", {
        method: "POST",
        headers: { authorization: "Bearer good" },
        body: JSON.stringify(body),
      }),
    );
  assertEquals((await post({ kind: "short", ids: ten })).status, 200);
  const limited = await post({ kind: "short", ids: ten });
  assertEquals(limited.status, 429, "10 + 10 > 15");
  assert(Number(limited.headers.get("retry-after")) > 0);
  assertEquals(tight.queries.batch.length, 2, "rows were read in parallel, then dropped");
  // the instance remembers: a repeat costs no database work at all
  const before = tight.hits.video_token_short;
  assertEquals((await post({ kind: "short", ids: ["sh"] })).status, 429);
  assertEquals((await post({ kind: "short", id: "sh" })).status, 429);
  assertEquals(tight.hits.video_token_short, before);
});

Deno.test("video-token batch: payload limits and what may not be batched", async () => {
  const f = fakeDb();
  const eleven = Array.from({ length: 11 }, (_, i) => `s${i}`);
  const bad = async (body: unknown, detail: RegExp) => {
    const res = await call(f.db, body);
    assertEquals(res.status, 400, JSON.stringify(body).slice(0, 80));
    assert(detail.test((await res.json()).detail), "detail");
  };
  await bad({ kind: "short", ids: eleven }, /1-10/);
  await bad({ kind: "short", ids: [] }, /1-10/);
  await bad({ kind: "short", ids: "sh" }, /1-10/);
  await bad({ kind: "short", ids: ["sh", "../x"] }, /1-10/);
  await bad({ kind: "short", ids: ["sh", 7] }, /1-10/);
  await bad({ kind: "short", ids: ["x".repeat(121)] }, /1-10/);
  await bad({ ids: ["sh"] }, /playback only/);
  await bad({ kind: "short", ids: ["sh"], offline: true }, /playback only/);
  assertEquals(f.queries.batch.length, 0);
  assertEquals(f.hits.video_token_short ?? 0, 0, "refused requests cost no rate-limit hits");

  // body cap: 413 before parsing
  const big = await call(f.db, { kind: "short", ids: ["sh"], pad: "x".repeat(9000) });
  assertEquals(big.status, 413);
  assertEquals((await call(f.db, null)).status, 400);
  assertEquals((await call(f.db, [1, 2])).status, 400);
  // ten ids of the longest allowed length still fit comfortably
  const longest = Array.from({ length: 10 }, (_, i) => `${i}`.padEnd(120, "x"));
  assertEquals((await call(f.db, { kind: "short", ids: longest })).status, 200);
});

Deno.test("video-token batch: unauthorized, auth down, misconfigured", async () => {
  assertEquals((await call(fakeDb().db, { kind: "short", ids: ["sh"] }, "")).status, 401);
  assertEquals((await call(fakeDb().db, { kind: "short", ids: ["sh"] }, "Bearer bad")).status, 401);
  assertEquals((await call(fakeDb({ authDown: true }).db, { kind: "short", ids: ["sh"] })).status, 503);
  const res = await call(fakeDb().db, { kind: "short", ids: ["sh"] }, "Bearer good", envOf({}));
  assertEquals(res.status, 500);
  assertEquals((await res.json()).error, "server_misconfigured");
  // only legacy rows: no secret needed
  assertEquals((await call(fakeDb().db, { kind: "short", ids: ["shLegacy"] }, "Bearer good", envOf({}))).status, 200);
});

Deno.test("video-token batch db: one PostgREST query and a weighted rate limit", async () => {
  let fnMissing = false;
  const { rest, calls } = fakeRest((c) => {
    if (c.path === "/rest/v1/shorts") return [{ ...ROWS.sh, series: { hidden: false } }, { ...ROWS.sh2, series: null }];
    if (c.path === "/rest/v1/rpc/hit_rate_limit_n" && fnMissing) {
      return Response.json({ code: "PGRST202", message: "Could not find the function" }, { status: 404 });
    }
    if (c.path.startsWith("/rest/v1/rpc/")) return true as unknown as [];
    return [];
  });
  const db = supabaseVideoTokenDb(rest);
  const rows = await db.getRows("short", ["sh", "sh2"]);
  assertEquals(rows.map((r) => [r.id, r.series_hidden]), [["sh", false], ["sh2", false]]);
  const q = calls.find((c) => c.path === "/rest/v1/shorts")!.query;
  assert(q.includes("id=in.(sh,sh2)") && q.includes("series(hidden)"), q);
  assertEquals(await db.getRows("short", []), []);

  assertEquals(await db.rateLimit("u-1", "video_token_short", 3600, 1500, 10), true);
  const n = calls.find((c) => c.path === "/rest/v1/rpc/hit_rate_limit_n")!;
  assertEquals(n.body, {
    p_user: "u-1",
    p_bucket: "video_token_short",
    p_window_seconds: 3600,
    p_max: 1500,
    p_hits: 10,
  });
  await db.rateLimit("u-1", "video_token", 3600, 300);
  assertEquals(calls.at(-1)!.path, "/rest/v1/rpc/hit_rate_limit", "weight 1 uses the old function");

  // schema.sql not re-run yet: the batch still works (counted once) instead of failing
  fnMissing = true;
  assertEquals(await db.rateLimit("u-1", "video_token_short", 3600, 1500, 10), true);
  assertEquals(calls.at(-1)!.path, "/rest/v1/rpc/hit_rate_limit");
});

// ---------------------------------------------------------------- Episode batch (prefetch before a tap)

Deno.test("video-token episode batch: signs what plays, denied / missing ids listed, same rules as one by one", async () => {
  const f = fakeDb();
  const ids = ["free", "ad", "prem", "legacy", "pending", "soon", "hiddenEp", "exFree", "nope"];
  const res = await call(f.db, { kind: "episode", ids });
  assertEquals(res.status, 200);
  const j = await res.json();
  assertEquals(j.kind, "episode");
  assertEquals(j.items.map((i: { id: string }) => i.id), ["free", "legacy"]);
  assertEquals(j.denied, [
    { id: "ad", reason: "needs_ad" },
    { id: "prem", reason: "needs_premium" },
    { id: "exFree", reason: "needs_premium" },
  ]);
  assertEquals(j.missing, ["pending", "soon", "hiddenEp", "nope"]);
  assertEquals(f.queries, { single: 0, batch: [ids] }, "one query for all rows");
  assertEquals(f.unlocks, [], "a batch never unlocks anything");
  // each signed item is exactly what the single request answers
  const single = await (await call(fakeDb().db, { kind: "episode", id: "free" })).json();
  assertEquals(j.items[0], { ...single, offline: false });
  const t = new URL(j.items[0].url).searchParams.get("t")!;
  assert(await verifyToken(SECRET, t, "/k/free/a1/key.bin", NOW_S + 60));
  assertEquals(await verifyToken(SECRET, t, "/v/ad/a1/master.m3u8", NOW_S + 60), null);
});

Deno.test("video-token episode batch: Premium, recorded ad unlocks and admins open parts per id", async () => {
  const prem =
    await (await call(fakeDb({ premiumUntil: ago(-24) }).db, { kind: "episode", ids: ["prem", "ad", "exAd"] }))
      .json();
  assertEquals(prem.items.map((i: { id: string; watermark: boolean }) => [i.id, i.watermark]), [
    ["prem", true],
    ["ad", false],
    ["exAd", true],
  ]);
  assertEquals(prem.denied, []);

  // an ad unlock opens its 'ad' part, never an exclusive series' part
  const f = fakeDb();
  const unlockedDb: VideoTokenDb = {
    ...f.db,
    adUnlockedIds: (_u, ids) => Promise.resolve(new Set(ids.filter((id) => id === "ad" || id === "exAd"))),
  };
  const u = await (await call(unlockedDb, { kind: "episode", ids: ["ad", "ad7", "exAd"] })).json();
  assertEquals(u.items.map((i: { id: string }) => i.id), ["ad"]);
  assertEquals(u.denied, [{ id: "ad7", reason: "needs_ad" }, { id: "exAd", reason: "needs_premium" }]);
  // without adUnlockedIds, per-id hasAdUnlock is used
  const g = await (await call(fakeDb({ unlocked: true }).db, { kind: "episode", ids: ["ad", "exAd"] })).json();
  assertEquals(g.items.map((i: { id: string }) => i.id), ["ad"]);

  const admin = await (await call(fakeDb({ admin: true }).db, { kind: "episode", ids: ["pending", "prem", "nope"] }))
    .json();
  assertEquals(admin.items.map((i: { id: string }) => i.id), ["pending", "prem"]);
  assertEquals(admin.missing, ["nope"]);
});

Deno.test("video-token episode batch: one rate-limit hit per batch, shared with single taps", async () => {
  const f = fakeDb();
  const thirty = Array.from({ length: 30 }, (_, i) => i === 0 ? "free" : `e${i}`);
  assertEquals((await call(f.db, { kind: "episode", ids: thirty })).status, 200);
  assertEquals(f.hits.video_token, 1, "30 ids = one hit");
  assertEquals((await call(f.db, { kind: "episode", id: "free" })).status, 200);
  assertEquals(f.hits.video_token, 2);
  assertEquals(f.hits.video_token_short ?? 0, 0);

  const tight = fakeDb({ limit: 1 });
  assertEquals((await call(tight.db, { kind: "episode", ids: ["free"] })).status, 200);
  const limited = await call(tight.db, { kind: "episode", ids: ["free"] });
  assertEquals(limited.status, 429);
  assert(Number(limited.headers.get("retry-after")) > 0);
});

Deno.test("video-token episode batch: every id counts against the prefetch limit, taps still work", async () => {
  const f = fakeDb();
  const thirty = Array.from({ length: 30 }, (_, i) => i === 0 ? "free" : `e${i}`);
  assertEquals((await call(f.db, { kind: "episode", ids: thirty })).status, 200);
  assertEquals(f.hits.video_token_prefetch, 30);

  const env = envOf({ ...ENV_VARS, EPISODE_PREFETCH_IDS_PER_HOUR: "40" });
  const g = fakeDb();
  assertEquals((await call(g.db, { kind: "episode", ids: thirty }, "Bearer good", env)).status, 200);
  const limited = await call(g.db, { kind: "episode", ids: thirty }, "Bearer good", env);
  assertEquals(limited.status, 429);
  assert(Number(limited.headers.get("retry-after")) > 0);
  // A refused prefetch never blocks a tap (its own bucket).
  assertEquals((await call(g.db, { kind: "episode", id: "free" }, "Bearer good", env)).status, 200);
});

Deno.test("video-token: offline tokens are capped per day on the server; admins exempt", async () => {
  const env = envOf({ ...ENV_VARS, OFFLINE_PER_DAY: "2" });
  const f = fakeDb();
  for (let i = 0; i < 2; i++) {
    assertEquals((await call(f.db, { kind: "episode", id: "free", offline: true }, "Bearer good", env)).status, 200);
  }
  const limited = await call(f.db, { kind: "episode", id: "free", offline: true }, "Bearer good", env);
  assertEquals(limited.status, 429);
  assertEquals((await limited.json()).reason, "offline_per_day");
  assert(Number(limited.headers.get("retry-after")) > 0);
  // Streaming is not affected by the download cap.
  assertEquals((await call(f.db, { kind: "episode", id: "free" }, "Bearer good", env)).status, 200);
  // Refused (locked) downloads do not use the allowance.
  const g = fakeDb();
  assertEquals((await call(g.db, { kind: "episode", id: "prem", offline: true }, "Bearer good", env)).status, 403);
  assertEquals(g.hits.video_token_offline ?? 0, 0);
  const admin = fakeDb({ admin: true });
  for (let i = 0; i < 3; i++) {
    assertEquals(
      (await call(admin.db, { kind: "episode", id: "free", offline: true }, "Bearer good", env)).status,
      200,
    );
  }
  assertEquals(admin.hits.video_token_offline ?? 0, 0);
});

Deno.test("video-token episode batch: payload limits, no offline, no claims", async () => {
  const f = fakeDb();
  const bad = async (body: unknown, detail: RegExp) => {
    const res = await call(f.db, body);
    assertEquals(res.status, 400, JSON.stringify(body).slice(0, 80));
    assert(detail.test((await res.json()).detail), "detail");
  };
  await bad({ kind: "episode", ids: Array.from({ length: 31 }, (_, i) => `e${i}`) }, /1-30 episode/);
  await bad({ kind: "episode", ids: [] }, /1-30/);
  await bad({ kind: "episode", ids: ["free", "../x"] }, /1-30/);
  await bad({ kind: "episode", ids: ["free"], offline: true }, /playback only/);
  await bad({ kind: "episode", ids: ["ad"], ad_completed: true }, /playback only/);
  await bad({ kind: "episode", ids: ["ad"], ad_unlocked: true }, /playback only/);
  await bad({ kind: "episode", ids: ["ad"], no_fill: true }, /playback only/);
  await bad({ kind: "episode", ids: ["prem"], refresh_premium: true }, /playback only/);
  await bad({ kind: "movie", ids: ["free"] }, /playback only/);
  assertEquals(f.queries.batch.length, 0);
  assertEquals(f.hits.video_token ?? 0, 0, "refused requests cost no rate-limit hits");
  // duplicates count once; 30 of the longest ids fit in the body cap
  const longest = Array.from({ length: 30 }, (_, i) => `${i}`.padEnd(120, "x"));
  assertEquals((await call(f.db, { kind: "episode", ids: [...longest, longest[0]] })).status, 200);
  assertEquals((await call(fakeDb().db, { kind: "episode", ids: ["free"] }, "Bearer bad")).status, 401);
  assertEquals((await call(fakeDb({ authDown: true }).db, { kind: "episode", ids: ["free"] })).status, 503);
});

Deno.test("video-token db: ad unlocks of a batch in one query; local token check before Auth", async () => {
  const { rest, calls } = fakeRest((c) => {
    if (c.path === "/rest/v1/ad_unlocks") return [{ episode_id: "a" }];
    return [];
  });
  let local: "user" | "bad" | "unsure" = "user";
  const db = supabaseVideoTokenDb(rest, (jwt) =>
    Promise.resolve(
      local === "user" ? { id: `local-${jwt}` } : local === "bad" ? null : undefined,
    ));
  const ids = await db.adUnlockedIds!("u-1", ["a", "b"]);
  assertEquals([...ids], ["a"]);
  const q = calls.find((c) => c.path === "/rest/v1/ad_unlocks")!.query;
  assert(q.includes("user_id=eq.u-1") && q.includes("episode_id=in.(a,b)"), q);
  assertEquals([...await db.adUnlockedIds!("u-1", [])], []);

  const before = calls.length;
  assertEquals((await db.getUser("jwt-viewer"))?.id, "local-jwt-viewer");
  assertEquals(calls.length, before, "no Auth round trip");
  local = "bad";
  assertEquals(await db.getUser("jwt-viewer"), null, "a definite no stays a no");
  assertEquals(calls.length, before);
  local = "unsure";
  assertEquals((await db.getUser("jwt-viewer"))?.id, USERS["jwt-viewer"].id, "can't tell: Auth decides");
  assertEquals(calls.at(-1)!.path, "/auth/v1/user");
  assertEquals((await db.fullUser!("jwt-admin"))?.id, USERS["jwt-admin"].id);
});

Deno.test("video-token: account-age wait asks Auth for created_at when the token alone was checked", async () => {
  const waitEnv = envOf({ ...ENV_VARS, ADMOB_SSV_REQUIRED: "false", AD_CLAIM_MIN_ACCOUNT_AGE_SEC: "600" });
  const mk = (fullCreated: string | null) => {
    const f = fakeDb();
    let asked = 0;
    const db: VideoTokenDb = {
      ...f.db,
      getUser: (jwt) => Promise.resolve(jwt === "good" ? { id: "u-1" } : null), // local check: no created_at
      fullUser: () => {
        asked++;
        return Promise.resolve(fullCreated === null ? null : { id: "u-1", created_at: fullCreated });
      },
    };
    return { db, f, asked: () => asked };
  };
  const old = mk(ago(24));
  assertEquals(
    (await call(old.db, { kind: "episode", id: "ad", ad_completed: true }, "Bearer good", waitEnv)).status,
    200,
  );
  assertEquals(old.asked(), 1);
  const young = mk(new Date(NOW.getTime() - 60_000).toISOString());
  assertEquals(
    (await call(young.db, { kind: "episode", id: "ad", ad_completed: true }, "Bearer good", waitEnv)).status,
    403,
  );
  const unknown = mk(null);
  assertEquals(
    (await call(unknown.db, { kind: "episode", id: "ad", ad_completed: true }, "Bearer good", waitEnv)).status,
    403,
  );
  // no wait configured: Auth is never asked
  const none = mk(ago(24));
  assertEquals(
    (await call(none.db, { kind: "episode", id: "ad", ad_completed: true }, "Bearer good", CLAIMS_ON)).status,
    200,
  );
  assertEquals(none.asked(), 0);
});

// ---------------------------------------------------------------- Premium straight from RevenueCat

const RC_ENV = { ...ENV_VARS, REVENUECAT_SECRET_API_KEY: "sk_test" };
const inDays = (d: number) => new Date(NOW.getTime() + d * 86400_000).toISOString();

/** Fake RevenueCat API: GET /subscribers answers `body` (or `status`). */
function fakeRcApi(body: unknown, status = 200) {
  const urls: string[] = [];
  const f: typeof fetch = (input, init) => {
    urls.push(`${init?.method ?? "GET"} ${String(input)} ${new Headers(init?.headers).get("authorization")}`);
    return Promise.resolve(new Response(JSON.stringify(body), { status }));
  };
  return { f, urls };
}

const rcBody = (expires: string | null, sandbox = false, extra: Record<string, unknown> = {}) => ({
  subscriber: {
    entitlements: { premium: { expires_date: expires, product_identifier: "kahani_monthly", ...extra } },
    subscriptions: { kahani_monthly: { is_sandbox: sandbox, store: "app_store" } },
  },
});

function rcHandler(db: VideoTokenDb, env: Record<string, string>, f: typeof fetch) {
  const h = createVideoTokenHandler({ db, env: envOf(env), now: () => NOW, fetchFn: f });
  return (body: unknown) =>
    h(
      new Request("https://fn/video-token", {
        method: "POST",
        headers: { authorization: "Bearer good", "content-type": "application/json" },
        body: JSON.stringify(body),
      }),
    );
}

Deno.test("premiumFromSubscriber: running, lifetime, grace period, expired, sandbox", () => {
  assertEquals(premiumFromSubscriber(rcBody(inDays(30)), "premium", NOW, false), {
    until: inDays(30),
    product_id: "kahani_monthly",
    store: "app_store",
    sandbox: false,
  });
  assertEquals(premiumFromSubscriber(rcBody(null), "premium", NOW, false)?.until, LIFETIME);
  assertEquals(premiumFromSubscriber(rcBody(inDays(-1)), "premium", NOW, false), null);
  assertEquals(
    premiumFromSubscriber(rcBody(inDays(-1), false, { grace_period_expires_date: inDays(2) }), "premium", NOW, false)
      ?.until,
    inDays(2),
  );
  assertEquals(premiumFromSubscriber(rcBody(inDays(30), true), "premium", NOW, false), null);
  assertEquals(premiumFromSubscriber(rcBody(inDays(30), true), "premium", NOW, true)?.sandbox, true);
  assertEquals(premiumFromSubscriber(rcBody(inDays(30)), "gold", NOW, false), null);
  assertEquals(premiumFromSubscriber({}, "premium", NOW, false), null);
  assertEquals(premiumFromSubscriber(rcBody(""), "premium", NOW, false), null);
});

Deno.test("video-token: Premium bought a moment ago plays before the webhook arrives", async () => {
  const saved: unknown[] = [];
  const d = fakeDb();
  const db: VideoTokenDb = { ...d.db, savePremium: (u, p) => (saved.push([u, p.until, p.store]), Promise.resolve()) };
  const rc = fakeRcApi(rcBody(inDays(30)));
  const res = await rcHandler(db, RC_ENV, rc.f)({ kind: "episode", id: "prem" });
  assertEquals(res.status, 200);
  assertEquals((await res.json()).watermark, true);
  assertEquals(rc.urls, ["GET https://api.revenuecat.com/v1/subscribers/u-1 Bearer sk_test"]);
  assertEquals(saved, [["u-1", inDays(30), "app_store"]]);
  // Exclusive series too.
  const ex = await rcHandler(db, RC_ENV, fakeRcApi(rcBody(inDays(30))).f)({ kind: "episode", id: "exAd" });
  assertEquals(ex.status, 200);
});

Deno.test("video-token: RevenueCat 'no', errors and sandbox keep the lock; no secret = no call", async () => {
  // No secret: the webhook alone decides, RevenueCat is never called.
  const quiet = fakeRcApi(rcBody(inDays(30)));
  assertEquals((await rcHandler(fakeDb().db, ENV_VARS, quiet.f)({ kind: "episode", id: "prem" })).status, 403);
  assertEquals(quiet.urls.length, 0);

  const expired = fakeRcApi(rcBody(inDays(-1)));
  const r1 = await rcHandler(fakeDb().db, RC_ENV, expired.f)({ kind: "episode", id: "prem" });
  assertEquals(r1.status, 403);
  assertEquals((await r1.json()).reason, "needs_premium");

  const down = fakeRcApi({ message: "boom" }, 500);
  assertEquals((await rcHandler(fakeDb().db, RC_ENV, down.f)({ kind: "episode", id: "prem" })).status, 403);

  // A sandbox (TestFlight / App Review) purchase counts, like in the webhook, unless
  // REVENUECAT_ALLOW_SANDBOX=false.
  const sb = rcBody(inDays(1), true);
  assertEquals((await rcHandler(fakeDb().db, RC_ENV, fakeRcApi(sb).f)({ kind: "episode", id: "prem" })).status, 200);
  const strict = { ...RC_ENV, REVENUECAT_ALLOW_SANDBOX: "false" };
  assertEquals((await rcHandler(fakeDb().db, strict, fakeRcApi(sb).f)({ kind: "episode", id: "prem" })).status, 403);

  // A saving error does not take away what RevenueCat confirmed.
  const failing: VideoTokenDb = { ...fakeDb().db, savePremium: () => Promise.reject(new Error("db")) };
  const ok = await rcHandler(failing, RC_ENV, fakeRcApi(rcBody(inDays(3))).f)({ kind: "episode", id: "prem" });
  assertEquals(ok.status, 200);
});

Deno.test("video-token: RevenueCat is asked only for Premium-only refusals, with a cooldown and a cap", async () => {
  const d = fakeDb();
  const rc = fakeRcApi(rcBody(inDays(-1)));
  const play = rcHandler(d.db, { ...RC_ENV, REVENUECAT_REFRESH_PER_HOUR: "3" }, rc.f);
  // Free parts, 'ad' parts and Premium viewers never trigger a lookup.
  assertEquals((await play({ kind: "episode", id: "free" })).status, 200);
  assertEquals((await play({ kind: "episode", id: "ad" })).status, 403);
  assertEquals(rc.urls.length, 0);
  // First refusal asks; the next ones within 60 s on this instance do not.
  await play({ kind: "episode", id: "prem" });
  await play({ kind: "episode", id: "prem" });
  assertEquals(rc.urls.length, 1);
  assertEquals(d.hits.rc_refresh, 1);

  // The app's retry after a purchase (refresh_premium) skips the cooldown, not the cap.
  await play({ kind: "episode", id: "prem", refresh_premium: true });
  assertEquals(rc.urls.length, 2);

  // Refused, then bought within the cooldown: the app's refresh_premium retry plays.
  const buyer = fakeDb();
  let bought = false;
  const rcBuy: typeof fetch = () =>
    Promise.resolve(new Response(JSON.stringify(rcBody(bought ? inDays(30) : inDays(-1)))));
  const tap = rcHandler(buyer.db, RC_ENV, rcBuy);
  assertEquals((await tap({ kind: "episode", id: "prem" })).status, 403);
  bought = true;
  assertEquals((await tap({ kind: "episode", id: "prem" })).status, 403, "cooldown without the flag");
  assertEquals((await tap({ kind: "episode", id: "prem", refresh_premium: true })).status, 200);

  // The per-user hourly cap (fresh instances, so no cooldown).
  const capped = fakeDb();
  const rc2 = fakeRcApi(rcBody(inDays(-1)));
  for (let i = 0; i < 5; i++) {
    await rcHandler(capped.db, { ...RC_ENV, REVENUECAT_REFRESH_PER_HOUR: "3" }, rc2.f)({ kind: "episode", id: "prem" });
  }
  assertEquals(rc2.urls.length, 3);

  // Premium on our side already: no lookup at all.
  const prem = fakeRcApi(rcBody(inDays(30)));
  const p = rcHandler(fakeDb({ premiumUntil: inDays(5) }).db, RC_ENV, prem.f);
  assertEquals((await p({ kind: "episode", id: "prem" })).status, 200);
  assertEquals(prem.urls.length, 0);
});

Deno.test("video-token: an 'ad' part asks RevenueCat only on the app's refresh_premium retry", async () => {
  // Bought a moment ago, webhook not here yet, tapped an 'ad' part.
  const d = fakeDb();
  const rc = fakeRcApi(rcBody(inDays(30)));
  const play = rcHandler(d.db, RC_ENV, rc.f);
  const plain = await play({ kind: "episode", id: "ad" });
  assertEquals(plain.status, 403);
  assertEquals((await plain.json()).reason, "needs_ad");
  assertEquals(rc.urls.length, 0, "no flag: ad parts never trigger a lookup");
  const retry = await play({ kind: "episode", id: "ad", refresh_premium: true });
  assertEquals(retry.status, 200);
  assertEquals(rc.urls.length, 1);
  assertEquals(d.hits.rc_refresh, 1);

  // Not Premium after all: still needs an ad (not needs_premium).
  const no = await rcHandler(fakeDb().db, RC_ENV, fakeRcApi(rcBody(inDays(-1))).f)({
    kind: "episode",
    id: "ad",
    refresh_premium: true,
  });
  assertEquals(no.status, 403);
  assertEquals((await no.json()).reason, "needs_ad");
});

Deno.test("video-token: Premium-only downloads also ask RevenueCat", async () => {
  const env = { ...RC_ENV, OFFLINE_REQUIRES_PREMIUM: "true" };
  const no = await rcHandler(fakeDb().db, env, fakeRcApi(rcBody(inDays(-1))).f)({
    kind: "episode",
    id: "free",
    offline: true,
  });
  assertEquals(no.status, 403);
  assertEquals((await no.json()).reason, "offline_needs_premium");
  const yes = await rcHandler(fakeDb().db, env, fakeRcApi(rcBody(inDays(9))).f)({
    kind: "episode",
    id: "free",
    offline: true,
  });
  assertEquals(yes.status, 200);
  assertEquals((await yes.json()).offline, true);
});

Deno.test("supabase db: savePremium upserts what RevenueCat confirmed, not last_event_at", async () => {
  const { rest, calls } = fakeRest(() => []);
  const db = supabaseVideoTokenDb(rest);
  await db.savePremium!(
    "u-1",
    { until: inDays(30), product_id: "kahani_monthly", store: "app_store", sandbox: false },
    NOW,
  );
  const c = calls.find((x) => x.method === "POST")!;
  assertEquals(c.path, "/rest/v1/entitlements");
  assertEquals(c.query, "?on_conflict=user_id");
  assert((c.prefer ?? "").includes("merge-duplicates"));
  assertEquals(c.body, {
    user_id: "u-1",
    premium_until: inDays(30),
    store_until: inDays(30),
    source: "revenuecat",
    product_id: "kahani_monthly",
    store: "app_store",
    updated_at: NOW.toISOString(),
  });
});

// ---------------------------------------------------------------- no-fill pass

Deno.test("video-token: no-fill pass is off by default", async () => {
  const d = fakeDb();
  const res = await call(d.db, { kind: "episode", id: "ad", no_fill: true });
  assertEquals(res.status, 403);
  assertEquals(d.unlocks, []);
});

Deno.test("video-token: no-fill pass opens one 'ad' part, twice a day, never Premium or exclusive", async () => {
  const env = envOf({ ...ENV_VARS, NOFILL_PASS_ENABLED: "true", AD_UNLOCK_EPISODES: "3" });
  const d = fakeDb();
  const ok = await call(d.db, { kind: "episode", id: "ad", no_fill: true }, "Bearer good", env);
  assertEquals(ok.status, 200);
  assertEquals(d.unlocks, ["ad"], "only the tapped part, never the batch");
  assertEquals((await call(d.db, { kind: "episode", id: "ad7", no_fill: true }, "Bearer good", env)).status, 200);
  const third = await call(
    d.db,
    { kind: "episode", id: "ad", no_fill: true },
    "Bearer good",
    envOf({
      ...ENV_VARS,
      NOFILL_PASS_ENABLED: "true",
      NOFILL_PER_DAY: "2",
    }),
  );
  // Already unlocked: plays without spending the pass.
  assertEquals(third.status, 200);
  const d2 = fakeDb({ limit: 0 });
  const limited = await call(d2.db, { kind: "episode", id: "ad", no_fill: true }, "Bearer good", env);
  // limit 0 also stops the hourly token limit, so this is the plain 429.
  assertEquals(limited.status, 429);
  const d3 = fakeDb();
  for (const id of ["prem", "exAd"]) {
    assertEquals((await call(d3.db, { kind: "episode", id, no_fill: true }, "Bearer good", env)).status, 403);
  }
  assertEquals(d3.unlocks, []);
  // New accounts wait like client ad claims.
  const young = fakeDb({ createdAt: ago(0.01) });
  const wait = envOf({ ...ENV_VARS, NOFILL_PASS_ENABLED: "true", AD_CLAIM_MIN_ACCOUNT_AGE_SEC: "3600" });
  assertEquals((await call(young.db, { kind: "episode", id: "ad", no_fill: true }, "Bearer good", wait)).status, 403);
});

Deno.test("video-token: no-fill pass has its own daily cap", async () => {
  const env = envOf({ ...ENV_VARS, NOFILL_PASS_ENABLED: "true", NOFILL_PER_DAY: "1" });
  const d = fakeDb();
  assertEquals((await call(d.db, { kind: "episode", id: "ad", no_fill: true }, "Bearer good", env)).status, 200);
  const r = await call(d.db, { kind: "episode", id: "ad7", no_fill: true }, "Bearer good", env);
  assertEquals(r.status, 429);
  assertEquals((await r.json()).reason, "nofill_per_day");
  assertEquals(d.unlocks, ["ad"]);
});
