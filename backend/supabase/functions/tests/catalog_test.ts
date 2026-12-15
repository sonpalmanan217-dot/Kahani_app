import { assert, assertEquals } from "./assert.ts";
import { buildCatalog, contentHash } from "../publish-catalog/catalog.ts";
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
      access: "free",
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
      access: "free",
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
      id: "s1-07",
      series_id: "s1",
      episode_number: 7,
      status: "published",
      publish_at: h(-1),
      media_path: "v/s1-07/a/master.m3u8",
      video_url: "",
      access: "ad",
    },
    {
      id: "s1-08",
      series_id: "s1",
      episode_number: 8,
      status: "published",
      publish_at: h(-1),
      media_path: "v/s1-08/a/master.m3u8",
      video_url: "",
      access: "premium",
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
    {
      id: "sh3",
      series_id: "s1",
      episode_id: "s1-02",
      status: "published",
      publish_at: h(-3),
      media_path: "s/sh3/v/master.m3u8",
      video_url: "",
    },
    {
      id: "sh4",
      series_id: "s1",
      episode_id: "s1-07",
      status: "published",
      publish_at: h(-3),
      media_path: "s/sh4/v/master.m3u8",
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
    ["s1-01", "s1-02"],
    "published, out now (no early window), has video, visible series, free",
  );
  assertEquals(c.shorts.map((s) => s.id), ["sh1", "sh3"], "a short linked to a restricted part is dropped");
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

Deno.test("catalog: free launch lists no exclusive series, restricted parts or their shorts", async () => {
  const data = structuredClone(DATA);
  (data.series[0] as Record<string, unknown>).exclusive = true;
  const c = await buildCatalog(data, NOW);
  assertEquals([c.series.length, c.episodes.length, c.shorts.length], [0, 0, 0], "exclusive series dropped entirely");
  (data.series[0] as Record<string, unknown>).exclusive = false;
  const plain = await buildCatalog(data, NOW);
  assertEquals(plain.series[0].exclusive, false);
  assert(plain.episodes.every((e) => e.access === "free"));
  const legacy = await buildCatalog(DATA, NOW);
  assertEquals("exclusive" in legacy.series[0], false, "absent column stays absent (app reads it as false)");
  // The pre-launch behavior, for contract tests of restricted parts.
  const all = await buildCatalog(DATA, NOW, { freeOnly: false });
  assertEquals(all.episodes.map((e) => e.id), ["s1-01", "s1-02", "s1-07", "s1-08"]);
  assertEquals(all.shorts.map((s) => s.id), ["sh1", "sh3", "sh4"]);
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
  assertEquals(j.counts, { genres: 2, series: 1, episodes: 2, shorts: 2 });
  assertEquals(r2Calls.map((r) => r.method), ["HEAD", "PUT"]);
  const put = r2Calls[1];
  assertEquals(put.url, "https://acc.r2.cloudflarestorage.com/kahani-media/catalog/v1.json");
  assertEquals(put.headers.get("cache-control"), CATALOG_CACHE_CONTROL);
  assert(put.headers.get("authorization")!.startsWith("AWS4-HMAC-SHA256 "));
  assert(r2Calls[0].headers.get("authorization")!.startsWith("AWS4-HMAC-SHA256 "));
  const uploaded = JSON.parse(await put.text());
  assertEquals(uploaded.version, j.version);
  assertEquals(put.headers.get("x-amz-meta-version"), j.version);
  assertEquals(put.headers.get("x-amz-meta-content-hash"), await contentHash(uploaded));
  const log = calls.find((c) => c.path === "/rest/v1/catalog_publish_log")!;
  assertEquals((log.body as { ok: boolean; trigger: string }).ok, true);
  assertEquals((log.body as { trigger: string }).trigger, "hermes");
  // the cron's catalog_publish_due() compares publish_at with the time the content was read
  assertEquals((log.body as { built_at: string }).built_at, NOW.toISOString());
  const epQuery = calls.find((c) => c.path === "/rest/v1/episodes")!.query;
  assert(
    epQuery.includes("status=eq.published") && epQuery.includes("publish_at=lte.2026-12-05T12:00:00.000Z"),
    epQuery,
  );
});

Deno.test("publish-catalog: log still written when the database has no built_at column yet", async () => {
  const r2Calls: Request[] = [];
  const { rest, calls } = fakeRest((c) => {
    if (
      c.path === "/rest/v1/catalog_publish_log" && c.method === "POST" && c.body && "built_at" in (c.body as object)
    ) {
      return Response.json({
        code: "PGRST204",
        message: "Could not find the 'built_at' column of 'catalog_publish_log' in the schema cache",
      }, { status: 400 });
    }
    const key = c.path.replace("/rest/v1/", "") as keyof typeof DATA;
    if (c.method === "GET" && key in DATA) return DATA[key];
    return [];
  });
  const fetchFn = (input: RequestInfo | URL, init?: RequestInit) => {
    r2Calls.push(new Request(input, init));
    return Promise.resolve(new Response("", { status: 200 }));
  };
  const env = envOf({
    SUPABASE_SERVICE_ROLE_KEY: SERVICE_KEY,
    R2_ACCOUNT_ID: "acc",
    R2_ACCESS_KEY_ID: "AK",
    R2_SECRET_ACCESS_KEY: "SK",
  });
  const handler = createPublishHandler({ rest, env, fetchFn: fetchFn as typeof fetch, now: () => NOW });
  assertEquals((await handler(post(`Bearer ${SERVICE_KEY}`, { trigger: "cron" }))).status, 200);
  const logs = calls.filter((c) => c.path === "/rest/v1/catalog_publish_log").map((c) =>
    c.body as Record<string, unknown>
  );
  assertEquals(logs.length, 2);
  assertEquals(logs[0].built_at, NOW.toISOString());
  assertEquals("built_at" in logs[1], false);
  assertEquals([logs[1].ok, logs[1].trigger], [true, "cron"]);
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

/** Tiny in-memory R2 for HEAD/PUT of the catalog (keeps meta headers and Last-Modified). */
function fakeR2(clock: () => Date) {
  let stored: { headers: Headers; body: string; at: Date } | null = null;
  const methods: string[] = [];
  const fetchFn = async (input: RequestInfo | URL, init?: RequestInit) => {
    const req = new Request(input, init);
    methods.push(req.method);
    if (req.method === "PUT") {
      stored = { headers: req.headers, body: await req.text(), at: clock() };
      return new Response("", { status: 200 });
    }
    if (!stored) return new Response(null, { status: 404 });
    const h = new Headers({ "last-modified": stored.at.toUTCString() });
    for (const [k, v] of stored.headers) if (k.startsWith("x-amz-meta-")) h.set(k, v);
    return new Response(null, { status: 200, headers: h });
  };
  return { fetchFn: fetchFn as typeof fetch, methods, body: () => stored?.body };
}

Deno.test("publish-catalog: unchanged content is not re-uploaded (stable ETag), counters refresh later", async () => {
  let now = new Date(NOW);
  const data = structuredClone(DATA);
  const { rest, calls } = fakeRest((c) => {
    const key = c.path.replace("/rest/v1/", "") as keyof typeof DATA;
    if (c.method === "GET" && key in data) return data[key];
    return [];
  });
  const r2 = fakeR2(() => now);
  const env = envOf({
    SUPABASE_SERVICE_ROLE_KEY: SERVICE_KEY,
    R2_ACCOUNT_ID: "acc",
    R2_ACCESS_KEY_ID: "AK",
    R2_SECRET_ACCESS_KEY: "SK",
  });
  const handler = createPublishHandler({ rest, env, fetchFn: r2.fetchFn, now: () => now });
  const run = async (body: unknown = { trigger: "cron" }) =>
    await (await handler(post(`Bearer ${SERVICE_KEY}`, body))).json();

  const first = await run();
  assertEquals(first.unchanged, undefined);
  assertEquals(r2.methods, ["HEAD", "PUT"]);
  const firstBody = r2.body();

  // 15 min later, only views/likes moved: no upload, same version, still logged ok
  now = new Date(NOW.getTime() + 15 * 60_000);
  (data.episodes[0] as Record<string, unknown>).views = 999_999;
  (data.episodes[0] as Record<string, unknown>).likes = 4242;
  (data.series[0] as Record<string, unknown>).views = 123_456;
  const second = await run();
  assertEquals(second.unchanged, true);
  assertEquals(second.version, first.version);
  assertEquals(second.published_at, new Date(NOW).toISOString().replace(/\.\d{3}Z$/, ".000Z"));
  assertEquals(r2.methods, ["HEAD", "PUT", "HEAD"]);
  assertEquals(r2.body(), firstBody);
  const log = calls.filter((c) => c.path === "/rest/v1/catalog_publish_log").at(-1)!.body as Record<string, unknown>;
  assertEquals([log.ok, log.version, log.trigger], [true, first.version, "cron"]);

  // a real content change uploads at once
  (data.episodes[0] as Record<string, unknown>).title = "Naya title";
  const third = await run();
  assertEquals(third.unchanged, undefined);
  assert(third.version !== first.version);
  assertEquals(r2.methods.slice(-2), ["HEAD", "PUT"]);

  // counters only, but the stored copy is older than CATALOG_COUNTS_REFRESH_MIN (6 h): upload
  now = new Date(now.getTime() + 6 * 3600_000 + 1000);
  (data.episodes[0] as Record<string, unknown>).views = 1_000_001;
  assertEquals((await run()).unchanged, undefined);
  assertEquals(r2.methods.at(-1), "PUT");

  // force always uploads
  assertEquals((await run({ force: true })).unchanged, undefined);
  assertEquals(r2.methods.slice(-1), ["PUT"], "force skips the HEAD");
});

Deno.test("catalog contentHash ignores views/likes and generated_at only", async () => {
  const a = await buildCatalog(DATA, NOW);
  const data = structuredClone(DATA);
  (data.episodes[0] as Record<string, unknown>).views = 77;
  (data.shorts[0] as Record<string, unknown>).likes = 5;
  const b = await buildCatalog(data, new Date(NOW.getTime() + 60_000));
  assertEquals(await contentHash(a), await contentHash(b));
  (data.episodes[0] as Record<string, unknown>).title = "changed";
  assert(await contentHash(await buildCatalog(data, NOW)) !== await contentHash(a));
});
