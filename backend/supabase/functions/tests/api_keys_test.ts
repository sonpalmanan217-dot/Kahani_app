// Supabase's new API keys: sb_publishable_… (public, in the app/admin) and
// sb_secret_… (server). Neither is a JWT: they travel ONLY in the `apikey`
// header; `Authorization: Bearer` carries a real user JWT or nothing.
import { assert, assertEquals } from "./assert.ts";
import { isServiceCaller } from "../_shared/auth.ts";
import { looksLikeJwt, secretKeys, serviceKey, trustedServiceKeys } from "../_shared/env.ts";
import { createPublishHandler } from "../publish-catalog/handler.ts";
import { createUploadHandler } from "../r2-upload-url/handler.ts";
import { createVideoTokenHandler } from "../video-token/handler.ts";
import { supabaseVideoTokenDb } from "../video-token/db.ts";
import { createTrackHandler } from "../track/handler.ts";
import { supabaseTrackDb } from "../track/db.ts";
import { createDeleteAccountHandler } from "../delete-account/handler.ts";
import { createMergeGuestHandler } from "../merge-guest/handler.ts";
import { type Call, envOf, fakeRest } from "./fakes.ts";

// Fake keys, built in pieces so secret scanners do not mistake them for real ones.
const SECRET = "sb_" + "secret_" + "TESTONLYfakeKeyForUnitTests00";
const OTHER_SECRET = "sb_" + "secret_" + "TESTONLYpackagerFakeKey0000";
const PUBLISHABLE = "sb_publishable_ZaOYwVOBpGW5QOaV3K-9Lw_vbFx3Ehq";
// A legacy service_role key is a JWT (fake signature).
const LEGACY = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJyb2xlIjoic2VydmljZV9yb2xlIn0.c2lnbmF0dXJl";
const NEW_ENV = { SUPABASE_SECRET_KEYS: JSON.stringify({ default: SECRET }), SUPABASE_SERVICE_ROLE_KEY: LEGACY };

/** Every request the Rest client made carried the secret key in apikey and no non-JWT Bearer. */
function assertKeyHeaders(calls: Call[], key: string) {
  assert(calls.length > 0, "no calls recorded");
  for (const c of calls) {
    if (c.path === "/auth/v1/user") {
      assertEquals(c.apikey, key, "Auth user lookup carries the server key");
      assert(!(c.authorization ?? "").includes("sb_"), `user lookup Bearer is the user's token: ${c.authorization}`);
      continue;
    }
    assertEquals(c.apikey, key, `${c.method} ${c.path} apikey`);
    if (key.startsWith("sb_")) assertEquals(c.authorization, null, `${c.method} ${c.path}: no Bearer with an sb_ key`);
  }
}

// ---------------------------------------------------------------- env: which key

Deno.test("keys: the secret key comes from SUPABASE_SECRET_KEYS (default), legacy only as a fallback", () => {
  assertEquals(serviceKey(envOf(NEW_ENV)), SECRET);
  assertEquals(serviceKey(envOf({ SUPABASE_SECRET_KEYS: JSON.stringify({ cron: OTHER_SECRET }) })), OTHER_SECRET);
  assertEquals(
    serviceKey(envOf({ SUPABASE_SECRET_KEYS: JSON.stringify({ cron: OTHER_SECRET, default: SECRET }) })),
    SECRET,
    "default wins over other names",
  );
  assertEquals(serviceKey(envOf({ SUPABASE_SECRET_KEY: SECRET, SUPABASE_SERVICE_ROLE_KEY: LEGACY })), SECRET, "CLI");
  assertEquals(serviceKey(envOf({ SUPABASE_SERVICE_ROLE_KEY: LEGACY })), LEGACY, "legacy fallback");
  assertEquals(serviceKey(envOf({ SUPABASE_SECRET_KEYS: "{}", SUPABASE_SERVICE_ROLE_KEY: LEGACY })), LEGACY);
  assertEquals(serviceKey(envOf({ SUPABASE_SECRET_KEYS: "not json", SUPABASE_SERVICE_ROLE_KEY: LEGACY })), LEGACY);
  assertEquals(serviceKey(envOf({})), "");
  assert(looksLikeJwt(LEGACY) && !looksLikeJwt(SECRET) && !looksLikeJwt(PUBLISHABLE));
  assertEquals(
    secretKeys(envOf({ SUPABASE_SECRET_KEYS: JSON.stringify({ default: SECRET, n: 5, e: "" }) })),
    { default: SECRET },
    "non-string / empty entries are ignored",
  );
});

