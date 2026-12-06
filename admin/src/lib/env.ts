export interface AppEnv {
  supabaseUrl: string;
  supabaseAnonKey: string;
  mediaBaseUrl: string;
  functionsUrl: string;
  demo: boolean;
}

export interface EnvCheck {
  key: string;
  label: string;
  value: string;
  ok: boolean;
  required: boolean;
  help: string;
}

const trimSlash = (s: string) => s.trim().replace(/\/+$/, '');

export function readEnv(raw: Record<string, string | boolean | undefined>): AppEnv {
  const s = (k: string) => (typeof raw[k] === 'string' ? (raw[k] as string) : '');
  const supabaseUrl = trimSlash(s('VITE_SUPABASE_URL'));
  const fn = trimSlash(s('VITE_FUNCTIONS_URL'));
  const demoRaw = s('VITE_DEMO').trim().toLowerCase();
  return {
    supabaseUrl,
    supabaseAnonKey: s('VITE_SUPABASE_ANON_KEY').trim(),
    mediaBaseUrl: trimSlash(s('VITE_MEDIA_BASE_URL')),
    functionsUrl: fn || (supabaseUrl ? `${supabaseUrl}/functions/v1` : ''),
    demo: demoRaw === '1' || demoRaw === 'true' || demoRaw === 'yes',
  };
}

const isHttpUrl = (v: string) => /^https?:\/\/[^\s/]+/.test(v);

/** Short masked preview of a key so the owner can tell which one is configured. */
export function maskKey(v: string): string {
  if (!v) return '';
  if (v.length <= 12) return '•'.repeat(v.length);
  return `${v.slice(0, 6)}…${v.slice(-4)}`;
}

export function checkEnv(env: AppEnv): EnvCheck[] {
  return [
    {
      key: 'VITE_SUPABASE_URL',
      label: 'Supabase URL',
      value: env.supabaseUrl,
      ok: isHttpUrl(env.supabaseUrl),
      required: true,
      help: 'Supabase › Project Settings › API › Project URL',
    },
    {
      key: 'VITE_SUPABASE_ANON_KEY',
      label: 'Supabase anon key',
      value: maskKey(env.supabaseAnonKey),
      ok: env.supabaseAnonKey.length > 20,
      required: true,
      help: 'Supabase › Project Settings › API › anon public key (never the service_role key)',
    },
    {
      key: 'VITE_MEDIA_BASE_URL',
      label: 'Media base URL (Cloudflare Worker)',
      value: env.mediaBaseUrl,
      ok: isHttpUrl(env.mediaBaseUrl),
      required: true,
      help: 'Custom domain of the kahani-media Worker, e.g. https://media.yourdomain.com',
    },
    {
      key: 'VITE_FUNCTIONS_URL',
      label: 'Edge Functions URL',
      value: env.functionsUrl,
      ok: isHttpUrl(env.functionsUrl),
      required: false,
      help: 'Optional. Defaults to <Supabase URL>/functions/v1',
    },
  ];
}

export function missingRequired(env: AppEnv): string[] {
  return checkEnv(env)
    .filter((c) => c.required && !c.ok)
    .map((c) => c.key);
}

export const env: AppEnv = readEnv(import.meta.env as unknown as Record<string, string | undefined>);
