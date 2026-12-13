// RevenueCat REST API v1 (server side, optional). Used only when the
// REVENUECAT_SECRET_API_KEY secret is set (RevenueCat > Project > API keys >
// Secret API key, v1 "sk_..."); without it every helper here is a no-op.
//
//   video-token: when a viewer has no running Premium on our side, ask RevenueCat
//     directly (GET /v1/subscribers/{app_user_id}) instead of waiting for the
//     webhook, which can arrive seconds to minutes after the purchase.
//   delete-account: delete the RevenueCat customer of a deleted user with no
//     running store subscription (DELETE /v1/subscribers/{app_user_id}).
//
// The app sets RevenueCat's app_user_id to the Supabase user id (Purchases.logIn).
// Note: a GET creates the customer in RevenueCat if it does not exist yet, so
// callers only look up viewers who asked for Premium-only content.
import { LIFETIME } from "../revenuecat-webhook/logic.ts";

export const RC_API = "https://api.revenuecat.com/v1";
const TIMEOUT_MS = 3000;

export interface RcSubscriberEntitlement {
  expires_date?: string | null;
  grace_period_expires_date?: string | null;
  product_identifier?: string | null;
}
export interface RcSubscription {
  is_sandbox?: boolean;
  store?: string | null;
}
export interface RcSubscriber {
  subscriber?: {
    entitlements?: Record<string, RcSubscriberEntitlement | undefined>;
    subscriptions?: Record<string, RcSubscription | undefined>;
    non_subscriptions?: Record<string, Array<RcSubscription & { id?: string }> | undefined>;
  };
}

/** What RevenueCat says about one entitlement right now. */
export interface RcPremium {
  /** Expiry (ISO); LIFETIME when RevenueCat has no expiry (lifetime purchase). */
  until: string;
  product_id: string | null;
  store: string | null;
  sandbox: boolean;
}

/** Premium from a GET /subscribers response, or null when not running (or sandbox not allowed). */
export function premiumFromSubscriber(
  body: RcSubscriber,
  entitlementId: string,
  now: Date,
  allowSandbox: boolean,
): RcPremium | null {
  const ent = body?.subscriber?.entitlements?.[entitlementId];
  if (!ent) return null;
  const ends = [ent.expires_date, ent.grace_period_expires_date];
  let until: number;
  if (ent.expires_date === null || ent.expires_date === undefined) {
    until = Date.parse(LIFETIME);
  } else {
    until = Math.max(...ends.map((d) => (d ? Date.parse(d) : NaN)).filter(Number.isFinite));
  }
  if (!Number.isFinite(until) || until <= now.getTime()) return null;
  const product = ent.product_identifier ?? null;
  const sub = product ? body.subscriber?.subscriptions?.[product] : undefined;
  const oneOff = product ? body.subscriber?.non_subscriptions?.[product]?.at(-1) : undefined;
  const info = sub ?? oneOff;
  const sandbox = info?.is_sandbox === true;
  if (sandbox && !allowSandbox) return null;
  return { until: new Date(until).toISOString(), product_id: product, store: info?.store ?? null, sandbox };
}

/**
 * Extra log text for a refused secret key. RevenueCat asks for an API version when a
 * secret key is created; these helpers call /v1, so a V2 key (or a public appl_/goog_
 * key) gets 401/403 and Premium refresh and customer deletion quietly stop working.
 */
export function rcAuthHint(status: number): string {
  return status === 401 || status === 403
    ? " (REVENUECAT_SECRET_API_KEY refused: it must be a secret sk_ key created with API version V1)"
    : "";
}

async function rcFetch(
  fetchFn: typeof fetch,
  secret: string,
  method: "GET" | "DELETE",
  appUserId: string,
): Promise<Response> {
  return await fetchFn(`${RC_API}/subscribers/${encodeURIComponent(appUserId)}`, {
    method,
    headers: { authorization: `Bearer ${secret}`, accept: "application/json" },
    signal: AbortSignal.timeout(TIMEOUT_MS),
  });
}

/**
 * Asks RevenueCat whether `appUserId` has the entitlement now. null = no
 * (or RevenueCat failed / timed out: the caller just keeps its answer).
 */
export async function lookupRevenueCatPremium(
  opts: { secret: string; entitlementId: string; allowSandbox: boolean; fetchFn?: typeof fetch },
  appUserId: string,
  now: Date,
): Promise<RcPremium | null> {
  try {
    const res = await rcFetch(opts.fetchFn ?? fetch, opts.secret, "GET", appUserId);
    if (!res.ok) {
      await res.body?.cancel();
      console.warn(`revenuecat: subscriber lookup HTTP ${res.status}${rcAuthHint(res.status)}`);
      return null;
    }
    return premiumFromSubscriber(await res.json() as RcSubscriber, opts.entitlementId, now, opts.allowSandbox);
  } catch (e) {
    console.warn("revenuecat: subscriber lookup failed", e instanceof Error ? e.message : e);
    return null;
  }
}

/** Deletes a RevenueCat customer. "deleted" (200, or 404 = never existed) or "failed" (logged). */
export async function deleteRevenueCatSubscriber(
  secret: string,
  appUserId: string,
  fetchFn: typeof fetch = fetch,
): Promise<"deleted" | "failed"> {
  try {
    const res = await rcFetch(fetchFn, secret, "DELETE", appUserId);
    await res.body?.cancel();
    if (res.ok || res.status === 404) return "deleted";
    console.warn(`revenuecat: delete subscriber HTTP ${res.status}${rcAuthHint(res.status)}`);
    return "failed";
  } catch (e) {
    console.warn("revenuecat: delete subscriber failed", e instanceof Error ? e.message : e);
    return "failed";
  }
}
