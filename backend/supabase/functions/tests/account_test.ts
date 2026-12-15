// delete-account and merge-guest handlers (fake Supabase, fake Apple).
import { assert, assertEquals } from "./assert.ts";
import { appleClientSecret, jwtSub } from "../_shared/apple.ts";
import { b64Decode, b64urlEncode, utf8 } from "../_shared/encoding.ts";
import { createDeleteAccountHandler } from "../delete-account/handler.ts";
import { createMergeGuestHandler } from "../merge-guest/handler.ts";
import { envOf, fakeRest, USERS } from "./fakes.ts";

const NOW = new Date("2026-12-12T10:00:00Z");
const ACCOUNT = "00000000-0000-0000-0000-00000000000a";
const GUEST = "00000000-0000-0000-0000-000000000003"; // fakes.ts "jwt-viewer" (anonymous)
USERS["jwt-account"] = { id: ACCOUNT };
(USERS as Record<string, unknown>)["jwt-apple"] = {
  id: ACCOUNT,
  identities: [{ provider: "apple", provider_id: "apple-sub-1", identity_data: { sub: "apple-sub-1" } }],
};

const post = (path: string, body: unknown, auth?: string) =>
  new Request(`https://fn/${path}`, {
    method: "POST",
    headers: auth ? { authorization: auth } : {},
    body: JSON.stringify(body),
  });

async function p8(): Promise<{ pem: string; publicKey: CryptoKey }> {
  const pair = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign", "verify"]);
  const der = new Uint8Array(await crypto.subtle.exportKey("pkcs8", pair.privateKey));
  const b64 = btoa(String.fromCharCode(...der));
  // Secrets often arrive with literal "\n" escapes.
  return { pem: `-----BEGIN PRIVATE KEY-----\\n${b64}\\n-----END PRIVATE KEY-----`, publicKey: pair.publicKey };
}

/** A signed-in account with no store subscription and no RevenueCat secret. */
const NOTHING_RUNNING = {
  deleted: true,
  guest: false,
  apple: "not_apple",
  subscription: "none",
  revenuecat: "not_configured",
};

const idToken = (sub: string) => `x.${b64urlEncode(utf8.encode(JSON.stringify({ sub })))}.y`;

Deno.test("apple client secret: ES256 JWT that verifies with the key", async () => {
  const { pem, publicKey } = await p8();
  const jwt = await appleClientSecret(
    { teamId: "TEAM", keyId: "KEY", privateKey: pem, clientId: "tech.tracksync.kahani" },
    NOW,
  );
  const [h, p, s] = jwt.split(".");
  assertEquals(JSON.parse(new TextDecoder().decode(b64Decode(h))), { alg: "ES256", kid: "KEY" });
  const claims = JSON.parse(new TextDecoder().decode(b64Decode(p)));
  assertEquals(claims.iss, "TEAM");
  assertEquals(claims.sub, "tech.tracksync.kahani");
  assertEquals(claims.aud, "https://appleid.apple.com");
  assertEquals(claims.exp - claims.iat, 300);
  const ok = await crypto.subtle.verify(
    { name: "ECDSA", hash: "SHA-256" },
    publicKey,
    b64Decode(s) as Uint8Array<ArrayBuffer>,
    utf8.encode(`${h}.${p}`),
  );
  assert(ok, "signature verifies");
  assertEquals(jwtSub(idToken("abc")), "abc");
});

Deno.test("delete-account: deletes the caller (rows cascade); Google has nothing to revoke", async () => {
  const { rest, calls } = fakeRest(() => ({}));
  const handler = createDeleteAccountHandler({ rest, env: envOf({}), now: () => NOW });
  assertEquals((await handler(post("delete-account", {}))).status, 401);
  assertEquals((await handler(post("delete-account", {}, "Bearer nope"))).status, 401);
  const res = await handler(post("delete-account", {}, "Bearer jwt-account"));
  assertEquals(res.status, 200);
  assertEquals(await res.json(), NOTHING_RUNNING);
  const del = calls.filter((c) => c.method === "DELETE");
  // The user first; then the rewarded-ad log, which has no foreign key to cascade.
  assertEquals(del.map((c) => c.path), [`/auth/v1/admin/users/${ACCOUNT}`, "/rest/v1/admob_ssv_log"]);
  assertEquals(del[1].query, `?user_id=eq.${ACCOUNT}`);
});

