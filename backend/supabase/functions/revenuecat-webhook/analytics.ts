// Store purchases for the admin Analytics page (counted server-side, so they
// show even when the app's own event never arrives). Pure, unit-tested.
import type { Count } from "../track/events.ts";
import { istDay } from "../track/events.ts";
import type { RcEvent } from "./logic.ts";

/**
 * INITIAL_PURCHASE / NON_RENEWING_PURCHASE -> premium_purchase:trial|paid;
 * RENEWAL that ends a free trial -> premium_conversion; other RENEWAL -> premium_renewal.
 */
export function purchaseCounts(
  ev: RcEvent & { period_type?: string | null; is_trial_conversion?: boolean | null },
  now: Date,
): Count[] {
  const ms = typeof ev.event_timestamp_ms === "number" ? Math.min(ev.event_timestamp_ms, now.getTime()) : now.getTime();
  const day = istDay(ms);
  if (ev.type === "INITIAL_PURCHASE" || ev.type === "NON_RENEWING_PURCHASE") {
    return [{ day, metric: "premium_purchase", dim: ev.period_type === "TRIAL" ? "trial" : "paid", n: 1 }];
  }
  if (ev.type === "RENEWAL") {
    return [{ day, metric: ev.is_trial_conversion === true ? "premium_conversion" : "premium_renewal", dim: "", n: 1 }];
  }
  return [];
}
