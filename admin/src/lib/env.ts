export interface AppEnv {
  supabaseUrl: string;
  /** Supabase publishable key (sb_publishable_…). Public: it ships to the browser. */
  supabasePublishableKey: string;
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
  /** Set when the value is present but must not be used (e.g. a secret key). */
  problem?: string;
}

const trimSlash = (s: string) => s.trim().replace(/\/+$/, '');

export function readEnv(raw: Record<string, string | boolean | undefined>): AppEnv {
  const s = (k: string) => (typeof raw[k] === 'string' ? (raw[k] as string) : '');
  const supabaseUrl = trimSlash(s('VITE_SUPABASE_URL'));
  const fn = trimSlash(s('VITE_FUNCTIONS_URL'));
  const demoRaw = s('VITE_DEMO').trim().toLowerCase();
  return {
    supabaseUrl,
    // VITE_SUPABASE_ANON_KEY = the old name (legacy anon JWT), read when the new one is empty.
    supabasePublishableKey: (s('VITE_SUPABASE_PUBLISHABLE_KEY').trim() || s('VITE_SUPABASE_ANON_KEY').trim()),
    mediaBaseUrl: trimSlash(s('VITE_MEDIA_BASE_URL')),
    functionsUrl: fn || (supabaseUrl ? `${supabaseUrl}/functions/v1` : ''),
    demo: demoRaw === '1' || demoRaw === 'true' || demoRaw === 'yes',
  };
}

const isHttpUrl = (v: string) => /^https?:\/\/[^\s/]+/.test(v);

/** JWT payload of a legacy key, or null. */
function jwtRole(v: string): string | null {
  const parts = v.split('.');
  if (parts.length !== 3 || !v.startsWith('eyJ')) return null;
  try {
    const json = atob(parts[1].replace(/-/g, '+').replace(/_/g, '/'));
    const role = (JSON.parse(json) as { role?: unknown }).role;
    return typeof role === 'string' ? role : null;
  } catch {
    return null;
  }
}

/**
 * Why this key must not be in the browser, or null when it is a usable public
 * key: the publishable key (sb_publishable_…) or, until Supabase retires it, the
 * legacy anon key.
 */
export function publicKeyProblem(v: string): string | null {
  if (!v) return null;
  if (v.startsWith('sb_secret_'))
    return 'This is a SECRET key (sb_secret_…): never put it in the admin panel. Rotate it and use the publishable key.';
  if (jwtRole(v) === 'service_role')
    return 'This is the service_role key: never put it in the admin panel. Rotate it and use the publishable key.';
  return null;
}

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
      key: 'VITE_SUPABASE_PUBLISHABLE_KEY',
      label: 'Supabase publishable key',
      value: maskKey(env.supabasePublishableKey),
      ok: env.supabasePublishableKey.length > 20 && !publicKeyProblem(env.supabasePublishableKey),
      required: true,
      help:
        'Supabase › Project Settings › API Keys › Publishable key (sb_publishable_…). Never a secret key. ' +
        'The old VITE_SUPABASE_ANON_KEY is still read when this is empty.',
      problem: publicKeyProblem(env.supabasePublishableKey) ??
        (env.supabasePublishableKey.startsWith('eyJ')
          ? 'Legacy anon key: it stops working when Supabase retires legacy keys (2027). Switch to the publishable key.'
          : undefined),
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
