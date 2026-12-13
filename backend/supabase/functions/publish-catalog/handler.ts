// publish-catalog: builds catalog/v1.json from Supabase and uploads it to R2.
//
// POST {} or { "trigger": "hermes" | "packager" | "cron", "dry_run": true, "force": true }
// Admin panel: Authorization: Bearer <admin user access token>
// pg_cron / packager / Hermes: apikey: <secret key sb_secret_…> (no Authorization;
//   legacy setups without new keys may still send the service_role key)
// 200 { ok, version, bytes, counts, published_at, key }   (dry_run adds { catalog })
//
// Unchanged content (only views/likes moved) is NOT re-uploaded, unless the stored copy
// is older than CATALOG_COUNTS_REFRESH_MIN (default 360) or "force" is set. The CDN
// ETag then stays the same and the app's refresh is a 304. Such runs answer
// { ok, unchanged: true, ... } and are still logged as ok.
import { adminOrService } from "../_shared/auth.ts";
import { json, preflight, withCors } from "../_shared/cors.ts";
import { utf8 } from "../_shared/encoding.ts";
import { type EnvGet, intEnv } from "../_shared/env.ts";
import { type Rest, RestError } from "../_shared/rest.ts";
import { type R2Config, r2ConfigFromEnv, r2Head, r2Put } from "../_shared/sigv4.ts";
import { buildCatalog, type CatalogInput, contentHash } from "./catalog.ts";

export const CATALOG_KEY = "catalog/v1.json";
export const CATALOG_CACHE_CONTROL = "public, max-age=60, stale-while-revalidate=600";

export interface PublishDeps {
  rest: Rest;
  env: EnvGet;
  fetchFn?: typeof fetch;
  now?: () => Date;
}

export async function loadCatalogInput(rest: Rest, now: Date): Promise<CatalogInput> {
  const nowIso = encodeURIComponent(now.toISOString());
  const [genres, series, episodes, shorts] = await Promise.all([
    rest.selectAll<Record<string, unknown>>("genres", "select=*&order=sort_order.asc,id.asc"),
    rest.selectAll<Record<string, unknown>>("series", "select=*&hidden=is.false&order=sort_order.asc,id.asc"),
    rest.selectAll<Record<string, unknown>>(
      "episodes",
      `select=*&status=eq.published&publish_at=lte.${nowIso}&order=series_id.asc,episode_number.asc,id.asc`,
    ),
    rest.selectAll<Record<string, unknown>>(
      "shorts",
      `select=*&status=eq.published&publish_at=lte.${nowIso}&order=publish_at.desc,id.asc`,
    ),
  ]);
  return { genres, series, episodes, shorts };
}

export function createPublishHandler(deps: PublishDeps): (req: Request) => Promise<Response> {
  const { rest, env } = deps;
  const now = deps.now ?? (() => new Date());
  const origins = env("ALLOWED_ORIGINS");

  async function handle(req: Request): Promise<Response> {
    if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);
    const caller = await adminOrService(req, rest, env);
    if (!caller) return json({ error: "unauthorized" }, 401);
    let body: { trigger?: unknown; dry_run?: unknown; force?: unknown } = {};
    try {
      const text = await req.text();
      body = text ? JSON.parse(text) : {};
    } catch {
      return json({ error: "bad_request" }, 400);
    }
    const trigger = typeof body.trigger === "string" && /^[a-z_]{1,20}$/.test(body.trigger)
      ? body.trigger
      : caller.kind === "admin"
      ? "admin"
      : "hermes";
    const t = now();
    const catalog = await buildCatalog(await loadCatalogInput(rest, t), t);
    const bytes = utf8.encode(JSON.stringify(catalog));
    const counts = {
      genres: catalog.genres.length,
      series: catalog.series.length,
      episodes: catalog.episodes.length,
      shorts: catalog.shorts.length,
    };
    if (body.dry_run === true) {
      return json({ ok: true, dry_run: true, version: catalog.version, bytes: bytes.length, counts, catalog });
    }

    // built_at = the clock the content was read with: the cron's catalog_publish_due()
    // looks for parts released after it. A database without that column yet (schema.sql
    // not re-run) still gets its log row, without built_at.
    const log = (ok: boolean, error: string | null, version = catalog.version) => {
      const row = {
        published_by: caller.kind === "admin" ? caller.user.id : null,
        trigger,
        ok,
        version,
        bytes: bytes.length,
        counts,
        error,
      };
      return rest.insert("catalog_publish_log", { ...row, built_at: t.toISOString() }, { returning: false })
        .catch((e) => {
          if (e instanceof RestError && e.status === 400 && e.body.includes("built_at")) {
            return rest.insert("catalog_publish_log", row, { returning: false });
          }
          throw e;
        })
        .catch((e) => console.error("publish log failed", e));
    };

    const cfg: R2Config | null = r2ConfigFromEnv(env);
    if (!cfg) {
      await log(false, "R2 not configured");
      return json({
        error: "server_misconfigured",
        detail: "set R2_ACCOUNT_ID, R2_ACCESS_KEY_ID, R2_SECRET_ACCESS_KEY",
      }, 500);
    }
    const fetchFn = deps.fetchFn ?? fetch;
    const hash = await contentHash(catalog);
    if (body.force !== true) {
      const prev = await r2Head(cfg, CATALOG_KEY, fetchFn).catch(() => null);
      const at = Date.parse(prev?.headers.get("last-modified") ?? "");
      const maxAgeMs = intEnv(env, "CATALOG_COUNTS_REFRESH_MIN", 360) * 60_000;
      if (
        prev?.ok && prev.headers.get("x-amz-meta-content-hash") === hash &&
        Number.isFinite(at) && t.getTime() - at < maxAgeMs
      ) {
        const version = prev.headers.get("x-amz-meta-version") || catalog.version;
        await log(true, null, version);
        return json({
          ok: true,
          unchanged: true,
          version,
          bytes: bytes.length,
          counts,
          published_at: new Date(at).toISOString(),
          key: CATALOG_KEY,
        });
      }
    }
    const res = await r2Put(cfg, CATALOG_KEY, bytes, {
      "content-type": "application/json; charset=utf-8",
      "cache-control": CATALOG_CACHE_CONTROL,
      "x-amz-meta-content-hash": hash,
      "x-amz-meta-version": catalog.version,
    }, fetchFn);
    if (!res.ok) {
      const detail = (await res.text()).slice(0, 300);
      await log(false, `R2 ${res.status}: ${detail}`);
      return json({ error: "upload_failed", status: res.status, detail }, 502);
    }
    await res.body?.cancel();
    await log(true, null);
    return json({
      ok: true,
      version: catalog.version,
      bytes: bytes.length,
      counts,
      published_at: catalog.generated_at,
      key: CATALOG_KEY,
    });
  }

  return async (req: Request) => {
    const pre = preflight(req, origins);
    if (pre) return pre;
    let res: Response;
    try {
      res = await handle(req);
    } catch (e) {
      console.error("publish-catalog error", e instanceof Error ? e.message : e);
      res = json({ error: "internal" }, 500);
    }
    return withCors(res, req, origins);
  };
}
