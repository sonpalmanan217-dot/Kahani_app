// Local check of a Supabase user access token against the project's public
// signing keys (JWKS), so a request does not wait for GET /auth/v1/user
// (~0.2-0.3 s from India on every call). Same idea as supabase-js
// auth.getClaims(), without the dependency.
//
// Answers:
//   AuthUser  - signature, expiry, issuer, audience and role all check out.
//   null      - definitely not a valid user token (bad signature with one of our
//               keys, expired, malformed): the caller answers 401 as before.
//   undefined - can't tell locally (legacy HS256 secret, unknown key id after a
//               refetch, JWKS unreachable, other issuer/role): the caller falls
//               back to GET /auth/v1/user, exactly the old behaviour.
//
// Trade-off (accepted for video-token only): a token stays valid here until it
// expires (Supabase default 1 h) even after sign-out or account deletion,
// because only Auth knows about revoked sessions. Account-age checks need
// created_at, which is not in the token: see VideoTokenDb.fullUser.
import { b64Decode, utf8, utf8d } from "./encoding.ts";
import type { AuthUser } from "./rest.ts";

export type LocalVerdict = AuthUser | null | undefined;

interface Jwk {
  kty?: string;
  kid?: string;
  alg?: string;
  crv?: string;
  x?: string;
  y?: string;
  n?: string;
  e?: string;
}

/** How long a fetched key set is trusted before it is fetched again. */
export const JWKS_TTL_MS = 10 * 60_000;
/** An unknown key id (rotation) refetches the set at most this often. */
export const JWKS_MISS_REFETCH_MS = 60_000;
/** After a failed JWKS fetch, don't try again (or wait on it) for this long. */
export const JWKS_FAIL_BACKOFF_MS = 30_000;
/** Clock skew accepted on exp / nbf. */
const SKEW_SEC = 5;

export interface JwtVerifierOptions {
  /** https://<ref>.supabase.co (SUPABASE_URL). */
  supabaseUrl: string;
  fetchFn?: typeof fetch;
  now?: () => Date;
  /** Start loading the key set now (at cold start), so the first request
   *  usually finds it ready instead of waiting for the fetch. */
  prefetch?: boolean;
}

