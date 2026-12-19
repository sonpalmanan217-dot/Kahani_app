// Supabase-backed implementation of VideoTokenDb.
import type { Kind } from "../_shared/access.ts";
import { recordAdUnlocks } from "../_shared/ad_unlocks.ts";
import type { LocalVerdict } from "../_shared/jwt.ts";
import { pgrstValue, type Rest, RestError } from "../_shared/rest.ts";
import type { MediaRow, VideoTokenDb } from "./handler.ts";

/**
 * `verifyLocal` (optional, _shared/jwt.ts): checks the user token against the
 * project's JWKS without a round trip to Auth; when it can't tell (undefined)
 * GET /auth/v1/user decides, as before.
 */
export function supabaseVideoTokenDb(rest: Rest, verifyLocal?: (jwt: string) => Promise<LocalVerdict>): VideoTokenDb {
  return {
    async getUser(jwt) {
      if (verifyLocal && jwt && !jwt.startsWith("sb_")) {
        const local = await verifyLocal(jwt);
        if (local !== undefined) return local;
      }
      return await rest.getUser(jwt);
    },
    fullUser: (jwt) => rest.getUser(jwt),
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
    async adUnlockedIds(userId, episodeIds) {
      if (episodeIds.length === 0) return new Set<string>();
      const rows = await rest.select<{ episode_id: string }>(
        "ad_unlocks",
        `select=episode_id&user_id=eq.${pgrstValue(userId)}&episode_id=in.(${episodeIds.map(pgrstValue).join(",")})`,
      );
      return new Set(rows.map((r) => r.episode_id));
    },
    async addAdUnlocks(userId, episodeId, source, count, now) {
      return await recordAdUnlocks(rest, userId, episodeId, source, count, now) ?? [];
    },
    async savePremium(userId, premium, now) {
      // Only what RevenueCat confirmed; last_event_at stays the webhook's (event ordering).
      await rest.insert("entitlements", {
        user_id: userId,
        premium_until: premium.until,
        store_until: premium.until,
        source: "revenuecat",
        product_id: premium.product_id,
        store: premium.store,
        updated_at: now.toISOString(),
      }, { onConflict: "user_id", mode: "merge", returning: false });
    },
    async getRows(kind: Kind, ids: string[]) {
      if (ids.length === 0) return [];
      const list = `in.(${ids.map(pgrstValue).join(",")})`;
      const q = kind === "episode"
        ? `select=id,status,publish_at,access,media_path,video_url,series(app_only,hidden,exclusive)&id=${list}`
        : `select=id,status,publish_at,media_path,video_url,series(hidden)&id=${list}`;
      const rows = await rest.select<
        MediaRow & { series?: { app_only?: boolean; hidden?: boolean; exclusive?: boolean } | null }
      >(kind === "episode" ? "episodes" : "shorts", q);
      return rows.map(({ series, ...row }) => ({
        ...row,
        app_only: series?.app_only ?? false,
        series_hidden: series?.hidden ?? false,
        exclusive: series?.exclusive ?? false,
      }));
    },
    async rateLimit(userId, bucket, windowSec, max, weight = 1) {
      const args = { p_user: userId, p_bucket: bucket, p_window_seconds: windowSec, p_max: max };
      if (weight === 1) return await rest.rpc<boolean>("hit_rate_limit", args);
      try {
        return await rest.rpc<boolean>("hit_rate_limit_n", { ...args, p_hits: weight });
      } catch (e) {
        // schema.sql not re-run yet (no hit_rate_limit_n): count the batch once
        // rather than failing every Shorts batch.
        if (e instanceof RestError && e.status === 404) {
          console.warn("video-token: hit_rate_limit_n missing, re-run schema.sql");
          return await rest.rpc<boolean>("hit_rate_limit", args);
        }
        throw e;
      }
    },
  };
}