Deno.test("keys: trusted callers = every secret key in apikey; legacy key only when no new key exists", () => {
  assertEquals(
    trustedServiceKeys(
      envOf({ ...NEW_ENV, SUPABASE_SECRET_KEYS: JSON.stringify({ default: SECRET, cron: OTHER_SECRET }) }),
    ),
    { apikey: [SECRET, OTHER_SECRET], bearer: [] },
  );
  assertEquals(trustedServiceKeys(envOf({ SUPABASE_SERVICE_ROLE_KEY: LEGACY })), {
    apikey: [LEGACY],
    bearer: [LEGACY],
  });
  assertEquals(trustedServiceKeys(envOf({})), { apikey: [], bearer: [] });
});

Deno.test("keys: isServiceCaller", () => {
  const env = envOf(NEW_ENV);
  const req = (h: Record<string, string>) => new Request("https://fn/x", { method: "POST", headers: h });
  assert(isServiceCaller(req({ apikey: SECRET }), env), "secret key in apikey");
  assert(!isServiceCaller(req({ authorization: `Bearer ${SECRET}` }), env), "never a secret key as Bearer");
  assert(!isServiceCaller(req({ apikey: PUBLISHABLE }), env), "publishable key");
  assert(!isServiceCaller(req({ apikey: PUBLISHABLE, authorization: `Bearer ${PUBLISHABLE}` }), env));
  assert(!isServiceCaller(req({ apikey: LEGACY }), env), "legacy key is not trusted once new keys exist");
  assert(!isServiceCaller(req({ authorization: `Bearer ${LEGACY}` }), env));
  assert(!isServiceCaller(req({ apikey: SECRET.slice(0, -1) }), env));
  assert(!isServiceCaller(req({ apikey: "" }), envOf({})), "nothing configured: nobody");
  const legacyOnly = envOf({ SUPABASE_SERVICE_ROLE_KEY: LEGACY });
  assert(isServiceCaller(req({ authorization: `Bearer ${LEGACY}` }), legacyOnly), "old setups keep working");
  assert(isServiceCaller(req({ apikey: LEGACY }), legacyOnly));
});

// ---------------------------------------------------------------- outgoing headers

Deno.test("Rest: sb_secret_ key goes in apikey only (PostgREST, RPC, count, Auth admin)", async () => {
  const { rest, calls } = fakeRest(() => [], SECRET);
  await rest.select("episodes", "select=id");
  await rest.insert("catalog_publish_log", { ok: true }, { returning: false });
  await rest.mutate("media_jobs", "id=eq.1", { status: "done" });
  await rest.remove("ad_unlocks", "user_id=eq.1");
  await rest.rpc("is_admin", {});
  await rest.deleteUser("00000000-0000-0000-0000-000000000009");
  await rest.getUser("jwt-viewer"); // fake user token (fakes.ts)
  assertEquals(calls.length, 7);
  for (const c of calls) {
    assertEquals(c.apikey, SECRET, `${c.method} ${c.path}`);
    if (c.path !== "/auth/v1/user") assertEquals(c.authorization, null, `${c.method} ${c.path}`);
  }
  assertEquals(calls.at(-1)!.authorization, "Bearer jwt-viewer", "a user lookup carries only the user's token");
});

Deno.test("Rest: a legacy service_role JWT is still sent as Bearer too", async () => {
  const { rest, calls } = fakeRest(() => [], LEGACY);
  await rest.select("episodes", "select=id");
  assertEquals([calls[0].apikey, calls[0].authorization], [LEGACY, `Bearer ${LEGACY}`]);
});

Deno.test("Rest.getUser: an API key is never a user (no Auth call)", async () => {
  const { rest, calls } = fakeRest(() => [], SECRET);
  assertEquals(await rest.getUser(PUBLISHABLE), null);
  assertEquals(await rest.getUser(SECRET), null);
  assertEquals(await rest.getUser("sb_temp_x"), null);
  assertEquals(await rest.getUser(""), null);
  assertEquals(calls.length, 0);
});

