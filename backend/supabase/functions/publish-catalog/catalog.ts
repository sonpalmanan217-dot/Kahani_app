// Builds the public catalog snapshot (catalog/v1.json). No media URLs or keys:
// the app asks video-token for a playable URL right before playback.
import { sha256Hex } from "../_shared/encoding.ts";

type Row = Record<string, unknown>;

export const GENRE_FIELDS = ["id", "title", "title_en", "art", "sort_order"];
export const SERIES_FIELDS = [
  "id",
  "genre",
  "title",
  "title_en",
  "description",
  "description_en",
  "poster_url",
  "trailer_url",
  "total_episodes",
  "app_only",
  "exclusive",
  "new_ep_daily",
  "views",
  "tags",
  "sort_order",
];
export const EPISODE_FIELDS = [
  "id",
  "series_id",
  "episode_number",
  "title",
  "title_en",
  "summary",
  "summary_en",
  "cliffhanger",
  "cliffhanger_en",
  "app_code",
  "part_label",
  "part_label_en",
  "access",
  "likes",
  "views",
  "clip_url",
  "duration_sec",
  "poster_url",
  "aspect_ratio",
  "tags",
  "publish_at",
  "featured",
  "todays_pick_date",
  "instagram_part2",
];
export const SHORT_FIELDS = [
  "id",
  "series_id",
  "episode_id",
  "title",
  "title_en",
  "caption",
  "caption_en",
  "poster_url",
  "likes",
  "views",
  "duration_sec",
  "publish_at",
  "featured",
];

function pick(row: Row, fields: string[]): Row {
  const out: Row = {};
  for (const f of fields) if (f in row) out[f] = row[f];
  return out;
}

/** "hls" = encrypted R2 stream via token; "legacy" = public video_url (still via video-token). */
function mediaKind(row: Row): "hls" | "legacy" | "none" {
  if (typeof row.media_path === "string" && row.media_path) return "hls";
  if (typeof row.video_url === "string" && row.video_url) return "legacy";
  return "none";
}

export interface CatalogInput {
  genres: Row[];
  series: Row[];
  episodes: Row[];
  shorts: Row[];
}

export interface Catalog {
  version: string;
  generated_at: string;
  genres: Row[];
  series: Row[];
  episodes: Row[];
  shorts: Row[];
}

/** Play/like counters: they change all the time, so contentHash leaves them out. */
const COUNTERS = new Set(["views", "likes"]);

/**
 * Hash of everything except generated_at and the counters. publish-catalog skips
 * the upload while it is unchanged, so the CDN ETag stays the same and the app's
 * If-None-Match refresh gets a tiny 304.
 */
export async function contentHash(c: Catalog): Promise<string> {
  const strip = (rows: Row[]) =>
    rows.map((r) => Object.fromEntries(Object.entries(r).filter(([k]) => !COUNTERS.has(k))));
  const body = { genres: c.genres, series: strip(c.series), episodes: strip(c.episodes), shorts: strip(c.shorts) };
  return (await sha256Hex(JSON.stringify(body))).slice(0, 32);
}

export interface CatalogOptions {
  /**
   * Free launch (default): list only free episodes of non-exclusive series, and only Shorts
   * of those series that link no episode or a listed one, exactly what the free app shows.
   * Share pages read this file too, so they never advertise a part the app cannot open.
   * false keeps restricted rows (the pre-launch behavior) for contract tests that still cover them.
   */
  freeOnly?: boolean;
}

export async function buildCatalog(
  input: CatalogInput,
  now: Date,
  { freeOnly = true }: CatalogOptions = {},
): Promise<Catalog> {
  // Only what is out now: scheduled episodes appear on the first rebuild after publish_at.
  const nowMs = now.getTime();
  const live = (r: Row) => r.status === "published" && Date.parse(String(r.publish_at)) <= nowMs;

  const series = input.series.filter((s) => s.hidden !== true && !(freeOnly && s.exclusive === true));
  const seriesIds = new Set(series.map((s) => s.id));
  const episodes = input.episodes
    .filter((e) =>
      live(e) && seriesIds.has(e.series_id) && mediaKind(e) !== "none" && (!freeOnly || e.access === "free")
    )
    .sort((a, b) =>
      String(a.series_id).localeCompare(String(b.series_id)) || Number(a.episode_number) - Number(b.episode_number)
    )
    .map((e) => ({ ...pick(e, EPISODE_FIELDS), media: mediaKind(e) }));
  const listed = new Map<unknown, unknown>(episodes.map((e: Row) => [e.id, e.series_id]));
  const shorts = input.shorts
    .filter((s) =>
      live(s) && seriesIds.has(s.series_id) && mediaKind(s) !== "none" &&
      (!freeOnly || !s.episode_id || listed.get(s.episode_id) === s.series_id)
    )
    .sort((a, b) => Date.parse(String(b.publish_at)) - Date.parse(String(a.publish_at)))
    .map((s) => ({ ...pick(s, SHORT_FIELDS), media: mediaKind(s) }));
  const body = {
    genres: [...input.genres].sort((a, b) => Number(a.sort_order) - Number(b.sort_order)).map((g) =>
      pick(g, GENRE_FIELDS)
    ),
    series: [...series].sort((a, b) => Number(a.sort_order) - Number(b.sort_order)).map((s) => pick(s, SERIES_FIELDS)),
    episodes,
    shorts,
  };
  const version = (await sha256Hex(JSON.stringify(body))).slice(0, 16);
  return { version, generated_at: now.toISOString(), ...body };
}