Deno.test("delete-account: a failed log cleanup never undoes or blocks the deletion", async () => {
  const { rest, calls } = fakeRest((c) =>
    c.path === "/rest/v1/admob_ssv_log" ? new Response("relation missing", { status: 500 }) : {}
  );
  const handler = createDeleteAccountHandler({ rest, env: envOf({}), now: () => NOW });
  const res = await handler(post("delete-account", {}, "Bearer jwt-account"));
  assertEquals(res.status, 200);
  assertEquals(await res.json(), NOTHING_RUNNING);
  assertEquals(calls.filter((c) => c.method === "DELETE").length, 2);
});

Deno.test("delete-account: when Auth cannot delete the user, the log is kept and the app is told", async () => {
  const { rest, calls } = fakeRest((c) =>
    c.path.startsWith("/auth/v1/admin/users/") ? new Response("down", { status: 500 }) : {}
  );
  const handler = createDeleteAccountHandler({ rest, env: envOf({}), now: () => NOW });
  const res = await handler(post("delete-account", {}, "Bearer jwt-account"));
  assertEquals(res.status, 500);
  assertEquals(calls.filter((c) => c.path === "/rest/v1/admob_ssv_log").length, 0);
});

Deno.test("delete-account: Apple code is exchanged and the refresh token revoked before deleting", async () => {
  const { pem } = await p8();
  const order: string[] = [];
  const apple: typeof fetch = (input, init) => {
    const url = String(input);
    const form = new URLSearchParams(String(init?.body));
    order.push(url.replace("https://appleid.apple.com", ""));
    assertEquals(form.get("client_id"), "tech.tracksync.kahani");
    assert((form.get("client_secret") ?? "").split(".").length === 3, "client secret JWT");
    if (url.endsWith("/auth/token")) {
      assert(["fresh-code", "c"].includes(form.get("code") ?? ""), "code sent");
      assertEquals(form.get("grant_type"), "authorization_code");
      return Promise.resolve(Response.json({ refresh_token: "rt", access_token: "at", id_token: idToken(sub) }));
    }
    assertEquals(form.get("token"), "rt");
    assertEquals(form.get("token_type_hint"), "refresh_token");
    return Promise.resolve(new Response("", { status: 200 }));
  };
  let sub = "apple-sub-1";
  const { rest, calls } = fakeRest((c) => {
    if (c.method === "DELETE" && c.path.startsWith("/auth/")) order.push("delete user");
    return {};
  });
  const env = envOf({
    APPLE_TEAM_ID: "T",
    APPLE_KEY_ID: "K",
    APPLE_PRIVATE_KEY: pem,
    APPLE_CLIENT_ID: "tech.tracksync.kahani",
  });
  const handler = createDeleteAccountHandler({ rest, env, fetchFn: apple, now: () => NOW });
  const j =
    await (await handler(post("delete-account", { apple_authorization_code: "fresh-code" }, "Bearer jwt-apple")))
      .json();
  assertEquals(j, { ...NOTHING_RUNNING, apple: "revoked" });
  assertEquals(order, ["/auth/token", "/auth/revoke", "delete user"]);

  // A code from another Apple ID is never used to revoke; the deletion still happens.
  order.length = 0;
  sub = "someone-else";
  const k = await (await handler(post("delete-account", { apple_authorization_code: "c" }, "Bearer jwt-apple"))).json();
  assertEquals(k, { ...NOTHING_RUNNING, apple: "wrong_account" });
  assertEquals(order, ["/auth/token", "delete user"]);

  // Not configured / no code: still deleted (logged).
  const bare = createDeleteAccountHandler({ rest, env: envOf({}), fetchFn: apple, now: () => NOW });
  assertEquals(
    (await (await bare(post("delete-account", { apple_authorization_code: "c" }, "Bearer jwt-apple")))
      .json())
      .apple,
    "not_configured",
  );
  assertEquals((await (await handler(post("delete-account", {}, "Bearer jwt-apple"))).json()).apple, "no_code");
  assertEquals(calls.filter((c) => c.method === "DELETE" && c.path.startsWith("/auth/")).length, 4);
  assertEquals(calls.filter((c) => c.path === "/rest/v1/admob_ssv_log").length, 4);
});

