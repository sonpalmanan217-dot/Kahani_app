// One rewarded ad unlocks a batch: the episode it was watched for plus the next
// 'ad' episodes of the same series that are out now, AD_UNLOCK_EPISODES in total
// (default 3). Free and Premium episodes, and episodes with no video yet (not in
// the public catalog), are skipped and don't count.
// The app applies the same rule (app/lib/state/rules.dart, adUnlockBatch).
import { type EnvGet, intEnv } from "./env.ts";
import { pgrstValue, type Rest } from "./rest.ts";

export const DEFAULT_AD_UNLOCK_EPISODES = 3;
const MAX_AD_UNLOCK_EPISODES = 50;

/** AD_UNLOCK_EPISODES: parts one rewarded ad unlocks (1 = only the tapped one). */
export function adUnlockCount(env: EnvGet): number {
  return Math.min(intEnv(env, "AD_UNLOCK_EPISODES", DEFAULT_AD_UNLOCK_EPISODES), MAX_AD_UNLOCK_EPISODES);
}

export interface BatchEpisode {
  id: string;
  episode_number: number;
  access?: string;
  status?: string;
  publish_at?: string;
  media_path?: string | null;
  video_url?: string | null;
}

/** Same test as publish-catalog's mediaKind() != "none": only these reach the app. */
function hasMedia(e: BatchEpisode): boolean {
  return Boolean(e.media_path) || Boolean(e.video_url);
}

/**
 * Episode ids one ad unlocks: `tapped` first, then the following 'ad' episodes
 * of its series (published, already out) in episode order, up to `count` in total.
 * Does not look at earlier unlocks, so the same ad always gives the same batch.
 */
export function adUnlockBatch(tapped: BatchEpisode, series: BatchEpisode[], count: number, now: Date): string[] {
  const out = [tapped.id];
  const following = series
    .filter((e) =>
      e.episode_number > tapped.episode_number && e.access === "ad" && (e.status ?? "published") === "published" &&
      Date.parse(e.publish_at ?? "") <= now.getTime() && hasMedia(e)
    )
    .sort((a, b) => a.episode_number - b.episode_number);
  for (const e of following) {
    if (out.length >= count) break;
    if (!out.includes(e.id)) out.push(e.id);
  }
  return out;
}

/**
 * Records ad_unlocks for the batch of `episodeId` (idempotent: duplicates are ignored).
 * Returns the unlocked ids, or null when the episode does not exist.
 */
export async function recordAdUnlocks(
  rest: Rest,
  userId: string,
  episodeId: string,
  source: "client" | "ssv" | "nofill",
  count: number,
  now: Date,
): Promise<string[] | null> {
  const [tapped] = await rest.select<BatchEpisode & { series_id: string }>(
    "episodes",
    `select=id,series_id,episode_number&id=eq.${pgrstValue(episodeId)}`,
  );
  if (!tapped) return null;
  let following: BatchEpisode[] = [];
  if (count > 1) {
    following = await rest.select<BatchEpisode>(
      "episodes",
      `select=id,episode_number,access,status,publish_at,media_path,video_url` +
        `&series_id=eq.${pgrstValue(tapped.series_id)}` +
        `&episode_number=gt.${tapped.episode_number}&access=eq.ad&status=eq.published` +
        // Has a video (non-empty media_path or video_url), like the catalog.
        `&or=(media_path.like._*,video_url.like._*)` +
        `&publish_at=lte.${pgrstValue(now.toISOString())}&order=episode_number.asc&limit=${count - 1}`,
    );
  }
  const ids = adUnlockBatch(tapped, following, count, now);
  await rest.insert("ad_unlocks", ids.map((id) => ({ user_id: userId, episode_id: id, source })), {
    onConflict: "user_id,episode_id",
    mode: "ignore",
    returning: false,
  });
  return ids;
}
