// revenuecat-webhook: RevenueCat -> entitlements (service role).
// RevenueCat dashboard > Integrations > Webhooks: URL = .../functions/v1/revenuecat-webhook,
// Authorization header value = the REVENUECAT_WEBHOOK_AUTH secret (e.g. "Bearer <long random>").
import { timingSafeEqual } from "../_shared/encoding.ts";
import { json } from "../_shared/cors.ts";
import { boolEnv, type EnvGet } from "../_shared/env.ts";
import { pgrstValue, type Rest, RestError } from "../_shared/rest.ts";
import { type ExistingEntitlement, planFromEvent, type RcEvent } from "./logic.ts";
import { purchaseCounts } from "./analytics.ts";

export interface RcDeps {
  rest: Rest;
  env: EnvGet;
  now?: () => Date;
}

export function authorized(header: string | null, secret: string | undefined): boolean {
  if (!secret || !header) return false;
  const h = header.trim();
  return timingSafeEqual(h, secret) || timingSafeEqual(h, `Bearer ${secret}`);
}

export function createRevenueCatHandler(deps: RcDeps): (req: Request) => Promise<Response> {
  const { rest, env } = deps;
  const now = deps.now ?? (() => new Date());

  async function existingFor(userId: string): Promise<ExistingEntitlement | null> {
    const rows = await rest.select<ExistingEntitlement>(
      "entitlements",
      `select=premium_until,source,last_event_at,store_until&user_id=eq.${pgrstValue(userId)}`,
    );
    return rows[0] ?? null;
  }

  async function upsert(row: Record<string, unknown>): Promise<boolean> {
    try {
      await rest.insert("entitlements", row, { onConflict: "user_id", mode: "merge", returning: false });
      return true;
    } catch (e) {
      // Unknown user (deleted account): acknowledge so RevenueCat stops retrying.
      if (e instanceof RestError && (e.status === 409 || e.body.includes("23503"))) return false;
      throw e;
    }
  }

  // Admin Analytics; never fails the webhook.
  async function countPurchase(ev: RcEvent, t: Date): Promise<void> {
    const counts = purchaseCounts(ev, t);
    if (counts.length === 0) return;
    try {
      await rest.rpc("analytics_ingest", { p_user: null, p_batch: "", p_counts: counts });
    } catch (e) {
      console.warn("revenuecat-webhook: analytics", e instanceof Error ? e.message : e);
    }
  }

  return async (req: Request) => {
    if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);
    if (!authorized(req.headers.get("authorization"), env("REVENUECAT_WEBHOOK_AUTH"))) {
      return json({ error: "unauthorized" }, 401);
    }
    let ev: RcEvent;
    try {
      const body = await req.json();
      ev = body?.event;
    } catch {
      return json({ error: "bad_request" }, 400);
    }
    if (!ev) return json({ error: "bad_request", detail: "event missing" }, 400);
    try {
      const t = now();
      const entitlementId = env("REVENUECAT_ENTITLEMENT_ID") || "premium";
      // Default ON (and set true on the live project, permanently): App Review and TestFlight
      // buy in the sandbox, and every update is reviewed that way again. Only sandbox/TestFlight
      // Apple IDs can make sandbox purchases, and they lapse within minutes to hours.
      const allowSandbox = boolEnv(env, "REVENUECAT_ALLOW_SANDBOX", true);
      const first = planFromEvent(ev, null, t, entitlementId, allowSandbox);
      if (first.action === "ignore") return json({ ok: true, ignored: first.reason });
      if (first.action === "transfer") {
        let until: number = t.getTime();
        for (const id of first.from) {
          const ex = await existingFor(id);
          const paid = ex?.store_until ?? (ex?.source !== "admin" ? ex?.premium_until : null);
          if (paid) until = Math.max(until, Date.parse(paid));
          if (ex) {
            // The subscription leaves this user; an admin gift stays.
            await upsert({
              user_id: id,
              ...(ex.source !== "admin" ? { premium_until: t.toISOString(), source: "revenuecat" } : {}),
              store_until: t.toISOString(),
              updated_at: t.toISOString(),
            });
          }
        }
        for (const id of first.to) {
          await upsert({
            user_id: id,
            premium_until: new Date(until).toISOString(),
            source: "revenuecat",
            store_until: new Date(until).toISOString(),
            last_event_at: t.toISOString(),
            updated_at: t.toISOString(),
          });
        }
        return json({ ok: true, transferred: first.to.length });
      }
      const existing = await existingFor(first.row.user_id);
      const plan = planFromEvent(ev, existing, t, entitlementId, allowSandbox);
      if (plan.action !== "upsert") return json({ ok: true, ignored: plan.action === "ignore" ? plan.reason : "n/a" });
      const saved = await upsert(plan.row as unknown as Record<string, unknown>);
      // A redelivered event (same time as the last one applied) is not counted twice.
      const redelivered = !!existing?.last_event_at &&
        Date.parse(existing.last_event_at) === Date.parse(plan.row.last_event_at);
      if (saved && !redelivered) await countPurchase(ev, t);
      return json({
        ok: true,
        user_id: plan.row.user_id,
        premium_until: plan.row.premium_until ?? existing?.premium_until ?? null,
        store_until: plan.row.store_until,
        saved,
      });
    } catch (e) {
      console.error("revenuecat-webhook error", e instanceof Error ? e.message : e);
      return json({ error: "internal" }, 500); // RevenueCat retries
    }
  };
}
