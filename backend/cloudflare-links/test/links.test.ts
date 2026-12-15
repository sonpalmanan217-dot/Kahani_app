import { env } from "cloudflare:test";
import { beforeEach, describe, expect, it, vi } from "vitest";
import { findStory, resetCatalogMemo, type Catalog } from "../src/catalog";
import worker, { cameFromInstagram, handle, keepAlive, ROBOTS_TXT, type Env } from "../src/index";
import {
  appleAppSiteAssociation,
  assetLinks,
  clipboardMarker,
  intentUrl,
  normalizeCode,
  parsePath,
  platformOf,
  playStoreUrl,
} from "../src/links";
import { esc } from "../src/page";

const ANDROID_UA =
  "Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Mobile Safari/537.36 Instagram 350.0";
const IPHONE_UA =
  "Mozilla/5.0 (iPhone; CPU iPhone OS 18_1 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148 Instagram 350.0";
const SAFARI_UA =
  "Mozilla/5.0 (iPhone; CPU iPhone OS 18_1 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.1 Mobile/15E148 Safari/604.1";
const DESKTOP_UA = "Mozilla/5.0 (Windows NT 10.0)";

const CATALOG: Catalog = {
  series: [
    { id: "s1", title: "महाभारत अनकही", title_en: "Mahabharat Untold", poster_url: "https://media.example.com/p/series/s1/a.webp" },
    { id: "vip", title: "वीआईपी", title_en: "VIP", exclusive: true },
  ],
  episodes: [
    {
      id: "ep-2",
      series_id: "s1",
      app_code: "K482",
      part_label: "भाग 2",
      part_label_en: "Part 2",
      poster_url: "https://media.example.com/p/episode/ep-2/b.webp",
      access: "free",
    },
    { id: "ep-3", series_id: "s1", title: "<script>alert(1)</script>", part_label_en: "Part 3", access: "free" },
    // What an older catalog could still list: the free launch app cannot open these.
    { id: "ep-ad", series_id: "s1", app_code: "K483", part_label_en: "Part 3", access: "ad" },
    { id: "ep-prem", series_id: "s1", app_code: "K484", access: "premium" },
    { id: "ep-vip", series_id: "vip", app_code: "K485", access: "free" },
    { id: "ep-orphan", series_id: "gone", app_code: "K486", access: "free" },
    { id: "ep-old", series_id: "s1", app_code: "K487" },
  ],
};

const base = env as unknown as Env;
const catalogEnv: Env = { ...base, CATALOG_URL: "https://media.example.com/catalog/v1.json" };

function fakeFetch(body: unknown, status = 200): { fetch: typeof fetch; calls: () => number } {
  let n = 0;
  const f = (async () => {
    n++;
    return new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });
  }) as unknown as typeof fetch;
  return { fetch: f, calls: () => n };
}

const failingFetch = (async () => {
  throw new Error("offline");
}) as unknown as typeof fetch;

function get(path: string, ua = ANDROID_UA, e: Env = catalogEnv, f: typeof fetch = fakeFetch(CATALOG).fetch) {
  return handle(new Request(`https://kahani.app${path}`, { headers: { "User-Agent": ua } }), e, f);
}

beforeEach(() => resetCatalogMemo());

