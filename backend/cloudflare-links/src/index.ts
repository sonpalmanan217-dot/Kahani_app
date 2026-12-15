// Kahani share-link Worker (the share domain, e.g. kahani.app).
//
//   GET /k482, /code/K482, /e/<episodeId>   landing page: open the app, or install it
//                                           and land on that part (Play referrer /
//                                           iPhone clipboard marker)
//   GET /                                   small "get the app" page
//   GET /.well-known/assetlinks.json        Android App Links (from env)
//   GET /.well-known/apple-app-site-association, /apple-app-site-association
//                                           iOS Universal Links (from env)
//   GET /app-ads.txt                        AdMob seller line (from env APP_ADS_TXT)
//   GET /robots.txt                         allows every crawler (AdMob's app-ads.txt crawler
//                                           obeys robots.txt); share pages carry noindex instead
//   GET /healthz                            "ok"
//
// No cookies, no analytics, no third-party requests.

import { findStory, loadCatalog } from "./catalog";
import { appleAppSiteAssociation, assetLinks, parsePath, platformOf } from "./links";
import { renderPage } from "./page";

export interface Env {
  /** Public catalog, e.g. https://media.example.com/catalog/v1.json. Empty = no titles/posters. */
  CATALOG_URL?: string;
  /** Android applicationId (android/app/build.gradle.kts). */
  ANDROID_PACKAGE?: string;
  /** Release signing SHA-256 fingerprint(s), comma-separated (Play Console > App integrity). */
  ANDROID_SHA256?: string;
  /**
   * App Store page, e.g. https://apps.apple.com/app/id1234567890. Empty = share pages on
   * iPhone show an "Open in the Kahani app" (kahani://) button and the code instead.
   */
  APP_STORE_URL?: string;
  /** "false" while the Play listing is not public (closed test): no Play buttons. Default "true". */
  PLAY_LIVE?: string;
  /** "<TeamID>.<bundle id>", e.g. ABCDE12345.tech.tracksync.kahani (comma-separate several). */
  IOS_APP_ID?: string;
  /** Optional: unknown paths (e.g. /terms) redirect here instead of a 404 page. */
  WEBSITE_URL?: string;
  /** app-ads.txt body, e.g. "google.com, pub-1234567890123456, DIRECT, f08c47fec0942fa0". Empty = 404. */
  APP_ADS_TXT?: string;
  /** Keep-alive: Supabase project URL + publishable key (both public). Empty = no ping. */
  SUPABASE_URL?: string;
  SUPABASE_PUBLISHABLE_KEY?: string;
}

const DEFAULT_PACKAGE = "tech.tracksync.kahani";

export const ROBOTS_TXT = "User-agent: *\nAllow: /\n";

/** Instagram's in-app browser adds "Instagram" to the user agent; reel links may add ?src=ig. */
export function cameFromInstagram(userAgent: string | null, url: URL): boolean {
  return /instagram/i.test(userAgent ?? "") || url.searchParams.get("src") === "ig";
}

function headers(type: string, cache: string, extra: Record<string, string> = {}): Headers {
  const h = new Headers({ "Content-Type": type, "Cache-Control": cache, ...extra });
  h.set("X-Content-Type-Options", "nosniff");
  h.set("Referrer-Policy", "no-referrer");
  h.set("X-Frame-Options", "DENY");
  h.set("Strict-Transport-Security", "max-age=31536000; includeSubDomains");
  h.set("Permissions-Policy", "interest-cohort=(), browsing-topics=()");
  return h;
}

function json(body: unknown | null): Response {
  if (body === null) {
    return new Response("not configured", { status: 404, headers: headers("text/plain; charset=utf-8", "no-store") });
  }
  return new Response(JSON.stringify(body), {
    headers: headers("application/json", "public, max-age=3600"),
  });
}

function nonce(): string {
  const b = new Uint8Array(16);
  crypto.getRandomValues(b);
  return btoa(String.fromCharCode(...b));
}

function hostOf(u: string): string {
  try {
    return new URL(u).host;
  } catch {
    return "";
  }
}

