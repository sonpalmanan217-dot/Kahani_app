// Cross-component contract tests (phase 2):
//
//  1. Tokens minted by the Edge Function code (_shared/token.ts, video-token handler)
//     are verified by the Cloudflare Worker's OWN verifier and playlist rewriter
//     (backend/cloudflare/src/*.ts imported directly — no reimplementation).
//  2. The public catalog built by publish-catalog's builder is written to
//     app/test/fixtures/catalog_v1.json; the Flutter test `catalog_fixture_test.dart`
//     parses that exact file with the app's CDN catalog parser.
//     Regenerate after changing the builder:  UPDATE_FIXTURES=1 deno test --allow-read --allow-write tests/
import { assert, assertEquals } from "./assert.ts";
import { scopesForMediaPath, signToken } from "../_shared/token.ts";
import { createVideoTokenHandler, type MediaRow, type VideoTokenDb } from "../video-token/handler.ts";
import { buildCatalog } from "../publish-catalog/catalog.ts";
import { adUnlockBatch, type BatchEpisode } from "../_shared/ad_unlocks.ts";
import { envOf } from "./fakes.ts";
import { verifyToken as workerVerify } from "../../../cloudflare/src/token.ts";
import { rewritePlaylist } from "../../../cloudflare/src/playlist.ts";

// ------------------------------------------------------------------ 1. tokens
// Shared vector (docs/CONTENT_CONTRACT.md); the Worker's vitest suite pins the same one.
const VECTOR_SECRET = "kahani-test-secret";
const VECTOR_PAYLOAD = {
  s: "v/mahabharat-untold-09/a1b2c3/",
  k: "k/mahabharat-untold-09/a1b2c3/",
  u: "00000000-0000-0000-0000-000000000003",
  exp: 1767225600,
  w: 1 as const,
};
const VECTOR_TOKEN =
  "eyJzIjoidi9tYWhhYmhhcmF0LXVudG9sZC0wOS9hMWIyYzMvIiwiayI6ImsvbWFoYWJoYXJhdC11bnRvbGQtMDkvYTFiMmMzLyIsInUiOiIwMDAwMDAwMC0wMDAwLTAwMDAtMDAwMC0wMDAwMDAwMDAwMDMiLCJleHAiOjE3NjcyMjU2MDAsInciOjF9.gBRmVJtxsM1fAfv_7MX4UfnoyeTpjbjiPohXOlNThaQ";

Deno.test("cross: Edge signer reproduces the shared vector and the Worker verifier accepts it", async () => {
  const t = await signToken(VECTOR_SECRET, VECTOR_PAYLOAD);
  assertEquals(t, VECTOR_TOKEN);
  const before = VECTOR_PAYLOAD.exp - 60;
  const ok = await workerVerify(VECTOR_SECRET, t, "v/mahabharat-untold-09/a1b2c3/master.m3u8", before);
  assert(ok.ok, JSON.stringify(ok));
  const key = await workerVerify(VECTOR_SECRET, t, "k/mahabharat-untold-09/a1b2c3/key.bin", before);
  assert(key.ok, JSON.stringify(key));
  const exp = await workerVerify(VECTOR_SECRET, t, "v/mahabharat-untold-09/a1b2c3/master.m3u8", VECTOR_PAYLOAD.exp);
  assertEquals(exp.ok ? "ok" : exp.reason, "expired");
  const bad = await workerVerify("other-secret", t, "v/mahabharat-untold-09/a1b2c3/master.m3u8", before);
  assertEquals(bad.ok ? "ok" : bad.reason, "bad_signature");
});

