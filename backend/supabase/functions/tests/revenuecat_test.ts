import { assertEquals } from "./assert.ts";
import { LIFETIME, planFromEvent, resolveUserId } from "../revenuecat-webhook/logic.ts";
import { authorized, createRevenueCatHandler } from "../revenuecat-webhook/handler.ts";
import { envOf, fakeRest } from "./fakes.ts";
import { deleteRevenueCatSubscriber, lookupRevenueCatPremium, rcAuthHint } from "../_shared/revenuecat.ts";

const UID = "00000000-0000-0000-0000-000000000003";
const NOW = new Date("2026-12-05T12:00:00Z");
const EXP = Date.parse("2027-01-05T12:00:00Z");
const base = {
  app_user_id: UID,
  expiration_at_ms: EXP,
  event_timestamp_ms: NOW.getTime() - 1000,
  entitlement_ids: ["premium"],
  product_id: "kahani_monthly",
  store: "PLAY_STORE",
};

Deno.test("revenuecat: user id resolution", () => {
  assertEquals(resolveUserId({ type: "X", app_user_id: UID }), UID);
  assertEquals(
    resolveUserId({ type: "X", app_user_id: "$RCAnonymousID:abc", aliases: ["$RCAnonymousID:abc", UID.toUpperCase()] }),
    UID,
  );
  assertEquals(resolveUserId({ type: "X", app_user_id: "$RCAnonymousID:abc" }), null);
});

Deno.test("revenuecat: purchase/renewal grant until expiration", () => {
  for (const type of ["INITIAL_PURCHASE", "RENEWAL", "UNCANCELLATION", "PRODUCT_CHANGE"]) {
    const p = planFromEvent({ type, ...base }, null, NOW);
    assertEquals(p.action === "upsert" && p.row.premium_until, new Date(EXP).toISOString(), type);
  }
  const life = planFromEvent({ type: "NON_RENEWING_PURCHASE", ...base, expiration_at_ms: null }, null, NOW);
  assertEquals(life.action === "upsert" && life.row.premium_until, LIFETIME);
  const p = planFromEvent({ type: "INITIAL_PURCHASE", ...base }, null, NOW);
  assertEquals(p.action === "upsert" && [p.row.source, p.row.product_id, p.row.store], [
    "revenuecat",
    "kahani_monthly",
    "PLAY_STORE",
  ]);
});

Deno.test("revenuecat: cancellation keeps access until expiry; expiration ends it", () => {
  const c = planFromEvent({ type: "CANCELLATION", ...base }, null, NOW);
  assertEquals(c.action === "upsert" && c.row.premium_until, new Date(EXP).toISOString());
  const e = planFromEvent({ type: "EXPIRATION", ...base, expiration_at_ms: NOW.getTime() - 5000 }, null, NOW);
  assertEquals(e.action === "upsert" && e.row.premium_until, new Date(NOW.getTime() - 5000).toISOString());
  const e2 = planFromEvent({ type: "EXPIRATION", ...base, expiration_at_ms: null }, null, NOW);
  assertEquals(e2.action === "upsert" && e2.row.premium_until, NOW.toISOString());
});

Deno.test("revenuecat: ignores test, other entitlements, stale events; admin grant wins if longer", () => {
  assertEquals(planFromEvent({ type: "TEST", ...base }, null, NOW).action, "ignore");
  assertEquals(planFromEvent({ type: "RENEWAL", ...base, entitlement_ids: ["gold"] }, null, NOW).action, "ignore");
  assertEquals(planFromEvent({ type: "RENEWAL", ...base, app_user_id: "anon" }, null, NOW).action, "ignore");
  const stale = { premium_until: null, source: "revenuecat", last_event_at: NOW.toISOString() };
  assertEquals(planFromEvent({ type: "EXPIRATION", ...base }, stale, NOW).action, "ignore");
  // A longer admin gift stays, but the paid expiry is recorded (only store columns are merged).
  const admin = { premium_until: "2030-01-01T00:00:00Z", source: "admin", last_event_at: null };
  const gift = planFromEvent({ type: "RENEWAL", ...base }, admin, NOW);
  assertEquals(gift.action === "upsert" && Object.keys(gift.row).sort(), [
    "last_event_at",
    "product_id",
    "store",
    "store_until",
    "updated_at",
    "user_id",
  ]);
  assertEquals(gift.action === "upsert" && gift.row.store_until, new Date(EXP).toISOString());
  const ended = planFromEvent({ type: "EXPIRATION", ...base }, admin, NOW);
  assertEquals(ended.action === "upsert" && [ended.row.store_until, ended.row.premium_until], [
    NOW.toISOString(),
    undefined,
  ]);
  const shortAdmin = { premium_until: "2026-12-10T00:00:00Z", source: "admin", last_event_at: null };
  const paid = planFromEvent({ type: "RENEWAL", ...base }, shortAdmin, NOW);
  assertEquals(paid.action === "upsert" && [paid.row.source, paid.row.premium_until, paid.row.store_until], [
    "revenuecat",
    new Date(EXP).toISOString(),
    new Date(EXP).toISOString(),
  ]);
  assertEquals(planFromEvent({ type: "BILLING_ISSUE", ...base, expiration_at_ms: null }, null, NOW).action, "ignore");
});

