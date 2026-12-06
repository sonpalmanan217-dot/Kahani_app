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

export async function buildCatalog(input: CatalogInput, now: Date): Promise<Catalog> {
  const nowMs = now.getTime();
  const horizon = nowMs + 24 * 60 * 60 * 1000;
  const live = (r: Row, limit: number) => r.status === "published" && Date.parse(String(r.publish_at)) <= limit;

  const series = input.series.filter((s) => s.hidden !== true);
  const seriesIds = new Set(series.map((s) => s.id));
  const episodes = input.episodes
    .filter((e) => live(e, horizon) && seriesIds.has(e.series_id) && mediaKind(e) !== "none")
    .sort((a, b) =>
      String(a.series_id).localeCompare(String(b.series_id)) || Number(a.episode_number) - Number(b.episode_number)
    )
    .map((e) => ({ ...pick(e, EPISODE_FIELDS), media: mediaKind(e) }));
  const shorts = input.shorts
    .filter((s) => live(s, nowMs) && seriesIds.has(s.series_id) && mediaKind(s) !== "none")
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
