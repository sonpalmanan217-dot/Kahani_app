// Supabase API keys (sb_publishable_…; the legacy anon key too) belong in the
// `apikey` header only. `Authorization: Bearer` carries the signed-in admin's
// access token (a JWT) or nothing. supabase-js 2.x still falls back to sending
// the API key as the Bearer when nobody is signed in (login, magic link, token
// refresh); this fetch removes that header, so no request ever carries a key
// as a Bearer token.

/** A JWT's shape: three base64url parts (a Supabase user access token). */
export function looksLikeJwt(token: string): boolean {
  return /^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]*$/.test(token);
}

/** The Bearer value if it is a user JWT (not an API key, not the apikey header), else null. */
export function userBearer(headers: Headers): string | null {
  const m = /^Bearer\s+(.+)$/i.exec((headers.get('authorization') ?? '').trim());
  if (!m) return null;
  const token = m[1].trim();
  if (token.startsWith('sb_') || !looksLikeJwt(token) || token === headers.get('apikey')) return null;
  return token;
}

/** Wraps fetch so `Authorization` is only ever a user's JWT. */
export function userJwtOnlyFetch(base?: typeof fetch): typeof fetch {
  return (input: RequestInfo | URL, init?: RequestInit) => {
    const headers = new Headers(init?.headers ?? (input instanceof Request ? input.headers : undefined));
    if (headers.has('authorization') && userBearer(headers) === null) headers.delete('authorization');
    return (base ?? fetch)(input, { ...init, headers });
  };
}
