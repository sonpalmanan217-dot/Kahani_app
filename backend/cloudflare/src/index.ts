// Kahani media Worker — serves the PRIVATE R2 bucket `kahani-media`.
//
//   GET /catalog/v1.json            public, 60 s edge cache (+ stale-while-revalidate)
//   GET /p/...                      public posters/art, immutable
//   GET /v/<ep>/<ver>/...?t=        token-protected HLS (episodes)
//   GET /s/<short>/<ver>/...?t=     token-protected HLS (shorts)
//   GET /k/<id>/<ver>/key.bin?t=    AES-128 key, token-protected; the Worker keeps it a few
//                                   minutes (memory + edge cache), clients never cache it
//   GET /healthz                    liveness
//
// Segments and raw playlists are cached at the edge keyed by PATH ONLY (the
// token is checked first, then stripped), so 100k viewers of one episode hit
// R2 once per data centre. A cache miss streams to the viewer while it fills
// the cache. Playlists are rewritten per request so every URI
// (segments, child playlists, EXT-X-KEY, EXT-X-MAP) carries the same token.

import { rewritePlaylist } from "./playlist";
import { verifyToken } from "./token";

export interface Env {
  MEDIA: R2Bucket;
  MEDIA_BASE_URL?: string;
  MEDIA_TOKEN_SECRET: string;
  /** Comma-separated origins allowed to call the Worker from a browser (admin panel). */
  ADMIN_ORIGIN?: string;
}

const CATALOG_CACHE = "public, max-age=60, stale-while-revalidate=600";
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

// ------------------------------------------------------------------ keys ----

/** Keys this isolate has read recently (the player asks for one on every start). */
const keyMemory = new Map<string, { bytes: ArrayBuffer; until: number }>();

/** For tests. */
export function clearKeyMemory(): void {
  keyMemory.clear();
}

/** Edge-cache entry for a key: a path the Worker never serves, so only this code reads it. */
function keyCacheRequest(url: URL, key: string): Request {
  return new Request(`${url.origin}/__key-cache/${key}`, { method: "GET" });
}

/**
 * key.bin bytes from isolate memory, the edge cache (short TTL) or R2, or null.
 * Only called after the token check.
 */
async function loadKey(key: string, url: URL, env: Env, ctx: ExecutionContext): Promise<ArrayBuffer | null> {
  const now = Date.now();
  const mem = keyMemory.get(key);
  if (mem && mem.until > now) return mem.bytes;
  keyMemory.delete(key);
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
  if (!obj) return null;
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
): Promise<Response> {
  const loaded = await loadCached(key, url, env, ctx, cacheControl, req, req.headers.has("Range"));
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

async function serveProtected(key: string, url: URL, req: Request, env: Env, ctx: ExecutionContext): Promise<Response> {
  const token = url.searchParams.get("t");
  const check = await verifyToken(env.MEDIA_TOKEN_SECRET, token, key);
  if (!check.ok) return finish(error(403, check.reason), req, env);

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
  const loaded = await loadCached(key, url, env, ctx, EDGE_MEDIA_CACHE, req, playlist || req.headers.has("Range"));
  if (loaded instanceof Response) return finish(loaded, req, env);
  const state = loaded.hit ? "HIT" : "MISS";

  if (playlist) {
    const [, id, ver] = key.split("/");
    const text = rewritePlaylist(new TextDecoder().decode(await bytes(loaded)), {
      token: token as string,
      requestUrl: url,
      mediaBaseUrl: env.MEDIA_BASE_URL,
      keyPath: `/k/${id}/${ver}/key.bin`,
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

  if (/^catalog\/[A-Za-z0-9._-]+\.json$/.test(key)) return servePublic(key, url, req, env, ctx, CATALOG_CACHE);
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