Deno.test("merge-guest: moves the guest's ad unlocks and longer Premium to the account", async () => {
  const later = "2027-01-01T00:00:00Z";
  const { rest, calls } = fakeRest((c) => {
    if (c.path === "/rest/v1/ad_unlocks" && c.method === "GET") {
      return [{ episode_id: "ep-1", source: "ssv", created_at: "2026-12-01T00:00:00Z" }];
    }
    if (c.path === "/rest/v1/entitlements" && c.method === "GET") {
      return c.query.includes(GUEST)
        ? [{ premium_until: later, source: "revenuecat", product_id: "p", store: "PLAY_STORE", last_event_at: null }]
        : [];
    }
    return [];
  });
  const handler = createMergeGuestHandler({ rest, env: envOf({}), now: () => NOW });
  const res = await handler(post("merge-guest", { guest_token: "jwt-viewer" }, "Bearer jwt-account"));
  assertEquals(res.status, 200);
  assertEquals(await res.json(), { moved_unlocks: 1, moved_premium: true });
  const writes = calls.filter((c) => c.method !== "GET").map((c) => `${c.method} ${c.path} ${c.query}`);
  assertEquals(writes, [
    "POST /rest/v1/ad_unlocks ?on_conflict=user_id,episode_id",
    `DELETE /rest/v1/ad_unlocks ?user_id=eq.${GUEST}`,
    "POST /rest/v1/entitlements ?on_conflict=user_id",
    `DELETE /rest/v1/entitlements ?user_id=eq.${GUEST}`,
  ]);
  const ent = calls.find((c) => c.method === "POST" && c.path === "/rest/v1/entitlements")!.body as Record<
    string,
    unknown
  >;
  assertEquals(ent.user_id, ACCOUNT);
  assertEquals(ent.premium_until, later);
  const unl = calls.find((c) => c.method === "POST" && c.path === "/rest/v1/ad_unlocks")!.body as Record<
    string,
    unknown
  >[];
  assertEquals(unl[0].user_id, ACCOUNT);
});

Deno.test("merge-guest: needs both sessions, an anonymous guest and a real account", async () => {
  const { rest, calls } = fakeRest(() => []);
  const handler = createMergeGuestHandler({ rest, env: envOf({}), now: () => NOW });
  assertEquals((await handler(post("merge-guest", { guest_token: "jwt-viewer" }))).status, 401);
  assertEquals((await handler(post("merge-guest", { guest_token: "jwt-viewer" }, "Bearer jwt-viewer"))).status, 401);
  assertEquals((await handler(post("merge-guest", { guest_token: "nope" }, "Bearer jwt-account"))).status, 400);
  assertEquals((await handler(post("merge-guest", { guest_token: "jwt-admin" }, "Bearer jwt-account"))).status, 400);
  assertEquals((await handler(post("merge-guest", {}, "Bearer jwt-account"))).status, 400);
  assertEquals(calls.filter((c) => c.method !== "GET").length, 0);
});

// ---------------------------------------------------------------- guests, subscriptions, RevenueCat

/** Records RevenueCat API calls; answers with `status`. */
function fakeRc(status = 200) {
  const rcCalls: { method: string; url: string; auth: string | null }[] = [];
  const f: typeof fetch = (input, init) => {
    rcCalls.push({
      method: init?.method ?? "GET",
      url: String(input),
      auth: new Headers(init?.headers).get("authorization"),
    });
    return Promise.resolve(new Response("{}", { status }));
  };
  return { f, rcCalls };
}

