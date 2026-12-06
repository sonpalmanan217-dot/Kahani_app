// AdMob rewarded-ad Server-Side Verification (SSV).
// Google calls our URL with: ad_network, ad_unit, custom_data, reward_amount, reward_item,
// timestamp, transaction_id, user_id, signature, key_id. The signed message is the raw
// query string up to (not including) "&signature="; the signature is a base64url DER
// ECDSA P-256/SHA-256 signature by one of the keys at GOOGLE_KEYS_URL.
import { b64Decode, utf8 } from "../_shared/encoding.ts";

export const GOOGLE_KEYS_URL = "https://www.gstatic.com/admob/reward/verifier-keys.json";

export function splitSignedQuery(rawQuery: string): { message: string; params: URLSearchParams } | null {
  const q = rawQuery.startsWith("?") ? rawQuery.slice(1) : rawQuery;
  const idx = q.indexOf("&signature=");
  if (idx <= 0) return null;
  return { message: q.slice(0, idx), params: new URLSearchParams(q) };
}

/** DER ECDSA signature (SEQUENCE{INTEGER r, INTEGER s}) -> raw r||s for WebCrypto. */
export function derToRaw(der: Uint8Array, size = 32): Uint8Array {
  let i = 0;
  if (der[i++] !== 0x30) throw new Error("not a DER sequence");
  let len = der[i++];
  if (len & 0x80) {
    const n = len & 0x7f;
    len = 0;
    for (let k = 0; k < n; k++) len = (len << 8) | der[i++];
  }
  if (i + len !== der.length) throw new Error("bad DER length");
  const out = new Uint8Array(size * 2);
  for (let part = 0; part < 2; part++) {
    if (der[i++] !== 0x02) throw new Error("expected DER integer");
    let ilen = der[i++];
    let start = i;
    i += ilen;
    while (ilen > size && der[start] === 0) {
      start++;
      ilen--;
    }
    if (ilen > size) throw new Error("integer too long");
    out.set(der.subarray(start, start + ilen), part * size + (size - ilen));
  }
  return out;
}

export interface GoogleKeyFile {
  keys: { keyId: number | string; pem?: string; base64?: string }[];
}

export async function importGoogleKeys(file: GoogleKeyFile): Promise<Map<string, CryptoKey>> {
  const map = new Map<string, CryptoKey>();
  for (const k of file.keys ?? []) {
    const b64 = k.base64 ?? (k.pem ?? "").replace(/-----[^-]+-----/g, "").replace(/\s+/g, "");
    if (!b64) continue;
    try {
      const key = await crypto.subtle.importKey(
        "spki",
        b64Decode(b64) as BufferSource,
        { name: "ECDSA", namedCurve: "P-256" },
        false,
        ["verify"],
      );
      map.set(String(k.keyId), key);
    } catch {
      // skip keys we can't import
    }
  }
  return map;
}

export type SsvResult =
  | { ok: true; params: URLSearchParams }
  | { ok: false; reason: "malformed" | "unknown_key" | "bad_signature" };

export async function verifySsv(rawQuery: string, keys: Map<string, CryptoKey>): Promise<SsvResult> {
  const split = splitSignedQuery(rawQuery);
  if (!split) return { ok: false, reason: "malformed" };
  const sig = split.params.get("signature");
  const keyId = split.params.get("key_id");
  if (!sig || !keyId) return { ok: false, reason: "malformed" };
  const key = keys.get(keyId);
  if (!key) return { ok: false, reason: "unknown_key" };
  let raw: Uint8Array;
  try {
    raw = derToRaw(b64Decode(sig));
  } catch {
    return { ok: false, reason: "malformed" };
  }
  const ok = await crypto.subtle.verify(
    { name: "ECDSA", hash: "SHA-256" },
    key,
    raw as BufferSource,
    utf8.encode(split.message) as BufferSource,
  );
  return ok ? { ok: true, params: split.params } : { ok: false, reason: "bad_signature" };
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const ID = /^[A-Za-z0-9_-]{1,120}$/;

/**
 * The app sets the rewarded ad's ServerSideVerificationOptions:
 *   userId = <Supabase user id>, customData = "<Supabase user id>:<episode id>".
 * Also accepted: customData "<uid>|<episodeId>", JSON {"u": uid, "e": episodeId},
 * or customData = "<episodeId>" with user_id = uid.
 */
export function parseCustomData(customData: string | null, userIdParam: string | null): {
  userId: string;
  episodeId: string;
} | null {
  const cd = (customData ?? "").trim();
  let userId: string | undefined;
  let episodeId: string | undefined;
  if (cd.startsWith("{")) {
    try {
      const o = JSON.parse(cd);
      userId = o.u ?? o.user_id;
      episodeId = o.e ?? o.episode_id;
    } catch {
      return null;
    }
  } else {
    const m = /^([^:|]+)[:|](.+)$/.exec(cd);
    if (m) {
      userId = m[1];
      episodeId = m[2];
    } else {
      userId = userIdParam ?? undefined;
      episodeId = cd;
    }
  }
  if (!userId || !episodeId || !UUID.test(userId) || !ID.test(episodeId)) return null;
  if (userIdParam && UUID.test(userIdParam) && userIdParam.toLowerCase() !== userId.toLowerCase()) return null;
  return { userId: userId.toLowerCase(), episodeId };
}
