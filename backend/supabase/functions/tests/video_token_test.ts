import { assert, assertEquals } from "./assert.ts";
import { createVideoTokenHandler, type MediaRow, type VideoTokenDb } from "../video-token/handler.ts";
import { verifyToken } from "../_shared/token.ts";
import { AuthUnavailableError } from "../_shared/rest.ts";
import { envOf } from "./fakes.ts";
import { fakeRest, USERS } from "./fakes.ts";
import { supabaseVideoTokenDb } from "../video-token/db.ts";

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
  sh: { id: "sh", status: "published", publish_at: ago(1), media_path: "s/sh/v1/master.m3u8", video_url: "" },
  hiddenEp: {
    id: "hiddenEp",
    status: "published",
    publish_at: ago(5),
    access: "free",
    media_path: "v/hiddenEp/a1/master.m3u8",
    video_url: "",
    series_hidden: true,
  },
};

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
  const db: VideoTokenDb = {
    getUser: (jwt) =>
      o.authDown
        ? Promise.reject(new AuthUnavailableError(503))
        : Promise.resolve(jwt === "good" ? { id: "u-1", created_at: o.createdAt ?? ago(24) } : null),
    isAdmin: () => Promise.resolve(o.admin ?? false),
    getRow: (_k, id) => Promise.resolve(ROWS[id] ?? null),
    premiumUntil: () => Promise.resolve(o.premiumUntil ?? null),
    hasAdUnlock: (_u, e) => Promise.resolve((o.unlocked ?? false) || unlocks.includes(e)),
    addAdUnlock: (_u, e) => {
      unlocks.push(e);
      return Promise.resolve();
    },
    rateLimit: (_u, bucket, _w, max) => {
      hits[bucket] = (hits[bucket] ?? 0) + 1;
      return Promise.resolve(hits[bucket] <= Math.min(max, o.limit ?? max));
    },
  };
  return { db, unlocks, hits };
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
  assertEquals(f.unlocks, ["ad"]);
  // claims are capped per day (AD_CLAIMS_PER_DAY=2)
  const g = fakeDb();
  g.hits["ad_claim"] = 2;
  res = await call(g.db, { kind: "episode", id: "ad", ad_completed: true }, "Bearer good", CLAIMS_ON);
  assertEquals(res.status, 429);
  // brand-new (throwaway anonymous) accounts cannot claim
  const fresh = fakeDb({ createdAt: new Date(NOW.getTime() - 60_000).toISOString() });
  res = await call(fresh.db, { kind: "episode", id: "ad", ad_completed: true }, "Bearer good", CLAIMS_ON);
  assertEquals(res.status, 403);
  assertEquals(fresh.unlocks, []);
});

Deno.test("video-token: premium episode + watermark; offline needs premium", async () => {
  assertEquals((await call(fakeDb().db, { kind: "episode", id: "prem" })).status, 403);
  const db = fakeDb({ premiumUntil: "2027-01-01T00:00:00Z" }).db;
  const res = await call(db, { kind: "episode", id: "prem", offline: true });
  assertEquals(res.status, 200);
  const j = await res.json();
  assertEquals(j.watermark, true);
  assertEquals(j.expires_in, 7 * 24 * 3600);
  const p = await verifyToken(
    SECRET,
    new URL(j.url).searchParams.get("t")!,
    "/v/prem/b2/480p/index.m3u8",
    NOW_S + 86400,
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
    if (c.path === "/rest/v1/episodes") {
      return [{ ...ROWS.prem, series: { app_only: true, hidden: false } }];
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
  assert(calls.at(-1)!.query.includes("series(app_only,hidden)"));
  assertEquals(await db.premiumUntil("u"), "2027-01-01T00:00:00Z");
  assertEquals(await db.rateLimit("u", "video_token", 3600, 300), true);
  assertEquals(calls.at(-1)!.body, { p_user: "u", p_bucket: "video_token", p_window_seconds: 3600, p_max: 300 });
  await db.addAdUnlock("u", "ad", "client");
  assertEquals(calls.at(-1)!.prefer, "return=minimal,resolution=ignore-duplicates");
  assert(calls.at(-1)!.query.includes("on_conflict=user_id,episode_id"));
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
