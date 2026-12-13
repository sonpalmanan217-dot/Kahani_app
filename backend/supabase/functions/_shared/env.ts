// Environment access. Supabase sets SUPABASE_URL and the project's API keys
// automatically: SUPABASE_SECRET_KEYS (new keys, JSON) and the legacy
// SUPABASE_SERVICE_ROLE_KEY. See serviceKey() below.
export type EnvGet = (name: string) => string | undefined;

export const denoEnv: EnvGet = (name) => {
  try {
    return Deno.env.get(name);
  } catch {
    return undefined;
  }
};

export function intEnv(get: EnvGet, name: string, fallback: number): number {
  const v = Number.parseInt(get(name) ?? "", 10);
  return Number.isFinite(v) && v > 0 ? v : fallback;
}

export function boolEnv(get: EnvGet, name: string, fallback: boolean): boolean {
  const v = (get(name) ?? "").trim().toLowerCase();
  if (v === "") return fallback;
  return v === "1" || v === "true" || v === "yes";
}

// ---------------------------------------------------------------- Supabase server keys
//
// New API keys (sb_secret_…) are NOT JWTs: they travel only in the `apikey`
// header. The Edge Functions runtime provides them as
//   SUPABASE_SECRET_KEYS = {"default":"sb_secret_…", "<other name>":"sb_secret_…"}
// The CLI (`supabase functions serve`) may set a single SUPABASE_SECRET_KEY.
// The legacy service_role JWT (SUPABASE_SERVICE_ROLE_KEY) is only a FALLBACK
// for projects / local tests without a new secret key: once a secret key
// exists the legacy key is neither used nor trusted, so retiring (or leaking)
// it later cannot open anything here.

/** Named new-format secret keys (SUPABASE_SECRET_KEYS, then SUPABASE_SECRET_KEY as "default"). */
export function secretKeys(get: EnvGet): Record<string, string> {
  const out: Record<string, string> = {};
  const raw = (get("SUPABASE_SECRET_KEYS") ?? "").trim();
  if (raw) {
    try {
      const parsed = JSON.parse(raw);
      if (parsed && typeof parsed === "object" && !Array.isArray(parsed)) {
        for (const [name, v] of Object.entries(parsed)) {
          if (typeof v === "string" && v.trim()) out[name] = v.trim();
        }
      }
    } catch {
      console.error("SUPABASE_SECRET_KEYS is not valid JSON; ignoring it");
    }
  }
  const single = (get("SUPABASE_SECRET_KEY") ?? "").trim();
  if (single && !Object.values(out).includes(single)) out[out.default ? "SUPABASE_SECRET_KEY" : "default"] = single;
  return out;
}

/** The legacy service_role key, only when no new secret key is configured. */
function legacyServiceKey(get: EnvGet): string {
  return Object.keys(secretKeys(get)).length ? "" : (get("SUPABASE_SERVICE_ROLE_KEY") ?? "").trim();
}

/**
 * The key this server uses for PostgREST / Auth admin calls: the "default"
 * secret key (else any secret key), else the legacy service_role key.
 */
export function serviceKey(get: EnvGet): string {
  const keys = secretKeys(get);
  return keys.default ?? Object.values(keys)[0] ?? legacyServiceKey(get);
}

/**
 * Keys that identify a trusted server caller (pg_cron, packager, Hermes'
 * in-process calls). `apikey`: every configured secret key. `bearer`: only the
 * legacy key (older callers sent it as `Authorization: Bearer`); a new secret
 * key in Authorization is never accepted.
 */
export function trustedServiceKeys(get: EnvGet): { apikey: string[]; bearer: string[] } {
  const legacy = legacyServiceKey(get);
  if (legacy) return { apikey: [legacy], bearer: [legacy] };
  return { apikey: Object.values(secretKeys(get)), bearer: [] };
}

/** A JWT's shape: three base64url parts (user access tokens, legacy keys). */
export function looksLikeJwt(token: string): boolean {
  return /^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]*$/.test(token);
}
