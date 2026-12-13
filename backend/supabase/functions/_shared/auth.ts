// Request authentication helpers.
import { timingSafeEqual } from "./encoding.ts";
import { type EnvGet, trustedServiceKeys } from "./env.ts";
import type { AuthUser, Rest } from "./rest.ts";
import { pgrstValue } from "./rest.ts";

export function bearer(req: Request): string | null {
  const h = req.headers.get("authorization") ?? "";
  const m = /^Bearer\s+(.+)$/i.exec(h.trim());
  return m ? m[1].trim() : null;
}

/**
 * True when the caller presents a server secret key (pg_cron, packager,
 * Hermes' in-process calls): a new sb_secret_ key in the `apikey` header, or,
 * only on setups without new keys, the legacy service_role key in `apikey` or
 * `Authorization: Bearer`. The publishable / anon key never matches.
 */
export function isServiceCaller(req: Request, env: EnvGet): boolean {
  const keys = trustedServiceKeys(env);
  const matches = (c: string | null, list: string[]) =>
    c !== null && c !== "" && list.some((k) => k !== "" && timingSafeEqual(c, k));
  return matches(req.headers.get("apikey"), keys.apikey) || matches(bearer(req), keys.bearer);
}

export async function userFromRequest(req: Request, rest: Rest): Promise<AuthUser | null> {
  const jwt = bearer(req);
  if (!jwt) return null;
  return await rest.getUser(jwt);
}

export async function adminRole(rest: Rest, userId: string): Promise<"owner" | "editor" | null> {
  const rows = await rest.select<{ role: "owner" | "editor" }>(
    "admins",
    `select=role&user_id=eq.${pgrstValue(userId)}`,
  );
  return rows[0]?.role ?? null;
}

export type Caller =
  | { kind: "service" }
  | { kind: "admin"; user: AuthUser; role: "owner" | "editor" };

/** Service key or signed-in admin (user JWT in Authorization); null otherwise. */
export async function adminOrService(req: Request, rest: Rest, env: EnvGet): Promise<Caller | null> {
  if (isServiceCaller(req, env)) return { kind: "service" };
  const user = await userFromRequest(req, rest);
  if (!user) return null;
  const role = await adminRole(rest, user.id);
  return role ? { kind: "admin", user, role } : null;
}
