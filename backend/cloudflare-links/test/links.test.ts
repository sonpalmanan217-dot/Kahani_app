import { env } from "cloudflare:test";
import { beforeEach, describe, expect, it, vi } from "vitest";
import { findStory, resetCatalogMemo, type Catalog } from "../src/catalog";
import worker, { handle, type Env } from "../src/index";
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

const CATALOG: Catalog = {
  series: [
    { id: "s1", title: "महाभारत अनकही", title_en: "Mahabharat Untold", poster_url: "https://media.example.com/p/series/s1/a.webp" },
  ],
  episodes: [
    {
      id: "ep-2",
      series_id: "s1",
      app_code: "K482",
      part_label: "भाग 2",
      part_label_en: "Part 2",
      poster_url: "https://media.example.com/p/episode/ep-2/b.webp",
    },
    { id: "ep-3", series_id: "s1", title: "<script>alert(1)</script>", part_label_en: "Part 3" },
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
    expect(playStoreUrl("com.kahani.kahani", t)).toBe(
      "https://play.google.com/store/apps/details?id=com.kahani.kahani&referrer=kahani_code%3DK482",
    );
    expect(playStoreUrl("com.kahani.kahani", { kind: "episode", id: "ep-2" })).toContain("referrer=kahani_ep%3Dep-2");
    const intent = intentUrl("com.kahani.kahani", t);
    expect(intent.startsWith("intent://code/K482#Intent;scheme=kahani;package=com.kahani.kahani;")).toBe(true);
    expect(intent.endsWith(";end")).toBe(true);
    const fallback = decodeURIComponent(/S\.browser_fallback_url=([^;]+)/.exec(intent)![1]);
    expect(fallback).toBe(playStoreUrl("com.kahani.kahani", t));
    expect(new URL(fallback).searchParams.get("referrer")).toBe("kahani_code=K482");
  });

  it("clipboard markers match what the app reads", () => {
    expect(clipboardMarker({ kind: "code", code: "K482" })).toBe("kahani:K482");
    expect(clipboardMarker({ kind: "episode", id: "ep-2" })).toBe("kahani:e/ep-2");
  });

  it("detects the platform", () => {
    expect(platformOf(ANDROID_UA)).toBe("android");
    expect(platformOf(IPHONE_UA)).toBe("ios");
    expect(platformOf("Mozilla/5.0 (Windows NT 10.0)")).toBe("other");
    expect(platformOf(null)).toBe("other");
  });

  it("asset links and AASA only when configured", () => {
    expect(assetLinks("com.kahani.kahani", "")).toBeNull();
    expect(assetLinks("com.kahani.kahani", "not-a-print")).toBeNull();
    const print = Array.from({ length: 32 }, () => "ab").join(":");
    const al = assetLinks("com.kahani.kahani", ` ${print} `) as Array<{ target: { sha256_cert_fingerprints: string[] } }>;
    expect(al[0].target.sha256_cert_fingerprints).toEqual([print.toUpperCase()]);
    expect(appleAppSiteAssociation("")).toBeNull();
    const aasa = appleAppSiteAssociation("ABCDE12345.com.kahani.kahani") as {
      applinks: { details: Array<{ appIDs: string[]; paths: string[] }> };
    };
    expect(aasa.applinks.details[0].appIDs).toEqual(["ABCDE12345.com.kahani.kahani"]);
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
    expect(html).toContain("intent://code/K482#Intent;scheme=kahani;package=com.kahani.kahani;");
    expect(html).toContain("referrer%3Dkahani_code%253DK482");
    expect(html).toContain("Mahabharat Untold");
    expect(html).toContain("Watch Part 2 in the app");
    expect(html).toContain("ऐप में भाग 2 देखें");
    expect(html).toContain('src="https://media.example.com/p/episode/ep-2/b.webp"');
  });

  it("iPhone: App Store button that carries the clipboard marker", async () => {
    const html = await (await get("/k482", IPHONE_UA)).text();
    expect(html).toContain('data-p="ios"');
    expect(html).toContain('id="ios-install" href="https://apps.apple.com/app/id1234567890" data-copy="kahani:K482"');
    expect(html).toContain("open your story right after install");
    expect(html).toContain('href="kahani://code/K482"');
  });

  it("episode links use kahani_ep and the episode marker", async () => {
    const html = await (await get("/e/ep-2", IPHONE_UA)).text();
    expect(html).toContain('data-copy="kahani:e/ep-2"');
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
    expect(html).toContain("https://play.google.com/store/apps/details?id=com.kahani.kahani");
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
    const e: Env = { ...catalogEnv, ANDROID_SHA256: print, IOS_APP_ID: "ABCDE12345.com.kahani.kahani" };
    const al = await get("/.well-known/assetlinks.json", ANDROID_UA, e);
    expect(al.status).toBe(200);
    expect(al.headers.get("Content-Type")).toBe("application/json");
    expect(((await al.json()) as Array<{ target: { package_name: string } }>)[0].target.package_name).toBe(
      "com.kahani.kahani",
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