Deno.test("revenuecat: authorization header", () => {
  assertEquals(authorized("Bearer abc", "abc"), true);
  assertEquals(authorized("abc", "abc"), true);
  assertEquals(authorized("Bearer abc", "Bearer abc"), true);
  assertEquals(authorized("Bearer abd", "abc"), false);
  assertEquals(authorized(null, "abc"), false);
  assertEquals(authorized("anything", undefined), false);
});

Deno.test("revenuecat handler: upserts entitlement, 401 without secret, transfer", async () => {
  const OTHER = "00000000-0000-0000-0000-000000000004";
  const { rest, calls } = fakeRest((c) => {
    if (c.path === "/rest/v1/entitlements" && c.method === "GET") {
      return c.query.includes(OTHER)
        ? [{ premium_until: "2027-02-01T00:00:00.000Z", source: "revenuecat", last_event_at: null }]
        : [];
    }
    return [];
  });
  const h = createRevenueCatHandler({ rest, env: envOf({ REVENUECAT_WEBHOOK_AUTH: "whsec" }), now: () => NOW });
  const post = (body: unknown, auth = "Bearer whsec") =>
    h(new Request("https://fn/", { method: "POST", headers: { authorization: auth }, body: JSON.stringify(body) }));
  assertEquals((await post({ event: { type: "RENEWAL", ...base } }, "Bearer nope")).status, 401);
  const res = await post({ event: { type: "RENEWAL", ...base } });
  assertEquals(res.status, 200);
  const up = calls.filter((c) => c.method === "POST" && c.path === "/rest/v1/entitlements").at(-1)!;
  assertEquals(up.query, "?on_conflict=user_id");
  // Renewals are also counted for the admin Analytics page.
  const counted = calls.filter((c) => c.path === "/rest/v1/rpc/analytics_ingest").at(-1)!;
  assertEquals((counted.body as { p_counts: { metric: string }[] }).p_counts[0].metric, "premium_renewal");
  assertEquals(up.prefer, "return=minimal,resolution=merge-duplicates");
  assertEquals((up.body as { premium_until: string }).premium_until, new Date(EXP).toISOString());
  assertEquals((await (await post({ event: { type: "TEST" } })).json()).ignored, "test event");
  const tr = await post({ event: { type: "TRANSFER", transferred_from: [OTHER], transferred_to: [UID] } });
  assertEquals((await tr.json()).transferred, 1);
  const writes = calls.filter((c) => c.method === "POST").slice(-2).map((c) => c.body as Record<string, string>);
  assertEquals(writes[0].user_id, OTHER);
  assertEquals(writes[0].premium_until, NOW.toISOString());
  assertEquals(writes[1].user_id, UID);
  assertEquals(writes[1].premium_until, "2027-02-01T00:00:00.000Z");
  assertEquals((await post("not json")).status, 400);
});

Deno.test("revenuecat handler: a purchase under a longer admin gift records store_until only", async () => {
  const { rest, calls } = fakeRest((c) =>
    c.path === "/rest/v1/entitlements" && c.method === "GET"
      ? [{ premium_until: "2030-01-01T00:00:00Z", source: "admin", last_event_at: null, store_until: null }]
      : []
  );
  const h = createRevenueCatHandler({ rest, env: envOf({ REVENUECAT_WEBHOOK_AUTH: "whsec" }), now: () => NOW });
  const res = await h(
    new Request("https://fn/", {
      method: "POST",
      headers: { authorization: "Bearer whsec" },
      body: JSON.stringify({ event: { type: "INITIAL_PURCHASE", ...base } }),
    }),
  );
  const out = await res.json();
  assertEquals([out.premium_until, out.store_until], ["2030-01-01T00:00:00Z", new Date(EXP).toISOString()]);
  const write = calls.find((c) => c.method === "POST" && c.path === "/rest/v1/entitlements")!;
  const body = write.body as Record<string, unknown>;
  assertEquals([body.store_until, "premium_until" in body, "source" in body], [
    new Date(EXP).toISOString(),
    false,
    false,
  ]);
  assertEquals(write.prefer, "return=minimal,resolution=merge-duplicates");
});