// Media layout exactly as backend/media/package_hls.py writes it (ver = %y%m%d%H%M%S + 4 hex).
const VER = "261205173634f146";
const SECRET = "cross-secret";
const BASE = "https://media.kahani.app";
const NOW = new Date("2026-12-05T06:00:00Z");
const NOW_S = Math.floor(NOW.getTime() / 1000);
const ROWS: Record<string, MediaRow> = {
  "mahabharat-untold-09": {
    id: "mahabharat-untold-09",
    status: "published",
    publish_at: "2026-12-04T00:00:00Z",
    access: "free",
    media_path: `v/mahabharat-untold-09/${VER}/master.m3u8`,
    video_url: "",
  },
  "ad-ep": {
    id: "ad-ep",
    status: "published",
    publish_at: "2026-12-04T00:00:00Z",
    access: "ad",
    media_path: `v/ad-ep/${VER}/master.m3u8`,
    video_url: "",
  },
  "short-karna-1": {
    id: "short-karna-1",
    status: "published",
    publish_at: "2026-12-04T00:00:00Z",
    media_path: `s/short-karna-1/${VER}/master.m3u8`,
    video_url: "",
  },
};

function db(premium = false): VideoTokenDb {
  return {
    getUser: (jwt) =>
      Promise.resolve(
        jwt === "user-jwt" ? { id: "00000000-0000-0000-0000-000000000003", created_at: "2026-11-01T00:00:00Z" } : null,
      ),
    isAdmin: () => Promise.resolve(false),
    getRow: (_k, id) => Promise.resolve(ROWS[id] ?? null),
    getRows: (_k, ids) => Promise.resolve(ids.flatMap((id) => ROWS[id] ? [ROWS[id]] : [])),
    premiumUntil: () => Promise.resolve(premium ? "2027-01-01T00:00:00Z" : null),
    hasAdUnlock: () => Promise.resolve(false),
    addAdUnlocks: () => Promise.resolve([]),
    rateLimit: () => Promise.resolve(true),
  };
}

async function mint(kind: "episode" | "short", id: string, offline = false): Promise<URL> {
  const h = createVideoTokenHandler({
    db: db(offline),
    env: envOf({ MEDIA_TOKEN_SECRET: SECRET, MEDIA_BASE_URL: BASE }),
    now: () => NOW,
  });
  const res = await h(
    new Request("https://fn/video-token", {
      method: "POST",
      headers: { authorization: "Bearer user-jwt", "content-type": "application/json" },
      // Exactly what the Flutter app's VideoTokenService sends.
      body: JSON.stringify({ kind, id, ...(offline ? { offline: true } : {}) }),
    }),
  );
  assertEquals(res.status, 200);
  const j = await res.json();
  assert(typeof j.url === "string" && typeof j.expires_at === "string" && typeof j.watermark === "boolean");
  return new URL(j.url);
}

for (const [kind, id, prefix] of [["episode", "mahabharat-untold-09", "v"], ["short", "short-karna-1", "s"]] as const) {
  Deno.test(`cross: video-token ${kind} URL -> Worker accepts master, rendition, segments and key`, async () => {
    const url = await mint(kind, id);
    assertEquals(url.origin, BASE);
    const t = url.searchParams.get("t")!;
    const path = url.pathname.slice(1);
    assertEquals(path, `${prefix}/${id}/${VER}/master.m3u8`);
    assertEquals(scopesForMediaPath(path)?.k, `k/${id}/${VER}/`);

    const check = async (p: string, now = NOW_S + 60) => {
      const r = await workerVerify(SECRET, t, p, now);
      return r.ok ? "ok" : r.reason;
    };
    assertEquals(await check(path), "ok");

    // Packager-shaped media playlist, rewritten by the Worker as it would serve it.
    const media = [
      "#EXTM3U",
      "#EXT-X-VERSION:3",
      "#EXT-X-TARGETDURATION:4",
      "#EXT-X-MEDIA-SEQUENCE:1",
      "#EXT-X-PLAYLIST-TYPE:VOD",
      `#EXT-X-KEY:METHOD=AES-128,URI="/k/${id}/${VER}/key.bin",IV=0x00000000000000000000000000000001`,
      "#EXTINF:4.000000,",
      "seg_00001.ts",
      "#EXTINF:4.000000,",
      "seg_00002.ts",
      "#EXT-X-ENDLIST",
    ].join("\n");
    const reqUrl = new URL(`${BASE}/${prefix}/${id}/${VER}/720p/index.m3u8?t=${t}`);
    const out = rewritePlaylist(media, { token: t, requestUrl: reqUrl, mediaBaseUrl: BASE });
    const uris = [
      ...out.split("\n").filter((l) => l && !l.startsWith("#")),
      ...[...out.matchAll(/URI="([^"]+)"/g)].map((m) => m[1]),
    ];
    assertEquals(uris.length, 3);
    for (const u of uris) {
      const abs = new URL(u, reqUrl);
      assertEquals(abs.searchParams.get("t"), t, u);
      assertEquals(await check(abs.pathname.slice(1)), "ok", abs.pathname);
    }
    // Scope: another item's files and keys are refused; expiry is enforced.
    assertEquals(await check(`${prefix}/other-item/${VER}/master.m3u8`), "wrong_scope");
    assertEquals(await check(`k/other-item/${VER}/key.bin`), "wrong_scope");
    assertEquals(await check(path, NOW_S + 4 * 3600), "expired");
  });
}

