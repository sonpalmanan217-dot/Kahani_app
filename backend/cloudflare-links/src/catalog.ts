// Reads the public catalog (catalog/v1.json on the media domain) to put a
// title and poster on the landing page. Any failure just means "no details".

import type { Target } from "./links";

/** What the landing page shows for a link. */
export interface StoryInfo {
  title: string;
  titleHi: string;
  part: string;
  partHi: string;
  poster: string | null;
  code: string | null;
}

interface CatalogEpisode {
  id?: unknown;
  series_id?: unknown;
  app_code?: unknown;
  title?: unknown;
  title_en?: unknown;
  part_label?: unknown;
  part_label_en?: unknown;
  poster_url?: unknown;
  access?: unknown;
}

interface CatalogSeries {
  id?: unknown;
  title?: unknown;
  title_en?: unknown;
  poster_url?: unknown;
  exclusive?: unknown;
}

export interface Catalog {
  episodes?: CatalogEpisode[];
  series?: CatalogSeries[];
}

const str = (v: unknown): string => (typeof v === "string" ? v.trim() : "");
const httpsUrl = (v: unknown): string | null => {
  const s = str(v);
  return /^https:\/\/[^\s"'<>]+$/.test(s) ? s : null;
};

/**
 * Finds the episode for a link and its series. Null when unknown, and also for anything
 * the free launch app does not show (a part that is not free, or one of a missing or
 * exclusive series), so the page never advertises a part the app cannot open.
 */
export function findStory(catalog: Catalog | null, t: Target): StoryInfo | null {
  if (!catalog || !Array.isArray(catalog.episodes)) return null;
  const allSeries = Array.isArray(catalog.series) ? catalog.series : [];
  const seriesOf = (e: CatalogEpisode) => allSeries.find((s) => str(s.id) === str(e.series_id));
  const ep = catalog.episodes.find((e) => {
    if (t.kind === "code" ? str(e.app_code).toUpperCase() !== t.code : str(e.id) !== t.id) return false;
    const s = seriesOf(e);
    return e.access === "free" && s !== undefined && s.exclusive !== true;
  });
  if (!ep) return null;
  const series = seriesOf(ep);
  const titleHi = str(series?.title) || str(ep.title);
  const title = str(series?.title_en) || str(ep.title_en) || titleHi;
  return {
    title,
    titleHi: titleHi === title ? "" : titleHi,
    part: str(ep.part_label_en),
    partHi: str(ep.part_label),
    poster: httpsUrl(ep.poster_url) ?? httpsUrl(series?.poster_url),
    code: str(ep.app_code).toUpperCase() || null,
  };
}

let memo: { url: string; at: number; data: Catalog } | null = null;
const MEMO_MS = 60_000;

/** Test hook: forget the in-memory copy. */
export function resetCatalogMemo(): void {
  memo = null;
}

/**
 * The catalog, cached in this isolate for a minute (and at the edge by the
 * media Worker). Gives up after [timeoutMs] so the page is never slow.
 */
export async function loadCatalog(url: string, fetcher: typeof fetch, timeoutMs = 1500): Promise<Catalog | null> {
  if (!url) return null;
  const now = Date.now();
  if (memo && memo.url === url && now - memo.at < MEMO_MS) return memo.data;
  const ctrl = new AbortController();
  const timer = setTimeout(() => ctrl.abort(), timeoutMs);
  try {
    const res = await fetcher(url, {
      signal: ctrl.signal,
      headers: { Accept: "application/json" },
      cf: { cacheTtl: 60, cacheEverything: true },
    } as RequestInit);
    if (!res.ok) return memo?.url === url ? memo.data : null;
    const data = (await res.json()) as Catalog;
    if (!data || typeof data !== "object") return null;
    memo = { url, at: now, data };
    return data;
  } catch {
    // Network error or timeout: an older copy is better than nothing.
    return memo?.url === url ? memo.data : null;
  } finally {
    clearTimeout(timer);
  }
}
