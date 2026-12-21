import { assert, assertEquals } from "./assert.ts";
import { istDay, mapEvent, MAX_EVENTS, rollup } from "../track/events.ts";
import { createTrackHandler, MAX_BODY_BYTES, type TrackDb } from "../track/handler.ts";
import { supabaseTrackDb } from "../track/db.ts";
import { purchaseCounts } from "../revenuecat-webhook/analytics.ts";
import { AuthUnavailableError } from "../_shared/rest.ts";
import { envOf, fakeRest, USERS } from "./fakes.ts";
import type { Rollup } from "../track/events.ts";

// 2026-12-12 20:00 IST = 14:30 UTC.
const NOW = new Date("2026-12-12T14:30:00Z");
const T = NOW.getTime();
const H = 3600_000;

Deno.test("track: IST day boundaries", () => {
  assertEquals(istDay(Date.parse("2026-12-12T18:29:59Z")), "2026-12-12");
  assertEquals(istDay(Date.parse("2026-12-12T18:30:00Z")), "2026-12-13");
});

Deno.test("track: allow-list and validation", () => {
  assertEquals(mapEvent("made_up", {}), null);
  assertEquals(mapEvent("share", { target: "telegram" }), null);
  assertEquals(mapEvent("video_error", { code: "E-PLAYER: ERROR_CODE_IO 403", screen: "stories" })?.counters, [
    { metric: "video_error", dim: "E-PLAYER@stories" },
  ]);
  assertEquals(mapEvent("video_error", { code: "https://x/y" }), null);
  assertEquals(mapEvent("episode_start", { series: "last-train", ep: 0 }), null);
  assertEquals(mapEvent("episode_start", { series: "bad id!", ep: 2 }), null);
  assertEquals(mapEvent("episode_start", { series: "last-train", ep: 2 })?.counters, [
    { metric: "episode_start", dim: "last-train#2" },
  ]);
  assertEquals(mapEvent("install_source", { source: "referrer" }), { counters: [], source: "referrer" });
  assertEquals(mapEvent("install_source", { source: "facebook" }), null);
  assertEquals(mapEvent("app_open", { first: true })?.counters.map((c) => c.metric), ["app_open", "first_open"]);
  assertEquals(mapEvent("premium_purchase", { plan: "yearly" })?.step, "premium");
  assertEquals(mapEvent("from_insta_open", { via: "evil" })?.counters, [{ metric: "from_insta_open", dim: "" }]);
});

Deno.test("track: rollup sums, orders days and steps, drops junk", () => {
  const r = rollup([
    { n: "ad_unlock", t: T },
    { n: "ad_unlock", t: T - H },
    { n: "part2_start", t: T - 21 * H, p: { series: "x" } }, // yesterday IST
    { n: "from_insta_open", t: T - 22 * H, p: { via: "link" } },
    { n: "install_source", t: T - 22 * H, p: { source: "code" } },
    { n: "share", t: T + 5 * 86400_000, p: { target: "copyLink" } }, // phone clock ahead: counted now
    { n: "paywall_view", t: T - 8 * 86400_000 }, // too old
    { n: "nope", t: T },
    { n: 42 },
    null as unknown as { n: string },
  ], T);
  assertEquals(r.days, ["2026-12-11", "2026-12-12"]);
  assertEquals(r.steps, [{ day: "2026-12-11", step: "insta" }, { day: "2026-12-11", step: "part2" }, {
    day: "2026-12-12",
    step: "ad",
  }, { day: "2026-12-12", step: "ad" }]);
  assertEquals(r.source, "code");
  const ad = r.counts.find((c) => c.metric === "ad_unlock");
  assertEquals(ad, { day: "2026-12-12", metric: "ad_unlock", dim: "", n: 2 });
  assertEquals(r.counts.find((c) => c.metric === "share")?.day, "2026-12-12");
  assertEquals(r.dropped, 4);
});

Deno.test("track: batch capped", () => {
  const r = rollup(Array.from({ length: MAX_EVENTS + 5 }, () => ({ n: "paywall_view", t: T })), T);
  assertEquals(r.counts[0].n, MAX_EVENTS);
  assertEquals(r.dropped, 5);
});

function fakeDb(status = "ok"): TrackDb & { calls: { user: string; batch: string; r: Rollup }[] } {
  const calls: { user: string; batch: string; r: Rollup }[] = [];
  return {
    calls,
    getUser: (jwt) => {
      if (jwt === "down") throw new AuthUnavailableError(502);
      return Promise.resolve(USERS[jwt] ? { id: USERS[jwt].id } : null);
    },
    ingest: (user, batch, r) => {
      calls.push({ user, batch, r });
      return Promise.resolve(status);
    },
  };
}

const post = (body: unknown, jwt: string | null = "jwt-viewer", raw?: string) =>
  new Request("https://x/functions/v1/track", {
    method: "POST",
    headers: jwt ? { authorization: `Bearer ${jwt}` } : {},
    body: raw ?? JSON.stringify(body),
  });

