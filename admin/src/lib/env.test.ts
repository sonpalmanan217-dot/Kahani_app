import { describe, expect, it } from 'vitest';
import { checkEnv, maskKey, missingRequired, readEnv } from './env';

describe('env', () => {
  it('reads and derives the functions URL', () => {
    const e = readEnv({ VITE_SUPABASE_URL: 'https://abc.supabase.co/', VITE_SUPABASE_ANON_KEY: ' k ' });
    expect(e.supabaseUrl).toBe('https://abc.supabase.co');
    expect(e.functionsUrl).toBe('https://abc.supabase.co/functions/v1');
    expect(e.supabaseAnonKey).toBe('k');
    expect(e.demo).toBe(false);
  });
  it('honours explicit values and demo flag', () => {
    const e = readEnv({ VITE_FUNCTIONS_URL: 'https://fn.example.com/', VITE_DEMO: '1' });
    expect(e.functionsUrl).toBe('https://fn.example.com');
    expect(e.demo).toBe(true);
  });
  it('lists missing required values', () => {
    expect(missingRequired(readEnv({}))).toEqual(['VITE_SUPABASE_URL', 'VITE_SUPABASE_ANON_KEY', 'VITE_MEDIA_BASE_URL']);
    const ok = readEnv({
      VITE_SUPABASE_URL: 'https://abc.supabase.co',
      VITE_SUPABASE_ANON_KEY: 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.x',
      VITE_MEDIA_BASE_URL: 'https://media.example.com',
    });
    expect(missingRequired(ok)).toEqual([]);
    expect(checkEnv(ok).every((c) => c.ok)).toBe(true);
  });
  it('masks keys', () => {
    expect(maskKey('eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9')).toBe('eyJhbG…VCJ9');
    expect(maskKey('short')).toBe('•••••');
  });
});
