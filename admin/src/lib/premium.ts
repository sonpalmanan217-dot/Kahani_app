import type { Entitlement } from '../api/types';

export function premiumActive(e: Entitlement | null | undefined, now = Date.now()): boolean {
  return !!e?.premium_until && Date.parse(e.premium_until) > now;
}

/** New end date when gifting `days` of Premium: extends an active entitlement, otherwise starts now. */
export function extendPremium(e: Entitlement | null | undefined, days: number, now = Date.now()): string {
  const base = premiumActive(e, now) ? Date.parse(e!.premium_until!) : now;
  return new Date(base + days * 86400_000).toISOString();
}