Deno.test("cross: offline token (24 h) is accepted by the Worker for the whole download window, then expires", async () => {
  const url = await mint("episode", "mahabharat-untold-09", true);
  const t = url.searchParams.get("t")!;
  const seg = `v/mahabharat-untold-09/${VER}/480p/seg_00003.ts`;
  const r = await workerVerify(SECRET, t, seg, NOW_S + 23 * 3600);
  assert(r.ok, JSON.stringify(r));
  assertEquals(r.ok && r.payload.o, 1);
  const late = await workerVerify(SECRET, t, seg, NOW_S + 86400 + 1);
  assertEquals(late.ok, false);
});

Deno.test("cross: the app's rewarded-ad claim field (ad_unlocked) unlocks an 'ad' episode (SSV fallback mode)", async () => {
  const h = createVideoTokenHandler({
    db: db(),
    env: envOf({ MEDIA_TOKEN_SECRET: SECRET, MEDIA_BASE_URL: BASE, ADMOB_SSV_REQUIRED: "false" }),
    now: () => NOW,
  });
  const post = (body: unknown) =>
    h(
      new Request("https://fn/video-token", {
        method: "POST",
        headers: { authorization: "Bearer user-jwt", "content-type": "application/json" },
        body: JSON.stringify(body),
      }),
    );
  const locked = await post({ kind: "episode", id: "ad-ep" });
  assertEquals(locked.status, 403);
  assertEquals((await locked.json()).reason, "needs_ad");
  const ok = await post({ kind: "episode", id: "ad-ep", ad_unlocked: true });
  assertEquals(ok.status, 200);
});

// ------------------------------------------------------------------ 2. catalog fixture
const FIXTURE = new URL("../../../../app/test/fixtures/catalog_v1.json", import.meta.url);
const H = (x: number) => new Date(NOW.getTime() + x * 3600_000).toISOString();

