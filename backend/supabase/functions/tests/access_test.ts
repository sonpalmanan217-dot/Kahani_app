import { assertEquals } from "./assert.ts";
import { type ContentRow, decideAccess, type Viewer } from "../_shared/access.ts";

const NOW = new Date("2026-12-05T12:00:00Z");
const hours = (h: number) => new Date(NOW.getTime() + h * 3600_000).toISOString();
const ep = (o: Partial<ContentRow> = {}): ContentRow => ({
  id: "e1",
  status: "published",
  publish_at: hours(-1),
  access: "free",
  app_only: false,
  ...o,
});
const free: Viewer = { isAdmin: false, premiumUntil: null, hasAdUnlock: false };
const premium: Viewer = { isAdmin: false, premiumUntil: hours(24 * 30), hasAdUnlock: false };
const expired: Viewer = { isAdmin: false, premiumUntil: hours(-1), hasAdUnlock: false };
const admin: Viewer = { isAdmin: true, premiumUntil: null, hasAdUnlock: false };
const reason = (d: ReturnType<typeof decideAccess>) => (d.ok ? "ok" : d.reason);

Deno.test("access: free episode plays for everyone", () => {
  assertEquals(reason(decideAccess("episode", ep(), free, NOW)), "ok");
  assertEquals(decideAccess("episode", ep(), free, NOW).ok && decideAccess("episode", ep(), free, NOW), {
    ok: true,
    watermark: false,
    premium: false,
    early: false,
  });
});

Deno.test("access: ad episode needs an unlock or premium", () => {
  assertEquals(reason(decideAccess("episode", ep({ access: "ad" }), free, NOW)), "needs_ad");
  assertEquals(reason(decideAccess("episode", ep({ access: "ad" }), { ...free, hasAdUnlock: true }, NOW)), "ok");
  assertEquals(reason(decideAccess("episode", ep({ access: "ad" }), premium, NOW)), "ok");
  assertEquals(reason(decideAccess("episode", ep({ access: "ad" }), expired, NOW)), "needs_ad");
});

Deno.test("access: premium episode needs active premium; watermark on", () => {
  assertEquals(reason(decideAccess("episode", ep({ access: "premium" }), free, NOW)), "needs_premium");
  assertEquals(
    reason(decideAccess("episode", ep({ access: "premium" }), { ...free, hasAdUnlock: true }, NOW)),
    "needs_premium",
  );
  assertEquals(reason(decideAccess("episode", ep({ access: "premium" }), expired, NOW)), "needs_premium");
  const d = decideAccess("episode", ep({ access: "premium" }), premium, NOW);
  assertEquals(d.ok && d.watermark, true);
  const app = decideAccess("episode", ep({ app_only: true }), free, NOW);
  assertEquals(app.ok && app.watermark, true, "app-only series watermark");
});

Deno.test("access: early window (<=24h ahead) is premium-only; later is invisible", () => {
  assertEquals(reason(decideAccess("episode", ep({ publish_at: hours(5) }), free, NOW)), "early_access");
  const d = decideAccess("episode", ep({ publish_at: hours(5) }), premium, NOW);
  assertEquals(d.ok && d.early, true);
  assertEquals(reason(decideAccess("episode", ep({ publish_at: hours(30) }), premium, NOW)), "not_found");
  assertEquals(reason(decideAccess("short", ep({ publish_at: hours(5) }), premium, NOW)), "not_found");
});

Deno.test("access: unpublished / missing rows are 404; admins preview anything", () => {
  assertEquals(decideAccess("episode", null, free, NOW), {
    ok: false,
    status: 404,
    reason: "not_found",
    premium: false,
  });
  assertEquals(reason(decideAccess("episode", ep({ status: "pending_review" }), premium, NOW)), "not_found");
  assertEquals(reason(decideAccess("episode", ep({ status: "rejected" }), free, NOW)), "not_found");
  assertEquals(
    reason(
      decideAccess("episode", ep({ status: "pending_review", access: "premium", publish_at: hours(99) }), admin, NOW),
    ),
    "ok",
  );
  assertEquals(reason(decideAccess("episode", ep({ publish_at: "not a date" }), free, NOW)), "not_found");
});

Deno.test("access: shorts are free once published", () => {
  assertEquals(reason(decideAccess("short", ep({ access: undefined }), free, NOW)), "ok");
});
