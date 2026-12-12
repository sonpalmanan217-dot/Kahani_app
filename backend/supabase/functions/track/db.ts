// Supabase-backed implementation of TrackDb.
import type { Rest } from "../_shared/rest.ts";
import type { TrackDb } from "./handler.ts";

export function supabaseTrackDb(rest: Rest): TrackDb {
  return {
    getUser: (jwt) => rest.getUser(jwt),
    async ingest(userId, batch, r) {
      return await rest.rpc<string>("analytics_ingest", {
        p_user: userId,
        p_batch: batch,
        p_counts: r.counts,
        p_days: r.days,
        p_source: r.source,
        p_steps: r.steps,
      });
    },
  };
}
