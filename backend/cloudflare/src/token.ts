// Kahani media token (shared contract with the Supabase `video-token` function).
//
//   t = base64url(JSON payload) + "." + base64url(HMAC_SHA256(secret, base64url(JSON payload)))
//   payload = { s: "v/<id>/<ver>/" | "s/<id>/<ver>/", k: "k/<id>/<ver>/", u: string, exp: number, w: 0|1, o?: 0|1 }

export interface TokenPayload {
  s: string;
  k: string;
  u: string;
  exp: number;
  w?: number;
  o?: number;
}

export type TokenCheck =
  | { ok: true; payload: TokenPayload }
  | { ok: false; reason: "missing" | "malformed" | "bad_signature" | "expired" | "bad_scope" | "wrong_scope" };

const MAX_TOKEN_LEN = 2048;
const SCOPE_RE = /^(v|s)\/[A-Za-z0-9_-]{1,100}\/[A-Za-z0-9._-]{1,40}\/$/;
const KEY_SCOPE_RE = /^k\/[A-Za-z0-9_-]{1,100}\/[A-Za-z0-9._-]{1,40}\/$/;

const enc = new TextEncoder();
const keyCache = new Map<string, Promise<CryptoKey>>();

function hmacKey(secret: string): Promise<CryptoKey> {
  let k = keyCache.get(secret);
  if (!k) {
    k = crypto.subtle.importKey("raw", enc.encode(secret), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
    keyCache.set(secret, k);
  }
  return k;
}

export function b64urlEncode(bytes: Uint8Array): string {
  let bin = "";
  for (let i = 0; i < bytes.length; i++) bin += String.fromCharCode(bytes[i]);
  return btoa(bin).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

export function b64urlDecode(s: string): Uint8Array | null {
  if (!/^[A-Za-z0-9_-]*$/.test(s)) return null;
  const pad = s.length % 4 === 2 ? "==" : s.length % 4 === 3 ? "=" : s.length % 4 === 0 ? "" : null;
  if (pad === null) return null;
  try {
    const bin = atob(s.replace(/-/g, "+").replace(/_/g, "/") + pad);
    const out = new Uint8Array(bin.length);
    for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
    return out;
  } catch {
    return null;
  }
}

/** Constant-time byte comparison (uses the Workers built-in when present). */
export function timingSafeEqual(a: Uint8Array, b: Uint8Array): boolean {
  if (a.length !== b.length) return false;
  const subtle = crypto.subtle as SubtleCrypto & { timingSafeEqual?: (a: ArrayBufferView, b: ArrayBufferView) => boolean };
  if (typeof subtle.timingSafeEqual === "function") return subtle.timingSafeEqual(a, b);
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a[i] ^ b[i];
  return diff === 0;
}

async function hmac(secret: string, data: string): Promise<Uint8Array> {
  const sig = await crypto.subtle.sign("HMAC", await hmacKey(secret), enc.encode(data));
  return new Uint8Array(sig);
}

/** Signs a payload (used by tests and the local load test; production tokens come from Supabase). */
export async function signToken(secret: string, payload: TokenPayload): Promise<string> {
  const body = b64urlEncode(enc.encode(JSON.stringify(payload)));
  return `${body}.${b64urlEncode(await hmac(secret, body))}`;
}

/**
 * Verifies signature (constant time), expiry and that `path` (no leading slash)
 * is inside the token's scope: content paths must start with `s`, key paths
 * must equal `k + "key.bin"`.
 */
export async function verifyToken(
  secret: string,
  token: string | null,
  path: string,
  nowSec: number = Math.floor(Date.now() / 1000),
): Promise<TokenCheck> {
  if (!token) return { ok: false, reason: "missing" };
  if (!secret || token.length > MAX_TOKEN_LEN) return { ok: false, reason: "malformed" };
  const dot = token.indexOf(".");
  if (dot <= 0 || dot !== token.lastIndexOf(".")) return { ok: false, reason: "malformed" };
  const body = token.slice(0, dot);
  const given = b64urlDecode(token.slice(dot + 1));
  if (!given) return { ok: false, reason: "malformed" };
  // Always compute the HMAC before looking at the payload so that timing does
  // not depend on payload contents.
  const expected = await hmac(secret, body);
  if (!timingSafeEqual(expected, given)) return { ok: false, reason: "bad_signature" };

  let p: TokenPayload;
  try {
    const raw = b64urlDecode(body);
    if (!raw) return { ok: false, reason: "malformed" };
    p = JSON.parse(new TextDecoder().decode(raw));
  } catch {
    return { ok: false, reason: "malformed" };
  }
  if (!p || typeof p !== "object" || typeof p.exp !== "number" || typeof p.s !== "string" || typeof p.k !== "string") {
    return { ok: false, reason: "malformed" };
  }
  if (!(p.exp > nowSec)) return { ok: false, reason: "expired" };
  if (!SCOPE_RE.test(p.s) || !KEY_SCOPE_RE.test(p.k)) return { ok: false, reason: "bad_scope" };

  if (path.startsWith("k/")) {
    if (path !== `${p.k}key.bin`) return { ok: false, reason: "wrong_scope" };
  } else if (!path.startsWith(p.s) || path.length === p.s.length) {
    return { ok: false, reason: "wrong_scope" };
  }
  return { ok: true, payload: p };
}