describe("links", () => {
  it("normalises codes like the app", () => {
    expect(normalizeCode(" k 482 ")).toBe("K482");
    expect(normalizeCode("K-1234")).toBe("K1234");
    expect(normalizeCode("482")).toBe("K482");
    expect(normalizeCode("K4")).toBeNull();
    expect(normalizeCode("hello")).toBeNull();
  });

  it("parses share paths", () => {
    expect(parsePath("/k482")).toEqual({ kind: "code", code: "K482" });
    expect(parsePath("/K482/")).toEqual({ kind: "code", code: "K482" });
    expect(parsePath("/code/k482")).toEqual({ kind: "code", code: "K482" });
    expect(parsePath("/e/ep-2")).toEqual({ kind: "episode", id: "ep-2" });
    expect(parsePath("/e/../x")).toBeNull();
    expect(parsePath("/e/%3Cx%3E")).toBeNull();
    expect(parsePath("/terms")).toBeNull();
    expect(parsePath("/kxyz")).toBeNull();
    expect(parsePath("/%E0%A4")).toBeNull();
    expect(parsePath("/")).toBeNull();
  });

  it("builds Play Store and intent links with the install referrer", () => {
    const t = { kind: "code", code: "K482" } as const;
    expect(playStoreUrl("tech.tracksync.kahani", t)).toBe(
      "https://play.google.com/store/apps/details?id=tech.tracksync.kahani&referrer=kahani_code%3DK482",
    );
    expect(playStoreUrl("tech.tracksync.kahani", { kind: "episode", id: "ep-2" })).toContain("referrer=kahani_ep%3Dep-2");
    const intent = intentUrl("tech.tracksync.kahani", t);
    expect(intent.startsWith("intent://code/K482#Intent;scheme=kahani;package=tech.tracksync.kahani;")).toBe(true);
    expect(intent.endsWith(";end")).toBe(true);
    const fallback = decodeURIComponent(/S\.browser_fallback_url=([^;]+)/.exec(intent)![1]);
    expect(fallback).toBe(playStoreUrl("tech.tracksync.kahani", t));
    expect(new URL(fallback).searchParams.get("referrer")).toBe("kahani_code=K482");
  });

  it("clipboard markers match what the app reads", () => {
    expect(clipboardMarker({ kind: "code", code: "K482" })).toBe("kahani:K482");
    expect(clipboardMarker({ kind: "episode", id: "ep-2" })).toBe("kahani:e/ep-2");
    // With the page origin: the share link itself (app: linkFromClipboard), which iOS can
    // detect as a web URL without the paste prompt.
    expect(clipboardMarker({ kind: "code", code: "K482" }, "https://kahani.tracksync.tech")).toBe(
      "https://kahani.tracksync.tech/k482",
    );
    expect(clipboardMarker({ kind: "episode", id: "ep-2" }, "https://kahani.tracksync.tech/")).toBe(
      "https://kahani.tracksync.tech/e/ep-2",
    );
    expect(clipboardMarker({ kind: "code", code: "K482" }, "http://insecure.example")).toBe("kahani:K482");
  });

  it("intent links can fall back somewhere other than Play", () => {
    const intent = intentUrl("tech.tracksync.kahani", { kind: "code", code: "K482" }, "https://kahani.app/k482#soon");
    expect(decodeURIComponent(/S\.browser_fallback_url=([^;]+)/.exec(intent)![1])).toBe("https://kahani.app/k482#soon");
  });

  it("knows a visitor from Instagram", () => {
    expect(cameFromInstagram(IPHONE_UA, new URL("https://kahani.app/k482"))).toBe(true);
    expect(cameFromInstagram(SAFARI_UA, new URL("https://kahani.app/k482?src=ig"))).toBe(true);
    expect(cameFromInstagram(SAFARI_UA, new URL("https://kahani.app/k482"))).toBe(false);
    expect(cameFromInstagram(null, new URL("https://kahani.app/k482"))).toBe(false);
  });

  it("detects the platform", () => {
    expect(platformOf(ANDROID_UA)).toBe("android");
    expect(platformOf(IPHONE_UA)).toBe("ios");
    expect(platformOf("Mozilla/5.0 (Windows NT 10.0)")).toBe("other");
    expect(platformOf(null)).toBe("other");
  });

  it("asset links and AASA only when configured", () => {
    expect(assetLinks("tech.tracksync.kahani", "")).toBeNull();
    expect(assetLinks("tech.tracksync.kahani", "not-a-print")).toBeNull();
    const print = Array.from({ length: 32 }, () => "ab").join(":");
    const al = assetLinks("tech.tracksync.kahani", ` ${print} `) as Array<{ target: { sha256_cert_fingerprints: string[] } }>;
    expect(al[0].target.sha256_cert_fingerprints).toEqual([print.toUpperCase()]);
    expect(appleAppSiteAssociation("")).toBeNull();
    const aasa = appleAppSiteAssociation("ABCDE12345.tech.tracksync.kahani") as {
      applinks: { details: Array<{ appIDs: string[]; paths: string[] }> };
    };
    expect(aasa.applinks.details[0].appIDs).toEqual(["ABCDE12345.tech.tracksync.kahani"]);
    expect(aasa.applinks.details[0].paths).toContain("/e/*");
  });

  it("finds a story by code or id", () => {
    expect(findStory(CATALOG, { kind: "code", code: "K482" })).toMatchObject({
      title: "Mahabharat Untold",
      titleHi: "महाभारत अनकही",
      part: "Part 2",
      partHi: "भाग 2",
      poster: "https://media.example.com/p/episode/ep-2/b.webp",
      code: "K482",
    });
    expect(findStory(CATALOG, { kind: "episode", id: "ep-3" })?.code).toBeNull();
    expect(findStory(CATALOG, { kind: "code", code: "K999" })).toBeNull();
    // Restricted, exclusive, orphaned or unlabelled parts are "not found" in the free launch.
    for (const code of ["K483", "K484", "K485", "K486", "K487"]) {
      expect(findStory(CATALOG, { kind: "code", code })).toBeNull();
    }
    for (const id of ["ep-ad", "ep-prem", "ep-vip"]) expect(findStory(CATALOG, { kind: "episode", id })).toBeNull();
    expect(findStory(null, { kind: "code", code: "K482" })).toBeNull();
    expect(findStory({ episodes: "nope" } as unknown as Catalog, { kind: "code", code: "K482" })).toBeNull();
  });

  it("escapes HTML", () => {
    expect(esc(`<a href="x">'&'</a>`)).toBe("&lt;a href=&quot;x&quot;&gt;&#39;&amp;&#39;&lt;/a&gt;");
  });
});