/** DB rows shaped like schema v4 (incl. columns the catalog must drop). */
export const CATALOG_ROWS = {
  genres: [
    { id: "mythology", title: "पौराणिक", title_en: "Mythology", art: "p/genre/mythology/ab12cd34.webp", sort_order: 1 },
    { id: "suspense", title: "रहस्य", title_en: "Suspense", art: "", sort_order: 2, updated_at: H(-9) },
  ],
  series: [
    {
      id: "mahabharat-untold",
      genre: "mythology",
      title: "महाभारत: अनकही",
      title_en: "Mahabharat Untold",
      description: "कर्ण की अनकही कहानी",
      description_en: "Karna's untold story",
      poster_url: "p/series/mahabharat-untold/0f1e2d3c.webp",
      trailer_url: "",
      total_episodes: 20,
      app_only: true,
      exclusive: false,
      new_ep_daily: true,
      views: 1200,
      tags: ["karna"],
      sort_order: 1,
      hidden: false,
      created_at: H(-500),
      updated_at: H(-2),
    },
    {
      id: "secret-draft",
      genre: "suspense",
      title: "गुप्त",
      title_en: "Hidden draft",
      poster_url: "",
      sort_order: 2,
      hidden: true,
    },
  ],
  episodes: [
    {
      id: "mahabharat-untold-09",
      series_id: "mahabharat-untold",
      episode_number: 9,
      title: "कर्ण का रहस्य",
      title_en: "Karna's secret",
      summary: "",
      summary_en: "",
      cliffhanger: "भिखारी कौन था?",
      cliffhanger_en: "Who was the beggar?",
      app_code: "K482",
      part_label: "भाग 2",
      part_label_en: "Part 2",
      access: "premium",
      likes: 77,
      views: 900,
      video_url: "",
      clip_url: `${BASE}/p/clip/mahabharat-untold-09/aa11bb22.mp4`,
      duration_sec: 95,
      poster_url: "p/episode/mahabharat-untold-09/1a2b3c4d.webp",
      aspect_ratio: 0.5625,
      tags: [],
      publish_at: H(-3),
      status: "published",
      source: "hermes",
      media_path: `v/mahabharat-untold-09/${VER}/master.m3u8`,
      media_ver: VER,
      featured: true,
      todays_pick_date: "2026-12-05",
      instagram_part2: true,
      created_at: H(-30),
      updated_at: H(-3),
    },
    {
      id: "mahabharat-untold-08",
      series_id: "mahabharat-untold",
      episode_number: 8,
      title: "पुराना एपिसोड",
      title_en: "Legacy mp4 episode",
      app_code: null,
      access: "free",
      likes: 5,
      views: 10,
      video_url: "https://legacy.example.com/8.mp4",
      clip_url: "",
      duration_sec: 80,
      poster_url: "https://img.example.com/8.jpg",
      aspect_ratio: 0.5625,
      tags: [],
      publish_at: H(-30),
      status: "published",
      source: "demo",
      media_path: null,
      media_ver: null,
      featured: false,
      todays_pick_date: null,
      instagram_part2: false,
    },
    {
      id: "mahabharat-untold-10",
      series_id: "mahabharat-untold",
      episode_number: 10,
      title: "कल का एपिसोड",
      title_en: "Tomorrow (scheduled, not listed yet)",
      access: "ad",
      video_url: "",
      publish_at: H(12),
      status: "published",
      media_path: `v/mahabharat-untold-10/${VER}/master.m3u8`,
      media_ver: VER,
    },
    {
      id: "mahabharat-untold-11",
      series_id: "mahabharat-untold",
      episode_number: 11,
      title: "बहुत आगे",
      publish_at: H(48),
      status: "published",
      media_path: `v/mahabharat-untold-11/${VER}/master.m3u8`,
    },
    {
      id: "mahabharat-untold-12",
      series_id: "mahabharat-untold",
      episode_number: 12,
      title: "समीक्षा बाकी",
      publish_at: H(-1),
      status: "pending_review",
      media_path: `v/mahabharat-untold-12/${VER}/master.m3u8`,
    },
    {
      id: "secret-draft-01",
      series_id: "secret-draft",
      episode_number: 1,
      title: "छिपा",
      publish_at: H(-1),
      status: "published",
      media_path: `v/secret-draft-01/${VER}/master.m3u8`,
    },
  ],
  shorts: [
    {
      id: "short-karna-1",
      series_id: "mahabharat-untold",
      episode_id: "mahabharat-untold-09",
      title: "कर्ण",
      title_en: "Karna",
      caption: "",
      caption_en: "",
      video_url: "",
      poster_url: "p/short/short-karna-1/9f8e7d6c.webp",
      likes: 3,
      views: 40,
      duration_sec: 20,
      publish_at: H(-2),
      status: "published",
      source: "hermes",
      featured: false,
      media_path: `s/short-karna-1/${VER}/master.m3u8`,
      media_ver: VER,
    },
    {
      id: "short-future",
      series_id: "mahabharat-untold",
      title: "future",
      publish_at: H(2),
      status: "published",
      media_path: `s/short-future/${VER}/master.m3u8`,
    },
  ],
};

