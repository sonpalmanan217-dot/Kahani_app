import { createExecutionContext, env, waitOnExecutionContext } from "cloudflare:test";
import { beforeAll, describe, expect, it } from "vitest";
import worker, { clearCatalogRefresh, clearKeyMemory, objectKey, parseRange, type Env } from "../src/index";
import { dropLowVariants, keyDataUri, rewritePlaylist, withToken } from "../src/playlist";
import { minVideoSide } from "../src/index";
import { signToken, verifyToken, type TokenPayload } from "../src/token";

declare global {
  namespace Cloudflare {
    interface Env {
      MEDIA: R2Bucket;
      MEDIA_TOKEN_SECRET: string;
      MEDIA_BASE_URL: string;
      ADMIN_ORIGIN: string;
    }
  }
}

const SECRET = "test-secret";
const ORIGIN = "https://media.example.com";
const now = () => Math.floor(Date.now() / 1000);

function payload(over: Partial<TokenPayload> = {}): TokenPayload {
  return { s: "v/ep1/v1/", k: "k/ep1/v1/", u: "user-1", exp: now() + 3600, w: 0, ...over };
}
const text = async (r: Response) => new TextDecoder().decode(await r.arrayBuffer());
const tok = (over: Partial<TokenPayload> = {}, secret = SECRET) => signToken(secret, payload(over));

async function call(path: string, init: RequestInit = {}): Promise<Response> {
  const ctx = createExecutionContext();
  const res = await worker.fetch(new Request(`${ORIGIN}${path}`, init), env as unknown as Env, ctx);
  await waitOnExecutionContext(ctx);
  return res;
}

const MASTER = `#EXTM3U
#EXT-X-VERSION:3
#EXT-X-STREAM-INF:BANDWIDTH=2000000,RESOLUTION=720x1280
720p/index.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=900000,RESOLUTION=480x854
480p/index.m3u8?foo=1
`;
const MEDIA_PL = `#EXTM3U
#EXT-X-VERSION:3
#EXT-X-TARGETDURATION:4
#EXT-X-MEDIA-SEQUENCE:0
#EXT-X-KEY:METHOD=AES-128,URI="KEY_URI_PLACEHOLDER",IV=0x00000000000000000000000000000001
#EXTINF:4.000000,
seg_00001.ts
#EXTINF:4.000000,
seg_00002.ts
#EXT-X-ENDLIST
`;
const SEGMENT = new Uint8Array(1000).map((_, i) => i % 251);

beforeAll(async () => {
  await env.MEDIA.put("catalog/v1.json", JSON.stringify({ version: 7, series: [] }), {
    httpMetadata: { contentType: "application/json" },
  });
  await env.MEDIA.put("p/series/abc/1234abcd.webp", new Uint8Array([82, 73, 70, 70]));
  await env.MEDIA.put("v/ep1/v1/master.m3u8", MASTER);
  await env.MEDIA.put("v/ep1/v1/720p/index.m3u8", MEDIA_PL);
  await env.MEDIA.put("v/ep1/v1/720p/seg_00001.ts", SEGMENT);
  await env.MEDIA.put("v/ep1/v1/720p/seg_00002.ts", SEGMENT);
  await env.MEDIA.put("k/ep1/v1/key.bin", new Uint8Array(16).fill(7));
  await env.MEDIA.put("k/ep2/v1/key.bin", new Uint8Array(16).fill(9));
  await env.MEDIA.put("k/ep3/v1/key.bin", new Uint8Array(16).fill(3));
  await env.MEDIA.put("v/ep1/v1/360p/seg_00001.ts", SEGMENT);
  await env.MEDIA.put("v/ep1/v1/360p/seg_00002.ts", SEGMENT);
  await env.MEDIA.put("v/ep1/v1/360p/seg_00003.ts", SEGMENT);
  await env.MEDIA.put("s/sh1/v1/master.m3u8", MASTER);
  await env.MEDIA.put("incoming/raw.mp4", new Uint8Array(10));
  // ik=1: ep4 has playlists but no key in R2 (fallback to the key URL).
  await env.MEDIA.put("v/ep4/v1/720p/index.m3u8", MEDIA_PL);
  await env.MEDIA.put("v/ep1/v1/master_ik.m3u8", MASTER);
});

/** data: URI for key.bin of ep1 (16 bytes of 7). */
const EP1_KEY_DATA = "data:application/octet-stream;base64,BwcHBwcHBwcHBwcHBwcHBw==";