describe("worker", () => {
  it("Android: intent button with Play fallback + referrer, poster and title", async () => {
    const res = await get("/k482");
    expect(res.status).toBe(200);
    expect(res.headers.get("Content-Type")).toContain("text/html");
    const html = await res.text();
    expect(html).toContain('data-p="android"');
    expect(html).toContain("intent://code/K482#Intent;scheme=kahani;package=tech.tracksync.kahani;");
    expect(html).toContain("referrer%3Dkahani_code%253DK482");
    expect(html).toContain("Mahabharat Untold");
    expect(html).toContain("Watch Part 2 in the app");
    expect(html).toContain("ऐप में भाग 2 देखें");
    expect(html).toContain('src="https://media.example.com/p/episode/ep-2/b.webp"');
  });

  it("iPhone: App Store button that carries the clipboard marker", async () => {
    const html = await (await get("/k482", IPHONE_UA)).text();
    expect(html).toContain('data-p="ios"');
    expect(html).toContain(
      'id="ios-install" href="https://apps.apple.com/app/id1234567890" data-copy="https://kahani.app/k482"',
    );
    expect(html).toContain("Copy link and get the app");
    expect(html).toContain("paste the link");
    expect(html).not.toContain("open your story right after install");
    expect(html).toContain('href="kahani://code/K482"');
  });

  it("episode links use kahani_ep and the episode marker", async () => {
    const html = await (await get("/e/ep-2", IPHONE_UA)).text();
    expect(html).toContain('data-copy="https://kahani.app/e/ep-2"');
    expect(html).toContain("intent://episode/ep-2#Intent");
    expect(html).toContain("referrer%3Dkahani_ep%253Dep-2");
  });

  it("escapes catalog text", async () => {
    const html = await (await get("/e/ep-3")).text();
    expect(html).not.toContain("<script>alert(1)</script>");
  });

  it("falls back gracefully when the catalog is down or the code is unknown", async () => {
    const down = await get("/k482", ANDROID_UA, catalogEnv, failingFetch);
    expect(down.status).toBe(200);
    const html = await down.text();
    expect(html).toContain("Your story continues in the app");
    expect(html).toContain("intent://code/K482");
    expect(html).toContain("<b>K482</b>");

    const unknown = await (await get("/k999")).text();
    expect(unknown).toContain("Watch the next part in the app");
    // A restricted part in an older catalog gets the same generic page, never its title.
    const restricted = await (await get("/k483")).text();
    expect(restricted).toContain("Watch the next part in the app");
    expect(restricted).not.toContain("Mahabharat Untold");

    const bad = await get("/k482", ANDROID_UA, catalogEnv, fakeFetch({}, 500).fetch);
    expect(bad.status).toBe(200);
  });

  it("caches the catalog for a minute", async () => {
    const f = fakeFetch(CATALOG);
    await get("/k482", ANDROID_UA, catalogEnv, f.fetch);
    await get("/e/ep-2", ANDROID_UA, catalogEnv, f.fetch);
    expect(f.calls()).toBe(1);
  });

  it("works with no catalog configured", async () => {
    const res = await get("/k482", ANDROID_UA, base);
    expect(res.status).toBe(200);
  });

  it("strict security headers, nonce'd script, no third parties", async () => {
    const res = await get("/k482");
    const csp = res.headers.get("Content-Security-Policy")!;
    expect(csp).toContain("default-src 'none'");
    const nonce = /script-src 'nonce-([^']+)'/.exec(csp)![1];
    const html = await res.text();
    expect(html).toContain(`<script nonce="${nonce}">`);
    expect(res.headers.get("Referrer-Policy")).toBe("no-referrer");
    expect(html).not.toMatch(/googletagmanager|google-analytics|facebook|<script src=/);
  });

  it("desktop and home page show store links", async () => {
    const home = await get("/", "Mozilla/5.0 (Windows NT 10.0)");
    expect(home.status).toBe(200);
    const html = await home.text();
    expect(html).toContain('data-p="other"');
    expect(html).toContain("https://play.google.com/store/apps/details?id=tech.tracksync.kahani");
    expect(html).not.toContain("referrer=");
  });

  it("unknown paths: 404 page, or redirect to the website when set", async () => {
    expect((await get("/terms")).status).toBe(404);
    const r = await get("/terms", ANDROID_UA, { ...catalogEnv, WEBSITE_URL: "https://www.example.com/" });
    expect(r.status).toBe(302);
    expect(r.headers.get("Location")).toBe("https://www.example.com/terms");
    // Same host as the share domain would redirect to itself forever: 404 page instead.
    const warn = vi.spyOn(console, "warn").mockImplementation(() => {});
    const self = await get("/terms", ANDROID_UA, { ...catalogEnv, WEBSITE_URL: "https://kahani.app" });
    expect(self.status).toBe(404);
    expect(warn).toHaveBeenCalled();
    warn.mockRestore();
    const bad = await get("/terms", ANDROID_UA, { ...catalogEnv, WEBSITE_URL: "https://" });
    expect(bad.status).toBe(404);
  });

  it("serves app-ads.txt from env", async () => {
    expect((await get("/app-ads.txt")).status).toBe(404);
    const line = "google.com, pub-1234567890123456, DIRECT, f08c47fec0942fa0";
    const r = await handle(new Request("https://links.example/app-ads.txt"), { APP_ADS_TXT: line });
    expect(r.status).toBe(200);
    expect(r.headers.get("Content-Type")).toContain("text/plain");
    expect(await r.text()).toBe(`${line}\n`);
  });

  it("serves assetlinks.json and AASA from env", async () => {
    expect((await get("/.well-known/assetlinks.json")).status).toBe(404);
    const print = Array.from({ length: 32 }, () => "AB").join(":");
    const e: Env = { ...catalogEnv, ANDROID_SHA256: print, IOS_APP_ID: "ABCDE12345.tech.tracksync.kahani" };
    const al = await get("/.well-known/assetlinks.json", ANDROID_UA, e);
    expect(al.status).toBe(200);
    expect(al.headers.get("Content-Type")).toBe("application/json");
    expect(((await al.json()) as Array<{ target: { package_name: string } }>)[0].target.package_name).toBe(
      "tech.tracksync.kahani",
    );
    for (const p of ["/.well-known/apple-app-site-association", "/apple-app-site-association"]) {
      const r = await get(p, IPHONE_UA, e);
      expect(r.status).toBe(200);
      expect(r.headers.get("Content-Type")).toBe("application/json");
    }
  });

  it("rejects other methods; default export answers", async () => {
    const r = await handle(new Request("https://kahani.app/k482", { method: "POST" }), base);
    expect(r.status).toBe(405);
    const ok = await worker.fetch(new Request("https://kahani.app/healthz"), base);
    expect(await ok.text()).toBe("ok");
  });
});

