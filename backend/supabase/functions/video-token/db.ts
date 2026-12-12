// Supabase-backed implementation of VideoTokenDb.
import type { Kind } from "../_shared/access.ts";
import { recordAdUnlocks } from "../_shared/ad_unlocks.ts";
import { pgrstValue, type Rest } from "../_shared/rest.ts";
import type { MediaRow, VideoTokenDb } from "./handler.ts";

export function supabaseVideoTokenDb(rest: Rest): VideoTokenDb {
  return {
    getUser: (jwt) => rest.getUser(jwt),
    async isAdmin(userId) {
      const rows = await rest.select("admins", `select=user_id&user_id=eq.${pgrstValue(userId)}`);
      return rows.length > 0;
    },
    async getRow(kind: Kind, id: string) {
      const q = kind === "episode"
        ? `select=id,status,publish_at,access,media_path,video_url,series(app_only,hidden,exclusive)&id=eq.${
          pgrstValue(id)
        }`
        : `select=id,status,publish_at,media_path,video_url,series(hidden)&id=eq.${pgrstValue(id)}`;
      const rows = await rest.select<
        MediaRow & { series?: { app_only?: boolean; hidden?: boolean; exclusive?: boolean } | null }
      >(
        kind === "episode" ? "episodes" : "shorts",
        q,
      );
      const r = rows[0];
      if (!r) return null;
      const { series, ...row } = r;
      return {
        ...row,
        app_only: series?.app_only ?? false,
        series_hidden: series?.hidden ?? false,
        exclusive: series?.exclusive ?? false,
      };
    },
    async premiumUntil(userId) {
      const rows = await rest.select<{ premium_until: string | null }>(
        "entitlements",
        `select=premium_until&user_id=eq.${pgrstValue(userId)}`,
      );
      return rows[0]?.premium_until ?? null;
    },
    async hasAdUnlock(userId, episodeId) {
      const rows = await rest.select(
        "ad_unlocks",
        `select=episode_id&user_id=eq.${pgrstValue(userId)}&episode_id=eq.${pgrstValue(episodeId)}`,
      );
      return rows.length > 0;
    },
    async addAdUnlocks(userId, episodeId, source, count, now) {
      return await recordAdUnlocks(rest, userId, episodeId, source, count, now) ?? [];
    },
    async rateLimit(userId, bucket, windowSec, max) {
      return await rest.rpc<boolean>("hit_rate_limit", {
        p_user: userId,
        p_bucket: bucket,
        p_window_seconds: windowSec,
        p_max: max,
      });
    },
  };
}
