// Request authentication helpers.
import { timingSafeEqual } from "./encoding.ts";
import type { AuthUser, Rest } from "./rest.ts";
import { pgrstValue } from "./rest.ts";

export function bearer(req: Request): string | null {
  const h = req.headers.get("authorization") ?? "";
  const m = /^Bearer\s+(.+)$/i.exec(h.trim());
  return m ? m[1].trim() : null;
}

/** True when the caller presents the service role key (Hermes, packager, cron). */
export function isServiceCaller(req: Request, serviceKey: string | undefined): boolean {
  if (!serviceKey) return false;
  const candidates = [bearer(req), req.headers.get("apikey")];
  // The apikey header alone is not proof for legacy JWT keys (anon key is public too),
  // but the anon key never equals the service key, so an exact match is safe.
  return candidates.some((c) => c !== null && c !== "" && timingSafeEqual(c, serviceKey));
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

/** Service key or signed-in admin; null otherwise. */
export async function adminOrService(req: Request, rest: Rest, serviceKey: string | undefined): Promise<Caller | null> {
  if (isServiceCaller(req, serviceKey)) return { kind: "service" };
  const user = await userFromRequest(req, rest);
  if (!user) return null;
  const role = await adminRole(rest, user.id);
  return role ? { kind: "admin", user, role } : null;
}
