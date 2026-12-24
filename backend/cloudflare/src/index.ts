// Kahani media Worker — serves the PRIVATE R2 bucket `kahani-media`.
//
//   GET /catalog/v1.json            public, clients max-age=60; the edge keeps a copy 24 h and
//                                   refreshes it from R2 in the background once it is >60 s old
//   GET /p/...                      public posters/art, immutable
//   GET /v/<ep>/<ver>/...?t=[&ik=1] token-protected HLS (episodes); ik=1 (Android) puts the
//                                   AES key inline as a data: URI in the variant playlist
//   GET /s/<short>/<ver>/...?t=     token-protected HLS (shorts)
//   GET /k/<id>/<ver>/key.bin?t=    AES-128 key, token-protected; the Worker keeps it a few
//                                   minutes (memory + edge cache), clients never cache it
//   GET /healthz                    liveness + connection warm-up (tiny, no-store)
//
// Segments and raw playlists are cached at the edge keyed by PATH ONLY (the
// token is checked first, then stripped), so 100k viewers of one episode hit
// R2 once per data centre. A cache miss streams to the viewer while it fills
// the cache. Playlists are rewritten per request so every URI
// (segments, child playlists, EXT-X-KEY, EXT-X-MAP) carries the same token.

import { dropLowVariants, inlineKeyRequested, keyDataUri, rewritePlaylist } from "./playlist";
import { verifyToken } from "./token";

export interface Env {
  MEDIA: R2Bucket;
  MEDIA_BASE_URL?: string;
  MEDIA_TOKEN_SECRET: string;
  /** Comma-separated origins allowed to call the Worker from a browser (admin panel). */
  ADMIN_ORIGIN?: string;
  /**
   * Emergency switch: comma-separated user ids (the token's `u`) whose media
   * tokens are refused at once, before they expire (a scraping account, a
   * banned user). Set with `wrangler secret put REVOKED_USERS` (no redeploy of
   * code needed). Rotating MEDIA_TOKEN_SECRET on both sides revokes everyone.
   */
  REVOKED_USERS?: string;
  /**
   * Lowest quality offered to players, as the video's shorter side in pixels
   * (default 720: only 720p and 1080p are listed in master playlists). "0"
   * offers every quality again (480p/360p/240p for weak networks).
   */
  MIN_VIDEO_SIDE?: string;
}

/** MIN_VIDEO_SIDE as a number; default 720, invalid values fall back to it. */
export function minVideoSide(env: Pick<Env, "MIN_VIDEO_SIDE">): number {
  const raw = env.MIN_VIDEO_SIDE?.trim();
  if (raw === undefined || raw === "") return 720;
  const n = Number(raw);
  return Number.isFinite(n) && n >= 0 ? n : 720;
}

const CATALOG_CACHE = "public, max-age=60, stale-while-revalidate=600";
/** How long the edge keeps a catalog copy (served stale while it refreshes). */
const CATALOG_EDGE_TTL_SEC = 86400;
/** Older than this, a request triggers a background refresh from R2. */
const CATALOG_FRESH_MS = 60_000;
/** Internal header on the edge copy: when it was read from R2 (ms). Never sent to clients. */
const FETCHED_AT = "X-Kahani-Fetched-At";
const IMMUTABLE = "public, max-age=31536000, immutable";
/** What we store in the edge cache for versioned media (paths change when content changes). */
const EDGE_MEDIA_CACHE = "public, max-age=31536000, immutable";
/** What the player sees for segments: private, it may cache for the token lifetime. */
const CLIENT_SEGMENT_CACHE = "private, max-age=14400, immutable";
const NO_STORE = "private, no-store";
/** How long the Worker keeps a key.bin (keys never change for a <ver>). */
const KEY_TTL_SEC = 300;
const KEY_MEMORY_MAX = 500;
/** Objects larger than this are never buffered/cached by the Worker (legacy mp4s). */
const MAX_EDGE_OBJECT = 50 * 1024 * 1024;

const TYPES: Record<string, string> = {
  m3u8: "application/vnd.apple.mpegurl",
  ts: "video/mp2t",
  m4s: "video/iso.segment",
  mp4: "video/mp4",
  aac: "audio/aac",
  vtt: "text/vtt",
  webp: "image/webp",
  jpg: "image/jpeg",
  jpeg: "image/jpeg",
  png: "image/png",
  avif: "image/avif",
  json: "application/json; charset=utf-8",
  bin: "application/octet-stream",
};

