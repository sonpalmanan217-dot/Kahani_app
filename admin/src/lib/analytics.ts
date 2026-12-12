// Analytics helpers: normalise the admin_analytics() result, derived numbers
// for the page, and the fake report used by `npm run demo`.
import type { AnalyticsDay, AnalyticsReport } from '../api/types';

export const INSTALL_SOURCES = ['referrer', 'clipboard', 'link', 'code', 'organic'] as const;
export const SOURCE_LABELS: Record<string, string> = {
  referrer: 'Share link (Android)',
  clipboard: 'Share link (iPhone)',
  link: 'Opened a link',
  code: 'Typed an app code',
  organic: 'Store / organic',
};
export const FUNNEL_STEPS = ['insta', 'part2', 'ad', 'premium'] as const;
export const FUNNEL_LABELS: Record<string, string> = {
  insta: 'Arrived from Instagram',
  part2: 'Started Part 2',
  ad: 'Unlocked with an ad',
  premium: 'Bought Premium',
};
export const SHARE_LABELS: Record<string, string> = {
  whatsappStatus: 'WhatsApp Status',
  instagramStory: 'Instagram Story',
  whatsappChat: 'WhatsApp chat',
  copyLink: 'Copy link',
  system: 'Other apps',
};

const num = (v: unknown): number => {
  const n = Number(v);
  return Number.isFinite(n) ? n : 0;
};

function numMap(v: unknown): Record<string, number> {
  const out: Record<string, number> = {};
  if (v && typeof v === 'object') for (const [k, x] of Object.entries(v)) out[k] = num(x);
  return out;
}

/** Raw RPC json -> a report with every field present (missing counts = 0). */
export function parseAnalytics(raw: unknown): AnalyticsReport {
  const r = (raw && typeof raw === 'object' ? raw : {}) as Record<string, unknown>;
  const days: AnalyticsDay[] = Array.isArray(r.days)
    ? r.days.map((d) => {
        const o = (d ?? {}) as Record<string, unknown>;
        const out: AnalyticsDay = { day: String(o.day ?? '') };
        for (const [k, v] of Object.entries(o)) if (k !== 'day') out[k] = num(v);
        return out;
      })
    : [];
  return {
    from: String(r.from ?? days[0]?.day ?? ''),
    today: String(r.today ?? days[days.length - 1]?.day ?? ''),
    days,
    sources: numMap(r.sources),
    funnel: numMap(r.funnel),
    shares: numMap(r.shares),
    retention: Array.isArray(r.retention)
      ? r.retention.map((x) => {
          const o = (x ?? {}) as Record<string, unknown>;
          return { day: String(o.day ?? ''), new_users: num(o.new_users), d1: num(o.d1), d7: num(o.d7) };
        })
      : [],
    series: Array.isArray(r.series)
      ? r.series.map((x) => {
          const o = (x ?? {}) as Record<string, unknown>;
          const parts = Array.isArray(o.parts) ? o.parts : [];
          return {
            id: String(o.id ?? ''),
            title: String(o.title ?? o.id ?? ''),
            parts: parts
              .map((p) => {
                const q = (p ?? {}) as Record<string, unknown>;
                return { ep: num(q.ep), starts: num(q.starts), completes: num(q.completes) };
              })
              .sort((a, b) => a.ep - b.ep),
          };
        })
      : [],
  };
}

/** A metric for one day (0 when missing). */
export const metric = (d: AnalyticsDay | undefined, key: string): number => num(d?.[key]);

/** Sum of a metric over the last `n` days of the report (all days when n is omitted). */
export function total(r: AnalyticsReport, key: string, n?: number): number {
  const days = n === undefined ? r.days : r.days.slice(-n);
  return days.reduce((a, d) => a + metric(d, key), 0);
}

/** Store purchases (trial + paid) for a day; falls back to the app's own count before the webhook is set up. */
export function premiumOf(d: AnalyticsDay | undefined): number {
  const store = metric(d, 'premium_purchase:trial') + metric(d, 'premium_purchase:paid');
  return store > 0 ? store : metric(d, 'premium_purchase:app');
}

/** 0.4567 -> "45.7%"; no base -> "—". */
export function pct(part: number, whole: number): string {
  if (!whole) return '—';
  const v = (part / whole) * 100;
  return `${v >= 10 ? Math.round(v) : Math.round(v * 10) / 10}%`;
}

/** Retention over cohorts old enough to have the day: d1 needs 1 day, d7 needs 7. */
export function retentionRate(r: AnalyticsReport, which: 'd1' | 'd7'): { kept: number; of: number } {
  const age = which === 'd1' ? 1 : 7;
  const today = Date.parse(`${r.today}T00:00:00Z`);
  let kept = 0;
  let of = 0;
  for (const c of r.retention) {
    const t = Date.parse(`${c.day}T00:00:00Z`);
    if (!Number.isFinite(t) || (today - t) / 86_400_000 < age) continue;
    kept += c[which];
    of += c.new_users;
  }
  return { kept, of };
}