Deno.test("delete-account: a guest (anonymous session) deletes their data, admin gift included", async () => {
  const { rest, calls } = fakeRest((c) =>
    c.path === "/rest/v1/entitlements" && c.method === "GET"
      ? [{ store_until: null, store: null }] // a complimentary (admin) gift: no store subscription
      : {}
  );
  const { f, rcCalls } = fakeRc();
  const handler = createDeleteAccountHandler({
    rest,
    env: envOf({ REVENUECAT_SECRET_API_KEY: "sk_test" }),
    fetchFn: f,
    now: () => NOW,
  });
  const res = await handler(post("delete-account", {}, "Bearer jwt-viewer"));
  assertEquals(res.status, 200);
  assertEquals(await res.json(), {
    deleted: true,
    guest: true,
    apple: "not_apple",
    subscription: "none",
    revenuecat: "deleted",
  });
  // The subscription state is read first, then the guest user goes (entitlements, unlocks,
  // progress and analytics cascade), then the log without a foreign key.
  const order = calls.filter((c) => c.path !== "/auth/v1/user").map((c) => `${c.method} ${c.path}`);
  assertEquals(order, [
    "GET /rest/v1/entitlements",
    `DELETE /auth/v1/admin/users/${GUEST}`,
    "DELETE /rest/v1/admob_ssv_log",
  ]);
  assertEquals(rcCalls, [{
    method: "DELETE",
    url: `https://api.revenuecat.com/v1/subscribers/${GUEST}`,
    auth: "Bearer sk_test",
  }]);
});

Deno.test("delete-account: a running store subscription is never cancelled; the answer says where to", async () => {
  const until = new Date(NOW.getTime() + 20 * 86400_000).toISOString();
  for (
    const [store, url] of [
      ["APP_STORE", "https://apps.apple.com/account/subscriptions"],
      ["PLAY_STORE", "https://play.google.com/store/account/subscriptions"],
    ]
  ) {
    const { rest } = fakeRest((c) =>
      c.path === "/rest/v1/entitlements" && c.method === "GET" ? [{ store_until: until, store }] : {}
    );
    const { f, rcCalls } = fakeRc();
    const handler = createDeleteAccountHandler({
      rest,
      env: envOf({ REVENUECAT_SECRET_API_KEY: "sk_test" }),
      fetchFn: f,
      now: () => NOW,
    });
    const j = await (await handler(post("delete-account", {}, "Bearer jwt-viewer"))).json();
    assertEquals(j.deleted, true);
    assertEquals(j.subscription, "active");
    assertEquals(j.manage_url, url);
    assert(String(j.subscription_note).includes("does not cancel"), j.subscription_note);
    assertEquals(j.revenuecat, "kept_active_subscription");
    assertEquals(rcCalls.length, 0, "the RevenueCat customer stays while the store bills it");
  }
});

Deno.test("delete-account: an expired subscription counts as none; RevenueCat failures never block", async () => {
  const past = new Date(NOW.getTime() - 86400_000).toISOString();
  const { rest } = fakeRest((c) =>
    c.path === "/rest/v1/entitlements" && c.method === "GET" ? [{ store_until: past, store: "APP_STORE" }] : {}
  );
  const { f, rcCalls } = fakeRc(500);
  const handler = createDeleteAccountHandler({
    rest,
    env: envOf({ REVENUECAT_SECRET_API_KEY: "sk_test" }),
    fetchFn: f,
    now: () => NOW,
  });
  const res = await handler(post("delete-account", {}, "Bearer jwt-account"));
  assertEquals(res.status, 200);
  const j = await res.json();
  assertEquals([j.subscription, j.revenuecat, j.guest], ["none", "failed", false]);
  assertEquals(rcCalls.length, 1);

  // 404 = RevenueCat never had this customer: fine.
  const nf = fakeRc(404);
  const h404 = createDeleteAccountHandler({
    rest,
    env: envOf({ REVENUECAT_SECRET_API_KEY: "sk_test" }),
    fetchFn: nf.f,
    now: () => NOW,
  });
  assertEquals((await (await h404(post("delete-account", {}, "Bearer jwt-account"))).json()).revenuecat, "deleted");
});

Deno.test("delete-account: unreadable subscription state keeps the RevenueCat customer, still deletes", async () => {
  const { rest, calls } = fakeRest((c) =>
    c.path === "/rest/v1/entitlements" ? new Response("down", { status: 500 }) : {}
  );
  const { f, rcCalls } = fakeRc();
  const handler = createDeleteAccountHandler({
    rest,
    env: envOf({ REVENUECAT_SECRET_API_KEY: "sk_test" }),
    fetchFn: f,
    now: () => NOW,
  });
  const res = await handler(post("delete-account", {}, "Bearer jwt-viewer"));
  assertEquals(res.status, 200);
  assertEquals((await res.json()).revenuecat, "failed");
  assertEquals(rcCalls.length, 0);
  assertEquals(calls.filter((c) => c.method === "DELETE" && c.path.startsWith("/auth/")).length, 1);
});