export async function handle(req: Request, env: Env, fetcher: typeof fetch = fetch): Promise<Response> {
  const url = new URL(req.url);
  if (req.method !== "GET" && req.method !== "HEAD") {
    return new Response("method not allowed", { status: 405, headers: headers("text/plain", "no-store", { Allow: "GET, HEAD" }) });
  }
  const pkg = (env.ANDROID_PACKAGE ?? "").trim() || DEFAULT_PACKAGE;
  const path = url.pathname;

  if (path === "/healthz") return new Response("ok", { headers: headers("text/plain", "no-store") });
  if (path === "/.well-known/assetlinks.json") return json(assetLinks(pkg, env.ANDROID_SHA256 ?? ""));
  if (path === "/.well-known/apple-app-site-association" || path === "/apple-app-site-association") {
    return json(appleAppSiteAssociation(env.IOS_APP_ID ?? ""));
  }
  if (path === "/app-ads.txt") {
    // AdMob reads this from the developer website listed in the stores.
    const body = (env.APP_ADS_TXT ?? "").trim().replace(/\\n/g, "\n");
    return new Response(body ? `${body}\n` : "not configured\n", {
      status: body ? 200 : 404,
      headers: headers("text/plain; charset=utf-8", "public, max-age=3600"),
    });
  }
  if (path === "/favicon.ico" || path === "/robots.txt") {
    // Never "Disallow: /": Google's app-ads.txt crawler obeys robots.txt, and the legal
    // pages must be readable. Share pages opt out of indexing with noindex instead.
    const body = path === "/robots.txt" ? ROBOTS_TXT : null;
    return new Response(body, { status: body ? 200 : 404, headers: headers("text/plain", "public, max-age=86400") });
  }

  const target = parsePath(path);
  if (!target && path !== "/") {
    const site = (env.WEBSITE_URL ?? "").trim().replace(/\/$/, "");
    const host = /^https:\/\//.test(site) ? hostOf(site) : "";
    // The website must be on another host: this Worker answers every path here.
    if (host && host !== url.host) return Response.redirect(`${site}${path}${url.search}`, 302);
    if (host) console.warn("links: WEBSITE_URL is this share domain; ignored (it would loop)");
  }

  const story = target ? findStory(await loadCatalog((env.CATALOG_URL ?? "").trim(), fetcher), target) : null;
  const n = nonce();
  const ua = req.headers.get("User-Agent");
  const html = renderPage({
    target,
    story,
    platform: platformOf(ua),
    androidPackage: pkg,
    appStoreUrl: (env.APP_STORE_URL ?? "").trim(),
    playLive: (env.PLAY_LIVE ?? "").trim().toLowerCase() !== "false",
    fromInstagram: cameFromInstagram(ua, url),
    nonce: n,
    url: `${url.origin}${path}`,
    origin: url.origin,
  });
  const csp = [
    "default-src 'none'",
    "img-src https: data:",
    `style-src 'nonce-${n}'`,
    `script-src 'nonce-${n}'`,
    "base-uri 'none'",
    "form-action 'none'",
    "frame-ancestors 'none'",
  ].join("; ");
  const indexable = !target && path === "/";
  return new Response(req.method === "HEAD" ? null : html, {
    status: target || path === "/" ? 200 : 404,
    headers: headers("text/html; charset=utf-8", "private, max-age=60", {
      "Content-Security-Policy": csp,
      Vary: "User-Agent",
      ...(indexable ? {} : { "X-Robots-Tag": "noindex" }),
    }),
  });
}

/**
 * Keep-alive (cron, every 6 h): one tiny public read so the Supabase project always has
 * outside traffic and the Free plan never pauses it for inactivity. Zero Edge Function calls.
 */
export async function keepAlive(env: Env, fetcher: typeof fetch = fetch): Promise<number> {
  const base = (env.SUPABASE_URL ?? "").trim().replace(/\/$/, "");
  const key = (env.SUPABASE_PUBLISHABLE_KEY ?? "").trim();
  if (!base || !key) return 0;
  const res = await fetcher(`${base}/rest/v1/genres?select=id&limit=1`, { headers: { apikey: key } });
  if (!res.ok) console.error(`keep-alive: Supabase answered ${res.status}`);
  return res.status;
}

export default {
  async fetch(req: Request, env: Env): Promise<Response> {
    try {
      return await handle(req, env);
    } catch {
      return new Response("error", { status: 500, headers: headers("text/plain", "no-store") });
    }
  },
  async scheduled(_event: ScheduledController, env: Env, ctx: ExecutionContext): Promise<void> {
    ctx.waitUntil(keepAlive(env).then(() => undefined, (e) => console.error("keep-alive failed", e)));
  },
} satisfies ExportedHandler<Env>;
