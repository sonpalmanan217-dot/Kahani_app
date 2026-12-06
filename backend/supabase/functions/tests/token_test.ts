import { assert, assertEquals } from "./assert.ts";
import { scopesForMediaPath, signToken, verifyToken } from "../_shared/token.ts";

// Shared test vector (also computed independently with Python hmac). The Worker's
// tests can use the same one to prove both sides agree.
const SECRET = "kahani-test-secret";
const PAYLOAD = {
  s: "v/mahabharat-untold-09/a1b2c3/",
  k: "k/mahabharat-untold-09/a1b2c3/",
  u: "00000000-0000-0000-0000-000000000003",
  exp: 1767225600,
  w: 1 as const,
};
const VECTOR =
  "eyJzIjoidi9tYWhhYmhhcmF0LXVudG9sZC0wOS9hMWIyYzMvIiwiayI6ImsvbWFoYWJoYXJhdC11bnRvbGQtMDkvYTFiMmMzLyIsInUiOiIwMDAwMDAwMC0wMDAwLTAwMDAtMDAwMC0wMDAwMDAwMDAwMDMiLCJleHAiOjE3NjcyMjU2MDAsInciOjF9.gBRmVJtxsM1fAfv_7MX4UfnoyeTpjbjiPohXOlNThaQ";

Deno.test("token: matches the shared test vector", async () => {
  assertEquals(await signToken(SECRET, PAYLOAD), VECTOR);
  // key order of the input object doesn't matter
  assertEquals(await signToken(SECRET, { w: 1, exp: PAYLOAD.exp, u: PAYLOAD.u, k: PAYLOAD.k, s: PAYLOAD.s }), VECTOR);
});

Deno.test("token: verify scope, key path, expiry, signature", async () => {
  const now = PAYLOAD.exp - 100;
  assert(await verifyToken(SECRET, VECTOR, "/v/mahabharat-untold-09/a1b2c3/720p/seg_00001.ts", now));
  assert(await verifyToken(SECRET, VECTOR, "v/mahabharat-untold-09/a1b2c3/master.m3u8", now));
  assert(await verifyToken(SECRET, VECTOR, "/k/mahabharat-untold-09/a1b2c3/key.bin", now));
  assertEquals(
    await verifyToken(SECRET, VECTOR, "/v/mahabharat-untold-10/a1b2c3/master.m3u8", now),
    null,
    "other episode",
  );
  assertEquals(
    await verifyToken(SECRET, VECTOR, "/v/mahabharat-untold-09/zzz/master.m3u8", now),
    null,
    "other version",
  );
  assertEquals(await verifyToken(SECRET, VECTOR, "/k/mahabharat-untold-10/a1b2c3/key.bin", now), null, "other key");
  assertEquals(
    await verifyToken(SECRET, VECTOR, "/v/mahabharat-untold-09/a1b2c3/master.m3u8", PAYLOAD.exp),
    null,
    "expired",
  );
  assertEquals(await verifyToken("wrong", VECTOR, "/v/mahabharat-untold-09/a1b2c3/master.m3u8", now), null, "secret");
  const [p, s] = VECTOR.split(".");
  const tampered = p.slice(0, -2) + (p.endsWith("9") ? "AA" : "99") + "." + s;
  assertEquals(await verifyToken(SECRET, tampered, "/v/mahabharat-untold-09/a1b2c3/x.ts", now), null, "tampered");
  assertEquals(await verifyToken(SECRET, "garbage", "/v/x/y/z.ts", now), null);
});

Deno.test("token: offline flag included only when set", async () => {
  const t = await signToken(SECRET, { ...PAYLOAD, o: 1 });
  const v = await verifyToken(SECRET, t, "/v/mahabharat-untold-09/a1b2c3/480p/index.m3u8", PAYLOAD.exp - 1);
  assertEquals(v?.o, 1);
  assertEquals(JSON.parse(atob(VECTOR.split(".")[0].replace(/-/g, "+").replace(/_/g, "/"))).o, undefined);
});

Deno.test("token: scopes from media_path", () => {
  assertEquals(scopesForMediaPath("v/ep-1/a1b2/master.m3u8"), { s: "v/ep-1/a1b2/", k: "k/ep-1/a1b2/" });
  assertEquals(scopesForMediaPath("s/sh-karna/v3/master.m3u8"), { s: "s/sh-karna/v3/", k: "k/sh-karna/v3/" });
  assertEquals(scopesForMediaPath("v/ep-1/../master.m3u8"), null);
  assertEquals(scopesForMediaPath("p/series/x/a.webp"), null);
  assertEquals(scopesForMediaPath("https://evil/v/x/y/master.m3u8"), null);
});