/** "2026-12-12" -> "12 Dec" */
export function shortDay(day: string): string {
  const [, m, d] = day.split('-').map(Number);
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return m ? `${d} ${months[m - 1]}` : day;
}

// ------------------------------------------------------------------ demo data

/** Small deterministic PRNG so demo numbers stay the same across reloads. */
function rng(seed: number) {
  let s = seed >>> 0 || 1;
  return () => {
    s ^= s << 13;
    s ^= s >>> 17;
    s ^= s << 5;
    return (s >>> 0) / 4_294_967_296;
  };
}

function addDays(day: string, n: number): string {
  const t = Date.parse(`${day}T00:00:00Z`) + n * 86_400_000;
  return new Date(t).toISOString().slice(0, 10);
}

/** Fake but believable numbers for demo mode: growing users, Instagram-driven installs. */
export function demoAnalytics(days: number, today: string, series: { id: string; title: string }[]): AnalyticsReport {
  const n = Math.max(1, Math.min(120, Math.round(days)));
  // Always the same 120 days, so 7 / 30 / 90-day views agree with each other.
  const N = 120;
  const rand = rng(Number(today.replace(/-/g, '')));
  const start = addDays(today, -(N - 1));
  const from = addDays(today, -(n - 1));
  const out: AnalyticsDay[] = [];
  const sources: Record<string, number> = {};
  const retention: AnalyticsReport['retention'] = [];
  for (let i = 0; i < N; i++) {
    const day = addDays(start, i);
    const keep = i >= N - n;
    const growth = 1 + (i / N) * 0.6;
    const weekend = [0, 6].includes(new Date(`${day}T00:00:00Z`).getUTCDay()) ? 1.15 : 1;
    const dau = Math.round((4200 + rand() * 600) * growth * weekend);
    const newUsers = Math.round(dau * (0.16 + rand() * 0.05));
    const insta = Math.round(newUsers * 0.62);
    const part2 = Math.round(insta * (0.55 + rand() * 0.1));
    const trial = Math.round(dau * 0.0035 * (0.8 + rand() * 0.4));
    const paid = Math.round(dau * 0.0022 * (0.8 + rand() * 0.4));
    const row: AnalyticsDay = {
      day,
      dau,
      new_users: newUsers,
      first_open: newUsers,
      app_open: Math.round(dau * 1.9),
      from_insta_open: insta,
      part2_start: part2,
      episode_start: Math.round(dau * 5.2),
      episode_complete: Math.round(dau * 3.9),
      ad_unlock: Math.round(dau * (0.21 + rand() * 0.04)),
      interstitial_shown: Math.round(dau * (0.9 + rand() * 0.2)),
      paywall_view: Math.round(dau * 0.09),
      'premium_purchase:trial': trial,
      'premium_purchase:paid': paid,
      'premium_purchase:app': trial + paid,
      share: Math.round(dau * 0.05),
      search_code_used: Math.round(newUsers * 0.12),
    };
    const d1 = Math.round(newUsers * (0.38 + rand() * 0.06));
    const d7 = Math.round(newUsers * (0.16 + rand() * 0.04));
    if (!keep) continue;
    out.push(row);
    const split = { referrer: 0.38, clipboard: 0.14, link: 0.08, code: 0.1, organic: 0.3 } as const;
    for (const [k, w] of Object.entries(split)) sources[k] = (sources[k] ?? 0) + Math.round(newUsers * w);
    retention.push({
      day,
      new_users: newUsers,
      d1: i <= N - 2 ? d1 : 0,
      d7: i <= N - 8 ? d7 : 0,
    });
  }
  const sum = (k: string) => out.reduce((a, d) => a + metric(d, k), 0);
  const insta = sum('from_insta_open');
  const part2 = Math.round(insta * 0.58);
  const ad = Math.round(part2 * 0.34);
  const shares = sum('share');
  const picked = (series.length ? series : [{ id: 'mahabharat-untold', title: 'Mahabharat Untold' }]).slice(0, 6);
  return {
    from,
    today,
    days: out,
    sources,
    funnel: { insta, part2, ad, premium: Math.round(part2 * 0.045) },
    shares: {
      whatsappStatus: Math.round(shares * 0.46),
      whatsappChat: Math.round(shares * 0.27),
      instagramStory: Math.round(shares * 0.14),
      copyLink: Math.round(shares * 0.09),
      system: Math.round(shares * 0.04),
    },
    retention,
    series: picked.map((s, si) => {
      let starts = Math.round((9000 - si * 1200) * (n / 30));
      const parts = [];
      for (let ep = 1; ep <= 8 + (si % 3) * 2; ep++) {
        parts.push({ ep, starts, completes: Math.round(starts * (0.72 + rand() * 0.1)) });
        starts = Math.round(starts * (ep === 1 ? 0.62 : 0.86 + rand() * 0.06));
      }
      return { id: s.id, title: s.title, parts };
    }),
  };
}
