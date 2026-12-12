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
  const start = startOffset(ctx.requestUrl);
  if (start !== null && resolved.pathname.endsWith(".m3u8")) u = withParam(u, "start", String(start));
  return withToken(u, ctx.token);
}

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

export function rewritePlaylist(text: string, ctx: RewriteContext): string {
  const lines = text.split(/\r?\n/);
  const out = lines.map((line) => {
    const trimmed = line.trim();
    if (trimmed === "") return line;
    if (trimmed.startsWith("#")) {
      if (!trimmed.startsWith("#EXT")) return line;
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