Deno.test("track: handler counts a batch for the token's user", async () => {
  const db = fakeDb();
  const h = createTrackHandler({ db, env: envOf({}), now: () => NOW });
  const res = await h(post({ batch: "ab12-3", events: [{ n: "ad_unlock", t: T }, { n: "junk", t: T }] }));
  assertEquals(res.status, 200);
  assertEquals(await res.json(), { ok: true, counted: 1, dropped: 1 });
  assertEquals(db.calls.length, 1);
  assertEquals(db.calls[0].user, USERS["jwt-viewer"].id);
  assertEquals(db.calls[0].batch, "ab12-3");
});

Deno.test("track: a full app batch (200 events every 5 min) fits and is counted whole", async () => {
  assertEquals(MAX_EVENTS, 200, "keep in step with Analytics.defaultMaxBatch in the app");
  const db = fakeDb();
  const h = createTrackHandler({ db, env: envOf({}), now: () => NOW });
  // Largest events the app sends: 64-character series ids, 4-digit parts, epoch-ms times.
  const series = "s".repeat(64);
  const events = Array.from({ length: 200 }, (_, i) => ({
    n: i % 2 ? "episode_complete" : "episode_start",
    t: T - i * 1000,
    p: { series, ep: 1000 + i },
  }));
  const raw = JSON.stringify({ batch: "x".repeat(64), events });
  assert(raw.length < MAX_BODY_BYTES / 2, `200 events = ${raw.length} bytes, well under the cap`);
  const res = await h(post(null, "jwt-viewer", raw));
  assertEquals(res.status, 200);
  assertEquals(await res.json(), { ok: true, counted: 200, dropped: 0 });
  // A 201st event would be dropped (the app never sends more than 200).
  const over = await h(post({ batch: "b", events: [...events, { n: "ad_unlock", t: T }] }));
  assertEquals((await over.json()).dropped, 1);
});

Deno.test("track: handler errors", async () => {
  const db = fakeDb();
  const h = createTrackHandler({ db, env: envOf({}), now: () => NOW });
  assertEquals((await h(post({ batch: "a", events: [] }, null))).status, 401);
  assertEquals((await h(post({ batch: "a", events: [] }, "nobody"))).status, 401);
  assertEquals((await h(post({ batch: "a", events: [] }, "down"))).status, 503);
  assertEquals((await h(post(null, "jwt-viewer", "{nope"))).status, 400);
  assertEquals((await h(post({ batch: "bad id!", events: [] }))).status, 400);
  assertEquals((await h(post({ batch: "a", events: {} }))).status, 400);
  assertEquals((await h(post(null, "jwt-viewer", "x".repeat(MAX_BODY_BYTES + 1)))).status, 413);
  assertEquals((await h(new Request("https://x/", { method: "GET" }))).status, 405);
  // Nothing countable: no database write.
  assertEquals((await h(post({ batch: "a", events: [{ n: "junk" }] }))).status, 200);
  assertEquals(db.calls.length, 0);
});

Deno.test("track: rate limit and duplicate batch", async () => {
  const ev = { batch: "a", events: [{ n: "ad_unlock", t: T }] };
  const limited = createTrackHandler({ db: fakeDb("limited"), env: envOf({}), now: () => NOW });
  const r1 = await limited(post(ev));
  assertEquals(r1.status, 429);
  assert(r1.headers.get("retry-after") !== null);
  const dup = createTrackHandler({ db: fakeDb("duplicate"), env: envOf({}), now: () => NOW });
  assertEquals((await (await dup(post(ev))).json()).duplicate, true);
});

Deno.test("track: supabase db calls analytics_ingest", async () => {
  const { rest, calls } = fakeRest((c) => (c.path.endsWith("/analytics_ingest") ? "ok" : undefined));
  const db = supabaseTrackDb(rest);
  const r = rollup([{ n: "ad_unlock", t: T }], T);
  assertEquals(await db.ingest("u1", "b1", r), "ok");
  const call = calls.find((c) => c.path === "/rest/v1/rpc/analytics_ingest")!;
  assertEquals((call.body as Record<string, unknown>).p_user, "u1");
  assertEquals((call.body as Record<string, unknown>).p_days, ["2026-12-12"]);
});

Deno.test("revenuecat: store purchases counted for analytics", () => {
  const base = { app_user_id: "u", event_timestamp_ms: T };
  assertEquals(purchaseCounts({ type: "INITIAL_PURCHASE", ...base, period_type: "TRIAL" }, NOW), [
    { day: "2026-12-12", metric: "premium_purchase", dim: "trial", n: 1 },
  ]);
  assertEquals(purchaseCounts({ type: "INITIAL_PURCHASE", ...base, period_type: "NORMAL" }, NOW)[0].dim, "paid");
  assertEquals(purchaseCounts({ type: "RENEWAL", ...base }, NOW)[0].metric, "premium_renewal");
  assertEquals(
    purchaseCounts({ type: "RENEWAL", ...base, is_trial_conversion: true }, NOW)[0].metric,
    "premium_conversion",
    "trial -> paid",
  );
  assertEquals(purchaseCounts({ type: "CANCELLATION", ...base }, NOW), []);
});