describe("store review and crawlers", () => {
  const noStore: Env = { ...catalogEnv, APP_STORE_URL: "" };

  it("robots.txt lets every crawler read app-ads.txt and the legal pages", async () => {
    const r = await get("/robots.txt");
    expect(r.status).toBe(200);
    const body = await r.text();
    expect(body).toBe(ROBOTS_TXT);
    expect(body).not.toMatch(/Disallow:\s*\//);
    expect(body).toContain("Allow: /");
    // app-ads.txt itself is served to Google's crawler, without noindex.
    const line = "google.com, pub-1234567890123456, DIRECT, f08c47fec0942fa0";
    const ads = await handle(
      new Request("https://kahani.app/app-ads.txt", { headers: { "User-Agent": "Google-adstxt" } }),
      { ...catalogEnv, APP_ADS_TXT: line },
    );
    expect(ads.status).toBe(200);
    expect(ads.headers.get("X-Robots-Tag")).toBeNull();
  });

  it("share pages are noindex (meta and header); the home page is indexable", async () => {
    const share = await get("/k482");
    expect(share.headers.get("X-Robots-Tag")).toBe("noindex");
    expect(await share.text()).toContain('<meta name="robots" content="noindex">');
    const home = await get("/", DESKTOP_UA);
    expect(home.headers.get("X-Robots-Tag")).toBeNull();
    expect(await home.text()).not.toContain("noindex");
    expect((await get("/nope")).headers.get("X-Robots-Tag")).toBe("noindex");
  });

  it("iPhone with no App Store page yet: Open in the app + the code, never a dead end", async () => {
    for (const ua of [IPHONE_UA, SAFARI_UA]) {
      const html = await (await get("/k482", ua, noStore)).text();
      expect(html).not.toContain("Coming soon on iPhone");
      expect(html).toContain('id="ios-open" href="kahani://code/K482"');
      expect(html).toContain("Open in the Kahani app");
      expect(html).toContain("<b>K482</b>");
    }
    const ep = await (await get("/e/ep-3", SAFARI_UA, noStore)).text();
    expect(ep).toContain('href="kahani://episode/ep-3"');
    // Catalog down: still the button and the code from the link.
    const down = await (await get("/code/K482", SAFARI_UA, noStore, failingFetch)).text();
    expect(down).toContain('href="kahani://code/K482"');
    expect(down).toContain("<b>K482</b>");
    // Home page on iPhone: an open button, and no claim that the app does not exist.
    const home = await (await get("/", SAFARI_UA, noStore)).text();
    expect(home).toContain('href="kahani://"');
    expect(home).not.toContain("Coming soon on iPhone");
  });

  it("iPhone with an App Store page keeps the App Store button and the open-it link", async () => {
    const html = await (await get("/k482", SAFARI_UA)).text();
    expect(html).toContain('id="ios-install" href="https://apps.apple.com/app/id1234567890"');
    expect(html).toContain('class="btn2" href="kahani://code/K482"');
  });

  it("only visitors from Instagram are told they saw it on Instagram", async () => {
    expect(await (await get("/k482", IPHONE_UA)).text()).toContain("Continue the story you saw on Instagram");
    const shared = await (await get("/e/ep-2", SAFARI_UA)).text();
    expect(shared).toContain("Someone shared a Kahani story with you");
    expect(shared).not.toContain("Instagram");
    expect(await (await get("/k482?src=ig", SAFARI_UA)).text()).toContain("you saw on Instagram");
    expect(await (await get("/", SAFARI_UA)).text()).not.toContain('<p class="kicker">');
  });

  it("PLAY_LIVE=false: no Play links anywhere, Android opens an installed app or stays", async () => {
    const closed: Env = { ...catalogEnv, PLAY_LIVE: "false" };
    const android = await (await get("/k482", ANDROID_UA, closed)).text();
    expect(android).not.toContain("play.google.com");
    expect(android).toContain("intent://code/K482#Intent;scheme=kahani;package=tech.tracksync.kahani;");
    expect(android).toContain(encodeURIComponent("https://kahani.app/k482#soon"));
    expect(android).toContain("Coming soon on Google Play.");
    const desk = await (await get("/", DESKTOP_UA, { ...closed, APP_STORE_URL: "" })).text();
    expect(desk).not.toContain("play.google.com");
    expect(desk).toContain("Coming soon on Google Play and the App Store.");
    const deskIos = await (await get("/", DESKTOP_UA, closed)).text();
    expect(deskIos).toContain("Download on the App Store");
    expect(deskIos).not.toContain("play.google.com");
  });

  it("desktop home page: App Store first when set, then Google Play; legal links in the footer", async () => {
    const html = await (await get("/", DESKTOP_UA)).text();
    const appStore = html.indexOf("Download on the App Store");
    const play = html.indexOf("Get it on Google Play");
    expect(appStore).toBeGreaterThan(-1);
    expect(play).toBeGreaterThan(appStore);
    for (const p of ["/privacy", "/terms", "/support", "/delete-account"]) expect(html).toContain(`href="${p}"`);
  });
});

describe("keep-alive", () => {
  it("reads one public row with the publishable key in apikey only", async () => {
    const seen: { url: string; headers: Headers }[] = [];
    const f = (async (url: string | URL | Request, init?: RequestInit) => {
      seen.push({ url: String(url), headers: new Headers(init?.headers) });
      return new Response("[]", { status: 200 });
    }) as typeof fetch;
    const status = await keepAlive({ SUPABASE_URL: "https://p.supabase.co/", SUPABASE_PUBLISHABLE_KEY: "sb_publishable_x" }, f);
    expect(status).toBe(200);
    expect(seen[0].url).toBe("https://p.supabase.co/rest/v1/genres?select=id&limit=1");
    expect(seen[0].headers.get("apikey")).toBe("sb_publishable_x");
    expect(seen[0].headers.get("authorization")).toBeNull();
  });
  it("does nothing without settings", async () => {
    expect(await keepAlive({}, (() => { throw new Error("no call"); }) as unknown as typeof fetch)).toBe(0);
  });
});
