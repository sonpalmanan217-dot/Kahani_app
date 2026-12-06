// Environment access (Supabase sets SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY automatically).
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
