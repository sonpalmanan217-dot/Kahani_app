// Media access tokens, shared with the Cloudflare Worker (same MEDIA_TOKEN_SECRET).
//
//   t = base64url(JSON payload) + "." + base64url(HMAC_SHA256(secret, base64url(JSON payload)))
//   payload = { s: "v/<episodeId>/<ver>/" | "s/<shortId>/<ver>/",
//               k: "k/<id>/<ver>/", u: "<user id>", exp: <unix s>, w: 0|1, o?: 1 }
import { b64Decode, b64urlEncode, hmacSha256, timingSafeEqual, utf8, utf8d } from "./encoding.ts";

export interface MediaTokenPayload {
  s: string; // path prefix the token opens
  k: string; // AES key path prefix
  u: string; // user id
  exp: number; // unix seconds
  w: 0 | 1; // watermark flag
  o?: 1; // offline (download) token
}

export const PLAYBACK_TTL_SEC = 4 * 60 * 60;
/**
 * Offline (download) tokens. The app downloads right away and seals the AES
 * key on the phone (OfflineKeyVault), so playback never needs the token
 * again: a day is plenty and limits what a leaked token can fetch.
 */
export const OFFLINE_TTL_SEC = 24 * 60 * 60;

export async function signToken(secret: string, payload: MediaTokenPayload): Promise<string> {
  // Fixed key order so the same payload always gives the same token.
  const ordered: MediaTokenPayload = { s: payload.s, k: payload.k, u: payload.u, exp: payload.exp, w: payload.w };
  if (payload.o) ordered.o = 1;
  const p = b64urlEncode(utf8.encode(JSON.stringify(ordered)));
  const sig = b64urlEncode(await hmacSha256(secret, p));
  return `${p}.${sig}`;
}

/** Mirror of the Worker's check (used in tests): signature, expiry, scope. */
export async function verifyToken(
  secret: string,
  token: string,
  path: string,
  nowSec: number,
): Promise<MediaTokenPayload | null> {
  const dot = token.indexOf(".");
  if (dot <= 0) return null;
  const p = token.slice(0, dot);
  const sig = token.slice(dot + 1);
  const expected = b64urlEncode(await hmacSha256(secret, p));
  if (!timingSafeEqual(sig, expected)) return null;
  let payload: MediaTokenPayload;
  try {
    payload = JSON.parse(utf8d.decode(b64Decode(p)));
  } catch {
    return null;
  }
  if (typeof payload.exp !== "number" || payload.exp <= nowSec) return null;
  const p0 = path.replace(/^\/+/, "");
  if (p0.startsWith("k/")) return p0.startsWith(payload.k) ? payload : null;
  return p0.startsWith(payload.s) ? payload : null;
}

// Same id/ver limits as the Worker's scope regex (backend/cloudflare/src/token.ts).
const MEDIA_PATH = /^([vs])\/([A-Za-z0-9_-]{1,100})\/([A-Za-z0-9._-]{1,40})\/[A-Za-z0-9._/-]+\.m3u8$/;

/**
 * 'v/<id>/<ver>/master.m3u8' -> { s: 'v/<id>/<ver>/', k: 'k/<id>/<ver>/' }.
 * Shorts ('s/<id>/<ver>/...') use the key prefix 'k/<id>/<ver>/' as well.
 */
export function scopesForMediaPath(mediaPath: string): { s: string; k: string } | null {
  const m = MEDIA_PATH.exec(mediaPath);
  if (!m || m[3] === "." || m[3] === "..") return null;
  return { s: `${m[1]}/${m[2]}/${m[3]}/`, k: `k/${m[2]}/${m[3]}/` };
}
