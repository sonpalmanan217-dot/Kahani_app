import { afterEach, describe, expect, it, vi } from 'vitest';
import { createClient } from '@supabase/supabase-js';
import { SupabaseApi } from '../api/supabaseApi';
import { readEnv } from './env';
import { looksLikeJwt, userBearer, userJwtOnlyFetch } from './supabaseFetch';

const PUBLISHABLE = 'sb_publishable_ZaOYwVOBpGW5QOaV3K-9Lw_vbFx3Ehq';
const URL_ = 'https://tewhdppsxegceqlamoqt.supabase.co';

function jwt(claims: Record<string, unknown>): string {
  const part = (o: unknown) => btoa(JSON.stringify(o)).replace(/=+$/, '').replace(/\+/g, '-').replace(/\//g, '_');
  return `${part({ alg: 'ES256', typ: 'JWT' })}.${part(claims)}.c2ln`;
}

interface Sent {
  url: string;
  method: string;
  apikey: string | null;
  authorization: string | null;
}

/** A fake Supabase: records every request's key headers. */
function fakeSupabase(adminJwt: string) {
  const sent: Sent[] = [];
  const fetchFn = vi.fn(async (input: RequestInfo | URL, init?: RequestInit) => {
    const url = typeof input === 'string' ? input : input instanceof URL ? input.href : input.url;
    const h = new Headers(init?.headers);
    sent.push({ url, method: init?.method ?? 'GET', apikey: h.get('apikey'), authorization: h.get('authorization') });
    const path = new URL(url).pathname;
    const user = { id: '00000000-0000-0000-0000-000000000002', email: 'owner@example.com', aud: 'authenticated', role: 'authenticated' };
    if (path === '/auth/v1/token') {
      return Response.json({
        access_token: adminJwt,
        token_type: 'bearer',
        expires_in: 3600,
        expires_at: Math.floor(Date.now() / 1000) + 3600,
        refresh_token: 'refresh-1',
        user,
      });
    }
    if (path === '/auth/v1/user') return Response.json(user);
    if (path === '/rest/v1/admins') return Response.json({ role: 'owner' });
    if (path === '/rest/v1/genres') return Response.json([]);
    if (path === '/functions/v1/publish-catalog') return Response.json({ ok: true, version: 'v1', counts: {} });
    return new Response('{}', { status: 404 });
  });
  return { sent, fetchFn };
}

describe('supabaseFetch', () => {
  afterEach(() => vi.unstubAllGlobals());

  it('recognises user JWTs and API keys', () => {
    const t = jwt({ sub: 'u' });
    expect(looksLikeJwt(t)).toBe(true);
    expect(looksLikeJwt(PUBLISHABLE)).toBe(false);
    expect(userBearer(new Headers({ authorization: `Bearer ${t}` }))).toBe(t);
    expect(userBearer(new Headers({ authorization: `Bearer ${PUBLISHABLE}` }))).toBeNull();
    expect(userBearer(new Headers({ authorization: 'Bearer sb_secret_x' }))).toBeNull();
    // The legacy anon key is a JWT, but as the apikey itself it is not a user.
    const anon = jwt({ role: 'anon' });
    expect(userBearer(new Headers({ authorization: `Bearer ${anon}`, apikey: anon }))).toBeNull();
  });

  it('drops a key used as a Bearer, keeps a user JWT', async () => {
    const seen: (string | null)[] = [];
    const base = (async (_i: RequestInfo | URL, init?: RequestInit) => {
      seen.push(new Headers(init?.headers).get('authorization'));
      return new Response('[]');
    }) as typeof fetch;
    const f = userJwtOnlyFetch(base);
    const t = jwt({ sub: 'u' });
    await f('https://x/rest/v1/a', { headers: { apikey: PUBLISHABLE, Authorization: `Bearer ${PUBLISHABLE}` } });
    await f('https://x/rest/v1/a', { headers: { apikey: PUBLISHABLE, Authorization: `Bearer ${t}` } });
    await f('https://x/rest/v1/a', { headers: { apikey: PUBLISHABLE } });
    expect(seen).toEqual([null, `Bearer ${t}`, null]);
  });

  it('supabase-js with the publishable key: no Bearer before sign-in, only the admin JWT after', async () => {
    const adminJwt = jwt({ sub: '00000000-0000-0000-0000-000000000002', role: 'authenticated' });
    const { sent, fetchFn } = fakeSupabase(adminJwt);
    const sb = createClient(URL_, PUBLISHABLE, {
      auth: { persistSession: false, autoRefreshToken: false },
      global: { fetch: userJwtOnlyFetch(fetchFn as typeof fetch) },
    });
    await sb.from('genres').select('*'); // anonymous REST read
    await sb.auth.signInWithPassword({ email: 'owner@example.com', password: 'pw' });
    await sb.from('genres').select('*'); // signed in
    const anonymousRead = sent[0];
    expect(anonymousRead.apikey).toBe(PUBLISHABLE);
    expect(anonymousRead.authorization).toBeNull();
    const login = sent.find((s) => s.url.includes('/auth/v1/token'))!;
    expect([login.apikey, login.authorization]).toEqual([PUBLISHABLE, null]);
    expect(sent[sent.length - 1].authorization).toBe(`Bearer ${adminJwt}`);
    for (const s of sent) {
      expect(s.apikey).toBe(PUBLISHABLE);
      if (s.authorization) expect(looksLikeJwt(s.authorization.replace(/^Bearer /, ''))).toBe(true);
    }
  });

  it('SupabaseApi (admin panel): every request = publishable apikey + only the admin JWT as Bearer', async () => {
    const adminJwt = jwt({ sub: '00000000-0000-0000-0000-000000000002', role: 'authenticated' });
    const { sent, fetchFn } = fakeSupabase(adminJwt);
    vi.stubGlobal('fetch', fetchFn);
    const api = new SupabaseApi(
      readEnv({ VITE_SUPABASE_URL: URL_, VITE_SUPABASE_PUBLISHABLE_KEY: PUBLISHABLE, VITE_MEDIA_BASE_URL: 'https://m.example' }),
    );
    const session = await api.signInWithPassword('owner@example.com', 'pw');
    expect(session.role).toBe('owner');
    await api.publishCatalog();
    const publish = sent.find((s) => s.url.endsWith('/functions/v1/publish-catalog'))!;
    expect([publish.apikey, publish.authorization]).toEqual([PUBLISHABLE, `Bearer ${adminJwt}`]);
    expect(sent.length).toBeGreaterThanOrEqual(3);
    for (const s of sent) {
      expect(s.apikey, s.url).toBe(PUBLISHABLE);
      expect(s.authorization === null || s.authorization === `Bearer ${adminJwt}`, `${s.url}: ${s.authorization}`).toBe(true);
    }
  });
});