describe("token", () => {
  it("accepts a valid token inside its scope", async () => {
    const r = await verifyToken(SECRET, await tok(), "v/ep1/v1/720p/seg_00001.ts");
    expect(r.ok).toBe(true);
  });
  it("rejects expired, wrong secret, tampered, wrong scope", async () => {
    expect(await verifyToken(SECRET, await tok({ exp: now() - 1 }), "v/ep1/v1/master.m3u8")).toEqual({ ok: false, reason: "expired" });
    expect((await verifyToken(SECRET, await tok({}, "other"), "v/ep1/v1/master.m3u8")).ok).toBe(false);
    const t = await tok();
    const [body, sig] = t.split(".");
    const forged = btoa(JSON.stringify(payload({ s: "v/ep2/v1/" }))).replace(/=+$/, "").replace(/\+/g, "-").replace(/\//g, "_");
    expect(await verifyToken(SECRET, `${forged}.${sig}`, "v/ep2/v1/master.m3u8")).toEqual({ ok: false, reason: "bad_signature" });
    expect(await verifyToken(SECRET, `${body}.${sig}x`, "v/ep1/v1/master.m3u8")).toMatchObject({ ok: false });
    expect(await verifyToken(SECRET, t, "v/ep2/v1/master.m3u8")).toEqual({ ok: false, reason: "wrong_scope" });
    expect(await verifyToken(SECRET, t, "v/ep1/v10/master.m3u8")).toEqual({ ok: false, reason: "wrong_scope" });
    expect(await verifyToken(SECRET, t, "k/ep2/v1/key.bin")).toEqual({ ok: false, reason: "wrong_scope" });
    expect(await verifyToken(SECRET, t, "k/ep1/v1/other.bin")).toEqual({ ok: false, reason: "wrong_scope" });
  });
  it("rejects over-broad scopes even when signed", async () => {
    expect(await verifyToken(SECRET, await tok({ s: "v/" }), "v/ep1/v1/master.m3u8")).toEqual({ ok: false, reason: "bad_scope" });
    expect(await verifyToken(SECRET, await tok({ s: "" }), "v/ep1/v1/master.m3u8")).toEqual({ ok: false, reason: "bad_scope" });
  });
  it("rejects malformed tokens", async () => {
    for (const t of ["", "abc", "a.b.c", "!!.??", "x".repeat(5000)]) {
      expect((await verifyToken(SECRET, t, "v/ep1/v1/master.m3u8")).ok).toBe(false);
    }
  });
});

describe("shared token vector (minted by the Supabase video-token code)", () => {
  // Same vector as backend/supabase/functions/tests/cross_component_test.ts and docs/CONTENT_CONTRACT.md.
  const VECTOR =
    "eyJzIjoidi9tYWhhYmhhcmF0LXVudG9sZC0wOS9hMWIyYzMvIiwiayI6ImsvbWFoYWJoYXJhdC11bnRvbGQtMDkvYTFiMmMzLyIsInUiOiIwMDAwMDAwMC0wMDAwLTAwMDAtMDAwMC0wMDAwMDAwMDAwMDMiLCJleHAiOjE3NjcyMjU2MDAsInciOjF9.gBRmVJtxsM1fAfv_7MX4UfnoyeTpjbjiPohXOlNThaQ";
  it("verifies the Edge Function's token for segments and key, rejects other scopes", async () => {
    const at = 1767225600 - 60;
    const seg = await verifyToken("kahani-test-secret", VECTOR, "v/mahabharat-untold-09/a1b2c3/720p/seg_00001.ts", at);
    expect(seg).toMatchObject({ ok: true, payload: { u: "00000000-0000-0000-0000-000000000003", w: 1 } });
    expect((await verifyToken("kahani-test-secret", VECTOR, "k/mahabharat-untold-09/a1b2c3/key.bin", at)).ok).toBe(true);
    expect(await verifyToken("kahani-test-secret", VECTOR, "v/other/a1b2c3/master.m3u8", at)).toEqual({ ok: false, reason: "wrong_scope" });
    expect(await verifyToken("kahani-test-secret", VECTOR, "v/mahabharat-untold-09/a1b2c3/master.m3u8", 1767225600)).toEqual({
      ok: false,
      reason: "expired",
    });
  });
});

describe("playlist rewriting", () => {
  const ctx = { token: "TOK.EN", requestUrl: new URL(`${ORIGIN}/v/ep1/v1/720p/index.m3u8?t=TOK.EN`), mediaBaseUrl: ORIGIN, keyPath: "/k/ep1/v1/key.bin" };
  it("rewrites segment lines and EXT-X-KEY placeholder", () => {
    const out = rewritePlaylist(MEDIA_PL, ctx);
    expect(out).toContain('URI="/k/ep1/v1/key.bin?t=TOK.EN"');
    expect(out).toContain("IV=0x00000000000000000000000000000001");
    expect(out).toContain("\nseg_00001.ts?t=TOK.EN\n");
    expect(out).toContain("#EXT-X-ENDLIST");
    expect(out).toContain("#EXTINF:4.000000,\n");
  });
  it("handles EXT-X-MAP, EXT-X-MEDIA, absolute same-origin and foreign URIs, existing queries", () => {
    const pl = [
      "#EXTM3U",
      '#EXT-X-MAP:URI="init.mp4"',
      '#EXT-X-KEY:METHOD=AES-128,URI="https://media.example.com/k/ep1/v1/key.bin"',
      '#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="a",NAME="hi",URI="audio/index.m3u8"',
      "#EXTINF:4,",
      "https://media.example.com/v/ep1/v1/720p/seg_1.m4s",
      "#EXTINF:4,",
      "https://evil.example.net/seg.ts",
      "#EXTINF:4,",
      "../480p/seg_2.ts?x=1&t=OLD",
      "#EXTINF:4,",
      "/v/ep1/v1/720p/seg_3.ts",
      "# plain comment URI=\"x\"",
      '#EXT-X-SESSION-KEY:METHOD=AES-128,URI="data:text/plain;base64,AAAA"',
    ].join("\r\n");
    const out = rewritePlaylist(pl, ctx).split("\n");
    expect(out[1]).toBe('#EXT-X-MAP:URI="init.mp4?t=TOK.EN"');
    expect(out[2]).toBe('#EXT-X-KEY:METHOD=AES-128,URI="https://media.example.com/k/ep1/v1/key.bin?t=TOK.EN"');
    expect(out[3]).toContain('URI="audio/index.m3u8?t=TOK.EN"');
    expect(out[5]).toBe("https://media.example.com/v/ep1/v1/720p/seg_1.m4s?t=TOK.EN");
    expect(out[7]).toBe("https://evil.example.net/seg.ts"); // token never leaks
    expect(out[9]).toBe("../480p/seg_2.ts?x=1&t=TOK.EN");
    expect(out[11]).toBe("/v/ep1/v1/720p/seg_3.ts?t=TOK.EN");
    expect(out[12]).toBe('# plain comment URI="x"');
    expect(out[13]).toContain("data:text/plain");
  });
  it("ik=1 carries to child playlists (with start), never to segments", () => {
    const master = ["#EXTM3U", "#EXT-X-STREAM-INF:BANDWIDTH=900000", "480p/index.m3u8", "#EXT-X-STREAM-INF:BANDWIDTH=2000000", "720p/index.m3u8?foo=1"].join("\n");
    const m = rewritePlaylist(master, { ...ctx, requestUrl: new URL(`${ORIGIN}/v/ep1/v1/master.m3u8?t=TOK.EN&ik=1&start=42`) }).split("\n");
    expect(m[3]).toBe("480p/index.m3u8?start=42&ik=1&t=TOK.EN");
    expect(m[5]).toBe("720p/index.m3u8?foo=1&start=42&ik=1&t=TOK.EN");
    const plain = rewritePlaylist(master, { ...ctx, requestUrl: new URL(`${ORIGIN}/v/ep1/v1/master.m3u8?t=TOK.EN&ik=2`) });
    expect(plain).not.toContain("ik=");
    const media = rewritePlaylist(MEDIA_PL, { ...ctx, requestUrl: new URL(`${ORIGIN}/v/ep1/v1/720p/index.m3u8?ik=1&t=TOK.EN`) });
    expect(media).toContain("\nseg_00001.ts?t=TOK.EN\n");
  });
  it("keyDataUri inlines only our own AES-128 key", () => {
    expect(keyDataUri(new Uint8Array(16).fill(7))).toBe(EP1_KEY_DATA);
    const k = { ...ctx, keyDataUri: EP1_KEY_DATA };
    expect(rewritePlaylist(MEDIA_PL, k)).toContain(`#EXT-X-KEY:METHOD=AES-128,URI="${EP1_KEY_DATA}",IV=0x00000000000000000000000000000001`);
    const pl = [
      "#EXTM3U",
      '#EXT-X-KEY:METHOD=AES-128,URI="https://media.example.com/k/ep1/v1/key.bin"',
      '#EXT-X-KEY:METHOD=AES-128,URI="/k/ep2/v1/key.bin"',
      '#EXT-X-KEY:METHOD=AES-128,URI="https://evil.example.net/k/ep1/v1/key.bin"',
      '#EXT-X-KEY:METHOD=SAMPLE-AES,URI="KEY_URI_PLACEHOLDER"',
      '#EXT-X-MAP:URI="init.mp4"',
    ].join("\n");
    const out = rewritePlaylist(pl, k).split("\n");
    expect(out[1]).toBe(`#EXT-X-KEY:METHOD=AES-128,URI="${EP1_KEY_DATA}"`);
    expect(out[2]).toBe('#EXT-X-KEY:METHOD=AES-128,URI="/k/ep2/v1/key.bin?t=TOK.EN"');
    expect(out[3]).toBe('#EXT-X-KEY:METHOD=AES-128,URI="https://evil.example.net/k/ep1/v1/key.bin"');
    expect(out[4]).toBe('#EXT-X-KEY:METHOD=SAMPLE-AES,URI="/k/ep1/v1/key.bin?t=TOK.EN"');
    expect(out[5]).toBe('#EXT-X-MAP:URI="init.mp4?t=TOK.EN"');
  });
  it("withToken keeps fragments", () => {
    expect(withToken("a.ts#x", "T")).toBe("a.ts?t=T#x");
  });
  it("start=<sec> (app resume) carries to child playlists and becomes EXT-X-START", () => {
    const master = ["#EXTM3U", "#EXT-X-STREAM-INF:BANDWIDTH=900000", "480p/index.m3u8"].join("\n");
    const mctx = { ...ctx, requestUrl: new URL(`${ORIGIN}/v/ep1/v1/master.m3u8?t=TOK.EN&start=42`) };
    const m = rewritePlaylist(master, mctx).split("\n");
    expect(m[1]).toBe("#EXT-X-START:TIME-OFFSET=42,PRECISE=YES");
    expect(m[3]).toBe("480p/index.m3u8?start=42&t=TOK.EN");
    const media = rewritePlaylist(MEDIA_PL, { ...ctx, requestUrl: new URL(`${ORIGIN}/v/ep1/v1/480p/index.m3u8?start=42&t=TOK.EN`) });
    expect(media.split("\n")[1]).toBe("#EXT-X-START:TIME-OFFSET=42,PRECISE=YES");
    expect(media).toContain("\nseg_00001.ts?t=TOK.EN\n"); // segments unchanged
    for (const bad of ["abc", "-5", "0", "999999"]) {
      const u = new URL(`${ORIGIN}/v/ep1/v1/master.m3u8?t=TOK.EN&start=${bad}`);
      expect(rewritePlaylist(master, { ...ctx, requestUrl: u })).not.toContain("EXT-X-START");
    }
    expect(rewritePlaylist(MEDIA_PL, ctx)).not.toContain("EXT-X-START");
  });
});

describe("helpers", () => {
  it("parseRange", () => {
    expect(parseRange("bytes=0-99", 1000)).toEqual({ start: 0, end: 99 });
    expect(parseRange("bytes=900-", 1000)).toEqual({ start: 900, end: 999 });
    expect(parseRange("bytes=-100", 1000)).toEqual({ start: 900, end: 999 });
    expect(parseRange("bytes=0-5000", 1000)).toEqual({ start: 0, end: 999 });
    expect(parseRange("bytes=2000-", 1000)).toBe("unsatisfiable");
    expect(parseRange("bytes=0-1,5-6", 1000)).toBeNull();
    expect(parseRange(null, 1000)).toBeNull();
  });
  it("objectKey rejects traversal", () => {
    expect(objectKey(new URL(`${ORIGIN}/v/a/b/c.ts`))).toBe("v/a/b/c.ts");
    // URL parsing already collapses literal/%2e dot segments (scope check still applies);
    // encoded slashes are decoded by us, so catch "..%2F" here.
    expect(objectKey(new URL(`${ORIGIN}/v/a/%2e%2e/k/x`))).toBe("v/k/x");
    expect(objectKey(new URL(`${ORIGIN}/v/a/..%2Fk%2Fx`))).toBeNull();
    expect(objectKey(new URL(`${ORIGIN}/v//a`))).toBeNull();
    expect(objectKey(new URL(`${ORIGIN}/%E0%A4%A`))).toBeNull();
  });
});

describe("routes", () => {
  it("catalog is public with 60s cache, ETag + 304, then served from edge cache", async () => {
    const r1 = await call("/catalog/v1.json");
    expect(r1.status).toBe(200);
    expect(r1.headers.get("Cache-Control")).toBe("public, max-age=60, stale-while-revalidate=600");
    expect(r1.headers.get("Content-Type")).toContain("application/json");
    expect(r1.headers.get("X-Content-Type-Options")).toBe("nosniff");
    expect(await r1.json()).toEqual({ version: 7, series: [] });
    const etag = r1.headers.get("ETag")!;
    expect(etag).toBeTruthy();
    const r2 = await call("/catalog/v1.json");
    expect(r2.headers.get("X-Kahani-Cache")).toBe("HIT");
    await r2.arrayBuffer();
    const r3 = await call("/catalog/v1.json", { headers: { "If-None-Match": etag } });
    expect(r3.status).toBe(304);
  });

  it("posters are public and immutable", async () => {
    const r = await call("/p/series/abc/1234abcd.webp");
    expect(r.status).toBe(200);
    expect(r.headers.get("Cache-Control")).toBe("public, max-age=31536000, immutable");
    expect(r.headers.get("Content-Type")).toBe("image/webp");
    await r.arrayBuffer();
  });

  it("protected paths need a token (403)", async () => {
    for (const p of ["/v/ep1/v1/master.m3u8", "/v/ep1/v1/720p/seg_00001.ts", "/k/ep1/v1/key.bin", "/s/sh1/v1/master.m3u8"]) {
      const r = await call(p);
      expect(r.status, p).toBe(403);
      expect(await r.json()).toEqual({ error: "missing" });
    }
    const exp = await call(`/v/ep1/v1/master.m3u8?t=${await tok({ exp: now() - 5 })}`);
    expect(exp.status).toBe(403);
    expect(await exp.json()).toEqual({ error: "expired" });
    const wrong = await call(`/v/ep1/v1/master.m3u8?t=${await tok({ s: "v/ep9/v1/", k: "k/ep9/v1/" })}`);
    expect(wrong.status).toBe(403);
    expect(await wrong.json()).toEqual({ error: "wrong_scope" });
    const short = await call(`/s/sh1/v1/master.m3u8?t=${await tok()}`);
    expect(short.status).toBe(403);
    await short.arrayBuffer();
  });

  it("REVOKED_USERS refuses that user's valid tokens on every protected path", async () => {
    const revokedEnv = { ...(env as unknown as Env), REVOKED_USERS: " user-9 , user-7" };
    const callAs = async (path: string, e: Env) => {
      const ctx = createExecutionContext();
      const res = await worker.fetch(new Request(`${ORIGIN}${path}`), e, ctx);
      await waitOnExecutionContext(ctx);
      return res;
    };
    for (const p of ["/v/ep1/v1/master.m3u8", "/v/ep1/v1/720p/seg_00001.ts", "/k/ep1/v1/key.bin"]) {
      const bad = await callAs(`${p}?t=${await tok({ u: "user-9" })}`, revokedEnv);
      expect(bad.status, p).toBe(403);
      expect(await bad.json()).toEqual({ error: "revoked" });
      const ok = await callAs(`${p}?t=${await tok({ u: "user-1" })}`, revokedEnv);
      expect(ok.status, p).toBe(200);
      await ok.arrayBuffer();
    }
    // Unset again: the same token works.
    const back = await callAs(`/k/ep1/v1/key.bin?t=${await tok({ u: "user-9" })}`, env as unknown as Env);
    expect(back.status).toBe(200);
    await back.arrayBuffer();
  });

  it("master and media playlists are rewritten with the same token and never cached publicly", async () => {
    const t = await tok();
    const m = await call(`/v/ep1/v1/master.m3u8?t=${t}`);
    expect(m.status).toBe(200);
    expect(m.headers.get("Content-Type")).toBe("application/vnd.apple.mpegurl");
    expect(m.headers.get("Cache-Control")).toBe("private, no-store");
    const mt = await text(m);
    expect(mt).toContain(`720p/index.m3u8?t=${t}`);
    // MIN_VIDEO_SIDE defaults to 720: the 480p variant is not offered.
    expect(mt).not.toContain("480p/index.m3u8");
    const p = await call(`/v/ep1/v1/720p/index.m3u8?t=${t}`);
    const pt = await text(p);
    expect(pt).toContain(`#EXT-X-KEY:METHOD=AES-128,URI="/k/ep1/v1/key.bin?t=${t}"`);
    expect(pt).toContain(`seg_00002.ts?t=${t}`);
  });

  it("shorts tokens work on /s/", async () => {
    const t = await tok({ s: "s/sh1/v1/", k: "k/sh1/v1/" });
    const r = await call(`/s/sh1/v1/master.m3u8?t=${t}`);
    expect(r.status).toBe(200);
    expect(await text(r)).toContain(`?t=${t}`);
  });

  it("segments: cached at edge keyed without token, range requests work", async () => {
    const a = await call(`/v/ep1/v1/720p/seg_00002.ts?t=${await tok({ u: "a" })}`);
    expect(a.status).toBe(200);
    expect(a.headers.get("X-Kahani-Cache")).toBe("MISS");
    expect(a.headers.get("Content-Type")).toBe("video/mp2t");
    expect(a.headers.get("Accept-Ranges")).toBe("bytes");
    expect(new Uint8Array(await a.arrayBuffer())).toEqual(SEGMENT);
    // a different user's token => same cache entry
    const b = await call(`/v/ep1/v1/720p/seg_00002.ts?t=${await tok({ u: "b" })}`);
    expect(b.headers.get("X-Kahani-Cache")).toBe("HIT");
    expect(b.headers.get("Content-Length")).toBe("1000");
    expect(b.headers.get("Cache-Control")).toBe("private, max-age=14400, immutable");
    expect(new Uint8Array(await b.arrayBuffer())).toEqual(SEGMENT);
    const r = await call(`/v/ep1/v1/720p/seg_00002.ts?t=${await tok()}`, { headers: { Range: "bytes=10-19" } });
    expect(r.status).toBe(206);
    expect(r.headers.get("Content-Range")).toBe("bytes 10-19/1000");
    expect(r.headers.get("Content-Length")).toBe("10");
    expect(Array.from(new Uint8Array(await r.arrayBuffer()))).toEqual(Array.from(SEGMENT.slice(10, 20)));
    const bad = await call(`/v/ep1/v1/720p/seg_00002.ts?t=${await tok()}`, { headers: { Range: "bytes=5000-" } });
    expect(bad.status).toBe(416);
    // a cached segment still needs a valid token
    const no = await call(`/v/ep1/v1/720p/seg_00002.ts`);
    expect(no.status).toBe(403);
    await no.arrayBuffer();
  });

  it("segment miss is streamed (full length) and fills the edge cache", async () => {
    const t = await tok();
    const a = await call(`/v/ep1/v1/360p/seg_00001.ts?t=${t}`);
    expect(a.headers.get("X-Kahani-Cache")).toBe("MISS");
    expect(a.headers.get("Content-Length")).toBe("1000");
    expect(a.headers.get("ETag")).toBeTruthy();
    expect(new Uint8Array(await a.arrayBuffer())).toEqual(SEGMENT);
    const b = await call(`/v/ep1/v1/360p/seg_00001.ts?t=${t}`);
    expect(b.headers.get("X-Kahani-Cache")).toBe("HIT");
    expect(new Uint8Array(await b.arrayBuffer())).toEqual(SEGMENT);
  });

  it("Range on a cache miss still answers 206, then the next request hits", async () => {
    const t = await tok();
    const r = await call(`/v/ep1/v1/360p/seg_00002.ts?t=${t}`, { headers: { Range: "bytes=0-9" } });
    expect(r.status).toBe(206);
    expect(r.headers.get("X-Kahani-Cache")).toBe("MISS");
    expect(Array.from(new Uint8Array(await r.arrayBuffer()))).toEqual(Array.from(SEGMENT.slice(0, 10)));
    const full = await call(`/v/ep1/v1/360p/seg_00002.ts?t=${t}`);
    expect(full.headers.get("X-Kahani-Cache")).toBe("HIT");
    expect(new Uint8Array(await full.arrayBuffer())).toEqual(SEGMENT);
  });

  it("HEAD on a segment miss: headers only", async () => {
    const r = await call(`/v/ep1/v1/360p/seg_00003.ts?t=${await tok()}`, { method: "HEAD" });
    expect(r.status).toBe(200);
    expect(r.headers.get("Content-Length")).toBe("1000");
    expect(await text(r)).toBe("");
  });

  it("key: kept by the Worker a few minutes, still private no-store and token-checked", async () => {
    const t = await tok({ s: "v/ep3/v1/", k: "k/ep3/v1/" });
    const first = await call(`/k/ep3/v1/key.bin?t=${t}`);
    expect(new Uint8Array(await first.arrayBuffer())).toEqual(new Uint8Array(16).fill(3));
    await env.MEDIA.delete("k/ep3/v1/key.bin"); // later reads must not need R2
    const mem = await call(`/k/ep3/v1/key.bin?t=${t}`);
    expect(mem.status).toBe(200);
    expect(mem.headers.get("Cache-Control")).toBe("private, no-store");
    expect(new Uint8Array(await mem.arrayBuffer())).toEqual(new Uint8Array(16).fill(3));
    clearKeyMemory(); // another isolate: edge cache
    const edge = await call(`/k/ep3/v1/key.bin?t=${t}`);
    expect(edge.status).toBe(200);
    expect(new Uint8Array(await edge.arrayBuffer())).toEqual(new Uint8Array(16).fill(3));
    const noTok = await call(`/k/ep3/v1/key.bin`);
    expect(noTok.status).toBe(403);
    await noTok.arrayBuffer();
    const wrong = await call(`/k/ep3/v1/key.bin?t=${await tok()}`);
    expect(wrong.status).toBe(403);
    await wrong.arrayBuffer();
    // the internal cache path is never served
    const internal = await call(`/__key-cache/k/ep3/v1/key.bin?t=${t}`);
    expect(internal.status).toBe(404);
    await internal.arrayBuffer();
  });

  it("key: only with matching key scope, private no-store", async () => {
    const k = await call(`/k/ep1/v1/key.bin?t=${await tok()}`);
    expect(k.status).toBe(200);
    expect(k.headers.get("Cache-Control")).toBe("private, no-store");
    expect(new Uint8Array(await k.arrayBuffer())).toEqual(new Uint8Array(16).fill(7));
    const other = await call(`/k/ep2/v1/key.bin?t=${await tok()}`);
    expect(other.status).toBe(403);
    await other.arrayBuffer();
  });

  it("never serves incoming/ or unknown paths; rejects writes", async () => {
    const r = await call("/incoming/raw.mp4");
    expect(r.status).toBe(404);
    await r.arrayBuffer();
    const put = await call("/catalog/v1.json", { method: "PUT", body: "x" });
    expect(put.status).toBe(405);
    await put.arrayBuffer();
    const missing = await call(`/v/ep1/v1/720p/seg_09999.ts?t=${await tok()}`);
    expect(missing.status).toBe(404);
    await missing.arrayBuffer();
  });

  it("CORS only for the admin origin", async () => {
    const ok = await call("/catalog/v1.json", { headers: { Origin: "https://admin.example.com" } });
    expect(ok.headers.get("Access-Control-Allow-Origin")).toBe("https://admin.example.com");
    await ok.arrayBuffer();
    const no = await call("/catalog/v1.json", { headers: { Origin: "https://evil.example" } });
    expect(no.headers.get("Access-Control-Allow-Origin")).toBeNull();
    await no.arrayBuffer();
    const pre = await call("/v/ep1/v1/master.m3u8", { method: "OPTIONS", headers: { Origin: "https://admin.example.com" } });
    expect(pre.status).toBe(204);
    expect(pre.headers.get("Access-Control-Allow-Headers")).toContain("Range");
    const preBad = await call("/v/ep1/v1/master.m3u8", { method: "OPTIONS", headers: { Origin: "https://evil.example" } });
    expect(preBad.status).toBe(403);
  });

  it("HEAD returns headers without a body", async () => {
    const r = await call("/catalog/v1.json", { method: "HEAD" });
    expect(r.status).toBe(200);
    expect(await text(r)).toBe("");
  });

  it("ik=1: master passes it on; the variant playlist carries the key inline", async () => {
    const t = await tok();
    const m = await text(await call(`/v/ep1/v1/master_ik.m3u8?t=${t}&ik=1`));
    expect(m).toContain(`720p/index.m3u8?ik=1&t=${t}`);
    expect(m).not.toContain("data:");
    const v = await call(`/v/ep1/v1/720p/index.m3u8?ik=1&t=${t}`);
    expect(v.status).toBe(200);
    expect(v.headers.get("Cache-Control")).toBe("private, no-store");
    const vt = await text(v);
    expect(vt).toContain(`#EXT-X-KEY:METHOD=AES-128,URI="${EP1_KEY_DATA}",IV=0x00000000000000000000000000000001`);
    expect(vt).not.toContain("/k/ep1/v1/key.bin");
    expect(vt).toContain(`seg_00001.ts?t=${t}`);
  });

  it("ik: no ik, bad token, mismatched key scope or missing key => today's output", async () => {
    const t = await tok();
    const plain = await text(await call(`/v/ep1/v1/720p/index.m3u8?t=${t}`));
    expect(plain).toContain(`URI="/k/ep1/v1/key.bin?t=${t}"`);
    const bad = await call(`/v/ep1/v1/720p/index.m3u8?ik=1&t=${await tok({ exp: now() - 5 })}`);
    expect(bad.status).toBe(403);
    expect(await text(bad)).not.toContain("data:");
    const none = await call(`/v/ep1/v1/720p/index.m3u8?ik=1`);
    expect(none.status).toBe(403);
    await none.arrayBuffer();
    // A token whose key scope is another episode's would not get key.bin, so no inline key.
    const other = await tok({ k: "k/ep2/v1/" });
    const mism = await text(await call(`/v/ep1/v1/720p/index.m3u8?ik=1&t=${other}`));
    expect(mism).toContain(`URI="/k/ep1/v1/key.bin?t=${other}"`);
    expect(mism).not.toContain("data:");
    const t4 = await tok({ s: "v/ep4/v1/", k: "k/ep4/v1/" });
    const missing = await text(await call(`/v/ep4/v1/720p/index.m3u8?ik=1&t=${t4}`));
    expect(missing).toContain(`URI="/k/ep4/v1/key.bin?t=${t4}"`);
  });

  it("ik=1: the key read starts with the playlist read (cold key, cold playlist)", async () => {
    clearKeyMemory();
    await env.MEDIA.put("v/ep5/v1/720p/index.m3u8", MEDIA_PL);
    await env.MEDIA.put("k/ep5/v1/key.bin", new Uint8Array(16).fill(5));
    const t = await tok({ s: "v/ep5/v1/", k: "k/ep5/v1/" });
    const media = env.MEDIA as R2Bucket;
    const realGet = media.get.bind(media);
    const order: string[] = [];
    let release!: () => void;
    const playlistGate = new Promise<void>((r) => (release = r));
    media.get = (async (k: string, o?: R2GetOptions) => {
      order.push(`start ${k}`);
      if (k.endsWith(".m3u8")) await playlistGate; // a slow playlist read
      return realGet(k, o);
    }) as typeof media.get;
    try {
      const pending = call(`/v/ep5/v1/720p/index.m3u8?ik=1&t=${t}`);
      for (let i = 0; i < 50 && order.length < 2; i++) await new Promise((r) => setTimeout(r, 1));
      // Both reads are running while the playlist read is still held back.
      expect([...order].sort()).toEqual(["start k/ep5/v1/key.bin", "start v/ep5/v1/720p/index.m3u8"]);
      release();
      const body = await text(await pending);
      expect(body).toContain("data:application/octet-stream;base64,BQUFBQUFBQUFBQUFBQUFBQ==");
    } finally {
      media.get = realGet;
    }
  });

  it("ik=1: a key missing from R2 is remembered for 60 s (no R2 read per playlist)", async () => {
    clearKeyMemory();
    await env.MEDIA.put("v/ep6/v1/720p/index.m3u8", MEDIA_PL);
    await env.MEDIA.put("v/ep6/v1/480p/index.m3u8", MEDIA_PL);
    const t = await tok({ s: "v/ep6/v1/", k: "k/ep6/v1/" });
    const media = env.MEDIA as R2Bucket;
    const realGet = media.get.bind(media);
    const keyReads: string[] = [];
    media.get = (async (k: string, o?: R2GetOptions) => {
      if (k.startsWith("k/")) keyReads.push(k);
      return realGet(k, o);
    }) as typeof media.get;
    try {
      for (const v of ["720p", "480p", "720p"]) {
        const body = await text(await call(`/v/ep6/v1/${v}/index.m3u8?ik=1&t=${t}`));
        expect(body).toContain(`URI="/k/ep6/v1/key.bin?t=${t}"`); // today's key URL
      }
      expect(keyReads).toEqual(["k/ep6/v1/key.bin"]);
      // key.bin itself ignores the inline path's miss memory: it reads R2
      // (404 now) and serves the key as soon as it is uploaded.
      expect((await call(`/k/ep6/v1/key.bin?t=${t}`)).status).toBe(404);
      expect(keyReads).toHaveLength(2);
      await env.MEDIA.put("k/ep6/v1/key.bin", new Uint8Array(16).fill(6));
      const late = await call(`/k/ep6/v1/key.bin?t=${t}`);
      expect(late.status).toBe(200);
      expect(new Uint8Array(await late.arrayBuffer())).toEqual(new Uint8Array(16).fill(6));
      clearKeyMemory(); // another isolate (or 60 s later): the inline path asks R2 again
      const fixed = await text(await call(`/v/ep6/v1/720p/index.m3u8?ik=1&t=${t}`));
      expect(fixed).toContain("data:application/octet-stream;base64,");
    } finally {
      media.get = realGet;
    }
  });

  it("catalog: edge copy served for 24 h, refreshed in the background once older than 60 s", async () => {
    clearCatalogRefresh();
    const path = "/catalog/swr.json";
    await env.MEDIA.put("catalog/swr.json", JSON.stringify({ version: 1 }), { httpMetadata: { contentType: "application/json" } });
    const a = await call(path);
    expect(a.headers.get("X-Kahani-Cache")).toBe("MISS");
    expect(a.headers.get("Cache-Control")).toBe("public, max-age=60, stale-while-revalidate=600");
    expect(a.headers.get("X-Kahani-Fetched-At")).toBeNull(); // internal stamp never leaks
    expect(await a.json()).toEqual({ version: 1 });

    // Published v2; the edge copy is fresh (<60 s) so it is served without touching R2.
    await env.MEDIA.put("catalog/swr.json", JSON.stringify({ version: 2 }), { httpMetadata: { contentType: "application/json" } });
    const b = await call(path);
    expect(b.headers.get("X-Kahani-Cache")).toBe("HIT");
    expect(await b.json()).toEqual({ version: 1 });

    // Age the edge copy past 60 s: still served at once (stale), refresh runs after the response.
    const ck = new Request(`${ORIGIN}${path}`);
    const old = (await caches.default.match(ck))!;
    const h = new Headers(old.headers);
    h.set("X-Kahani-Fetched-At", String(Date.now() - 120_000));
    await caches.default.put(ck, new Response(await old.arrayBuffer(), { headers: h }));
    clearCatalogRefresh();
    const c = await call(path);
    expect(c.headers.get("X-Kahani-Cache")).toBe("HIT");
    expect(await c.json()).toEqual({ version: 1 });
    const d = await call(path);
    expect(d.headers.get("X-Kahani-Cache")).toBe("HIT");
    expect(d.headers.get("Cache-Control")).toBe("public, max-age=60, stale-while-revalidate=600");
    expect(await d.json()).toEqual({ version: 2 });
    const stored = (await caches.default.match(ck))!;
    expect(stored.headers.get("Cache-Control")).toBe("public, max-age=86400");
    await stored.arrayBuffer();
  });

  it("catalog: an edge copy without a stamp (older Worker) is refreshed; a removed catalog is dropped", async () => {
    clearCatalogRefresh();
    const path = "/catalog/legacy.json";
    const ck = new Request(`${ORIGIN}${path}`);
    await caches.default.put(
      ck,
      new Response(JSON.stringify({ version: 0 }), { headers: { "Content-Type": "application/json", "Cache-Control": "public, max-age=3600", ETag: '"old"' } }),
    );
    await env.MEDIA.put("catalog/legacy.json", JSON.stringify({ version: 5 }), { httpMetadata: { contentType: "application/json" } });
    expect(await (await call(path)).json()).toEqual({ version: 0 });
    expect(await (await call(path)).json()).toEqual({ version: 5 });

    await env.MEDIA.delete("catalog/legacy.json");
    const h = new Headers((await caches.default.match(ck))!.headers);
    h.set("X-Kahani-Fetched-At", String(Date.now() - 120_000));
    await caches.default.put(ck, new Response(JSON.stringify({ version: 5 }), { headers: h }));
    clearCatalogRefresh();
    expect(await (await call(path)).json()).toEqual({ version: 5 }); // stale, removal noticed in background
    const gone = await call(path);
    expect(gone.status).toBe(404);
    await gone.arrayBuffer();
  });

  it("/healthz: tiny, no-store, GET and HEAD (connection warm-up)", async () => {
    const g = await call("/healthz");
    expect(g.status).toBe(200);
    expect(g.headers.get("Cache-Control")).toBe("private, no-store");
    expect(await text(g)).toBe("ok");
    const hd = await call("/healthz", { method: "HEAD" });
    expect(hd.status).toBe(200);
    expect(await text(hd)).toBe("");
  });
});

describe("minimum video quality", () => {
  // Exactly what package_hls.py writes (blank line after each variant).
  const MASTER = [
    "#EXTM3U",
    "#EXT-X-VERSION:6",
    '#EXT-X-STREAM-INF:BANDWIDTH=1912336,AVERAGE-BANDWIDTH=1704740,RESOLUTION=720x1280,CODECS="avc1.4d401f,mp4a.40.2"',
    "720p/index.m3u8",
    "",
    '#EXT-X-STREAM-INF:BANDWIDTH=4476034,AVERAGE-BANDWIDTH=4011251,RESOLUTION=1080x1920,CODECS="avc1.4d4028,mp4a.40.2"',
    "1080p/index.m3u8",
    "",
    '#EXT-X-STREAM-INF:BANDWIDTH=1164096,AVERAGE-BANDWIDTH=1025479,RESOLUTION=480x854,CODECS="avc1.4d401f,mp4a.40.2"',
    "480p/index.m3u8",
    "",
    '#EXT-X-STREAM-INF:BANDWIDTH=659504,AVERAGE-BANDWIDTH=604424,RESOLUTION=360x640,CODECS="avc1.4d401e,mp4a.40.2"',
    "360p/index.m3u8",
    "",
    '#EXT-X-STREAM-INF:BANDWIDTH=394048,AVERAGE-BANDWIDTH=365302,RESOLUTION=240x426,CODECS="avc1.4d4015,mp4a.40.2"',
    "240p/index.m3u8",
    "",
  ].join("\n");
  const uris = (pl: string) => pl.split("\n").filter((l) => l.trim() !== "" && !l.startsWith("#"));

  it("keeps only 720p and 1080p at 720, with their tags", () => {
    const out = dropLowVariants(MASTER, 720);
    expect(uris(out)).toEqual(["720p/index.m3u8", "1080p/index.m3u8"]);
    expect(out.match(/#EXT-X-STREAM-INF/g)?.length).toBe(2);
    expect(out).toContain("RESOLUTION=720x1280");
    expect(out).not.toContain("RESOLUTION=480x854");
    expect(out.startsWith("#EXTM3U\n#EXT-X-VERSION:6")).toBe(true);
  });

  it("480 floor keeps 480p; 0 keeps everything", () => {
    expect(uris(dropLowVariants(MASTER, 480))).toEqual(["720p/index.m3u8", "1080p/index.m3u8", "480p/index.m3u8"]);
    expect(dropLowVariants(MASTER, 0)).toBe(MASTER);
  });

  it("never removes every variant, and leaves media playlists alone", () => {
    const tiny = "#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1,RESOLUTION=240x426\n240p/index.m3u8\n";
    expect(dropLowVariants(tiny, 720)).toBe(tiny);
    expect(dropLowVariants(MEDIA_PL, 720)).toBe(MEDIA_PL);
  });

  it("drops low variants before tokens are added", () => {
    const ctx = { token: "TOK.EN", requestUrl: new URL(`${ORIGIN}/v/ep1/v1/master.m3u8?t=TOK.EN`), mediaBaseUrl: ORIGIN };
    const out = rewritePlaylist(dropLowVariants(MASTER, 720), ctx);
    expect(uris(out).every((u) => u.includes("t=TOK.EN"))).toBe(true);
    expect(uris(out).length).toBe(2);
  });

  it("MIN_VIDEO_SIDE: default 720, 0 turns it off, junk falls back", () => {
    expect(minVideoSide({})).toBe(720);
    expect(minVideoSide({ MIN_VIDEO_SIDE: "" })).toBe(720);
    expect(minVideoSide({ MIN_VIDEO_SIDE: "0" })).toBe(0);
    expect(minVideoSide({ MIN_VIDEO_SIDE: "480" })).toBe(480);
    expect(minVideoSide({ MIN_VIDEO_SIDE: "abc" })).toBe(720);
  });
});