function contentType(path: string, stored?: string): string {
  const ext = path.slice(path.lastIndexOf(".") + 1).toLowerCase();
  return TYPES[ext] ?? stored ?? "application/octet-stream";
}

function securityHeaders(h: Headers): void {
  h.set("X-Content-Type-Options", "nosniff");
  h.set("Referrer-Policy", "no-referrer");
  h.set("X-Frame-Options", "DENY");
  h.set("Content-Security-Policy", "default-src 'none'; frame-ancestors 'none'");
  h.set("Strict-Transport-Security", "max-age=31536000; includeSubDomains");
  h.set("Cross-Origin-Resource-Policy", "cross-origin");
  h.set("Permissions-Policy", "interest-cohort=()");
}

function allowedOrigin(req: Request, env: Env): string | null {
  const origin = req.headers.get("Origin");
  if (!origin || !env.ADMIN_ORIGIN) return null;
  const list = env.ADMIN_ORIGIN.split(",").map((s) => s.trim().replace(/\/$/, "")).filter(Boolean);
  return list.includes(origin) ? origin : null;
}

function finish(res: Response, req: Request, env: Env, cacheState?: "HIT" | "MISS"): Response {
  const out = new Response(req.method === "HEAD" ? null : res.body, res);
  securityHeaders(out.headers);
  const origin = allowedOrigin(req, env);
  if (origin) {
    out.headers.set("Access-Control-Allow-Origin", origin);
    out.headers.set("Access-Control-Expose-Headers", "Content-Length, Content-Range, ETag, X-Kahani-Cache");
  }
  out.headers.append("Vary", "Origin");
  if (cacheState) out.headers.set("X-Kahani-Cache", cacheState);
  return out;
}

function error(status: number, code: string): Response {
  return new Response(JSON.stringify({ error: code }), {
    status,
    headers: { "Content-Type": "application/json; charset=utf-8", "Cache-Control": NO_STORE },
  });
}

/** Validates and returns the object key (no leading slash) or null. */
export function objectKey(url: URL): string | null {
  let p: string;
  try {
    p = decodeURIComponent(url.pathname);
  } catch {
    return null;
  }
  if (!p.startsWith("/")) return null;
  p = p.slice(1);
  if (p === "" || p.length > 512) return null;
  if (p.includes("..") || p.includes("//") || p.includes("\\") || /[\u0000-\u001f\u007f]/.test(p)) return null;
  return p;
}

// ---------------------------------------------------------------- range ----

type ByteRange = { start: number; end: number } | "unsatisfiable" | null;

/** Parses a single `bytes=` range against `size`. Multi-range => null (serve full body). */
export function parseRange(header: string | null, size: number): ByteRange {
  if (!header) return null;
  const m = /^bytes=(\d*)-(\d*)$/.exec(header.trim());
  if (!m) return null;
  const [, a, b] = m;
  if (a === "" && b === "") return null;
  let start: number;
  let end: number;
  if (a === "") {
    const suffix = Number(b);
    if (suffix === 0) return "unsatisfiable";
    start = Math.max(0, size - suffix);
    end = size - 1;
  } else {
    start = Number(a);
    end = b === "" ? size - 1 : Math.min(Number(b), size - 1);
    if (b !== "" && Number(b) < start) return null;
  }
  if (start >= size || size === 0) return "unsatisfiable";
  return { start, end };
}

async function bodyResponse(l: Loaded, headers: Headers, rangeHeader: string | null): Promise<Response> {
  const h = new Headers(headers);
  h.set("Accept-Ranges", "bytes");
  if (!rangeHeader && !(l.body instanceof ArrayBuffer)) {
    // Edge-cache hit without Range: stream straight through.
    if (l.size >= 0) h.set("Content-Length", String(l.size));
    return new Response(l.body, { status: 200, headers: h });
  }
  const buf = await bytes(l);
  const size = buf.byteLength;
  const r = parseRange(rangeHeader, size);
  if (r === "unsatisfiable") {
    h.set("Content-Range", `bytes */${size}`);
    h.delete("Content-Length");
    return new Response(null, { status: 416, headers: h });
  }
  if (r) {
    h.set("Content-Range", `bytes ${r.start}-${r.end}/${size}`);
    h.set("Content-Length", String(r.end - r.start + 1));
    return new Response(buf.slice(r.start, r.end + 1), { status: 206, headers: h });
  }
  h.set("Content-Length", String(size));
  return new Response(buf, { status: 200, headers: h });
}

