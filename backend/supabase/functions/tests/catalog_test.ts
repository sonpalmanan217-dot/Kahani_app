import { assert, assertEquals } from "./assert.ts";
import { buildCatalog } from "../publish-catalog/catalog.ts";
import { CATALOG_CACHE_CONTROL, createPublishHandler, loadCatalogInput } from "../publish-catalog/handler.ts";
import { envOf, fakeRest, SERVICE_KEY } from "./fakes.ts";

const NOW = new Date("2026-12-05T12:00:00Z");
const h = (x: number) => new Date(NOW.getTime() + x * 3600_000).toISOString();
const DATA = {
  genres: [{ id: "b", title: "B", title_en: "B", art: "", sort_order: 2, updated_at: "x" }, {
    id: "a",
    title: "A",
    title_en: "A",
    art: "",
    sort_order: 1,
  }],
  series: [
    { id: "s1", genre: "a", title: "S1", sort_order: 1, hidden: false, views: 5, created_at: "x" },
    { id: "s2", genre: "a", title: "S2", sort_order: 2, hidden: true },
  ],
  episodes: [
    {
      id: "s1-02",
      series_id: "s1",
      episode_number: 2,
      status: "published",
      publish_at: h(-1),
      media_path: "v/s1-02/a/master.m3u8",
      media_ver: "a",
      video_url: "",
      source: "hermes",
      access: "premium",
    },
    {
      id: "s1-01",
      series_id: "s1",
      episode_number: 1,
      status: "published",
      publish_at: h(-5),
      media_path: null,
      video_url: "https://x/1.mp4",
      todays_pick_date: "2026-12-05",
      featured: true,
    },
    {
      id: "s1-03",
      series_id: "s1",
      episode_number: 3,
      status: "published",
      publish_at: h(10),
      media_path: "v/s1-03/a/master.m3u8",
      video_url: "",
    },
    {
      id: "s1-04",
      series_id: "s1",
      episode_number: 4,
      status: "published",
      publish_at: h(30),
      media_path: "v/s1-04/a/master.m3u8",
      video_url: "",
    },
    {
      id: "s1-05",
      series_id: "s1",
      episode_number: 5,
      status: "pending_review",
      publish_at: h(-1),
      media_path: "v/s1-05/a/master.m3u8",
      video_url: "",
    },
    {
      id: "s1-06",
      series_id: "s1",
      episode_number: 6,
      status: "published",
      publish_at: h(-1),
      media_path: null,
      video_url: "",
    },
    {
      id: "s2-01",
      series_id: "s2",
      episode_number: 1,
      status: "published",
      publish_at: h(-1),
      media_path: null,
      video_url: "https://x/2.mp4",
    },
  ],
  shorts: [
    {
      id: "sh1",
      series_id: "s1",
      status: "published",
      publish_at: h(-2),
      media_path: "s/sh1/v/master.m3u8",
      video_url: "",
    },
    {
      id: "sh2",
      series_id: "s1",
      status: "published",
      publish_at: h(2),
      media_path: "s/sh2/v/master.m3u8",
      video_url: "",
    },
  ],
};

Deno.test("catalog: filters, orders and strips media URLs", async () => {
  const c = await buildCatalog(DATA, NOW);
  assertEquals(c.genres.map((g) => g.id), ["a", "b"]);
  assertEquals(c.series.map((s) => s.id), ["s1"], "hidden series dropped");
  assertEquals(
    c.episodes.map((e) => e.id),
    ["s1-01", "s1-02", "s1-03"],
    "published, <=24h ahead, has video, visible series",
  );
  assertEquals(c.shorts.map((s) => s.id), ["sh1"]);
  const json = JSON.stringify(c);
  for (
    const banned of [
      "media_path",
      "media_ver",
      "video_url",
      "https://x/1.mp4",
      '"status"',
      '"source"',
      "updated_at",
      "created_at",
      "hidden",
    ]
  ) {
    assert(!json.includes(banned), `catalog must not contain ${banned}`);
  }
  assertEquals(c.episodes[0].media, "legacy");
  assertEquals(c.episodes[1].media, "hls");
  assertEquals(c.episodes[0].todays_pick_date, "2026-12-05");
  assertEquals(c.generated_at, NOW.toISOString());
  assertEquals(c.version.length, 16);
  const again = await buildCatalog(DATA, new Date(NOW.getTime() + 1000));
  assertEquals(again.version, c.version, "version depends on content only");
});

