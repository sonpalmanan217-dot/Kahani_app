// Local user-token check against the project's JWKS (_shared/jwt.ts).
import { assert, assertEquals } from "./assert.ts";
import { createJwtVerifier, JWKS_FAIL_BACKOFF_MS, JWKS_MISS_REFETCH_MS, JWKS_TTL_MS } from "../_shared/jwt.ts";
import { b64urlEncode, hmacSha256, utf8 } from "../_shared/encoding.ts";

const URL_ = "https://proj.supabase.co";
const ISS = `${URL_}/auth/v1`;
const NOW = new Date("2026-12-05T12:00:00Z");
const NOW_S = NOW.getTime() / 1000;

async function keyPair(kid: string) {
  const kp = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign", "verify"]);
  const pub = await crypto.subtle.exportKey("jwk", kp.publicKey);
  // Shape Supabase publishes (key_ops / ext included).
  const jwk = {
    alg: "ES256",
    crv: "P-256",
    ext: true,
    key_ops: ["verify"],
    kid,
    kty: "EC",
    use: "sig",
    x: pub.x,
    y: pub.y,
  };
  return { kid, privateKey: kp.privateKey, jwk };
}

const enc = (o: unknown) => b64urlEncode(utf8.encode(JSON.stringify(o)));

async function sign(key: { kid: string; privateKey: CryptoKey }, claims: Record<string, unknown>, alg = "ES256") {
  const head = enc({ alg, kid: key.kid, typ: "JWT" });
  const body = enc(claims);
  const sig = await crypto.subtle.sign(
    { name: "ECDSA", hash: "SHA-256" },
    key.privateKey,
    utf8.encode(`${head}.${body}`),
  );
  return `${head}.${body}.${b64urlEncode(new Uint8Array(sig))}`;
}

const userClaims = (o: Record<string, unknown> = {}) => ({
  iss: ISS,
  sub: "00000000-0000-0000-0000-000000000003",
  aud: "authenticated",
  role: "authenticated",
  exp: NOW_S + 3600,
  iat: NOW_S - 10,
  is_anonymous: true,
  email: "",
  phone: "",
  session_id: "s",
  ...o,
});

function fakeJwks(keys: unknown[]) {
  const state = { keys, calls: 0, down: false };
  const f: typeof fetch = (input) => {
    state.calls++;
    assertEquals(String(input), `${ISS}/.well-known/jwks.json`);
    if (state.down) return Promise.reject(new TypeError("network"));
    return Promise.resolve(Response.json({ keys: state.keys }));
  };
  return { state, f };
}

Deno.test("jwt: a valid ES256 user token is accepted locally; JWKS is fetched once", async () => {
  const k = await keyPair("k1");
  const { state, f } = fakeJwks([k.jwk]);
  const verify = createJwtVerifier({ supabaseUrl: URL_ + "/", fetchFn: f, now: () => NOW });
  const u = await verify(await sign(k, userClaims()));
  assertEquals(u, {
    id: "00000000-0000-0000-0000-000000000003",
    email: "",
    phone: "",
    is_anonymous: true,
  });
  assertEquals(
    (await verify(await sign(k, userClaims({ is_anonymous: false, aud: ["authenticated"] }))))?.is_anonymous,
    false,
  );
  assertEquals(state.calls, 1, "keys cached");
});

Deno.test("jwt: definite no -> null (401): bad signature, expired, not yet valid, no sub, garbage", async () => {
  const k = await keyPair("k1");
  const other = await keyPair("k1"); // same kid, different key: a forgery
  const { f } = fakeJwks([k.jwk]);
  const verify = createJwtVerifier({ supabaseUrl: URL_, fetchFn: f, now: () => NOW });
  assertEquals(await verify(await sign(other, userClaims())), null);
  const good = await sign(k, userClaims());
  const [h, b, s] = good.split(".");
  assertEquals(await verify(`${h}.${enc(userClaims({ sub: "someone-else" }))}.${s}`), null, "claims swapped");
  assertEquals(await verify(`${h}.${b}.${s.slice(0, -4)}AAAA`), null);
  assertEquals(await verify(await sign(k, userClaims({ exp: NOW_S - 60 }))), null);
  assertEquals(await verify(await sign(k, userClaims({ exp: undefined }))), null);
  assertEquals(await verify(await sign(k, userClaims({ nbf: NOW_S + 600 }))), null);
  assertEquals(await verify(await sign(k, userClaims({ sub: "" }))), null);
  assertEquals(await verify("not-a-jwt"), null);
  assertEquals(await verify("a.b"), null);
  assertEquals(await verify("@@.@@.@@"), null);
  assertEquals(await verify(`${enc("x")}.${enc(1)}.`), null);
});

