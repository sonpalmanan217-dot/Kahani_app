// track: the app's analytics events -> compact daily counts. Pure, unit-tested.
// Only names on the allow-list count; anything else is dropped. No personal data:
// the user id comes from the token, events carry only ids of content and short labels.

export interface RawEvent {
  n?: unknown;
  t?: unknown;
  p?: unknown;
}

export interface Count {
  day: string;
  metric: string;
  dim: string;
  n: number;
}

export interface Rollup {
  counts: Count[];
  /** IST days with any event, oldest first. */
  days: string[];
  /** Install source, if the batch has one. */
  source: string | null;
  /** Funnel steps in event order. */
  steps: { day: string; step: string }[];
  dropped: number;
}

/** Events per batch. The app sends up to 200 (Analytics.defaultMaxBatch) every 5 minutes. */
export const MAX_EVENTS = 200;
/** Events older than this are dropped (a phone offline for a week). */
const MAX_AGE_MS = 7 * 86400_000;
const IST_MS = 330 * 60_000;

const SOURCES = new Set(["referrer", "clipboard", "code", "link", "organic"]);
const SHARE_TARGETS = new Set(["whatsappStatus", "instagramStory", "whatsappChat", "copyLink", "system"]);
const PLANS = new Set(["monthly", "yearly"]);
const VIA = new Set(["link", "code"]);
const SERIES_RE = /^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$/;

/** IST calendar day (YYYY-MM-DD) of a moment. */
export function istDay(ms: number): string {
  return new Date(ms + IST_MS).toISOString().slice(0, 10);
}

function str(p: Record<string, unknown>, k: string): string {
  const v = p[k];
  return typeof v === "string" ? v : "";
}

function part(p: Record<string, unknown>): number | null {
  const v = p.ep;
  return typeof v === "number" && Number.isInteger(v) && v >= 1 && v <= 9999 ? v : null;
}

interface Mapped {
  counters: { metric: string; dim: string }[];
  /** Funnel step (insta, part2, ad, premium). */
  step?: string;
  /** Install source; counted once per user by analytics_ingest(). */
  source?: string;
}

const one = (metric: string, dim = "", step?: string): Mapped => ({ counters: [{ metric, dim }], step });

/** One event -> counters (+ funnel step / install source). null = not allowed or malformed. */
export function mapEvent(name: string, p: Record<string, unknown>): Mapped | null {
  switch (name) {
    case "app_open":
      return p.first === true
        ? { counters: [{ metric: "app_open", dim: "" }, { metric: "first_open", dim: "" }] }
        : one("app_open");
    case "install_source": {
      const s = str(p, "source");
      return SOURCES.has(s) ? { counters: [], source: s } : null;
    }
    case "from_insta_open": {
      const via = str(p, "via");
      return one("from_insta_open", VIA.has(via) ? via : "", "insta");
    }
    case "episode_start":
    case "episode_complete": {
      const s = str(p, "series");
      const ep = part(p);
      return SERIES_RE.test(s) && ep !== null ? one(name, `${s}#${ep}`) : null;
    }
    case "part2_start":
      return one("part2_start", "", "part2");
    case "ad_unlock":
      return one("ad_unlock", "", "ad");
    case "interstitial_shown":
    case "paywall_view":
    case "search_code_used":
      return one(name);
    case "premium_purchase": {
      const plan = str(p, "plan");
      return {
        counters: [
          { metric: "premium_purchase", dim: "app" },
          ...(PLANS.has(plan) ? [{ metric: "premium_plan", dim: plan }] : []),
        ],
        step: "premium",
      };
    }
    case "video_error": {
      // Playback failure code from the app (E-TOKEN, E-INIT-TIMEOUT, E-PLAYER, E-STALL, E-RELEASED),
      // only the code prefix as dimension (never URLs).
      const code = str(p, "code").split(":")[0].trim();
      const screen = str(p, "screen");
      return /^E-[A-Z-]{2,20}$/.test(code)
        ? one("video_error", screen === "stories" || screen === "player" ? `${code}@${screen}` : code)
        : null;
    }
    case "share": {
      const t = str(p, "target");
      return SHARE_TARGETS.has(t) ? one("share", t) : null;
    }
    default:
      return null;
  }
}

/** A batch of raw events -> what analytics_ingest() stores. */
export function rollup(events: RawEvent[], nowMs: number): Rollup {
  const counts = new Map<string, Count>();
  const days = new Set<string>();
  const steps: { day: string; step: string }[] = [];
  let source: string | null = null;
  let dropped = 0;
  // Oldest first, so active days and funnel steps are in order.
  const list = events.slice(0, MAX_EVENTS).map((e, i) => ({ e, i, t: typeof e?.t === "number" ? e.t : nowMs }));
  dropped += Math.max(0, events.length - MAX_EVENTS);
  list.sort((a, b) => a.t - b.t || a.i - b.i);
  for (const { e, t: rawT } of list) {
    const name = typeof e?.n === "string" ? e.n : "";
    const props = e?.p && typeof e.p === "object" && !Array.isArray(e.p) ? e.p as Record<string, unknown> : {};
    // Clock in the future (wrong phone time): count it now.
    const t = Number.isFinite(rawT) ? Math.min(rawT, nowMs) : nowMs;
    const mapped = nowMs - t > MAX_AGE_MS ? null : mapEvent(name, props);
    if (!mapped) {
      dropped++;
      continue;
    }
    const day = istDay(t);
    days.add(day);
    for (const m of mapped.counters) {
      const key = `${day}|${m.metric}|${m.dim}`;
      const c = counts.get(key);
      if (c) c.n++;
      else counts.set(key, { day, metric: m.metric, dim: m.dim, n: 1 });
    }
    if (mapped.step) steps.push({ day, step: mapped.step });
    if (mapped.source && source === null) source = mapped.source;
  }
  return { counts: [...counts.values()], days: [...days].sort(), source, steps, dropped };
}
