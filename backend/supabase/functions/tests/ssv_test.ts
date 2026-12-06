import { assert, assertEquals } from "./assert.ts";
import { derToRaw, importGoogleKeys, parseCustomData, splitSignedQuery, verifySsv } from "../admob-ssv/ssv.ts";
import { createSsvHandler } from "../admob-ssv/handler.ts";
import { b64urlEncode } from "../_shared/encoding.ts";
import { envOf, fakeRest } from "./fakes.ts";

const UID = "00000000-0000-0000-0000-000000000003";

/** raw r||s -> DER, as Google sends it. */
function rawToDer(raw: Uint8Array): Uint8Array {
  const int = (b: Uint8Array) => {
    let i = 0;
    while (i < b.length - 1 && b[i] === 0) i++;
    let v = b.slice(i);
    if (v[0] & 0x80) v = new Uint8Array([0, ...v]);
    return new Uint8Array([0x02, v.length, ...v]);
  };
  const r = int(raw.slice(0, 32));
  const s = int(raw.slice(32));
  return new Uint8Array([0x30, r.length + s.length, ...r, ...s]);
}

async function setup() {
  const pair = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign", "verify"]);
  const spki = new Uint8Array(await crypto.subtle.exportKey("spki", pair.publicKey));
  const b64 = btoa(String.fromCharCode(...spki));
  const keys = await importGoogleKeys({ keys: [{ keyId: 3335741209, base64: b64 }] });
  const sign = async (message: string) => {
    const raw = new Uint8Array(
      await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, pair.privateKey, new TextEncoder().encode(message)),
    );
    return b64urlEncode(rawToDer(raw));
  };
  return { keys, sign };
}

function query(customData: string, extra = "") {
  return "ad_network=5450213213286189855&ad_unit=1234567890&custom_data=" + encodeURIComponent(customData) +
    "&reward_amount=1&reward_item=Unlock&timestamp=1765000000000&transaction_id=123456789" +
    `&user_id=${UID}${extra}`;
}

Deno.test("ssv: split query at &signature=", () => {
  const s = splitSignedQuery("?a=1&b=2&signature=XYZ&key_id=9")!;
  assertEquals(s.message, "a=1&b=2");
  assertEquals(s.params.get("key_id"), "9");
  assertEquals(splitSignedQuery("a=1&b=2"), null);
});

Deno.test("ssv: DER -> raw handles padding and short integers", () => {
  const raw = new Uint8Array(64);
  raw[0] = 0x80; // high bit -> DER needs a leading 0
  raw[31] = 1;
  raw[32] = 0; // leading zeros -> short DER integer
  raw[33] = 0;
  raw[63] = 7;
  assertEquals(Array.from(derToRaw(rawToDer(raw))), Array.from(raw));
});

Deno.test("ssv: valid signature verifies; tampering, unknown key, garbage fail", async () => {
  const { keys, sign } = await setup();
  const msg = query(`${UID}:mahabharat-untold-11`);
  const sig = await sign(msg);
  const good = `${msg}&signature=${sig}&key_id=3335741209`;
  const ok = await verifySsv(good, keys);
  assert(ok.ok);
  assertEquals(ok.ok && ok.params.get("custom_data"), `${UID}:mahabharat-untold-11`);
  const bad = await verifySsv(good.replace("mahabharat-untold-11", "mahabharat-untold-12"), keys);
  assertEquals(bad, { ok: false, reason: "bad_signature" });
  assertEquals(await verifySsv(`${msg}&signature=${sig}&key_id=1`, keys), { ok: false, reason: "unknown_key" });
  assertEquals(await verifySsv(`${msg}&signature=AAAA&key_id=3335741209`, keys), { ok: false, reason: "malformed" });
  assertEquals(await verifySsv(msg, keys), { ok: false, reason: "malformed" });
});

Deno.test("ssv: custom_data formats", () => {
  const want = { userId: UID, episodeId: "ep-1" };
  assertEquals(parseCustomData(`${UID}:ep-1`, UID), want);
  assertEquals(parseCustomData(`${UID}|ep-1`, null), want);
  assertEquals(parseCustomData(JSON.stringify({ u: UID, e: "ep-1" }), null), want);
  assertEquals(parseCustomData("ep-1", UID), want);
  assertEquals(parseCustomData(`${UID.toUpperCase()}:ep-1`, null), want);
  assertEquals(parseCustomData("ep-1", null), null);
  assertEquals(parseCustomData(`${UID}:../x`, null), null);
  assertEquals(parseCustomData(`${UID}:ep-1`, "11111111-1111-1111-1111-111111111111"), null, "user mismatch");
  assertEquals(parseCustomData("{bad json", null), null);
});

const SSV_ENV = { ADMOB_AD_UNIT_IDS: "ca-app-pub-0000000000000000/1234567890, 555" };
const SSV_NOW = () => new Date(1765000000000 + 60_000);