// ---------------------------------------------------------------- publish-catalog: cron / admin / Hermes

function publishSetup(env: Record<string, string>, key = SECRET) {
  const { rest, calls } = fakeRest(() => [], key);
  const r2: Request[] = [];
  const fetchFn = (input: RequestInfo | URL, init?: RequestInit) => {
    r2.push(new Request(input, init));
    return Promise.resolve(new Response("", { status: 200 }));
  };
  const handler = createPublishHandler({
    rest,
    env: envOf({ ...env, R2_ACCOUNT_ID: "acc", R2_ACCESS_KEY_ID: "AK", R2_SECRET_ACCESS_KEY: "SK" }),
    fetchFn: fetchFn as typeof fetch,
    now: () => new Date("2026-12-13T00:00:00Z"),
  });
  return { handler, calls, r2 };
}

const publishReq = (headers: Record<string, string>, body: unknown = { trigger: "cron" }) =>
  new Request("https://fn/publish-catalog", {
    method: "POST",
    headers: { "content-type": "application/json", ...headers },
    body: JSON.stringify(body),
  });

Deno.test("publish-catalog: pg_cron with the Vault secret key in apikey publishes and logs 'cron'", async () => {
  const s = publishSetup(NEW_ENV);
  // Exactly the headers of the cron job in schema.sql / LAUNCH_CHECKLIST step 4.
  const res = await s.handler(publishReq({ apikey: SECRET }));
  assertEquals(res.status, 200);
  assertEquals(s.r2.map((r) => r.method), ["HEAD", "PUT"]);
  const log = s.calls.find((c) => c.path === "/rest/v1/catalog_publish_log")!.body as Record<string, unknown>;
  assertEquals([log.trigger, log.published_by, log.ok], ["cron", null, true]);
  assertKeyHeaders(s.calls, SECRET);
});

Deno.test("publish-catalog: a second named secret key (e.g. packager) is accepted too", async () => {
  const s = publishSetup({ SUPABASE_SECRET_KEYS: JSON.stringify({ default: SECRET, packager: OTHER_SECRET }) });
  assertEquals((await s.handler(publishReq({ apikey: OTHER_SECRET }, { trigger: "packager" }))).status, 200);
});

Deno.test("publish-catalog: Hermes' in-process call (apikey = serviceKey(env)) is accepted", async () => {
  const s = publishSetup(NEW_ENV);
  const res = await s.handler(publishReq({ apikey: serviceKey(envOf(NEW_ENV)) }, { trigger: "hermes", dry_run: true }));
  assertEquals(res.status, 200);
});

Deno.test("publish-catalog: admin panel = publishable key in apikey + admin JWT in Authorization", async () => {
  const s = publishSetup(NEW_ENV);
  const res = await s.handler(publishReq({ apikey: PUBLISHABLE, authorization: "Bearer jwt-admin" }, {}));
  assertEquals(res.status, 200);
  const log = s.calls.find((c) => c.path === "/rest/v1/catalog_publish_log")!.body as Record<string, unknown>;
  assertEquals([log.trigger, log.published_by], ["admin", "00000000-0000-0000-0000-000000000002"]);
  assertKeyHeaders(s.calls, SECRET);
});

Deno.test("publish-catalog: refused without a secret key or an admin JWT", async () => {
  const s = publishSetup(NEW_ENV);
  for (
    const h of <Record<string, string>[]> [
      {},
      { apikey: PUBLISHABLE },
      { apikey: PUBLISHABLE, authorization: `Bearer ${PUBLISHABLE}` },
      { authorization: `Bearer ${SECRET}` }, // the gateway rejects this too; never accepted here
      { apikey: LEGACY }, // legacy key no longer trusted once new keys exist
      { authorization: `Bearer ${LEGACY}` },
      { apikey: PUBLISHABLE, authorization: "Bearer jwt-viewer" }, // a viewer is not an admin
    ]
  ) {
    assertEquals((await s.handler(publishReq(h))).status, 401, JSON.stringify(h));
  }
  assertEquals(s.r2.length, 0);
  assertEquals(s.calls.filter((c) => c.path === "/auth/v1/user" && c.authorization?.includes("sb_")).length, 0);
});