// ------------------------------------------------------------ edge cache ----

function cacheKeyFor(url: URL, key: string): Request {
  return new Request(`${url.origin}/${key}`, { method: "GET" });
}

interface Loaded {
  /** Streamed when possible; buffered for Range requests and playlists. */
  body: ReadableStream | ArrayBuffer | null;
  size: number;
  etag: string;
  type: string;
  hit: boolean;
}

async function bytes(l: Loaded): Promise<ArrayBuffer> {
  if (l.body instanceof ArrayBuffer) return l.body;
  return l.body ? new Response(l.body).arrayBuffer() : new ArrayBuffer(0);
}

/**
 * Returns the object's bytes from the edge cache or R2 (and fills the cache),
 * or a Response when the object is missing/too large to buffer.
 * `buffer`: read the whole object (Range requests, playlists); otherwise a miss
 * is streamed to the viewer while a copy fills the cache.
 */
async function loadCached(
  key: string,
  url: URL,
  env: Env,
  ctx: ExecutionContext,
  edgeCacheControl: string,
  req: Request,
  buffer: boolean,
): Promise<Loaded | Response> {
  const cache = caches.default;
  const ck = cacheKeyFor(url, key);
  const hit = await cache.match(ck);
  if (hit) {
    return {
      body: hit.body,
      size: Number(hit.headers.get("Content-Length") ?? -1),
      etag: hit.headers.get("ETag") ?? "",
      type: hit.headers.get("Content-Type") ?? contentType(key),
      hit: true,
    };
  }
  const obj = await env.MEDIA.get(key);
  if (!obj) return error(404, "not_found");
  if (obj.size > MAX_EDGE_OBJECT) {
    // Too big to buffer: stream straight from R2 (with R2-side range support).
    await obj.body.cancel();
    return streamFromR2(key, env, req);
  }
  const type = contentType(key, obj.httpMetadata?.contentType);
  const h = new Headers({
    "Content-Type": type,
    ETag: obj.httpEtag,
    "Cache-Control": edgeCacheControl,
    "Content-Length": String(obj.size),
  });
  if (!buffer) {
    // First byte goes out at once instead of after the whole R2 read.
    const [toViewer, toCache] = obj.body.tee();
    ctx.waitUntil(cache.put(ck, new Response(toCache, { headers: h })));
    return { body: toViewer, size: obj.size, etag: obj.httpEtag, type, hit: false };
  }
  const buf = await obj.arrayBuffer();
  ctx.waitUntil(cache.put(ck, new Response(buf.slice(0), { headers: h })));
  return { body: buf, size: buf.byteLength, etag: obj.httpEtag, type, hit: false };
}

// --------------------------------------------------------------- catalog ----

/** Catalog keys this isolate is refreshing, or refreshed recently (ms), so a burst of requests starts one R2 read. */
const catalogRefresh = new Map<string, number>();

/** For tests. */
export function clearCatalogRefresh(): void {
  catalogRefresh.clear();
}

/**
 * Reads the catalog from R2 and returns it with the edge-cache write (stamped
 * with when it was read). null when the object is gone.
 */
async function fetchCatalog(
  key: string,
  ck: Request,
  env: Env,
): Promise<{ buf: ArrayBuffer; etag: string; type: string; stored: Promise<void> } | null> {
  const obj = await env.MEDIA.get(key);
  if (!obj) return null;
  const buf = await obj.arrayBuffer();
  const type = contentType(key, obj.httpMetadata?.contentType);
  const stored = caches.default.put(
    ck,
    new Response(buf.slice(0), {
      headers: {
        "Content-Type": type,
        ETag: obj.httpEtag,
        "Content-Length": String(buf.byteLength),
        "Cache-Control": `public, max-age=${CATALOG_EDGE_TTL_SEC}`,
        [FETCHED_AT]: String(Date.now()),
      },
    }),
  );
  return { buf, etag: obj.httpEtag, type, stored };
}