Deno.test("jwt: can't tell -> undefined (Auth decides): HS256, other issuer/role/audience, unknown key", async () => {
  const k = await keyPair("k1");
  const { state, f } = fakeJwks([k.jwk]);
  let clock = NOW;
  const verify = createJwtVerifier({ supabaseUrl: URL_, fetchFn: f, now: () => clock });
  // legacy shared-secret token
  const head = enc({ alg: "HS256", typ: "JWT" });
  const body = enc(userClaims());
  const mac = b64urlEncode(await hmacSha256("legacy-secret", `${head}.${body}`));
  assertEquals(await verify(`${head}.${body}.${mac}`), undefined);
  assertEquals(state.calls, 0, "no JWKS fetch for HS256");
  // alg confusion: an "ES256" header without kid, or "none"
  assertEquals(await verify(`${enc({ alg: "none" })}.${body}.`), undefined);
  assertEquals(await verify(`${enc({ alg: "ES256" })}.${body}.${mac}`), undefined);

  assertEquals(await verify(await sign(k, userClaims({ iss: "https://evil/auth/v1" }))), undefined);
  assertEquals(await verify(await sign(k, userClaims({ role: "service_role" }))), undefined);
  assertEquals(await verify(await sign(k, userClaims({ role: "anon" }))), undefined);
  assertEquals(await verify(await sign(k, userClaims({ aud: "other" }))), undefined);

  // unknown kid: one refetch (key rotation), then at most once a minute
  const k2 = await keyPair("k2");
  const before = state.calls;
  assertEquals(await verify(await sign(k2, userClaims())), undefined);
  assertEquals(state.calls, before, "set fetched < 60 s ago: no refetch");
  clock = new Date(NOW.getTime() + JWKS_MISS_REFETCH_MS + 1000);
  state.keys = [k.jwk, k2.jwk];
  assert((await verify(await sign(k2, userClaims()))) != null, "rotated key picked up");
  assertEquals(state.calls, before + 1);
});

Deno.test("jwt: JWKS unreachable -> fall back to Auth without waiting again for a while; stale keys kept", async () => {
  const k = await keyPair("k1");
  const { state, f } = fakeJwks([k.jwk]);
  let clock = NOW;
  const verify = createJwtVerifier({ supabaseUrl: URL_, fetchFn: f, now: () => clock });
  state.down = true;
  assertEquals(await verify(await sign(k, userClaims())), undefined);
  assertEquals(state.calls, 1);
  assertEquals(await verify(await sign(k, userClaims())), undefined);
  assertEquals(state.calls, 1, "backoff: no second wait on a dead JWKS");
  clock = new Date(NOW.getTime() + JWKS_FAIL_BACKOFF_MS + 1000);
  state.down = false;
  assert(await verify(await sign(k, userClaims({ exp: NOW_S + 7200 }))));
  assertEquals(state.calls, 2);
  // keys older than the TTL while JWKS is down: the old set still verifies
  state.down = true;
  clock = new Date(clock.getTime() + JWKS_TTL_MS + 1000);
  assert(await verify(await sign(k, userClaims({ exp: NOW_S + 7200 }))));
  // no SUPABASE_URL: never local
  assertEquals(await createJwtVerifier({ supabaseUrl: "", fetchFn: f })(await sign(k, userClaims())), undefined);
});

Deno.test("jwt: a known key past the TTL answers at once; the set refreshes in the background", async () => {
  const k = await keyPair("k1");
  const k2 = await keyPair("k2");
  let calls = 0;
  let release!: () => void;
  // First fetch answers; the refresh after the TTL hangs until released.
  const hang = new Promise<Response>((r) => release = () => r(Response.json({ keys: [k.jwk, k2.jwk] })));
  const f: typeof fetch = () => ++calls === 1 ? Promise.resolve(Response.json({ keys: [k.jwk] })) : hang;
  let clock = NOW;
  const verify = createJwtVerifier({ supabaseUrl: URL_, fetchFn: f, now: () => clock });
  assert(await verify(await sign(k, userClaims({ exp: NOW_S + 7200 }))));
  assertEquals(calls, 1);
  clock = new Date(NOW.getTime() + JWKS_TTL_MS + 1000);
  // Both answer while the refresh is still hanging: nothing waits on it.
  assert(await verify(await sign(k, userClaims({ exp: NOW_S + 7200 }))), "cached key used at once");
  assert(await verify(await sign(k, userClaims({ exp: NOW_S + 7200 }))));
  assertEquals(calls, 2, "one background refresh, shared");
  release();
  await hang;
  await new Promise((r) => setTimeout(r, 0));
  // The refreshed set is in use (k2 came with it, no further fetch).
  assert(await verify(await sign(k2, userClaims({ exp: NOW_S + 7200 }))));
  assertEquals(calls, 2);
});

Deno.test("jwt: prefetch loads the key set at start", async () => {
  const k = await keyPair("k1");
  const { state, f } = fakeJwks([k.jwk]);
  const verify = createJwtVerifier({ supabaseUrl: URL_, fetchFn: f, now: () => NOW, prefetch: true });
  assertEquals(state.calls, 1, "fetch started before any request");
  assert(await verify(await sign(k, userClaims())));
  assertEquals(state.calls, 1, "the request used the prefetched set");
  const none = fakeJwks([k.jwk]);
  createJwtVerifier({ supabaseUrl: "", fetchFn: none.f, prefetch: true });
  assertEquals(none.state.calls, 0, "no SUPABASE_URL: nothing to fetch");
});

Deno.test("jwt: JWKS entries that are not usable public keys are skipped", async () => {
  const k = await keyPair("k1");
  const { f } = fakeJwks([
    { kty: "oct", kid: "sym", k: "c2VjcmV0" },
    { kty: "EC", crv: "P-384", kid: "p384", x: "a", y: "b" },
    { kty: "EC", crv: "P-256", kid: "broken", x: "!!", y: "??" },
    null,
    k.jwk,
  ]);
  const verify = createJwtVerifier({ supabaseUrl: URL_, fetchFn: f, now: () => NOW });
  assert(await verify(await sign(k, userClaims())));
});