Deno.test("revenuecat: SANDBOX events are ignored unless REVENUECAT_ALLOW_SANDBOX", () => {
  const sandbox = planFromEvent({ type: "INITIAL_PURCHASE", ...base, environment: "SANDBOX" }, null, NOW);
  assertEquals(sandbox, { action: "ignore", reason: "sandbox event" });
  const staging = planFromEvent(
    { type: "INITIAL_PURCHASE", ...base, environment: "SANDBOX" },
    null,
    NOW,
    "premium",
    true,
  );
  assertEquals(staging.action, "upsert");
  const prod = planFromEvent({ type: "INITIAL_PURCHASE", ...base, environment: "PRODUCTION" }, null, NOW);
  assertEquals(prod.action, "upsert");
});

Deno.test("revenuecat: trial conversion counted; a redelivered event is counted once", async () => {
  const at = new Date(base.event_timestamp_ms).toISOString();
  let saved: string | null = null;
  const { rest, calls } = fakeRest((c) => {
    if (c.path === "/rest/v1/entitlements" && c.method === "GET") {
      return saved ? [{ premium_until: new Date(EXP).toISOString(), source: "revenuecat", last_event_at: saved }] : [];
    }
    if (c.path === "/rest/v1/entitlements" && c.method === "POST") {
      saved = (c.body as { last_event_at: string }).last_event_at;
    }
    return [];
  });
  const h = createRevenueCatHandler({ rest, env: envOf({ REVENUECAT_WEBHOOK_AUTH: "whsec" }), now: () => NOW });
  const post = (event: unknown) =>
    h(
      new Request("https://fn/", {
        method: "POST",
        headers: { authorization: "whsec" },
        body: JSON.stringify({ event }),
      }),
    );
  const counted = () =>
    calls.filter((c) => c.path === "/rest/v1/rpc/analytics_ingest")
      .map((c) => (c.body as { p_counts: { metric: string }[] }).p_counts[0].metric);

  assertEquals((await post({ type: "RENEWAL", ...base, is_trial_conversion: true })).status, 200);
  assertEquals(saved, at);
  assertEquals(counted(), ["premium_conversion"]);
  // RevenueCat retries the same event after a timeout: applied again, not counted again.
  assertEquals((await post({ type: "RENEWAL", ...base, is_trial_conversion: true })).status, 200);
  assertEquals(counted(), ["premium_conversion"]);
});

Deno.test("revenuecat webhook: App Review's sandbox purchase grants Premium unless sandbox is switched off", async () => {
  const run = async (vars: Record<string, string>) => {
    const { rest, calls } = fakeRest(() => []);
    const h = createRevenueCatHandler({
      rest,
      env: envOf({ REVENUECAT_WEBHOOK_AUTH: "whsec", ...vars }),
      now: () => NOW,
    });
    const res = await h(
      new Request("https://fn/", {
        method: "POST",
        headers: { authorization: "whsec" },
        body: JSON.stringify({
          event: { type: "INITIAL_PURCHASE", ...base, store: "APP_STORE", environment: "SANDBOX" },
        }),
      }),
    );
    return {
      body: await res.json(),
      writes: calls.filter((c) => c.path === "/rest/v1/entitlements" && c.method === "POST"),
    };
  };
  // Default (secret missing) and the live setting: applied.
  for (const vars of [{}, { REVENUECAT_ALLOW_SANDBOX: "true" }] as Record<string, string>[]) {
    const { body, writes } = await run(vars);
    assertEquals(body.premium_until, new Date(EXP).toISOString());
    assertEquals(writes.length, 1);
  }
  const off = await run({ REVENUECAT_ALLOW_SANDBOX: "false" });
  assertEquals(off.body, { ok: true, ignored: "sandbox event" });
  assertEquals(off.writes.length, 0);
});

Deno.test("revenuecat API: a refused secret key (V2 or public key) logs a 'use a V1 sk_ key' hint", async () => {
  assertEquals(rcAuthHint(200), "");
  assertEquals(rcAuthHint(500), "");
  assertEquals(rcAuthHint(401).includes("V1"), true);
  assertEquals(rcAuthHint(403).includes("V1"), true);

  const warned: string[] = [];
  const orig = console.warn;
  console.warn = (...a: unknown[]) => void warned.push(a.map(String).join(" "));
  try {
    const refused = (() => Promise.resolve(new Response("{}", { status: 403 }))) as typeof fetch;
    const t = new Date("2026-01-01T00:00:00Z");
    assertEquals(
      await lookupRevenueCatPremium(
        { secret: "sk_v2", entitlementId: "premium", allowSandbox: true, fetchFn: refused },
        "u",
        t,
      ),
      null,
    );
    assertEquals(await deleteRevenueCatSubscriber("sk_v2", "u", refused), "failed");
  } finally {
    console.warn = orig;
  }
  assertEquals(warned.length, 2);
  assertEquals(warned.every((w) => w.includes("API version V1")), true);
});
