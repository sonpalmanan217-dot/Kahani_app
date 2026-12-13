import { describe, expect, it } from 'vitest';
import { checkEnv, maskKey, missingRequired, publicKeyProblem, readEnv } from './env';

describe('env', () => {
  it('reads and derives the functions URL', () => {
    const e = readEnv({ VITE_SUPABASE_URL: 'https://abc.supabase.co/', VITE_SUPABASE_PUBLISHABLE_KEY: ' k ' });
    expect(e.supabaseUrl).toBe('https://abc.supabase.co');
    expect(e.functionsUrl).toBe('https://abc.supabase.co/functions/v1');
    expect(e.supabasePublishableKey).toBe('k');
    expect(e.demo).toBe(false);
  });
  it('honours explicit values and demo flag', () => {
    const e = readEnv({ VITE_FUNCTIONS_URL: 'https://fn.example.com/', VITE_DEMO: '1' });
    expect(e.functionsUrl).toBe('https://fn.example.com');
    expect(e.demo).toBe(true);
  });
  it('lists missing required values', () => {
    expect(missingRequired(readEnv({}))).toEqual(['VITE_SUPABASE_URL', 'VITE_SUPABASE_PUBLISHABLE_KEY', 'VITE_MEDIA_BASE_URL']);
    const ok = readEnv({
      VITE_SUPABASE_URL: 'https://abc.supabase.co',
      VITE_SUPABASE_PUBLISHABLE_KEY: 'sb_publishable_ZaOYwVOBpGW5QOaV3K-9Lw_vbFx3Ehq',
      VITE_MEDIA_BASE_URL: 'https://media.example.com',
    });
    expect(missingRequired(ok)).toEqual([]);
    expect(checkEnv(ok).every((c) => c.ok)).toBe(true);
  });
  it('publishable key: new name wins, the old VITE_SUPABASE_ANON_KEY is a fallback', () => {
    expect(readEnv({ VITE_SUPABASE_ANON_KEY: 'old', VITE_SUPABASE_PUBLISHABLE_KEY: 'new' }).supabasePublishableKey).toBe('new');
    expect(readEnv({ VITE_SUPABASE_ANON_KEY: 'old', VITE_SUPABASE_PUBLISHABLE_KEY: ' ' }).supabasePublishableKey).toBe('old');
  });
  it('refuses secret / service_role keys and flags the legacy anon key', () => {
    const b64 = (o: unknown) => btoa(JSON.stringify(o)).replace(/=+$/, '');
    const legacy = (role: string) => `eyJhbGciOiJIUzI1NiJ9.${b64({ role })}.sig`;
    const check = (key: string) =>
      checkEnv(readEnv({ VITE_SUPABASE_PUBLISHABLE_KEY: key })).find((c) => c.key === 'VITE_SUPABASE_PUBLISHABLE_KEY')!;
    expect(publicKeyProblem('sb_publishable_abc')).toBeNull();
    expect(check('sb_' + 'secret_TESTONLYfake').ok).toBe(false);
    expect(check('sb_' + 'secret_TESTONLYfake').problem).toMatch(/SECRET/);
    expect(check(legacy('service_role')).ok).toBe(false);
    expect(check(legacy('service_role')).problem).toMatch(/service_role/);
    expect(check(legacy('anon')).ok).toBe(true);
    expect(check(legacy('anon')).problem).toMatch(/Legacy anon key/);
    expect(check('sb_publishable_ZaOYwVOBpGW5QOaV3K-9Lw_vbFx3Ehq')).toMatchObject({ ok: true, problem: undefined });
  });
  it('masks keys', () => {
    expect(maskKey('eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9')).toBe('eyJhbG…VCJ9');
    expect(maskKey('short')).toBe('•••••');
  });
});
