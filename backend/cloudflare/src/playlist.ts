// HLS playlist rewriting: every URI the player will request from us gets
// `?t=<token>` so segments, child playlists, init segments (EXT-X-MAP) and the
// AES key (EXT-X-KEY) all pass the Worker's token check. URIs pointing to other
// origins are left untouched so the token never leaks to third parties.

export interface RewriteContext {
  token: string;
  /** URL of the playlist being served (relative URIs resolve against it). */
  requestUrl: URL;
  /** Public media origin (MEDIA_BASE_URL); absolute URIs on it also get the token. */
  mediaBaseUrl?: string;
  /** Root-relative key path used when the packager left KEY_URI_PLACEHOLDER. */
  keyPath?: string;
  /**
   * `data:` URI holding the AES-128 key itself (`ik=1`, Android only). When set,
   * an `#EXT-X-KEY:METHOD=AES-128` whose URI is our key (the placeholder or
   * `keyPath` on our origin) gets this instead, so the player skips the
   * key.bin round trip. Any other key URI is rewritten as usual.
   */
  keyDataUri?: string;
}

/**
 * True when the app asked for the key inline (`ik=1`, set on the master URL by
 * the Android app; AVPlayer on iOS does not accept `data:` keys). Carried to
 * child playlists like `start`.
 */
export function inlineKeyRequested(u: URL): boolean {
  return u.searchParams.get("ik") === "1";
}

/** `data:` URI for a raw AES-128 key (standard base64, as ExoPlayer's DataSchemeDataSource expects). */
export function keyDataUri(key: Uint8Array): string {
  let bin = "";
  for (let i = 0; i < key.length; i++) bin += String.fromCharCode(key[i]);
  return `data:application/octet-stream;base64,${btoa(bin)}`;
}

/**
 * Resume point the app asked for (`start=<seconds>` on the master URL), or
 * null. Carried to child playlists, where it becomes EXT-X-START so the
 * player buffers there instead of at 0:00 and then seeking.
 */
export function startOffset(u: URL): number | null {
  const v = u.searchParams.get("start");
  if (v === null || !/^\d{1,5}$/.test(v)) return null;
  const n = Number(v);
  return n > 0 && n <= 86400 ? n : null;
}

export const KEY_URI_PLACEHOLDER = "KEY_URI_PLACEHOLDER";
const URI_ATTR_RE = /URI="([^"]*)"/g;

function originOf(u: string | undefined): string | null {
  if (!u) return null;
  try {
    return new URL(u).origin;
  } catch {
    return null;
  }
}

/** Returns `uri` with its `t` query parameter set to `token`, preserving relative form. */
export function withToken(uri: string, token: string): string {
  let rest = uri;
  let frag = "";
  const h = rest.indexOf("#");
  if (h >= 0) {
    frag = rest.slice(h);
    rest = rest.slice(0, h);
  }
  let query = "";
  const q = rest.indexOf("?");
  if (q >= 0) {
    query = rest.slice(q + 1);
    rest = rest.slice(0, q);
  }
  const parts = query
    .split("&")
    .filter((p) => p !== "" && p !== "t" && !p.startsWith("t="));
  parts.push(`t=${encodeURIComponent(token)}`);
  return `${rest}?${parts.join("&")}${frag}`;
}

export function rewriteUri(uri: string, ctx: RewriteContext): string {
  let u = uri.trim();
  if (u === "") return uri;
  if (u === KEY_URI_PLACEHOLDER) {
    if (!ctx.keyPath) return uri;
    u = ctx.keyPath;
  }
  if (/^[a-z][a-z0-9+.-]*:/i.test(u) && !/^https?:/i.test(u)) return u; // data:, skd:, etc.
  let resolved: URL;
  try {
    resolved = new URL(u, ctx.requestUrl);
  } catch {
    return u;
  }
  const allowed = new Set([ctx.requestUrl.origin]);
  const base = originOf(ctx.mediaBaseUrl);
  if (base) allowed.add(base);
  if (!allowed.has(resolved.origin)) return u;
  if (resolved.pathname.endsWith(".m3u8")) {
    const start = startOffset(ctx.requestUrl);
    if (start !== null) u = withParam(u, "start", String(start));
    if (inlineKeyRequested(ctx.requestUrl)) u = withParam(u, "ik", "1");
  }
  return withToken(u, ctx.token);
}

