// r2-upload-url (admins only): presigned PUT URLs straight to the private R2 bucket.
//
// Raw video for packaging:
//   POST { purpose: "video", kind: "episode"|"short", target_id, ext?: "mp4"|"mov"|"m4v"|"webm"|"mkv" }
//   -> { upload_url, method: "PUT", key: "incoming/<uuid>.mp4", expires_in, job_id }
//   A media_jobs row is created with status "uploading". After the PUT succeeds the
//   admin panel sets it to "queued" (update media_jobs set status='queued' where id=job_id);
//   the packager then turns it into encrypted HLS.
//
// Poster / art (public through the Worker, cached forever, so the name contains a hash):
//   POST { purpose: "poster", kind: "series"|"episode"|"short"|"genre", target_id, ext?: "webp"|"jpg"|"png", hash? }
//   -> { upload_url, method: "PUT", key: "p/<kind>/<id>/<hash>.<ext>", public_url, expires_in }
//   With variant: "w240"|"w720" (ext "webp", hash required) the key is
//   "p/<kind>/<id>/<hash>_<variant>.webp": the small WebP copies the app loads
//   (naming rule shared with backend/media/poster_variants.py).
import { adminOrService } from "../_shared/auth.ts";
import { json, preflight, withCors } from "../_shared/cors.ts";
import { randomId } from "../_shared/encoding.ts";
import type { EnvGet } from "../_shared/env.ts";
import { pgrstValue, type Rest } from "../_shared/rest.ts";
import { presignUrl, r2ConfigFromEnv, r2Credentials, r2ObjectUrl } from "../_shared/sigv4.ts";

export interface UploadDeps {
  rest: Rest;
  env: EnvGet;
  now?: () => Date;
  uuid?: () => string;
  /** Only supplied by the in-process, authenticated Hermes handler. */
  agent?: { id: string; draftOnly: boolean; videoTtl?: number };
}

const ID_RE = /^[A-Za-z0-9_-]{1,120}$/;
// ffmpeg (package_hls.py) reads all of these; keep in sync with admin/src/lib/validation.ts VIDEO_EXT.
const VIDEO_EXT = ["mp4", "mov", "m4v", "webm", "mkv"];
const IMAGE_EXT = ["webp", "jpg", "jpeg", "png"];
const POSTER_VARIANTS = ["w240", "w720"];
const TABLE: Record<string, string> = { episode: "episodes", short: "shorts", series: "series", genre: "genres" };
export const VIDEO_URL_TTL = 6 * 3600; // large files on slow links
export const POSTER_URL_TTL = 15 * 60;

export function createUploadHandler(deps: UploadDeps): (req: Request) => Promise<Response> {
  const { rest, env } = deps;
  const now = deps.now ?? (() => new Date());
  const uuid = deps.uuid ?? (() => crypto.randomUUID());
  const origins = env("ALLOWED_ORIGINS");

  async function handle(req: Request): Promise<Response> {
    if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);
    const caller = await adminOrService(req, rest, env);
    if (!caller) return json({ error: "unauthorized" }, 401);
    let body: Record<string, unknown>;
    try {
      body = await req.json();
    } catch {
      return json({ error: "bad_request" }, 400);
    }
    const purpose = body.purpose;
    const kind = String(body.kind ?? "");
    const targetId = String(body.target_id ?? body.id ?? ""); // `id` accepted as an alias
    const ext = String(body.ext ?? (purpose === "video" ? "mp4" : "webp")).toLowerCase();
    if (!ID_RE.test(targetId)) return json({ error: "bad_request", detail: "target_id" }, 400);

    const cfg = r2ConfigFromEnv(env);
    if (!cfg) return json({ error: "server_misconfigured", detail: "R2 secrets not set" }, 500);
    const creds = r2Credentials(cfg);

    if (purpose === "video") {
      if (kind !== "episode" && kind !== "short") return json({ error: "bad_request", detail: "kind" }, 400);
      if (!VIDEO_EXT.includes(ext)) return json({ error: "bad_request", detail: "ext" }, 400);
      const exists = await rest.select(TABLE[kind], `select=id&id=eq.${pgrstValue(targetId)}`);
      if (exists.length === 0) return json({ error: "not_found", detail: `${kind} must be saved first` }, 404);
      const key = `incoming/${uuid()}.${ext}`;
      const ttl = deps.agent?.videoTtl ?? VIDEO_URL_TTL;
      const upload_url = await presignUrl(creds, {
        method: "PUT",
        url: r2ObjectUrl(cfg, key),
        expiresIn: ttl,
        date: now(),
      });
      const [job] = await rest.insert<{ id: string }>("media_jobs", {
        kind,
        target_id: targetId,
        incoming_key: key,
        status: "uploading",
        created_by: caller.kind === "admin" ? caller.user.id : null,
        ...(deps.agent ? { agent_id: deps.agent.id, draft_only: deps.agent.draftOnly } : {}),
      });
      return json({ upload_url, method: "PUT", key, expires_in: ttl, job_id: job?.id ?? null });
    }

    if (purpose === "poster") {
      if (!(kind in TABLE)) return json({ error: "bad_request", detail: "kind" }, 400);
      if (!IMAGE_EXT.includes(ext)) return json({ error: "bad_request", detail: "ext" }, 400);
      const hasHash = typeof body.hash === "string" && /^[a-f0-9]{8,64}$/.test(body.hash);
      const variant = body.variant;
      if (variant !== undefined && variant !== null) {
        // A variant must share its poster's name, so a random hash would be useless.
        if (typeof variant !== "string" || !POSTER_VARIANTS.includes(variant) || ext !== "webp" || !hasHash) {
          return json({ error: "bad_request", detail: "variant" }, 400);
        }
      }
      const hash = hasHash ? (body.hash as string).slice(0, 16) : randomId(8);
      const key = variant
        ? `p/${kind}/${targetId}/${hash}_${variant}.webp`
        : `p/${kind}/${targetId}/${hash}.${ext === "jpeg" ? "jpg" : ext}`;
      const upload_url = await presignUrl(creds, {
        method: "PUT",
        url: r2ObjectUrl(cfg, key),
        expiresIn: POSTER_URL_TTL,
        date: now(),
      });
      const base = (env("MEDIA_BASE_URL") ?? "").replace(/\/+$/, "");
      return json({
        upload_url,
        method: "PUT",
        key,
        public_url: base ? `${base}/${key}` : null,
        expires_in: POSTER_URL_TTL,
      });
    }
    return json({ error: "bad_request", detail: "purpose must be video or poster" }, 400);
  }

  return async (req: Request) => {
    const pre = preflight(req, origins);
    if (pre) return pre;
    let res: Response;
    try {
      res = await handle(req);
    } catch (e) {
      console.error("r2-upload-url error", e instanceof Error ? e.message : e);
      res = json({ error: "internal" }, 500);
    }
    return withCors(res, req, origins);
  };
}
