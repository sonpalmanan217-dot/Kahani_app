// track: the app's analytics batches -> daily counts (analytics_ingest(), schema.sql).
//
// POST { batch: "<id>", events: [{ n: "episode_start", t: <ms>, p: { series, ep } }, ...] }
// Authorization: Bearer <user access token> (anonymous sessions are fine)
//
// 200 { ok: true, counted, dropped, duplicate? }   400 bad_request   401 unauthorized
// 413 too_large   429 rate_limited (600 batches per user per day)   503 auth_unavailable
//
// Event names: see events.ts (allow-list). At most 200 events (128 KB) per batch; events
// older than 7 days are dropped. Nothing personal is stored beyond the user id
// (analytics_users: first/last active day, install source, funnel steps).
import { bearer } from "../_shared/auth.ts";
import { json, preflight, withCors } from "../_shared/cors.ts";
import type { EnvGet } from "../_shared/env.ts";
import { AuthUnavailableError, type AuthUser } from "../_shared/rest.ts";
import { type RawEvent, type Rollup, rollup } from "./events.ts";

export interface TrackDb {
  getUser(jwt: string): Promise<AuthUser | null>;
  /** analytics_ingest(): 'ok' | 'duplicate' | 'limited'. */
  ingest(userId: string, batch: string, r: Rollup): Promise<string>;
}

export interface TrackDeps {
  db: TrackDb;
  env: EnvGet;
  now?: () => Date;
}

// 200 of the app's events are ~25 KB; the rest is headroom.
export const MAX_BODY_BYTES = 128 * 1024;
const BATCH_RE = /^[A-Za-z0-9_-]{1,64}$/;

export function createTrackHandler(deps: TrackDeps): (req: Request) => Promise<Response> {
  const { db, env } = deps;
  const now = deps.now ?? (() => new Date());
  const origins = env("ALLOWED_ORIGINS");

  async function handle(req: Request): Promise<Response> {
    if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);
    const jwt = bearer(req);
    if (!jwt) return json({ error: "unauthorized" }, 401);
    const declared = Number(req.headers.get("content-length") ?? "0");
    if (declared > MAX_BODY_BYTES) return json({ error: "too_large" }, 413);
    const text = await req.text();
    if (text.length > MAX_BODY_BYTES) return json({ error: "too_large" }, 413);

    let body: { batch?: unknown; events?: unknown };
    try {
      body = JSON.parse(text);
    } catch {
      return json({ error: "bad_request" }, 400);
    }
    const batch = typeof body?.batch === "string" ? body.batch : "";
    if (!BATCH_RE.test(batch) || !Array.isArray(body.events)) return json({ error: "bad_request" }, 400);

    let user: AuthUser | null;
    try {
      user = await db.getUser(jwt);
    } catch (e) {
      if (e instanceof AuthUnavailableError) return json({ error: "auth_unavailable" }, 503, { "retry-after": "60" });
      throw e;
    }
    if (!user) return json({ error: "unauthorized" }, 401);

    const r = rollup(body.events as RawEvent[], now().getTime());
    if (r.days.length === 0) return json({ ok: true, counted: 0, dropped: r.dropped });
    const status = await db.ingest(user.id, batch, r);
    if (status === "limited") {
      return json({ error: "rate_limited" }, 429, { "retry-after": "3600" });
    }
    const counted = r.counts.reduce((a, c) => a + c.n, 0);
    return json({ ok: true, counted, dropped: r.dropped, ...(status === "duplicate" ? { duplicate: true } : {}) });
  }

  return async (req: Request) => {
    const pre = preflight(req, origins);
    if (pre) return pre;
    let res: Response;
    try {
      res = await handle(req);
    } catch (e) {
      console.error("track error", e instanceof Error ? e.message : e);
      res = json({ error: "internal" }, 500);
    }
    return withCors(res, req, origins);
  };
}
