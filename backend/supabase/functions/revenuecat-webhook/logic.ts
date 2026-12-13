// RevenueCat webhook event -> entitlements row. Pure, unit-tested.
// The app sets RevenueCat's app_user_id to the Supabase user id (Purchases.logIn(userId)).

export interface RcEvent {
  type: string;
  id?: string;
  app_user_id?: string | null;
  original_app_user_id?: string | null;
  aliases?: string[] | null;
  expiration_at_ms?: number | null;
  event_timestamp_ms?: number | null;
  entitlement_ids?: string[] | null;
  entitlement_id?: string | null;
  product_id?: string | null;
  store?: string | null;
  environment?: string | null;
  transferred_from?: string[] | null;
  transferred_to?: string[] | null;
}

export interface ExistingEntitlement {
  premium_until: string | null;
  source: string;
  last_event_at: string | null;
  store_until?: string | null;
}

/** store_until is always the paid expiry. premium_until and source are left out
 * when a longer admin gift stays in place (the upsert merges only given columns). */
export interface EntitlementRow {
  user_id: string;
  premium_until?: string;
  source?: "revenuecat";
  store_until: string;
  product_id: string | null;
  store: string | null;
  last_event_at: string;
  updated_at: string;
}

export type Plan =
  | { action: "ignore"; reason: string }
  | { action: "upsert"; row: EntitlementRow }
  | { action: "transfer"; from: string[]; to: string[] };

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
export const LIFETIME = "2999-01-01T00:00:00.000Z";

const GRANT = new Set([
  "INITIAL_PURCHASE",
  "RENEWAL",
  "PRODUCT_CHANGE",
  "UNCANCELLATION",
  "NON_RENEWING_PURCHASE",
  "SUBSCRIPTION_EXTENDED",
  "TEMPORARY_ENTITLEMENT_GRANT",
  "REFUND_REVERSED",
]);
// Still active until expiration_at_ms (if RevenueCat sends one).
const KEEP_UNTIL_EXPIRY = new Set(["CANCELLATION", "BILLING_ISSUE", "SUBSCRIPTION_PAUSED"]);

export function isUuid(s: unknown): s is string {
  return typeof s === "string" && UUID.test(s);
}

export function resolveUserId(ev: RcEvent): string | null {
  const ids = [ev.app_user_id, ev.original_app_user_id, ...(ev.aliases ?? [])];
  return (ids.find((id) => isUuid(id)) as string | undefined)?.toLowerCase() ?? null;
}

function mentionsEntitlement(ev: RcEvent, entitlementId: string): boolean {
  const ids = ev.entitlement_ids ?? (ev.entitlement_id ? [ev.entitlement_id] : null);
  return ids === null || ids.length === 0 || ids.includes(entitlementId);
}

export function planFromEvent(
  ev: RcEvent,
  existing: ExistingEntitlement | null,
  now: Date,
  entitlementId = "premium",
  allowSandbox = false,
): Plan {
  if (!ev || typeof ev.type !== "string") return { action: "ignore", reason: "no event type" };
  if (ev.type === "TEST") return { action: "ignore", reason: "test event" };
  // Sandbox purchases (App Review, TestFlight, Play test tracks) grant Premium only when
  // allowSandbox: REVENUECAT_ALLOW_SANDBOX, true on the live project and the handler's
  // default, so the reviewer's purchase unlocks Exclusive series. Sandbox Premium expires
  // on its own within minutes to hours (Apple's accelerated renewals).
  if (!allowSandbox && String(ev.environment ?? "").toUpperCase() === "SANDBOX") {
    return { action: "ignore", reason: "sandbox event" };
  }
  if (ev.type === "TRANSFER") {
    const from = (ev.transferred_from ?? []).filter(isUuid).map((s) => s.toLowerCase());
    const to = (ev.transferred_to ?? []).filter(isUuid).map((s) => s.toLowerCase());
    if (to.length === 0) return { action: "ignore", reason: "transfer without user ids" };
    return { action: "transfer", from, to };
  }
  const userId = resolveUserId(ev);
  if (!userId) return { action: "ignore", reason: "no Supabase user id in event" };
  if (!mentionsEntitlement(ev, entitlementId)) return { action: "ignore", reason: "other entitlement" };

  const eventAt = new Date(ev.event_timestamp_ms ?? now.getTime());
  if (existing?.last_event_at && Date.parse(existing.last_event_at) > eventAt.getTime()) {
    return { action: "ignore", reason: "older than last processed event" };
  }

  let until: Date;
  if (GRANT.has(ev.type)) {
    until = ev.expiration_at_ms ? new Date(ev.expiration_at_ms) : new Date(LIFETIME);
  } else if (KEEP_UNTIL_EXPIRY.has(ev.type)) {
    if (!ev.expiration_at_ms) return { action: "ignore", reason: `${ev.type} without expiration` };
    until = new Date(ev.expiration_at_ms);
  } else if (ev.type === "EXPIRATION") {
    until = ev.expiration_at_ms ? new Date(Math.min(ev.expiration_at_ms, now.getTime())) : now;
  } else {
    return { action: "ignore", reason: `unhandled type ${ev.type}` };
  }

  const store = {
    user_id: userId,
    store_until: until.toISOString(),
    product_id: ev.product_id ?? null,
    store: ev.store ?? null,
    last_event_at: eventAt.toISOString(),
    updated_at: now.toISOString(),
  };
  // A longer complimentary grant from an admin wins. The paid expiry is still
  // recorded so ending or shortening the gift later cannot cut off a subscriber.
  if (existing?.source === "admin" && existing.premium_until && Date.parse(existing.premium_until) > until.getTime()) {
    return { action: "upsert", row: store };
  }
  return { action: "upsert", row: { ...store, premium_until: until.toISOString(), source: "revenuecat" } };
}
