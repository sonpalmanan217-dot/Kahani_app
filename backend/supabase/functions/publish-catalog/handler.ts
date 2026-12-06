// publish-catalog: builds catalog/v1.json from Supabase and uploads it to R2.
//
// POST {} or { "trigger": "hermes" | "packager" | "cron", "dry_run": true }
// Authorization: Bearer <admin user token>  or  Bearer <service role key>
// 200 { ok, version, bytes, counts, published_at, key }   (dry_run adds { catalog })
import { adminOrService } from "../_shared/auth.ts";
import { json, preflight, withCors } from "../_shared/cors.ts";
import { utf8 } from "../_shared/encoding.ts";
import type { EnvGet } from "../_shared/env.ts";
import type { Rest } from "../_shared/rest.ts";
import { type R2Config, r2ConfigFromEnv, r2Put } from "../_shared/sigv4.ts";
import { buildCatalog, type CatalogInput } from "./catalog.ts";

export const CATALOG_KEY = "catalog/v1.json";
export const CATALOG_CACHE_CONTROL = "public, max-age=60, stale-while-revalidate=600";

export interface PublishDeps {
  rest: Rest;
  env: EnvGet;
  fetchFn?: typeof fetch;
  now?: () => Date;
}

export async function loadCatalogInput(rest: Rest, now: Date): Promise<CatalogInput> {
  const horizon = encodeURIComponent(new Date(now.getTime() + 24 * 3600 * 1000).toISOString());
  const nowIso = encodeURIComponent(now.toISOString());
  const [genres, series, episodes, shorts] = await Promise.all([
    rest.selectAll<Record<string, unknown>>("genres", "select=*&order=sort_order.asc,id.asc"),
    rest.selectAll<Record<string, unknown>>("series", "select=*&hidden=is.false&order=sort_order.asc,id.asc"),
    rest.selectAll<Record<string, unknown>>(
      "episodes",
      `select=*&status=eq.published&publish_at=lte.${horizon}&order=series_id.asc,episode_number.asc,id.asc`,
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
    const caller = await adminOrService(req, rest, env("SUPABASE_SERVICE_ROLE_KEY"));
    if (!caller) return json({ error: "unauthorized" }, 401);
    let body: { trigger?: unknown; dry_run?: unknown } = {};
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

    const log = (ok: boolean, error: string | null) =>
      rest.insert("catalog_publish_log", {
        published_by: caller.kind === "admin" ? caller.user.id : null,
        trigger,
        ok,
        version: catalog.version,
        bytes: bytes.length,
        counts,
        error,
      }, { returning: false }).catch((e) => console.error("publish log failed", e));

    const cfg: R2Config | null = r2ConfigFromEnv(env);
    if (!cfg) {
      await log(false, "R2 not configured");
      return json({
        error: "server_misconfigured",
        detail: "set R2_ACCOUNT_ID, R2_ACCESS_KEY_ID, R2_SECRET_ACCESS_KEY",
      }, 500);
    }
    const res = await r2Put(cfg, CATALOG_KEY, bytes, {
      "content-type": "application/json; charset=utf-8",
      "cache-control": CATALOG_CACHE_CONTROL,
    }, deps.fetchFn ?? fetch);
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