function ssvRoute() {
  const seen = new Set<string>();
  return fakeRest((c) => {
    if (c.path === "/rest/v1/admob_ssv_log") {
      const id = (c.body as { transaction_id: string }).transaction_id;
      if (seen.has(id)) return [];
      seen.add(id);
      return [c.body];
    }
    return [];
  });
}

Deno.test("ssv handler: records unlock once, rejects bad signature", async () => {
  const { keys, sign } = await setup();
  const { rest, calls } = ssvRoute();
  const h = createSsvHandler({ rest, env: envOf(SSV_ENV), loadKeys: () => Promise.resolve(keys), now: SSV_NOW });
  const msg = query(`${UID}:mahabharat-untold-11`);
  const url = `https://fn/admob-ssv?${msg}&signature=${await sign(msg)}&key_id=3335741209`;
  let res = await h(new Request(url));
  assertEquals(res.status, 200);
  assertEquals(await res.json(), { ok: true, user_id: UID, episode_id: "mahabharat-untold-11" });
  const unlock = calls.find((c) => c.path === "/rest/v1/ad_unlocks")!;
  assertEquals(unlock.body, { user_id: UID, episode_id: "mahabharat-untold-11", source: "ssv" });
  res = await h(new Request(url));
  assertEquals((await res.json()).duplicate, true, "replay ignored");
  res = await h(new Request(url.replace("reward_amount=1", "reward_amount=9")));
  assertEquals(res.status, 403);
  res = await h(new Request("https://fn/admob-ssv"));
  assertEquals(res.status, 200, "AdMob URL check without params");
  assertEquals((await h(new Request("https://fn/admob-ssv", { method: "POST" }))).status, 405);
});

Deno.test("ssv handler: valid Google signature for a foreign ad unit unlocks nothing", async () => {
  const { keys, sign } = await setup();
  const { rest, calls } = ssvRoute();
  const h = createSsvHandler({ rest, env: envOf(SSV_ENV), loadKeys: () => Promise.resolve(keys), now: SSV_NOW });
  const msg = query(`${UID}:mahabharat-untold-11`).replace("ad_unit=1234567890", "ad_unit=9999999999");
  const res = await h(new Request(`https://fn/admob-ssv?${msg}&signature=${await sign(msg)}&key_id=3335741209`));
  assertEquals(res.status, 200);
  assertEquals((await res.json()).ignored, "ad_unit");
  assertEquals(calls.length, 0, "nothing written");

  const unset = createSsvHandler({ rest, env: envOf({}), loadKeys: () => Promise.resolve(keys), now: SSV_NOW });
  const ok = query(`${UID}:mahabharat-untold-11`);
  const r2 = await unset(new Request(`https://fn/admob-ssv?${ok}&signature=${await sign(ok)}&key_id=3335741209`));
  assertEquals((await r2.json()).ignored, "ad_unit_not_configured");
  assertEquals(calls.length, 0, "no allowlist = nothing written");
});

Deno.test("ssv handler: stale callbacks are ignored", async () => {
  const { keys, sign } = await setup();
  const { rest, calls } = ssvRoute();
  const later = () => new Date(1765000000000 + 7 * 3600 * 1000);
  const h = createSsvHandler({ rest, env: envOf(SSV_ENV), loadKeys: () => Promise.resolve(keys), now: later });
  const msg = query(`${UID}:mahabharat-untold-11`);
  const res = await h(new Request(`https://fn/admob-ssv?${msg}&signature=${await sign(msg)}&key_id=3335741209`));
  assertEquals((await res.json()).ignored, "timestamp");
  assertEquals(calls.length, 0);
});

Deno.test("ssv handler: a failed unlock is retried by AdMob and then recorded", async () => {
  const { keys, sign } = await setup();
  let failUnlock = true;
  const seen = new Set<string>();
  const { rest, calls } = fakeRest((c) => {
    if (c.path === "/rest/v1/ad_unlocks" && failUnlock) return new Response("busy", { status: 503 });
    if (c.path === "/rest/v1/admob_ssv_log") {
      const id = (c.body as { transaction_id: string }).transaction_id;
      if (seen.has(id)) return [];
      seen.add(id);
      return [c.body];
    }
    return [];
  });
  const h = createSsvHandler({ rest, env: envOf(SSV_ENV), loadKeys: () => Promise.resolve(keys), now: SSV_NOW });
  const msg = query(`${UID}:mahabharat-untold-11`);
  const url = `https://fn/admob-ssv?${msg}&signature=${await sign(msg)}&key_id=3335741209`;
  assertEquals((await h(new Request(url))).status, 500);
  assertEquals(seen.size, 0, "transaction not logged when the unlock failed");
  failUnlock = false;
  const res = await h(new Request(url));
  assertEquals(await res.json(), { ok: true, user_id: UID, episode_id: "mahabharat-untold-11" });
  assertEquals(calls.filter((c) => c.path === "/rest/v1/ad_unlocks").length, 2);
});