Deno.test("publish-catalog: legacy setup (only SUPABASE_SERVICE_ROLE_KEY) keeps working", async () => {
  const s = publishSetup({ SUPABASE_SERVICE_ROLE_KEY: LEGACY }, LEGACY);
  assertEquals((await s.handler(publishReq({ authorization: `Bearer ${LEGACY}` }))).status, 200);
  assertEquals((await s.handler(publishReq({ apikey: LEGACY }))).status, 200);
});

Deno.test("r2-upload-url: secret key / admin JWT only, never the publishable key", async () => {
  const { rest } = fakeRest(() => [{ id: "job-1" }], SECRET);
  const handler = createUploadHandler({
    rest,
    env: envOf({ ...NEW_ENV, R2_ACCOUNT_ID: "acc", R2_ACCESS_KEY_ID: "AK", R2_SECRET_ACCESS_KEY: "SK" }),
  });
  const body = { purpose: "poster", kind: "series", target_id: "s1", ext: "webp", hash: "abc123" };
  const call = (h: Record<string, string>) =>
    handler(new Request("https://fn/r2-upload-url", { method: "POST", headers: h, body: JSON.stringify(body) }));
  assertEquals((await call({ apikey: PUBLISHABLE })).status, 401);
  assertEquals((await call({ apikey: PUBLISHABLE, authorization: `Bearer ${PUBLISHABLE}` })).status, 401);
  assertEquals((await call({ apikey: PUBLISHABLE, authorization: "Bearer jwt-viewer" })).status, 401);
  assertEquals((await call({ apikey: PUBLISHABLE, authorization: "Bearer jwt-admin" })).status, 200);
  assertEquals((await call({ apikey: SECRET })).status, 200);
});

// ---------------------------------------------------------------- user-JWT functions reject the publishable key alone

Deno.test("user functions: the publishable key alone (apikey, or as a Bearer) is 401 without asking Auth", async () => {
  const { rest, calls } = fakeRest(() => [], SECRET);
  const env = envOf(NEW_ENV);
  const handlers: [string, (r: Request) => Promise<Response>, unknown][] = [
    ["video-token", createVideoTokenHandler({ db: supabaseVideoTokenDb(rest), env }), { kind: "episode", id: "e1" }],
    ["track", createTrackHandler({ db: supabaseTrackDb(rest), env }), { batch: "b1", events: [] }],
    ["delete-account", createDeleteAccountHandler({ rest, env }), {}],
    ["merge-guest", createMergeGuestHandler({ rest, env }), { guest_token: PUBLISHABLE }],
  ];
  for (const [name, handler, body] of handlers) {
    for (
      const h of <Record<string, string>[]> [
        { apikey: PUBLISHABLE },
        { apikey: PUBLISHABLE, authorization: `Bearer ${PUBLISHABLE}` },
        { apikey: SECRET, authorization: `Bearer ${SECRET}` },
      ]
    ) {
      const res = await handler(
        new Request(`https://fn/${name}`, {
          method: "POST",
          headers: { "content-type": "application/json", ...h },
          body: JSON.stringify(body),
        }),
      );
      assertEquals(res.status, 401, `${name} ${JSON.stringify(h)}`);
    }
  }
  assertEquals(calls.length, 0, "no Auth or database call for an API key posing as a user");
});

Deno.test("user functions: a real user JWT + publishable apikey is accepted (track)", async () => {
  const { rest, calls } = fakeRest(() => "ok", SECRET);
  const handler = createTrackHandler({ db: supabaseTrackDb(rest), env: envOf(NEW_ENV) });
  const res = await handler(
    new Request("https://fn/track", {
      method: "POST",
      headers: { apikey: PUBLISHABLE, authorization: "Bearer jwt-viewer" },
      body: JSON.stringify({ batch: "b1", events: [{ n: "app_open", t: Date.now() }] }),
    }),
  );
  assertEquals(res.status, 200);
  assertKeyHeaders(calls, SECRET);
});
