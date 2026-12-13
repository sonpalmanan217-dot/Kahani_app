// merge-guest: after the app signs in to an EXISTING account (Google/Apple
// identity or phone number already in use), the anonymous guest it was using
// is left behind. This moves that guest's ad unlocks and Premium to the account.
//   POST { guest_token: "<the guest's access token>" }
//   Authorization: Bearer <the account's access token>
//   -> 200 { moved_unlocks: n, moved_premium: boolean }
//   401 unauthorized (no/invalid account token, or the caller is anonymous)
//   400 bad_guest (token invalid, not anonymous, or the same user)
//   503 auth_unavailable
//
// Proof of both sessions is required, and rows are MOVED (deleted from the
// guest), so one guest's Premium cannot be copied to several accounts.
// My List / likes / progress are merged by the app itself (UserSyncService).
// Store purchases also follow through RevenueCat (the app syncs purchases to
// the new id; the TRANSFER webhook updates entitlements).
import { bearer } from "../_shared/auth.ts";
import { json, preflight, withCors } from "../_shared/cors.ts";
import type { EnvGet } from "../_shared/env.ts";
import { AuthUnavailableError, pgrstValue, type Rest } from "../_shared/rest.ts";

export interface MergeGuestDeps {
  rest: Rest;
  env: EnvGet;
  now?: () => Date;
}

interface Entitlement {
  premium_until: string | null;
  source: string;
  product_id: string | null;
  store: string | null;
  last_event_at: string | null;
  store_until?: string | null;
}

const ENT_COLS = "premium_until,source,product_id,store,last_event_at,store_until";

export function createMergeGuestHandler(deps: MergeGuestDeps): (req: Request) => Promise<Response> {
  const { rest, env } = deps;
  const now = deps.now ?? (() => new Date());
  const origins = env("ALLOWED_ORIGINS");

  async function handle(req: Request): Promise<Response> {
    if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);
    const jwt = bearer(req);
    if (!jwt) return json({ error: "unauthorized" }, 401);
    let body: Record<string, unknown>;
    try {
      body = await req.json();
    } catch {
      return json({ error: "bad_request" }, 400);
    }
    const guestToken = typeof body.guest_token === "string" ? body.guest_token : "";
    if (!guestToken) return json({ error: "bad_request", detail: "guest_token" }, 400);

    let account, guest;
    try {
      account = await rest.getUser(jwt);
      if (!account || account.is_anonymous) return json({ error: "unauthorized" }, 401);
      guest = await rest.getUser(guestToken);
    } catch (e) {
      if (e instanceof AuthUnavailableError) return json({ error: "auth_unavailable" }, 503, { "retry-after": "5" });
      throw e;
    }
    if (!guest || guest.is_anonymous !== true || guest.id === account.id) return json({ error: "bad_guest" }, 400);
    const g = pgrstValue(guest.id);
    const a = pgrstValue(account.id);

    // Ad unlocks: add the guest's to the account (keep any it already has), then remove them from the guest.
    const unlocks = await rest.select<{ episode_id: string; source: string; created_at: string }>(
      "ad_unlocks",
      `select=episode_id,source,created_at&user_id=eq.${g}`,
    );
    if (unlocks.length > 0) {
      await rest.insert("ad_unlocks", unlocks.map((u) => ({ ...u, user_id: account.id })), {
        onConflict: "user_id,episode_id",
        mode: "ignore",
        returning: false,
      });
      await rest.remove("ad_unlocks", `user_id=eq.${g}`);
    }

    // Premium: an active guest entitlement replaces the account's when it lasts longer.
    let movedPremium = false;
    const [guestEnt] = await rest.select<Entitlement>("entitlements", `select=${ENT_COLS}&user_id=eq.${g}`);
    const until = guestEnt?.premium_until ? Date.parse(guestEnt.premium_until) : NaN;
    if (guestEnt && until > now().getTime()) {
      const [mine] = await rest.select<Entitlement>("entitlements", `select=${ENT_COLS}&user_id=eq.${a}`);
      const mineUntil = mine?.premium_until ? Date.parse(mine.premium_until) : NaN;
      if (!(mineUntil >= until)) {
        await rest.insert("entitlements", { ...guestEnt, user_id: account.id, updated_at: now().toISOString() }, {
          onConflict: "user_id",
          mode: "merge",
          returning: false,
        });
        movedPremium = true;
      }
      await rest.remove("entitlements", `user_id=eq.${g}`);
    }
    return json({ moved_unlocks: unlocks.length, moved_premium: movedPremium });
  }

  return async (req: Request) => {
    const pre = preflight(req, origins);
    if (pre) return pre;
    let res: Response;
    try {
      res = await handle(req);
    } catch (e) {
      console.error("merge-guest error", e instanceof Error ? e.message : e);
      res = json({ error: "internal" }, 500);
    }
    return withCors(res, req, origins);
  };
}
