// delete-account (the signed-in viewer, from Profile › Delete account).
//   POST { apple_authorization_code?: string }   Authorization: Bearer <user access token>
//   -> 200 { deleted: true, apple: "revoked"|"not_configured"|"wrong_account"|"failed"|"no_code"|"not_apple" }
//   401 { error: "unauthorized" }   503 { error: "auth_unavailable" }
//
// Deletes the Auth user with the service role. Every row of that user
// (profiles, user_list, user_likes, user_progress, ad_unlocks, entitlements,
// analytics_users...) goes with it (ON DELETE CASCADE in schema.sql); the
// tables without a foreign key (admob_ssv_log, rate_limits) are cleared by the
// on_auth_user_deleted trigger, and admob_ssv_log once more here, after the
// user is gone, in case that trigger is missing (a failure is only logged).
// Sign in with Apple users: the app sends a fresh one-time code from Apple's
// sheet and its refresh token is revoked at appleid.apple.com first (App
// Store guideline 5.1.1(v)); needs APPLE_TEAM_ID, APPLE_KEY_ID,
// APPLE_PRIVATE_KEY, APPLE_CLIENT_ID. A revocation problem is logged but never
// blocks the deletion the viewer asked for.
// Store subscriptions are not cancelled (the viewer does that in the store).
import { appleConfigFromEnv, revokeAppleAuthorization } from "../_shared/apple.ts";
import { bearer } from "../_shared/auth.ts";
import { json, preflight, withCors } from "../_shared/cors.ts";
import type { EnvGet } from "../_shared/env.ts";
import { AuthUnavailableError, type AuthUser, pgrstValue, type Rest } from "../_shared/rest.ts";

export interface DeleteAccountDeps {
  rest: Rest;
  env: EnvGet;
  fetchFn?: typeof fetch;
  now?: () => Date;
}

function appleSub(user: AuthUser): string | null {
  const id = user.identities?.find((i) => i.provider === "apple");
  return id?.identity_data?.sub ?? id?.provider_id ?? id?.id ?? null;
}

export function createDeleteAccountHandler(deps: DeleteAccountDeps): (req: Request) => Promise<Response> {
  const { rest, env } = deps;
  const fetchFn = deps.fetchFn ?? fetch;
  const now = deps.now ?? (() => new Date());
  const origins = env("ALLOWED_ORIGINS");

  async function handle(req: Request): Promise<Response> {
    if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);
    const jwt = bearer(req);
    if (!jwt) return json({ error: "unauthorized" }, 401);
    let user: AuthUser | null;
    try {
      user = await rest.getUser(jwt);
    } catch (e) {
      if (e instanceof AuthUnavailableError) return json({ error: "auth_unavailable" }, 503, { "retry-after": "5" });
      throw e;
    }
    if (!user) return json({ error: "unauthorized" }, 401);
    let body: Record<string, unknown> = {};
    try {
      const text = await req.text();
      if (text) body = JSON.parse(text);
    } catch {
      return json({ error: "bad_request" }, 400);
    }

    let apple = "not_apple";
    const sub = appleSub(user);
    if (sub) {
      const code = typeof body.apple_authorization_code === "string" ? body.apple_authorization_code : "";
      apple = code
        ? await revokeAppleAuthorization(appleConfigFromEnv(env), code, sub, fetchFn, now()).catch((e) => {
          console.warn("apple revoke error", e instanceof Error ? e.message : e);
          return "failed";
        })
        : "no_code";
      if (apple !== "revoked") console.warn(`delete-account: Apple authorization not revoked (${apple})`);
    }

    await rest.deleteUser(user.id);
    await rest.remove("admob_ssv_log", `user_id=eq.${pgrstValue(user.id)}`).catch((e) => {
      console.warn("delete-account: admob_ssv_log not cleared", e instanceof Error ? e.message : e);
    });
    return json({ deleted: true, apple });
  }

  return async (req: Request) => {
    const pre = preflight(req, origins);
    if (pre) return pre;
    let res: Response;
    try {
      res = await handle(req);
    } catch (e) {
      console.error("delete-account error", e instanceof Error ? e.message : e);
      res = json({ error: "internal" }, 500);
    }
    return withCors(res, req, origins);
  };
}
