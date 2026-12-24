import { serviceKey } from "../_shared/env.ts";
import { r2ConfigFromEnv, r2Delete, r2Head } from "../_shared/sigv4.ts";
import { scopesForMediaPath, signToken } from "../_shared/token.ts";
import { createUploadHandler, VIDEO_URL_TTL } from "../r2-upload-url/handler.ts";
import {
  ApiError,
  changed,
  type Context,
  first,
  id,
  invalid,
  kind,
  list,
  oneOf,
  pagination,
  type Row,
  type Tool,
  tool,
  uuid,
} from "./contract.ts";

const jobFields = "id,kind,target_id,status,progress,attempts,error,created_at,updated_at,finished_at";
const tables = { episode: "episodes", short: "shorts", genre: "genres", series: "series" } as const;
type Kind = keyof typeof tables;

// Agent uploads are bounded: a short-lived URL, a few open uploads per key and
// a size check before anything is queued for packaging.
export const AGENT_VIDEO_TTL = 2 * 3600;
export const MAX_OPEN_UPLOADS = 5;
export const MAX_OPEN_JOBS = 25;
export const DEFAULT_MAX_UPLOAD_MB = 2048;

function maxUploadBytes(env: Context["env"]): number {
  const mb = Number(env("HERMES_MAX_UPLOAD_MB"));
  return (Number.isFinite(mb) && mb > 0 ? mb : DEFAULT_MAX_UPLOAD_MB) * 1024 * 1024;
}

/** Jobs that still hold storage or a packager slot. An upload counts until its signed URL expires. */
function openJobs(now: Date, ttlSec: number): string {
  const since = new Date(now.getTime() - ttlSec * 1000).toISOString().replace(/\.\d{3}Z$/, "Z");
  return `or=(status.in.(queued,processing),and(status.eq.uploading,created_at.gt.%22${since}%22))`;
}

async function ticket(ctx: Context, a: Row) {
  const { agent, rest, env, now } = ctx;
  const video = a.purpose === "video";
  const k = a.kind as Kind;
  if (video && k !== "short" && k !== "episode") invalid("Only episodes and shorts can take videos");
  if (!video && !env("MEDIA_BASE_URL")) throw new ApiError(503, "missing_media_base_url");
  const draftOnly = !agent.scopes.includes("review.write");
  const filter = "id=eq." + a.id;
  if (video) {
    const row = first(await rest.select<Row>(tables[k], "select=status&" + filter));
    if (draftOnly && row.status !== "pending_review") throw new ApiError(403, "draft_required");
    // Admin uploads get the longer URL lifetime, so use it for the per-target check.
    const active = await rest.select(
      "media_jobs",
      `select=id&kind=eq.${k}&target_id=eq.${a.id}&${openJobs(now(), VIDEO_URL_TTL)}&limit=1`,
    );
    if (active.length) throw new ApiError(409, "job_in_progress");
    const mine = await rest.select<{ status: string }>(
      "media_jobs",
      `select=status&agent_id=eq.${agent.id}&${openJobs(now(), AGENT_VIDEO_TTL)}&limit=${MAX_OPEN_JOBS}`,
    );
    if (mine.length >= MAX_OPEN_JOBS || mine.filter((j) => j.status === "uploading").length >= MAX_OPEN_UPLOADS) {
      throw new ApiError(
        429,
        "too_many_uploads",
        `At most ${MAX_OPEN_UPLOADS} open uploads and ${MAX_OPEN_JOBS} unfinished jobs per key. Finish or cancel uploads, or wait for packaging.`,
      );
    }
  }
  // Always generate a new object key. The caller cannot choose a key to
  // overwrite, set the job owner or remove the draft guard.
  const args = { kind: k, purpose: a.purpose, target_id: a.id, ext: a.ext };
  const res = await createUploadHandler({
    rest,
    env,
    now,
    agent: { id: agent.id, draftOnly, videoTtl: AGENT_VIDEO_TTL },
  })(
    new Request("https://internal/r2-upload-url", {
      method: "POST",
      headers: { apikey: serviceKey(env) },
      body: JSON.stringify(args),
    }),
  );
  if (!res.ok) {
    if (res.status === 400) invalid("Invalid file extension for upload purpose");
    throw new ApiError(res.status, "upload_unavailable");
  }
  return await res.json();
}