function setup(r2Status = 200) {
  const r2Calls: Request[] = [];
  const { rest, calls } = fakeRest((c) => {
    const key = c.path.replace("/rest/v1/", "") as keyof typeof DATA;
    if (c.method === "GET" && key in DATA) return DATA[key];
    return [];
  });
  const fetchFn = (input: RequestInfo | URL, init?: RequestInit) => {
    r2Calls.push(new Request(input, init));
    return Promise.resolve(new Response(r2Status === 200 ? "" : "<Error/>", { status: r2Status }));
  };
  const env = envOf({
    SUPABASE_SERVICE_ROLE_KEY: SERVICE_KEY,
    R2_ACCOUNT_ID: "acc",
    R2_ACCESS_KEY_ID: "AK",
    R2_SECRET_ACCESS_KEY: "SK",
  });
  const handler = createPublishHandler({ rest, env, fetchFn: fetchFn as typeof fetch, now: () => NOW });
  return { handler, calls, r2Calls };
}

const post = (auth: string, body: unknown = {}) =>
  new Request("https://fn/publish-catalog", {
    method: "POST",
    headers: { authorization: auth },
    body: JSON.stringify(body),
  });

Deno.test("publish-catalog: service key uploads to R2 with cache headers and logs", async () => {
  const { handler, calls, r2Calls } = setup();
  const res = await handler(post(`Bearer ${SERVICE_KEY}`, { trigger: "hermes" }));
  assertEquals(res.status, 200);
  const j = await res.json();
  assertEquals(j.counts, { genres: 2, series: 1, episodes: 3, shorts: 1 });
  assertEquals(r2Calls.length, 1);
  const put = r2Calls[0];
  assertEquals(put.method, "PUT");
  assertEquals(put.url, "https://acc.r2.cloudflarestorage.com/kahani-media/catalog/v1.json");
  assertEquals(put.headers.get("cache-control"), CATALOG_CACHE_CONTROL);
  assert(put.headers.get("authorization")!.startsWith("AWS4-HMAC-SHA256 "));
  const uploaded = JSON.parse(await put.text());
  assertEquals(uploaded.version, j.version);
  const log = calls.find((c) => c.path === "/rest/v1/catalog_publish_log")!;
  assertEquals((log.body as { ok: boolean; trigger: string }).ok, true);
  assertEquals((log.body as { trigger: string }).trigger, "hermes");
  const epQuery = calls.find((c) => c.path === "/rest/v1/episodes")!.query;
  assert(
    epQuery.includes("status=eq.published") && epQuery.includes("publish_at=lte.2026-12-06T12:00:00.000Z"),
    epQuery,
  );
});

Deno.test("publish-catalog: admin JWT ok, viewer refused, dry run, R2 failure logged", async () => {
  const s = setup();
  assertEquals((await s.handler(post("Bearer jwt-viewer"))).status, 401);
  assertEquals((await s.handler(post(""))).status, 401);
  const dry = await (await s.handler(post("Bearer jwt-admin", { dry_run: true }))).json();
  assertEquals(dry.dry_run, true);
  assertEquals(dry.catalog.series.length, 1);
  assertEquals(s.r2Calls.length, 0);
  assertEquals((await s.handler(post("Bearer jwt-admin"))).status, 200);
  const log = s.calls.filter((c) => c.path === "/rest/v1/catalog_publish_log").at(-1)!.body as Record<string, unknown>;
  assertEquals(log.published_by, "00000000-0000-0000-0000-000000000002");
  assertEquals(log.trigger, "admin");

  const f = setup(403);
  const res = await f.handler(post(`Bearer ${SERVICE_KEY}`));
  assertEquals(res.status, 502);
  const flog = f.calls.filter((c) => c.path === "/rest/v1/catalog_publish_log").at(-1)!.body as Record<string, unknown>;
  assertEquals(flog.ok, false);
});

Deno.test("publish-catalog: pages past PostgREST max_rows (1000) so no episode is lost", async () => {
  const total = 2345;
  const all = Array.from({ length: total }, (_, i) => ({
    id: `big-${String(i).padStart(5, "0")}`,
    series_id: "big",
    episode_number: i + 1,
    title: `E${i + 1}`,
    status: "published",
    publish_at: "2026-01-01T00:00:00Z",
    media_path: `v/big-${i}/1/master.m3u8`,
  }));
  const { rest, calls } = fakeRest((c) => {
    const limit = Number(/limit=(\d+)/.exec(c.query)?.[1] ?? "1000");
    const offset = Number(/offset=(\d+)/.exec(c.query)?.[1] ?? "0");
    const cap = Math.min(limit, 1000); // what hosted PostgREST does
    if (c.path === "/rest/v1/episodes") return all.slice(offset, offset + cap);
    if (c.path === "/rest/v1/series") return offset ? [] : [{ id: "big", status: "x", hidden: false, sort_order: 1 }];
    return [];
  });
  const input = await loadCatalogInput(rest, NOW);
  assertEquals(input.episodes.length, total);
  assertEquals(calls.filter((c) => c.path === "/rest/v1/episodes").length, 3);
  assert(calls.every((c) => c.query.includes("order=") && c.query.includes("id.asc")), "stable order");
});