/** True when `uri` (as written in the playlist) points at this playlist's own key. */
function isOwnKey(uri: string, ctx: RewriteContext): boolean {
  const u = uri.trim();
  if (u === KEY_URI_PLACEHOLDER) return true;
  if (!ctx.keyPath) return false;
  let resolved: URL;
  try {
    resolved = new URL(u, ctx.requestUrl);
  } catch {
    return false;
  }
  const origins = new Set([ctx.requestUrl.origin]);
  const base = originOf(ctx.mediaBaseUrl);
  if (base) origins.add(base);
  return origins.has(resolved.origin) && resolved.pathname === ctx.keyPath;
}

const AES128_RE = /^#EXT-X-KEY:(?:.*,)?METHOD=AES-128(?:,|$)/;

/** Sets one query parameter on a (possibly relative) URI. */
function withParam(uri: string, name: string, value: string): string {
  const h = uri.indexOf("#");
  const frag = h >= 0 ? uri.slice(h) : "";
  const base = h >= 0 ? uri.slice(0, h) : uri;
  const q = base.indexOf("?");
  const path = q >= 0 ? base.slice(0, q) : base;
  const parts = (q >= 0 ? base.slice(q + 1) : "").split("&").filter((p) => p !== "" && p !== name && !p.startsWith(`${name}=`));
  parts.push(`${name}=${value}`);
  return `${path}?${parts.join("&")}${frag}`;
}

/**
 * Master playlists only: drop variants whose shorter side is below `minSide`
 * (e.g. 720 keeps 720p/1080p, drops 480p/360p/240p), so neither the Android
 * player's network guess nor a dip in speed can pick a blurry quality. Never
 * drops everything: if no variant would remain, the playlist is unchanged.
 * Variants without RESOLUTION (audio-only) are kept. `minSide` <= 0 = off.
 */
export function dropLowVariants(text: string, minSide: number): string {
  if (!(minSide > 0) || !text.includes("#EXT-X-STREAM-INF")) return text;
  const lines = text.split(/\r?\n/);
  const low = (tag: string): boolean => {
    const m = /RESOLUTION=(\d+)x(\d+)/.exec(tag);
    return m !== null && Math.min(Number(m[1]), Number(m[2])) < minSide;
  };
  let kept = 0;
  for (const l of lines) if (l.startsWith("#EXT-X-STREAM-INF") && !low(l)) kept++;
  if (kept === 0) return text;
  const out: string[] = [];
  for (let i = 0; i < lines.length; i++) {
    const l = lines[i];
    if (l.startsWith("#EXT-X-I-FRAME-STREAM-INF") && low(l)) continue;
    if (l.startsWith("#EXT-X-STREAM-INF") && low(l)) {
      // Skip the tag and its URI line (the next non-empty, non-tag line).
      while (i + 1 < lines.length && (lines[i + 1].trim() === "" || (lines[i + 1].startsWith("#") && !lines[i + 1].startsWith("#EXT")))) i++;
      if (i + 1 < lines.length && !lines[i + 1].startsWith("#")) i++;
      continue;
    }
    out.push(l);
  }
  return out.join("\n");
}

export function rewritePlaylist(text: string, ctx: RewriteContext): string {
  const lines = text.split(/\r?\n/);
  const out = lines.map((line) => {
    const trimmed = line.trim();
    if (trimmed === "") return line;
    if (trimmed.startsWith("#")) {
      if (!trimmed.startsWith("#EXT")) return line;
      if (ctx.keyDataUri && AES128_RE.test(trimmed)) {
        const dataUri = ctx.keyDataUri;
        return line.replace(URI_ATTR_RE, (_m, uri: string) => `URI="${isOwnKey(uri, ctx) ? dataUri : rewriteUri(uri, ctx)}"`);
      }
      return line.replace(URI_ATTR_RE, (_m, uri: string) => `URI="${rewriteUri(uri, ctx)}"`);
    }
    return rewriteUri(trimmed, ctx);
  });
  const start = startOffset(ctx.requestUrl);
  if (start !== null && out[0]?.trim() === "#EXTM3U" && !out.some((l) => l.startsWith("#EXT-X-START"))) {
    out.splice(1, 0, `#EXT-X-START:TIME-OFFSET=${start},PRECISE=YES`);
  }
  return out.join("\n");
}
