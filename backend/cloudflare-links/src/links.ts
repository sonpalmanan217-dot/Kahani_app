// Pure helpers for share links: what a path points at, and the store / app
// links for it. Kept in step with the app (lib/state/rules.dart parseLink,
// lib/services/install_handoff.dart).

/** What a share link points at. */
export type Target = { kind: "code"; code: string } | { kind: "episode"; id: string };

/** " k 482 " -> "K482"; null if it is not a code (K + 2-5 digits). Same rule as the app. */
export function normalizeCode(input: string): string | null {
  const t = input.toUpperCase().replace(/[\s\-#]/g, "");
  const m = /^K?(\d{2,5})$/.exec(t);
  return m ? `K${m[1]}` : null;
}

/** Episode ids are slugs or uuids. Anything else is ignored. */
export function isEpisodeId(id: string): boolean {
  return /^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$/.test(id);
}

/**
 * Understands `/k482`, `/K482`, `/code/K482` and `/e/<episodeId>`.
 * Everything else is null (home page or 404).
 */
export function parsePath(pathname: string): Target | null {
  let p: string;
  try {
    p = decodeURIComponent(pathname);
  } catch {
    return null;
  }
  const seg = p.split("/").filter((s) => s.length > 0);
  if (seg.length === 1 && /^k/i.test(seg[0])) {
    const code = normalizeCode(seg[0]);
    return code ? { kind: "code", code } : null;
  }
  if (seg.length === 2 && seg[0] === "code") {
    const code = normalizeCode(seg[1]);
    return code ? { kind: "code", code } : null;
  }
  if (seg.length === 2 && seg[0] === "e" && isEpisodeId(seg[1])) return { kind: "episode", id: seg[1] };
  return null;
}

/** `kahani://code/K482` or `kahani://episode/<id>` without the scheme (for intent://). */
function appPath(t: Target): string {
  return t.kind === "code" ? `code/${t.code}` : `episode/${encodeURIComponent(t.id)}`;
}

/** Opens the app directly (only works when it is installed): `kahani://code/K482`, `kahani://episode/<id>`. */
export function appLink(t: Target): string {
  return `kahani://${appPath(t)}`;
}

/** Play Install Referrer value the app reads on first launch. */
export function referrerFor(t: Target): string {
  return t.kind === "code" ? `kahani_code=${t.code}` : `kahani_ep=${t.id}`;
}

/**
 * Text copied to the iPhone clipboard; the app reads it once on first launch.
 * With the page's origin it is the share link itself (`https://<host>/k482`,
 * `https://<host>/e/<id>`): iOS can see that the clipboard holds a web URL
 * without the "Allow Paste" prompt (UIPasteboard.detectPatterns), so the app
 * can skip the read for installs that did not come from a share page.
 * Without an origin: the older `kahani:K482` / `kahani:e/<id>` marker (the app
 * accepts both).
 */
export function clipboardMarker(t: Target, origin = ""): string {
  const o = origin.replace(/\/+$/, "");
  if (/^https:\/\/[^/]+$/.test(o)) {
    return t.kind === "code" ? `${o}/${t.code.toLowerCase()}` : `${o}/e/${encodeURIComponent(t.id)}`;
  }
  return t.kind === "code" ? `kahani:${t.code}` : `kahani:e/${t.id}`;
}

/** Play Store page; with a target, carries the install referrer. */
export function playStoreUrl(pkg: string, t?: Target | null): string {
  const base = `https://play.google.com/store/apps/details?id=${encodeURIComponent(pkg)}`;
  return t ? `${base}&referrer=${encodeURIComponent(referrerFor(t))}` : base;
}

/**
 * Android: opens the app if installed, otherwise Chrome follows
 * `browser_fallback_url` to the Play Store (with the referrer), or to
 * `fallbackUrl` while the Play listing is not public yet (PLAY_LIVE=false).
 */
export function intentUrl(pkg: string, t: Target, fallbackUrl?: string): string {
  const fallback = encodeURIComponent(fallbackUrl ?? playStoreUrl(pkg, t));
  return `intent://${appPath(t)}#Intent;scheme=kahani;package=${pkg};S.browser_fallback_url=${fallback};end`;
}

export type Platform = "android" | "ios" | "other";

export function platformOf(userAgent: string | null): Platform {
  const ua = userAgent ?? "";
  if (/android/i.test(ua)) return "android";
  if (/iphone|ipad|ipod/i.test(ua)) return "ios";
  // iPadOS Safari says "Macintosh"; the page script double-checks touch support.
  return "other";
}

/** Digital Asset Links for Android App Links. Null when not configured. */
export function assetLinks(pkg: string, fingerprints: string): unknown[] | null {
  const prints = fingerprints
    .split(",")
    .map((s) => s.trim().toUpperCase())
    .filter((s) => /^([0-9A-F]{2}:){31}[0-9A-F]{2}$/.test(s));
  if (!pkg || prints.length === 0) return null;
  return [
    {
      relation: ["delegate_permission/common.handle_all_urls"],
      target: { namespace: "android_app", package_name: pkg, sha256_cert_fingerprints: prints },
    },
  ];
}

/** apple-app-site-association for Universal Links. Null when not configured. */
export function appleAppSiteAssociation(appIds: string): Record<string, unknown> | null {
  const ids = appIds
    .split(",")
    .map((s) => s.trim())
    .filter((s) => /^[A-Z0-9]{10}\.[A-Za-z0-9.-]+$/.test(s));
  if (ids.length === 0) return null;
  const paths = ["/e/*", "/code/*", "/k*", "/K*"];
  return {
    applinks: {
      apps: [],
      details: [
        {
          appIDs: ids,
          components: paths.map((p) => ({ "/": p })),
          // Older iOS versions read these two keys.
          appID: ids[0],
          paths,
        },
      ],
    },
  };
}
