// Who may play what. Pure function so it is easy to test.
export type Access = "free" | "ad" | "premium";
export type Kind = "episode" | "short";

export interface ContentRow {
  id: string;
  status: string;
  publish_at: string;
  access?: Access; // episodes only
  app_only?: boolean; // from the series
  exclusive?: boolean; // series.exclusive: every episode is Premium-only
  series_hidden?: boolean; // series.hidden: only admins may see or play it
}

export interface Viewer {
  isAdmin: boolean;
  premiumUntil: string | null;
  hasAdUnlock: boolean;
}

export type DenyReason = "not_found" | "needs_ad" | "needs_premium";

export type Decision =
  | { ok: true; watermark: boolean; premium: boolean }
  | { ok: false; status: 403 | 404; reason: DenyReason; premium: boolean };

export function isPremium(premiumUntil: string | null, now: Date): boolean {
  if (!premiumUntil) return false;
  const t = Date.parse(premiumUntil);
  return Number.isFinite(t) && t > now.getTime();
}

export function decideAccess(kind: Kind, row: ContentRow | null, viewer: Viewer, now: Date): Decision {
  const premium = isPremium(viewer.premiumUntil, now);
  if (!row) return { ok: false, status: 404, reason: "not_found", premium };
  // Admins preview anything (pending, scheduled, locked) from the admin panel.
  if (viewer.isAdmin) return { ok: true, watermark: false, premium };
  if (row.status !== "published" || row.series_hidden === true) {
    return { ok: false, status: 404, reason: "not_found", premium };
  }

  // Not out yet: hidden from everyone, Premium included.
  const publishAt = Date.parse(row.publish_at);
  if (!Number.isFinite(publishAt) || publishAt > now.getTime()) {
    return { ok: false, status: 404, reason: "not_found", premium };
  }

  if (kind === "short") return { ok: true, watermark: false, premium };

  // Exclusive series: Premium only, whatever the episode says (ad unlocks don't count).
  const access: Access = row.exclusive === true ? "premium" : row.access ?? "free";
  const watermark = access === "premium" || row.app_only === true;
  if (access === "ad" && !premium && !viewer.hasAdUnlock) {
    return { ok: false, status: 403, reason: "needs_ad", premium };
  }
  if (access === "premium" && !premium) return { ok: false, status: 403, reason: "needs_premium", premium };
  return { ok: true, watermark, premium };
}