/**
 * Catalog from the edge copy when there is one (stale-while-revalidate: a copy
 * older than CATALOG_FRESH_MS is still served, and refreshed from R2 in the
 * background), otherwise from R2. Only a cold data centre waits for R2.
 */
async function loadCatalog(key: string, url: URL, env: Env, ctx: ExecutionContext): Promise<Loaded | Response> {
  const ck = cacheKeyFor(url, key);
  const hit = await caches.default.match(ck);
  if (hit) {
    const fetchedAt = Number(hit.headers.get(FETCHED_AT) ?? 0);
    const now = Date.now();
    const last = catalogRefresh.get(key) ?? 0;
    if (!(now - fetchedAt < CATALOG_FRESH_MS) && !(now - last < CATALOG_FRESH_MS)) {
      catalogRefresh.set(key, now);
      ctx.waitUntil(
        fetchCatalog(key, ck, env)
          .then(async (r) => {
            // Removed from R2: drop the edge copy rather than serve it for a day.
            if (!r) await caches.default.delete(ck);
            else await r.stored;
          })
          // Failed: let the next request try again.
          .catch(() => void catalogRefresh.delete(key)),
      );
    }
    return {
      body: hit.body,
      size: Number(hit.headers.get("Content-Length") ?? -1),
      etag: hit.headers.get("ETag") ?? "",
      type: hit.headers.get("Content-Type") ?? contentType(key),
      hit: true,
    };
  }
  const r = await fetchCatalog(key, ck, env);
  if (!r) return error(404, "not_found");
  ctx.waitUntil(r.stored);
  catalogRefresh.set(key, Date.now());
  return { body: r.buf, size: r.buf.byteLength, etag: r.etag, type: r.type, hit: false };
}

// ------------------------------------------------------------------ keys ----

/** Keys this isolate has read recently (the player asks for one on every start). */
const keyMemory = new Map<string, { bytes: ArrayBuffer; until: number }>();

/**
 * Keys this isolate found missing in R2, until when (ms). Broken content with
 * ik=1 would otherwise read R2 on every variant playlist request.
 */
const keyMissing = new Map<string, number>();
/** How long a missing key.bin is remembered as missing (isolate memory only). */
export const KEY_MISSING_TTL_MS = 60_000;

/** For tests. */
export function clearKeyMemory(): void {
  keyMemory.clear();
  keyMissing.clear();
}

/** Edge-cache entry for a key: a path the Worker never serves, so only this code reads it. */
function keyCacheRequest(url: URL, key: string): Request {
  return new Request(`${url.origin}/__key-cache/${key}`, { method: "GET" });
}

/**
 * key.bin bytes from isolate memory, the edge cache (short TTL) or R2, or null.
 * Only called after the token check. `rememberMiss` (the inline-key path
 * only) reads and writes the missing-key memory; the plain key.bin route
 * (iOS, requests without ik=1) never does, so a key uploaded a moment after
 * an early inline read is served at once.
 */
async function loadKey(
  key: string,
  url: URL,
  env: Env,
  ctx: ExecutionContext,
  rememberMiss = false,
): Promise<ArrayBuffer | null> {
  const now = Date.now();
  const mem = keyMemory.get(key);
  if (mem && mem.until > now) return mem.bytes;
  keyMemory.delete(key);
  const missingUntil = rememberMiss ? keyMissing.get(key) : undefined;
  if (missingUntil !== undefined) {
    if (missingUntil > now) return null;
    keyMissing.delete(key);
  }
  const remember = (bytes: ArrayBuffer) => {
    if (keyMemory.size >= KEY_MEMORY_MAX) keyMemory.delete(keyMemory.keys().next().value as string);
    keyMemory.set(key, { bytes, until: now + KEY_TTL_SEC * 1000 });
    return bytes;
  };
  const cache = caches.default;
  const ck = keyCacheRequest(url, key);
  const hit = await cache.match(ck);
  if (hit) return remember(await hit.arrayBuffer());
  const obj = await env.MEDIA.get(key);
  if (!obj) {
    if (rememberMiss) {
      if (keyMissing.size >= KEY_MEMORY_MAX) keyMissing.delete(keyMissing.keys().next().value as string);
      keyMissing.set(key, now + KEY_MISSING_TTL_MS);
    }
    return null;
  }
  const bytes = await obj.arrayBuffer();
  ctx.waitUntil(
    cache.put(
      ck,
      new Response(bytes.slice(0), {
        headers: { "Content-Type": "application/octet-stream", "Cache-Control": `public, max-age=${KEY_TTL_SEC}` },
      }),
    ),
  );
  return remember(bytes);
}