export function createJwtVerifier(opts: JwtVerifierOptions): (jwt: string) => Promise<LocalVerdict> {
  const base = opts.supabaseUrl.replace(/\/+$/, "");
  const issuer = `${base}/auth/v1`;
  const jwksUrl = `${issuer}/.well-known/jwks.json`;
  const fetchFn = opts.fetchFn ?? fetch;
  const now = opts.now ?? (() => new Date());

  let keys = new Map<string, CryptoKey>();
  let fetchedAt = -Infinity;
  let failedUntil = -Infinity;
  let loading: Promise<boolean> | null = null;

  async function load(): Promise<boolean> {
    const fail = () => {
      failedUntil = now().getTime() + JWKS_FAIL_BACKOFF_MS;
      return false;
    };
    try {
      const res = await fetchFn(jwksUrl, { signal: AbortSignal.timeout(3000) });
      if (!res.ok) {
        await res.body?.cancel();
        return fail();
      }
      const body = await res.json() as { keys?: Jwk[] };
      const next = new Map<string, CryptoKey>();
      for (const jwk of Array.isArray(body?.keys) ? body.keys : []) {
        if (!jwk || typeof jwk.kid !== "string") continue;
        const key = await importJwk(jwk).catch(() => null);
        if (key) next.set(`${jwk.kid}|${jwk.alg ?? algOf(jwk)}`, key);
      }
      keys = next;
      fetchedAt = now().getTime();
      return true;
    } catch {
      return fail();
    }
  }

  function refresh(): Promise<boolean> {
    // JWKS down: keep using the keys we have (or fall back to Auth) without waiting.
    if (now().getTime() < failedUntil) return Promise.resolve(false);
    return loading ??= load().finally(() => {
      loading = null;
    });
  }

  async function keyFor(kid: string, alg: string): Promise<CryptoKey | undefined> {
    const t = now().getTime();
    const id = `${kid}|${alg}`;
    let key = keys.get(id);
    if (key) {
      // Known key: answer now. A set past its TTL is refreshed in the
      // background (no request waits on it; refresh() never rejects).
      if (t - fetchedAt > JWKS_TTL_MS) void refresh();
      return key;
    }
    // Not held (cold start, or a rotated key): wait for a fetch, at most once
    // a minute. A set past its TTL is always older than that.
    if (t - fetchedAt > JWKS_MISS_REFETCH_MS) {
      await refresh();
      key = keys.get(id);
    }
    return key;
  }

  if (opts.prefetch && base) void refresh();

  return async (jwt: string): Promise<LocalVerdict> => {
    if (!base) return undefined;
    const parts = jwt.split(".");
    if (parts.length !== 3 || parts.some((p) => !/^[A-Za-z0-9_-]*$/.test(p))) return null;
    let header: { alg?: unknown; kid?: unknown };
    let claims: Record<string, unknown>;
    try {
      header = JSON.parse(utf8d.decode(b64Decode(parts[0])));
      claims = JSON.parse(utf8d.decode(b64Decode(parts[1])));
    } catch {
      return null;
    }
    if (!header || typeof header !== "object" || !claims || typeof claims !== "object") return null;
    const alg = header.alg;
    // Legacy shared-secret tokens (HS256) and anything else: ask Auth.
    if ((alg !== "ES256" && alg !== "RS256") || typeof header.kid !== "string") return undefined;
    const key = await keyFor(header.kid, alg);
    if (!key) return undefined;

    let ok = false;
    try {
      const sig = b64Decode(parts[2]);
      const data = utf8.encode(`${parts[0]}.${parts[1]}`);
      ok = await crypto.subtle.verify(
        alg === "ES256" ? { name: "ECDSA", hash: "SHA-256" } : { name: "RSASSA-PKCS1-v1_5" },
        key,
        sig as BufferSource,
        data as BufferSource,
      );
    } catch {
      ok = false;
    }
    if (!ok) return null;

    const t = now().getTime() / 1000;
    if (typeof claims.exp !== "number" || claims.exp <= t - SKEW_SEC) return null;
    if (typeof claims.nbf === "number" && claims.nbf > t + SKEW_SEC) return null;
    if (typeof claims.sub !== "string" || !claims.sub) return null;
    const aud = claims.aud;
    const audOk = aud === "authenticated" || (Array.isArray(aud) && aud.includes("authenticated"));
    // Signed by our key but not a plain user session as we know it: let Auth decide.
    if (claims.iss !== issuer || claims.role !== "authenticated" || !audOk) return undefined;

    return {
      id: claims.sub,
      email: typeof claims.email === "string" ? claims.email : null,
      phone: typeof claims.phone === "string" ? claims.phone : null,
      is_anonymous: claims.is_anonymous === true,
    };
  };
}

function algOf(jwk: Jwk): string {
  if (jwk.kty === "EC" && jwk.crv === "P-256") return "ES256";
  if (jwk.kty === "RSA") return "RS256";
  return "";
}

function importJwk(jwk: Jwk): Promise<CryptoKey | null> {
  const alg = jwk.alg ?? algOf(jwk);
  // Only the public parts: never pass key_ops / ext / private fields through.
  if (alg === "ES256" && jwk.kty === "EC" && jwk.crv === "P-256" && jwk.x && jwk.y) {
    return crypto.subtle.importKey(
      "jwk",
      { kty: "EC", crv: "P-256", x: jwk.x, y: jwk.y },
      { name: "ECDSA", namedCurve: "P-256" },
      false,
      ["verify"],
    );
  }
  if (alg === "RS256" && jwk.kty === "RSA" && jwk.n && jwk.e) {
    return crypto.subtle.importKey(
      "jwk",
      { kty: "RSA", n: jwk.n, e: jwk.e },
      { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
      false,
      ["verify"],
    );
  }
  return Promise.resolve(null);
}