Deno.test("cross: publish-catalog builder output == app/test/fixtures/catalog_v1.json (parsed by the Flutter test)", async () => {
  // The fixture keeps a Premium part (K482) so the app's parser still covers every access value;
  // the free launch builder (default) drops it, like the free app.
  const cat = await buildCatalog(structuredClone(CATALOG_ROWS), NOW, { freeOnly: false });
  const free = await buildCatalog(structuredClone(CATALOG_ROWS), NOW);
  assertEquals(free.episodes.map((e) => e.id), ["mahabharat-untold-08"]);
  assertEquals(free.shorts.map((s) => s.id), [], "the short linked to the Premium part is dropped too");
  const text = JSON.stringify(cat, null, 2) + "\n";
  // Nothing playable or internal leaks into the public file.
  for (const banned of ["video_url", "media_path", "media_ver", '"status"', '"source"', "key.bin", "hidden"]) {
    assert(!text.includes(banned), `catalog contains ${banned}`);
  }
  assertEquals(cat.series.map((s) => s.id), ["mahabharat-untold"]);
  assertEquals(cat.episodes.map((e) => [e.id, e.media]), [
    ["mahabharat-untold-08", "legacy"],
    ["mahabharat-untold-09", "hls"],
  ]);
  assertEquals(cat.shorts.map((s) => s.id), ["short-karna-1"]);

  if (Deno.env.get("UPDATE_FIXTURES") === "1") {
    await Deno.writeTextFile(FIXTURE, text);
  }
  const committed = await Deno.readTextFile(FIXTURE);
  assertEquals(
    committed,
    text,
    "app/test/fixtures/catalog_v1.json is stale: UPDATE_FIXTURES=1 deno test --allow-read --allow-write tests/",
  );
});

Deno.test("cross: one ad unlocks the same parts on the server as in the app (part with no video in between)", async () => {
  // Parts 4-8 need an ad; part 5 is published but its video is not uploaded yet.
  const part = (n: number, media: boolean) => ({
    id: `batch-${n}`,
    series_id: "mahabharat-untold",
    episode_number: n,
    title: `${n}`,
    access: "ad",
    publish_at: H(-5),
    status: "published",
    video_url: "",
    media_path: media ? `v/batch-${n}/${VER}/master.m3u8` : null,
  });
  const rows = [part(4, true), part(5, false), part(6, true), part(7, true), part(8, true)];
  const cat = await buildCatalog(
    { genres: [], series: CATALOG_ROWS.series, episodes: structuredClone(rows), shorts: [] },
    NOW,
    { freeOnly: false }, // ad parts are not listed in the free launch; the server rule is kept for later
  );
  // The app builds its batch (rules.dart adUnlockBatch) from the catalog episodes only
  // (they carry no media_path; every one has a video).
  const inCatalog = cat.episodes as unknown as BatchEpisode[];
  assert(!inCatalog.some((e) => e.id === "batch-5"), "part 5 has no video: not in the catalog");
  const app = adUnlockBatch(inCatalog[0], inCatalog.map((e) => ({ ...e, media_path: "x" })), 3, NOW);
  // The server works on the raw rows (recordAdUnlocks).
  const server = adUnlockBatch(rows[0], rows as BatchEpisode[], 3, NOW);
  assertEquals(app, ["batch-4", "batch-6", "batch-7"]);
  assertEquals(server, app);
});