async function streamFromR2(key: string, env: Env, req: Request): Promise<Response> {
  const rangeHeader = req.headers.get("Range");
  const obj = await env.MEDIA.get(key, rangeHeader ? { range: req.headers } : undefined);
  if (!obj) return error(404, "not_found");
  const h = new Headers({
    "Content-Type": contentType(key, obj.httpMetadata?.contentType),
    ETag: obj.httpEtag,
    "Accept-Ranges": "bytes",
  });
  const r = (obj as R2ObjectBody).range as { offset?: number; length?: number } | undefined;
  if (rangeHeader && r && typeof r.offset === "number") {
    const len = r.length ?? obj.size - r.offset;
    h.set("Content-Range", `bytes ${r.offset}-${r.offset + len - 1}/${obj.size}`);
    h.set("Content-Length", String(len));
    return new Response((obj as R2ObjectBody).body, { status: 206, headers: h });
  }
  h.set("Content-Length", String(obj.size));
  return new Response((obj as R2ObjectBody).body, { status: 200, headers: h });
}

function notModified(req: Request, etag: string, headers: Headers): Response | null {
  const inm = req.headers.get("If-None-Match");
  if (!inm || !etag) return null;
  const tags = inm.split(",").map((s) => s.trim().replace(/^W\//, ""));
  if (tags.includes(etag) || tags.includes("*")) return new Response(null, { status: 304, headers });
  return null;
}

// ---------------------------------------------------------------- routes ----

async function servePublic(
  key: string,
  url: URL,
  req: Request,
  env: Env,
  ctx: ExecutionContext,
  cacheControl: string,
  catalog = false,
): Promise<Response> {
  const loaded = catalog
    ? await loadCatalog(key, url, env, ctx)
    : await loadCached(key, url, env, ctx, cacheControl, req, req.headers.has("Range"));
  if (loaded instanceof Response) return finish(loaded, req, env);
  const h = new Headers({ "Content-Type": loaded.type, "Cache-Control": cacheControl, ETag: loaded.etag });
  const state = loaded.hit ? "HIT" : "MISS";
  const nm = notModified(req, loaded.etag, h);
  if (nm) {
    if (loaded.body && !(loaded.body instanceof ArrayBuffer)) await loaded.body.cancel();
    return finish(nm, req, env, state);
  }
  return finish(await bodyResponse(loaded, h, req.headers.get("Range")), req, env, state);
}

let revokedSource: string | undefined;
let revokedSet = new Set<string>();

/** True when REVOKED_USERS lists this user id (parsed once per value). */
export function isRevoked(env: Env, userId: string): boolean {
  const raw = env.REVOKED_USERS ?? "";
  if (raw !== revokedSource) {
    revokedSource = raw;
    revokedSet = new Set(raw.split(",").map((s) => s.trim()).filter((s) => s.length > 0));
  }
  return revokedSet.size > 0 && revokedSet.has(userId);
}

async function serveProtected(key: string, url: URL, req: Request, env: Env, ctx: ExecutionContext): Promise<Response> {
  const token = url.searchParams.get("t");
  const check = await verifyToken(env.MEDIA_TOKEN_SECRET, token, key);
  if (!check.ok) return finish(error(403, check.reason), req, env);
  if (isRevoked(env, check.payload.u)) return finish(error(403, "revoked"), req, env);

  if (key.startsWith("k/")) {
    const buf = await loadKey(key, url, env, ctx);
    if (!buf) return finish(error(404, "not_found"), req, env);
    return finish(
      new Response(buf, {
        headers: {
          "Content-Type": "application/octet-stream",
          "Content-Length": String(buf.byteLength),
          "Cache-Control": NO_STORE,
        },
      }),
      req,
      env,
    );
  }

  const playlist = key.endsWith(".m3u8");
  const [, id, ver] = key.split("/");
  const keyKey = `k/${id}/${ver}/key.bin`;
  // ik=1 (Android): put the key itself in the variant playlist, saving the
  // player one round trip. Only when this same token would be accepted for
  // key.bin, so the key is exposed exactly as much as today (this response
  // is per viewer, no-store and token-gated). Otherwise: today's key URL.
  // The key read starts now, alongside the playlist read (a cold key would
  // otherwise add an R2 read after it). Master playlists carry no key, so
  // theirs is only read if one turns out to have an #EXT-X-KEY after all.
  const inlineOk = playlist && inlineKeyRequested(url) && check.payload.k + "key.bin" === keyKey;
  const loadInlineKey = () => loadKey(keyKey, url, env, ctx, true).catch(() => null);
  const keyP = inlineOk && !key.endsWith("/master.m3u8") ? loadInlineKey() : null;
  const loaded = await loadCached(key, url, env, ctx, EDGE_MEDIA_CACHE, req, playlist || req.headers.has("Range"));
  if (loaded instanceof Response) return finish(loaded, req, env);
  const state = loaded.hit ? "HIT" : "MISS";

  if (playlist) {
    const source = new TextDecoder().decode(await bytes(loaded));
    let inlineKey: string | undefined;
    if (inlineOk && source.includes("#EXT-X-KEY")) {
      const buf = await (keyP ?? loadInlineKey());
      if (buf && buf.byteLength === 16) inlineKey = keyDataUri(new Uint8Array(buf));
    }
    const filtered = key.endsWith("/master.m3u8") ? dropLowVariants(source, minVideoSide(env)) : source;
    const text = rewritePlaylist(filtered, {
      token: token as string,
      requestUrl: url,
      mediaBaseUrl: env.MEDIA_BASE_URL,
      keyPath: `/${keyKey}`,
      keyDataUri: inlineKey,
    });
    // Contains the viewer's token => never cache in shared caches.
    return finish(
      new Response(text, {
        headers: { "Content-Type": TYPES.m3u8, "Cache-Control": NO_STORE },
      }),
      req,
      env,
      state,
    );
  }

  const h = new Headers({ "Content-Type": loaded.type, "Cache-Control": CLIENT_SEGMENT_CACHE, ETag: loaded.etag });
  return finish(await bodyResponse(loaded, h, req.headers.get("Range")), req, env, state);
}

export async function handle(req: Request, env: Env, ctx: ExecutionContext): Promise<Response> {
  const url = new URL(req.url);

  if (req.method === "OPTIONS") {
    const origin = allowedOrigin(req, env);
    const h = new Headers({ Vary: "Origin" });
    if (origin) {
      h.set("Access-Control-Allow-Origin", origin);
      h.set("Access-Control-Allow-Methods", "GET, HEAD, OPTIONS");
      h.set("Access-Control-Allow-Headers", "Range, If-None-Match");
      h.set("Access-Control-Max-Age", "86400");
    }
    const res = new Response(null, { status: origin ? 204 : 403, headers: h });
    securityHeaders(res.headers);
    return res;
  }
  if (req.method !== "GET" && req.method !== "HEAD") {
    const res = finish(error(405, "method_not_allowed"), req, env);
    res.headers.set("Allow", "GET, HEAD, OPTIONS");
    return res;
  }
  if (url.pathname === "/healthz") return finish(new Response("ok", { headers: { "Cache-Control": NO_STORE } }), req, env);

  const key = objectKey(url);
  if (!key) return finish(error(400, "bad_path"), req, env);

  if (/^catalog\/[A-Za-z0-9._-]+\.json$/.test(key)) return servePublic(key, url, req, env, ctx, CATALOG_CACHE, true);
  if (key.startsWith("p/")) return servePublic(key, url, req, env, ctx, IMMUTABLE);
  if (/^[vsk]\//.test(key)) return serveProtected(key, url, req, env, ctx);
  // incoming/ (raw uploads) and everything else is never served.
  return finish(error(404, "not_found"), req, env);
}

export default {
  async fetch(req: Request, env: Env, ctx: ExecutionContext): Promise<Response> {
    try {
      return await handle(req, env, ctx);
    } catch {
      // Never echo internals (paths, tokens) in errors.
      return finish(error(500, "internal"), req, env);
    }
  },
} satisfies ExportedHandler<Env>;