async function finish(ctx: Context, a: Row) {
  const { rest, env, agent } = ctx;
  const fetchFn = ctx.fetchFn ?? fetch;
  const filter = `id=eq.${a.job_id}&agent_id=eq.${agent.id}`;
  const job = first(await rest.select<Row>("media_jobs", "select=" + jobFields + ",incoming_key,draft_only&" + filter));
  if (job.status !== "uploading") {
    if (a.status === job.status || (a.status === "queued" && ["processing", "done"].includes(String(job.status)))) {
      return { id: job.id, status: job.status };
    }
    throw new ApiError(409, "job_already_closed");
  }
  const cfg = r2ConfigFromEnv(env);
  const key = String(job.incoming_key);
  if (a.status === "queued") {
    if (!cfg) throw new ApiError(503, "missing_storage_config");
    if (job.draft_only) {
      const table = job.kind === "episode" ? "episodes" : "shorts";
      const pending = await rest.select(table, `select=id&id=eq.${job.target_id}&status=eq.pending_review`);
      if (!pending.length) throw new ApiError(409, "draft_required");
    }
    const head = await r2Head(cfg, key, fetchFn);
    await head.body?.cancel();
    const size = Number(head.headers.get("content-length"));
    if (head.status === 404 || (head.ok && !(size > 0))) {
      throw new ApiError(409, "upload_missing");
    }
    if (!head.ok) throw new ApiError(502, "storage_unavailable");
    const max = maxUploadBytes(env);
    if (size > max) {
      await rest.mutate("media_jobs", filter + "&status=eq.uploading", {
        status: "cancelled",
        error: "upload too large",
      });
      await removeIncoming(cfg, key, fetchFn);
      throw new ApiError(413, "upload_too_large", `Videos are limited to ${Math.floor(max / 1048576)} MB.`);
    }
  }
  const row = changed(await rest.mutate<Row>("media_jobs", filter + "&status=eq.uploading", { status: a.status }));
  // A cancelled upload never reaches the packager: free its storage now.
  if (a.status === "cancelled" && cfg) await removeIncoming(cfg, key, fetchFn);
  return { id: row.id, status: row.status };
}

async function removeIncoming(
  cfg: NonNullable<ReturnType<typeof r2ConfigFromEnv>>,
  key: string,
  fetchFn: typeof fetch,
) {
  if (!key.startsWith("incoming/")) return;
  try {
    await (await r2Delete(cfg, key, fetchFn)).body?.cancel();
  } catch (e) {
    // The incoming/ lifecycle rule removes it later.
    console.warn("hermes: could not delete upload", e instanceof Error ? e.message : e);
  }
}

async function preview({ rest, env, agent, now }: Context, a: Row) {
  const table = tables[a.kind as "episode" | "short"];
  const row = first(
    await rest.select<{ media_path: string | null; video_url: string }>(
      table,
      "select=media_path,video_url&id=eq." + a.id,
    ),
  );
  if (!row.media_path) {
    if (!row.video_url?.startsWith("https://")) throw new ApiError(409, "not_ready");
    return { url: row.video_url, protected: false };
  }
  const secret = env("MEDIA_TOKEN_SECRET");
  const base = env("MEDIA_BASE_URL")?.replace(/\/+$/, "");
  const scopes = scopesForMediaPath(row.media_path);
  if (!secret || !base) throw new ApiError(503, "missing_preview_config");
  if (!scopes || !row.media_path.startsWith((a.kind === "episode" ? "v/" : "s/") + a.id + "/")) {
    throw new ApiError(409, "invalid_media_path");
  }
  const exp = Math.floor(now().getTime() / 1000) + 900;
  const token = await signToken(secret, { ...scopes, u: agent.id, exp, w: 1 });
  return {
    url: base + "/" + row.media_path + "?t=" + token,
    protected: true,
    expires_at: new Date(exp * 1000).toISOString(),
    watermark: true,
  };
}

export const mediaTools: Tool[] = [
  tool(
    "request_upload",
    "media.upload",
    `Create a signed PUT URL (videos: valid 2 hours). Send only file bytes to it without the agent key. For videos call finish_upload right after PUT (an unfinished upload holds a slot for 2 hours); at most ${MAX_OPEN_UPLOADS} open uploads and ${MAX_OPEN_JOBS} unpackaged videos per key. For posters save the returned public_url on the content.`,
    {
      purpose: oneOf("video", "poster"),
      kind: oneOf("episode", "short", "genre", "series"),
      id,
      ext: oneOf("mp4", "mov", "m4v", "webm", "mkv", "webp", "jpg", "jpeg", "png"),
    },
    ["purpose", "kind", "id", "ext"],
    ticket,
    "write",
  ),
  tool(
    "finish_upload",
    "media.upload",
    "Queue this agent’s uploaded video for packaging (2 GB limit by default) or cancel an unfinished upload.",
    { job_id: uuid, status: oneOf("queued", "cancelled") },
    ["job_id", "status"],
    finish,
    "write",
  ),
  tool(
    "list_media_jobs",
    "catalog.read",
    "Check packaging status and errors, optionally filtered by target ID, kind or job ID.",
    { target_id: id, kind, job_id: uuid, ...pagination },
    [],
    (ctx, a) => {
      let q = "select=" + jobFields + "&order=created_at.desc,id";
      if (a.target_id) q += "&target_id=eq." + a.target_id;
      if (a.kind) q += "&kind=eq." + a.kind;
      if (a.job_id) q += "&id=eq." + a.job_id;
      return list(ctx.rest, "media_jobs", q, a);
    },
  ),
  tool(
    "preview_video",
    "media.preview",
    "Get an editor preview. Protected links expire in 15 minutes. Keep them private.",
    { id, kind },
    ["id", "kind"],
    preview,
  ),
];
