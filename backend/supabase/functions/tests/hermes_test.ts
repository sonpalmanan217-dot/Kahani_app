// Hermes agent API: authentication, scopes, validation, both transports and a
// few representative tools per file. Every key here is a fixed test value.
import { assert, assertEquals } from "./assert.ts";
import { type Call, envOf, fakeRest, SERVICE_KEY } from "./fakes.ts";
import { sha256Hex } from "../_shared/encoding.ts";
import { verifyToken } from "../_shared/token.ts";
import { createHermesHandler, tools } from "../hermes/handler.ts";
import type { Scope } from "../hermes/contract.ts";

const NOW = new Date("2026-12-05T12:00:00Z");
const WRITER = "kh_" + "a".repeat(64);
const FULL = "kh_" + "b".repeat(64);
const LIMITED = "kh_" + "c".repeat(64);
const UNKNOWN = "kh_" + "d".repeat(64);
const WRITER_SCOPES: Scope[] = ["catalog.read", "drafts.write", "media.upload"];
const ALL_SCOPES: Scope[] = [
  ...WRITER_SCOPES,
  "media.preview",
  "catalog.edit",
  "review.write",
  "catalog.publish",
  "content.delete",
  "analytics.read",
  "users.read",
  "premium.write",
  "team.manage",
];
const MEDIA_SECRET = "test-media-secret-0123456789abcdef";
const USER = "00000000-0000-0000-0000-000000000003";
const JOB = "0d8f0000-1111-2222-3333-444455556666";

const hashes = new Map<string, { id: string; scopes: Scope[] } | "rate_limited">();
for (
  const [key, agent] of [
    [WRITER, { id: "11111111-0000-0000-0000-000000000001", scopes: WRITER_SCOPES }],
    [FULL, { id: "11111111-0000-0000-0000-000000000002", scopes: ALL_SCOPES }],
    [LIMITED, "rate_limited"],
  ] as const
) hashes.set(await sha256Hex(key), agent);

type Route = (c: Call) => unknown | Response | undefined;

function setup(route: Route = () => undefined, env: Record<string, string> = {}) {
  const storage: { url: string; method: string }[] = [];
  const { rest, calls } = fakeRest((c) => {
    if (c.path === "/rest/v1/rpc/hermes_authorize") {
      const found = hashes.get((c.body as { p_hash: string }).p_hash);
      if (!found) return new Response("null");
      if (found === "rate_limited") return { rate_limited: true };
      return { ...found, name: "test agent", expires_at: "2027-03-01T00:00:00Z" };
    }
    return route(c);
  });
  const handler = createHermesHandler({
    rest,
    env: envOf({
      SUPABASE_SERVICE_ROLE_KEY: SERVICE_KEY,
      R2_ACCOUNT_ID: "acc",
      R2_ACCESS_KEY_ID: "AK",
      R2_SECRET_ACCESS_KEY: "SK",
      MEDIA_BASE_URL: "https://media.kahani.app",
      MEDIA_TOKEN_SECRET: MEDIA_SECRET,
      ...env,
    }),
    now: () => NOW,
    fetchFn: ((url: string | URL, init?: RequestInit) => {
      storage.push({ url: String(url), method: init?.method ?? "GET" });
      return Promise.resolve(new Response(null, { status: 200, headers: { "content-length": "1024" } }));
    }) as typeof fetch,
  });
  // Calls after authorization: the work each tool actually did.
  const work = () => calls.filter((c) => c.path !== "/rest/v1/rpc/hermes_authorize");
  return { handler, calls, work, storage };
}

function req(body: unknown, key: string | null = WRITER, headers: Record<string, string> = {}) {
  return new Request("https://fn/functions/v1/hermes", {
    method: "POST",
    headers: {
      "content-type": "application/json",
      ...(key ? { authorization: "Bearer " + key } : {}),
      ...headers,
    },
    body: typeof body === "string" ? body : JSON.stringify(body),
  });
}
const act = (action: string, input?: unknown, key = WRITER) =>
  req(input === undefined ? { action } : { action, input }, key);
const rpc = (method: string, params?: unknown, id: unknown = 1, key = WRITER) =>
  req({ jsonrpc: "2.0", id, method, ...(params === undefined ? {} : { params }) }, key);
/** A JSON-RPC notification: no id, so no reply. */
const notify = (method: string, params?: unknown) =>
  req({ jsonrpc: "2.0", method, ...(params === undefined ? {} : { params }) });

async function call(handler: (r: Request) => Promise<Response>, r: Request) {
  const res = await handler(r);
  const text = await res.text();
  return { status: res.status, headers: res.headers, body: text ? JSON.parse(text) : null };
}
/** A tools/call result's JSON payload. */
function toolResult(body: { result: { content: { text: string }[]; isError: boolean } }) {
  return { isError: body.result.isError, data: JSON.parse(body.result.content[0].text) };
}
const pgError = (status: number, code: string, message = "private detail: relation episodes_pkey") =>
  new Response(JSON.stringify({ code, message, details: "Key (id)=(secret-row) already exists." }), { status });

// ---------------------------------------------------------------- authentication

Deno.test("hermes: missing or malformed bearer token -> 401 before any lookup", async () => {
  const { handler, calls } = setup();
  for (const key of [null, "", "kh_123", "kh_" + "A".repeat(64), "kh_" + "a".repeat(63), "sk_" + "a".repeat(64)]) {
    const { status, headers, body } = await call(handler, act("whoami", undefined, key as string));
    assertEquals(status, 401, String(key));
    assertEquals(body, { error: "unauthorized" });
    assertEquals(headers.get("www-authenticate"), 'Bearer realm="Kahani"');
  }
  // The service role key itself is not an agent key.
  assertEquals((await handler(act("whoami", undefined, SERVICE_KEY))).status, 401);
  assertEquals(calls.length, 0);
});

Deno.test("hermes: unknown/revoked key -> 401, rate limited -> 429; only the hash is sent", async () => {
  const { handler, calls } = setup();
  assertEquals((await call(handler, act("whoami", undefined, UNKNOWN))).status, 401);
  const limited = await call(handler, act("whoami", undefined, LIMITED));
  assertEquals(limited.status, 429);
  assertEquals(limited.body, { error: "rate_limited" });
  assertEquals(limited.headers.get("retry-after"), "60");
  assertEquals(calls.length, 2);
  assertEquals(calls[0].body, { p_hash: await sha256Hex(UNKNOWN), p_action: "whoami" });
  assert(!JSON.stringify(calls).includes(UNKNOWN), "raw key must never leave the function");
});

Deno.test("hermes: the logged action label is a known name or 'unknown'", async () => {
  const { handler, calls } = setup();
  await handler(act("drop table episodes"));
  await handler(rpc("tools/call", { name: "list_genres", arguments: {} }));
  await handler(rpc("initialize", {}));
  const labels = calls.filter((c) => c.path === "/rest/v1/rpc/hermes_authorize").map((c) =>
    (c.body as { p_action: string }).p_action
  );
  assertEquals(labels, ["unknown", "list_genres", "initialize"]);
});

Deno.test("hermes: disallowed Origin -> 403; allowed origin gets CORS; preflight 204", async () => {
  const { handler, calls } = setup(() => undefined, { ALLOWED_ORIGINS: "https://admin.kahani.app" });
  const bad = await call(handler, req({ action: "whoami" }, WRITER, { origin: "https://evil.example" }));
  assertEquals(bad.status, 403);
  assertEquals(bad.body, { error: "invalid_origin" });
  assertEquals(calls.length, 0);
  const good = await handler(req({ action: "whoami" }, WRITER, { origin: "https://admin.kahani.app" }));
  assertEquals(good.status, 200);
  assertEquals(good.headers.get("access-control-allow-origin"), "https://admin.kahani.app");
  const pre = await handler(
    new Request("https://fn/functions/v1/hermes", {
      method: "OPTIONS",
      headers: { origin: "https://admin.kahani.app" },
    }),
  );
  assertEquals(pre.status, 204);
});

Deno.test("hermes: methods other than POST/GET and SSE GET -> 405", async () => {
  const { handler } = setup();
  const put = await handler(
    new Request("https://fn/functions/v1/hermes", { method: "PUT", headers: { authorization: "Bearer " + WRITER } }),
  );
  assertEquals(put.status, 405);
  await put.body?.cancel();
  const sse = await handler(
    new Request("https://fn/functions/v1/hermes", {
      headers: { authorization: "Bearer " + WRITER, accept: "text/event-stream" },
    }),
  );
  assertEquals(sse.status, 405);
  await sse.body?.cancel();
});

// ---------------------------------------------------------------- body limits

Deno.test("hermes: body > 128 KB -> 413, non-JSON -> 415, broken JSON -> 400", async () => {
  const { handler } = setup();
  const big = await call(handler, req({ action: "whoami", input: { pad: "x".repeat(130 * 1024) } }));
  assertEquals(big.status, 413);
  assertEquals(big.body.error, "body_too_large");
  const form = await call(handler, req("action=whoami", WRITER, { "content-type": "text/plain" }));
  assertEquals(form.status, 415);
  assertEquals(form.body.error, "json_required");
  const broken = await call(handler, req("{nope"));
  assertEquals(broken.status, 400);
  assertEquals(broken.body.error, "invalid_json");
  const array = await call(handler, req("[]"));
  assertEquals(array.status, 400);
  const extra = await call(handler, req({ action: "whoami", input: {}, sql: "select 1" }));
  assertEquals(extra.status, 400);
  assertEquals(extra.body.error, "invalid_input");
});

// ---------------------------------------------------------------- discovery + scopes

Deno.test("hermes: describe and tools/list only show tools within the key's scopes", async () => {
  const { handler } = setup();
  assertEquals(tools.length, 41);
  const writer = (await call(handler, act("describe"))).body.data;
  assertEquals(writer.agent.scopes, WRITER_SCOPES);
  const names: string[] = writer.tools.map((t: { name: string }) => t.name);
  assertEquals(names.length, 20);
  for (const hidden of ["publish_catalog", "review_content", "delete_episode", "grant_premium", "preview_video"]) {
    assert(!names.includes(hidden), hidden + " must be hidden from a writer");
  }
  for (const shown of ["whoami", "create_episode", "request_upload", "list_media_jobs", "check_app_code"]) {
    assert(names.includes(shown), shown + " missing");
  }
  // Discovery never exposes the internal scope or run function.
  assertEquals(Object.keys(writer.tools[0]).sort(), ["annotations", "description", "inputSchema", "name"]);

  const listed = (await call(handler, rpc("tools/list"))).body.result.tools.map((t: { name: string }) => t.name);
  assertEquals(listed, names);
  const full = (await call(handler, rpc("tools/list", undefined, 2, FULL))).body.result.tools;
  assertEquals(full.length, 41);
  // GET is a describe shortcut.
  const get = await call(
    handler,
    new Request("https://fn/functions/v1/hermes", { headers: { authorization: "Bearer " + WRITER } }),
  );
  assertEquals(get.body.data.tools.length, 20);
});

Deno.test("hermes: tool outside the key's scope -> forbidden, nothing touched", async () => {
  const { handler, work } = setup();
  const json = await call(handler, act("publish_catalog"));
  assertEquals(json.status, 403);
  assertEquals(json.body, { error: "forbidden", detail: "Requires catalog.publish" });
  const review = await call(handler, act("review_content", { kind: "episode", ids: ["ep-1"], status: "published" }));
  assertEquals(review.status, 403);
  const mcp = await call(
    handler,
    rpc("tools/call", { name: "delete_episode", arguments: { id: "e", confirm_id: "e" } }),
  );
  assertEquals(mcp.status, 200);
  assertEquals(toolResult(mcp.body), {
    isError: true,
    data: { error: "forbidden", detail: "Requires content.delete" },
  });
  assertEquals(work().length, 0);
  assertEquals((await call(handler, act("no_such_tool"))).status, 404);
});

// ---------------------------------------------------------------- input validation

Deno.test("hermes: input validation rejects unknown, oversized, wrong-typed and malformed fields", async () => {
  const { handler, work } = setup();
  const ep = { id: "ep-9", series_id: "s1", episode_number: 3, title: "भाग" };
  const cases: [unknown, string][] = [
    [{ ...ep, status: "published" }, "Unknown field status"],
    [{ ...ep, media_path: "v/x/y/master.m3u8" }, "Unknown field media_path"],
    [{ ...ep, source: "admin" }, "Unknown field source"],
    [{ ...ep, title: "x".repeat(257) }, "Invalid title"],
    [{ ...ep, summary: "x".repeat(5001) }, "Invalid summary"],
    [{ ...ep, title: "   " }, "Invalid title"],
    [{ ...ep, title: "a\0b" }, "Invalid title"],
    [{ ...ep, episode_number: "3" }, "Invalid episode_number"],
    [{ ...ep, episode_number: 1.5 }, "Invalid episode_number"],
    [{ ...ep, episode_number: 0 }, "Invalid episode_number"],
    [{ ...ep, featured: "yes" }, "Invalid featured"],
    [{ ...ep, id: "../etc" }, "Invalid id"],
    [{ ...ep, access: "vip" }, "Invalid access"],
    [{ ...ep, poster_url: "http://insecure.example/p.jpg" }, "Invalid poster_url (uri)"],
    [{ ...ep, poster_url: "https://user:pw@example.com/p.jpg" }, "Invalid poster_url (uri)"],
    [{ ...ep, publish_at: "2026-02-30T10:00:00Z" }, "Invalid publish_at (date-time)"],
    [{ ...ep, publish_at: "2026-12-05 10:00" }, "Invalid publish_at (date-time)"],
    [{ ...ep, todays_pick_date: "2026-12-05T00:00:00Z" }, "Invalid todays_pick_date (date)"],
    [{ ...ep, app_code: "X100" }, "Invalid app_code"],
    [{ ...ep, tags: Array(41).fill("t") }, "Invalid tags"],
    [{ id: "ep-9", title: "x" }, "Missing series_id"],
    ["not an object", "Expected an object"],
    [[ep], "Expected an object"],
  ];
  for (const [input, detail] of cases) {
    const { status, body } = await call(handler, act("create_episode", input));
    assertEquals(status, 400, detail);
    assertEquals(body, { error: "invalid_input", detail }, detail);
  }
  const dup = await call(
    handler,
    act("review_content", { kind: "episode", ids: ["a", "a"], status: "rejected" }, FULL),
  );
  assertEquals(dup.status, 400);
  assertEquals(work().length, 0);
  // Validation errors through MCP are tool errors, not protocol errors.
  const mcp = await call(
    handler,
    rpc("tools/call", { name: "create_episode", arguments: { ...ep, episode_number: "3" } }),
  );
  assertEquals(toolResult(mcp.body), {
    isError: true,
    data: { error: "invalid_input", detail: "Invalid episode_number" },
  });
});

// ---------------------------------------------------------------- MCP transport

Deno.test("hermes MCP: initialize negotiates protocol, ping, notifications, unknown method", async () => {
  const { handler } = setup();
  const init = await call(handler, rpc("initialize", { protocolVersion: "2025-06-18", capabilities: {} }, "a"));
  assertEquals(init.status, 200);
  assertEquals(init.body.id, "a");
  assertEquals(init.body.result.protocolVersion, "2025-06-18");
  assertEquals(init.body.result.serverInfo.name, "kahani");
  assertEquals(init.body.result.capabilities, { tools: {} });
  const future = await call(handler, rpc("initialize", { protocolVersion: "1999-01-01" }));
  assertEquals(future.body.result.protocolVersion, "2025-11-25");

  assertEquals((await call(handler, rpc("ping", undefined, 7))).body, { jsonrpc: "2.0", id: 7, result: {} });

  const note = await handler(notify("notifications/initialized"));
  assertEquals(note.status, 202);
  assertEquals(await note.text(), "");
  // A notification can never run a tool.
  const { handler: h2, work } = setup();
  const sneaky = await h2(notify("tools/call", { name: "create_episode", arguments: {} }));
  assertEquals(sneaky.status, 202);
  assertEquals(work().length, 0);

  const unknown = (await call(handler, rpc("resources/list"))).body;
  assertEquals(unknown.error, { code: -32601, message: "Method not found" });
  const badVersion = (await call(handler, req({ jsonrpc: "1.0", id: 1, method: "ping" }))).body;
  assertEquals(badVersion.error.code, -32600);
  const badId = (await call(handler, req({ jsonrpc: "2.0", id: { x: 1 }, method: "ping" }))).body;
  assertEquals(badId, { jsonrpc: "2.0", id: { x: 1 }, error: { code: -32600, message: "Invalid request" } });
  const noTool = (await call(handler, rpc("tools/call", { name: "nope" }))).body;
  assertEquals(noTool.error, { code: -32602, message: "Unknown tool" });
  const noName = (await call(handler, rpc("tools/call", {}))).body;
  assertEquals(noName.error.code, -32602);
});

Deno.test("hermes MCP: tools/call returns JSON text content", async () => {
  const { handler } = setup((c) => c.path === "/rest/v1/genres" ? [{ id: "love" }, { id: "news" }] : undefined);
  const res = await call(handler, rpc("tools/call", { name: "list_genres", arguments: { limit: 1 } }));
  assertEquals(toolResult(res.body), { isError: false, data: { items: [{ id: "love" }], next_offset: 1 } });
  // Omitted arguments mean {}.
  const whoami = await call(handler, rpc("tools/call", { name: "whoami" }));
  assertEquals(toolResult(whoami.body).data.scopes, WRITER_SCOPES);
});

// ---------------------------------------------------------------- error mapping

Deno.test("hermes: upstream errors are mapped without leaking database details", async () => {
  const cases: [Response, number, string][] = [
    [pgError(409, "23505"), 409, "duplicate"],
    [pgError(409, "23503"), 409, "reference_conflict"],
    [pgError(400, "23514"), 400, "invalid_input"],
    [pgError(400, "22P02"), 400, "invalid_input"],
    [pgError(404, "PGRST202"), 503, "schema_update_required"],
    [pgError(400, "42703"), 503, "schema_update_required"],
    [pgError(409, "40001"), 409, "conflict"],
    [new Response("<html>gateway exploded at 10.0.0.7</html>", { status: 502 }), 503, "backend_unavailable"],
    [pgError(500, "XX000"), 503, "backend_unavailable"],
  ];
  for (const [upstream, status, error] of cases) {
    const { handler } = setup((c) => c.path === "/rest/v1/rpc/admin_analytics" ? upstream.clone() : undefined);
    const res = await call(handler, act("analytics", {}, FULL));
    assertEquals([res.status, res.body.error], [status, error], error);
    const text = JSON.stringify(res.body);
    for (const leak of ["episodes_pkey", "secret-row", "10.0.0.7", "private detail"]) {
      assert(!text.includes(leak), `${error} leaked ${leak}: ${text}`);
    }
    const mcp = await call(handler, rpc("tools/call", { name: "analytics", arguments: {} }, 1, FULL));
    assertEquals(toolResult(mcp.body).data.error, error);
    assert(!JSON.stringify(mcp.body).includes("episodes_pkey"));
  }
  // 22023 is raised by our own RPCs with a safe, human message; it is kept but capped.
  const { handler } = setup((c) =>
    c.path === "/rest/v1/rpc/admin_review" ? pgError(400, "22023", "list changed, " + "x".repeat(300)) : undefined
  );
  const res = await call(handler, act("review_content", { kind: "short", ids: ["s"], status: "rejected" }, FULL));
  assertEquals(res.status, 400);
  assertEquals(res.body.error, "invalid_input");
  assert(res.body.detail.startsWith("list changed") && res.body.detail.length === 160);
  // An authorization lookup failure is a 503 to retry, not a bad key.
  const broken = createHermesHandler({
    rest: fakeRest(() => new Response("boom", { status: 500 })).rest,
    env: envOf({}),
  });
  const res503 = await call(broken, act("whoami"));
  assertEquals([res503.status, res503.body.error], [503, "backend_unavailable"]);
});

// ---------------------------------------------------------------- admin.ts

Deno.test("hermes admin: whoami, dashboard counts and analytics", async () => {
  const counts: Record<string, string> = { series: "12", episodes: "48", shorts: "9" };
  const { handler, work } = setup((c) => {
    if (c.method === "HEAD") {
      return new Response(null, { headers: { "content-range": "*/" + (counts[c.path.slice(9)] ?? "0") } });
    }
    if (c.path === "/rest/v1/rpc/admin_analytics") return { days: (c.body as { p_days: number }).p_days };
    return [];
  });
  const me = (await call(handler, act("whoami"))).body.data;
  assertEquals(me.id, "11111111-0000-0000-0000-000000000001");
  const dash = (await call(handler, act("dashboard"))).body.data;
  assertEquals([dash.series, dash.published_episodes, dash.shorts, dash.todays_pick], [12, 48, 9, null]);
  // Today's pick is chosen in India time (UTC+5:30).
  assert(work().some((c) => c.path === "/rest/v1/episodes" && c.query.includes("todays_pick_date=eq.2026-12-05")));
  assertEquals((await call(handler, act("analytics", {}, FULL))).body.data, { days: 30 });
  assertEquals((await call(handler, act("analytics", { days: 7 }, FULL))).body.data, { days: 7 });
  assertEquals((await call(handler, act("analytics", { days: 121 }, FULL))).status, 400);
  assertEquals((await call(handler, act("analytics", {}, WRITER))).status, 403);
});

Deno.test("hermes admin: find_users, premium gifts need a matching confirmation", async () => {
  const { handler, work } = setup((c) => {
    if (c.path === "/rest/v1/profiles") return [{ id: USER }];
    if (c.path === "/rest/v1/rpc/hermes_set_premium") return { ok: true };
    return [];
  });
  await call(handler, act("find_users", { query: "+91 98111-12222" }, FULL));
  assertEquals(work()[0].query, "?select=id,phone,created_at&phone=like.*919811112222&limit=20");
  await call(handler, act("find_users", { query: USER }, FULL));
  assert(work()[1].query.includes("id=eq." + USER));
  assertEquals((await call(handler, act("find_users", { query: "12345" }, FULL))).status, 400);

  const until = "2027-01-01T00:00:00+05:30";
  const wrong = await call(handler, act("grant_premium", { user_id: USER, confirm_user_id: JOB, until }, FULL));
  assertEquals(wrong.status, 400);
  assertEquals(wrong.body.detail, "confirm_user_id must match user_id");
  assertEquals(work().length, 2);
  await call(handler, act("grant_premium", { user_id: USER, confirm_user_id: USER, until }, FULL));
  await call(handler, act("revoke_premium", { user_id: USER, confirm_user_id: USER }, FULL));
  const gifts = work().filter((c) => c.path === "/rest/v1/rpc/hermes_set_premium").map((c) => c.body);
  assertEquals(gifts, [{ p_user: USER, p_until: until }, { p_user: USER, p_until: null }]);
});

Deno.test("hermes admin: add_editor goes through the staff-only RPC", async () => {
  const { handler, work } = setup((c) =>
    c.path === "/rest/v1/rpc/hermes_add_editor"
      ? pgError(400, "22023", "editors need an account with a confirmed e-mail address")
      : undefined
  );
  const res = await call(handler, act("add_editor", { user_id: USER, confirm_user_id: USER }, FULL));
  assertEquals([res.status, res.body.error], [400, "invalid_input"]);
  assertEquals(res.body.detail, "editors need an account with a confirmed e-mail address");
  // Never a direct insert into admins: the RPC checks the account first.
  assertEquals(work().map((c) => [c.method, c.path, c.body]), [
    ["POST", "/rest/v1/rpc/hermes_add_editor", { p_user: USER }],
  ]);
  const writer = await call(handler, act("add_editor", { user_id: USER, confirm_user_id: USER }));
  assertEquals(writer.status, 403);
});

Deno.test("hermes admin: remove_editor only targets editors", async () => {
  const { handler, work } = setup((c) => c.method === "DELETE" ? [] : undefined);
  const res = await call(handler, act("remove_editor", { user_id: USER, confirm_user_id: USER }, FULL));
  assertEquals(res.status, 409); // owner or missing row: nothing removed
  assertEquals(work()[0].method, "DELETE");
  assertEquals(work()[0].query, "?role=eq.editor&user_id=eq." + USER);
});

// ---------------------------------------------------------------- content.ts

Deno.test("hermes content: writer drafts start in review with source hermes", async () => {
  const { handler, work } = setup((c) => {
    if (c.path === "/rest/v1/episodes" && c.method === "GET") return []; // app code is free
    if (c.path === "/rest/v1/episodes" && c.method === "POST") return [{ ...(c.body as object), updated_at: "t" }];
    return [];
  });
  const input = { id: "ep-9", series_id: "s1", episode_number: 3, title: "भाग 3", app_code: "K048", part_label: "3" };
  const res = await call(handler, act("create_episode", input));
  assertEquals(res.status, 200);
  const insert = work().find((c) => c.method === "POST")!;
  assertEquals(insert.body, { ...input, source: "hermes", status: "pending_review", access: "free" });
  // K048 and K48 are the same code.
  assert(work()[0].query.includes("app_code=in.(K48,K048,K0048,K00048)"), work()[0].query);
  const early = await call(handler, act("create_episode", { ...input, id: "ep-1", episode_number: 1 }));
  assertEquals(early.body.data.access, "free");
  const noLabel = await call(handler, act("create_episode", { ...input, part_label: undefined }));
  assertEquals(noLabel.body.detail, "Include a part label with an app code");
});

Deno.test("hermes content: taken app code -> code_taken; insert conflict -> duplicate", async () => {
  const { handler } = setup((c) => {
    if (c.path === "/rest/v1/episodes" && c.method === "GET") return [{ id: "other", app_code: "K48" }];
    return [];
  });
  const input = { id: "ep-9", series_id: "s1", episode_number: 3, title: "t", app_code: "K048", part_label: "3" };
  assertEquals((await call(handler, act("create_episode", input))).body, { error: "code_taken" });
  const { handler: h2 } = setup((c) => c.method === "POST" ? pgError(409, "23505") : []);
  const dup = await call(h2, act("create_short", { id: "sh-1", series_id: "s1", title: "t" }));
  assertEquals([dup.status, dup.body.error], [409, "duplicate"]);
});

Deno.test("hermes content: writer updates are limited to pending drafts and stale versions", async () => {
  const before = { id: "ep-9", status: "pending_review", updated_at: "2026-12-05T10:00:00+00:00" };
  const { handler, work } = setup((c) => {
    if (c.method === "GET") return [before];
    if (c.method === "PATCH") return [{ ...before, ...(c.body as object) }];
    return [];
  });
  const res = await call(handler, act("update_episode", { id: "ep-9", summary: "new" }));
  assertEquals(res.status, 200);
  const [read, patch] = work();
  assertEquals(read.query, "?select=*&id=eq.ep-9&status=eq.pending_review");
  assertEquals(patch.query, "?id=eq.ep-9&status=eq.pending_review&updated_at=eq.2026-12-05T10:00:00+00:00");
  assertEquals(patch.body, { summary: "new" });
  // A reviewer can edit live content, still guarded by version.
  await call(
    handler,
    act("update_episode", { id: "ep-9", title: "x", expected_updated_at: "2026-12-05T11:00:00Z" }, FULL),
  );
  assertEquals(work()[3].query, "?id=eq.ep-9&updated_at=eq.2026-12-05T11:00:00Z");
  assertEquals((await call(handler, act("update_episode", { id: "ep-9" }))).body.detail, "Provide fields to update");

  const { handler: stale } = setup((c) => c.method === "GET" ? [before] : []);
  const lost = await call(stale, act("update_episode", { id: "ep-9", summary: "x" }));
  assertEquals([lost.status, lost.body.error], [409, "conflict"]);
  const { handler: live } = setup(() => []);
  assertEquals((await call(live, act("update_episode", { id: "ep-9", summary: "x" }))).body.error, "not_found");
});

Deno.test("hermes content: review, renumber, reorder and delete use the shared RPCs", async () => {
  const { handler, work } = setup((c) => {
    if (c.path.startsWith("/rest/v1/rpc/")) return 2;
    if (c.method === "DELETE") return [{ id: "s1" }];
    return [];
  });
  await call(handler, act("review_content", { kind: "episode", ids: ["a", "b"], status: "published" }, FULL));
  await call(handler, act("renumber_episodes", { series_id: "s1", ids: ["b", "a"] }, FULL));
  await call(handler, act("reorder_genres", { ids: ["news", "love"] }, FULL));
  assertEquals(work().map((c) => [c.path, c.body]), [
    ["/rest/v1/rpc/admin_review", { p_kind: "episode", p_ids: ["a", "b"], p_status: "published" }],
    ["/rest/v1/rpc/admin_reorder", { p_ids: ["b", "a"], p_series_id: "s1" }],
    ["/rest/v1/rpc/admin_reorder", { p_ids: ["news", "love"], p_series_id: null }],
  ]);
  const wrong = await call(handler, act("delete_series", { id: "s1", confirm_id: "s2" }, FULL));
  assertEquals(wrong.body.detail, "confirm_id must match id");
  assertEquals(work().length, 3);
  const ok = await call(handler, act("delete_series", { id: "s1", confirm_id: "s1" }, FULL));
  assertEquals(ok.body.data, { deleted: "s1" });
  assertEquals([work()[3].method, work()[3].query], ["DELETE", "?id=eq.s1"]);
});

Deno.test("hermes content: list search is escaped and paginated; check_app_code suggests", async () => {
  const { handler, work } = setup((c) => {
    if (c.path === "/rest/v1/series") return [{ id: "a" }, { id: "b" }, { id: "c" }];
    if (c.path === "/rest/v1/episodes") return [{ app_code: "K100" }, { app_code: "K0101" }, { app_code: "K250" }];
    return [];
  });
  const page = await call(handler, act("list_series", { search: "dil_ka", genre: "love", limit: 2, offset: 4 }));
  assertEquals(page.body.data, { items: [{ id: "a" }, { id: "b" }], next_offset: 6 });
  assertEquals(
    work()[0].query,
    "?select=*&order=sort_order,id&genre=eq.love&or=(title.ilike.*dil\\_ka*,title_en.ilike.*dil\\_ka*,id.ilike.*dil\\_ka*)&limit=3&offset=4",
  );
  assertEquals(
    (await call(handler, act("list_series", { search: "a),id.eq.(x" }))).body.detail,
    "Use a plain search term",
  );
  assertEquals((await call(handler, act("check_app_code"))).body.data, { suggestion: "K251" });
});

// ---------------------------------------------------------------- media.ts

Deno.test("hermes media: writer video upload needs a pending draft and records the agent", async () => {
  let status = "pending_review";
  const { handler, work } = setup((c) => {
    if (c.path === "/rest/v1/episodes") return [{ id: "ep-9", status }];
    if (c.path === "/rest/v1/media_jobs" && c.method === "GET") return [];
    if (c.path === "/rest/v1/media_jobs" && c.method === "POST") return [{ id: JOB }];
    return [];
  });
  const input = { purpose: "video", kind: "episode", id: "ep-9", ext: "mp4" };
  const res = await call(handler, act("request_upload", input));
  assertEquals(res.status, 200);
  assertEquals(res.body.data.job_id, JOB);
  assert(res.body.data.upload_url.startsWith("https://acc.r2.cloudflarestorage.com/kahani-media/incoming/"));
  const job = work().find((c) => c.path === "/rest/v1/media_jobs" && c.method === "POST")!.body as Record<
    string,
    unknown
  >;
  assertEquals(
    [job.kind, job.target_id, job.status, job.agent_id, job.draft_only, job.created_by],
    ["episode", "ep-9", "uploading", "11111111-0000-0000-0000-000000000001", true, null],
  );
  assert(String(job.incoming_key).startsWith("incoming/") && String(job.incoming_key).endsWith(".mp4"));

  status = "published";
  const live = await call(handler, act("request_upload", input));
  assertEquals([live.status, live.body.error], [403, "draft_required"]);
  // A reviewer key may replace a live video; its job is not draft-only.
  const reviewer = await call(handler, act("request_upload", input, FULL));
  assertEquals(reviewer.status, 200);
  assertEquals((work().filter((c) => c.method === "POST").at(-1)!.body as { draft_only: boolean }).draft_only, false);

  const bad = await call(handler, act("request_upload", { ...input, kind: "series" }));
  assertEquals(bad.body.detail, "Only episodes and shorts can take videos");
  assertEquals((await call(handler, act("request_upload", { ...input, ext: "exe" }))).status, 400);
});

Deno.test("hermes media: one active job per target, including an open upload", async () => {
  const { handler, work } = setup((c) => {
    if (c.path === "/rest/v1/shorts") return [{ status: "pending_review" }];
    if (c.path === "/rest/v1/media_jobs") return [{ id: JOB }];
    return [];
  });
  const res = await call(handler, act("request_upload", { purpose: "video", kind: "short", id: "sh", ext: "mov" }));
  assertEquals([res.status, res.body.error], [409, "job_in_progress"]);
  // 'uploading' counts until the longest signed URL (6 h) has expired.
  assertEquals(
    work().find((c) => c.path === "/rest/v1/media_jobs")!.query,
    '?select=id&kind=eq.short&target_id=eq.sh&or=(status.in.(queued,processing),and(status.eq.uploading,created_at.gt."2026-12-05T06:00:00Z"))&limit=1',
  );
});

Deno.test("hermes media: open uploads per key are capped and agent URLs expire in 2 hours", async () => {
  let mine: { status: string }[] = [];
  const { handler, work } = setup((c) => {
    if (c.path === "/rest/v1/episodes") return [{ status: "pending_review" }];
    if (c.path === "/rest/v1/media_jobs" && c.method === "GET") return c.query.includes("agent_id=") ? mine : [];
    if (c.path === "/rest/v1/media_jobs" && c.method === "POST") return [{ id: JOB }];
    return [];
  });
  const input = { purpose: "video", kind: "episode", id: "ep-9", ext: "mp4" };
  const ok = await call(handler, act("request_upload", input));
  assertEquals([ok.status, ok.body.data.expires_in], [200, 7200]);
  assertEquals(new URL(ok.body.data.upload_url).searchParams.get("X-Amz-Expires"), "7200");
  assertEquals(
    work().filter((c) => c.query.includes("agent_id="))[0].query,
    '?select=status&agent_id=eq.11111111-0000-0000-0000-000000000001&or=(status.in.(queued,processing),and(status.eq.uploading,created_at.gt."2026-12-05T10:00:00Z"))&limit=25',
  );
  mine = Array(5).fill({ status: "uploading" });
  const busy = await call(handler, act("request_upload", input));
  assertEquals([busy.status, busy.body.error], [429, "too_many_uploads"]);
  mine = Array(25).fill({ status: "queued" });
  assertEquals((await call(handler, act("request_upload", input))).status, 429);
  mine = [...Array(4).fill({ status: "uploading" }), ...Array(20).fill({ status: "queued" })];
  assertEquals((await call(handler, act("request_upload", input))).status, 200);
  assertEquals(work().filter((c) => c.method === "POST").length, 2);
});

Deno.test("hermes media: finish_upload checks ownership, the stored object and the draft", async () => {
  const row = {
    id: JOB,
    kind: "episode",
    target_id: "ep-9",
    status: "uploading",
    incoming_key: "incoming/x.mp4",
    draft_only: true,
  };
  const { handler, work, storage } = setup((c) => {
    if (c.path === "/rest/v1/media_jobs" && c.method === "GET") return [row];
    if (c.path === "/rest/v1/episodes") return [{ id: "ep-9" }];
    if (c.method === "PATCH") return [{ ...row, ...(c.body as object) }];
    return [];
  });
  const res = await call(handler, act("finish_upload", { job_id: JOB, status: "queued" }));
  assertEquals(res.body.data, { id: JOB, status: "queued" });
  assert(work()[0].query.includes(`id=eq.${JOB}&agent_id=eq.11111111-0000-0000-0000-000000000001`));
  assertEquals(storage, [{ url: "https://acc.r2.cloudflarestorage.com/kahani-media/incoming/x.mp4", method: "HEAD" }]);
  const patch = work().find((c) => c.method === "PATCH")!;
  assert(patch.query.endsWith("&status=eq.uploading"));
  assertEquals(patch.body, { status: "queued" });

  // Another agent's job is invisible.
  const { handler: other } = setup(() => []);
  assertEquals((await call(other, act("finish_upload", { job_id: JOB, status: "queued" }))).status, 404);
  // A finished job answers idempotently.
  const { handler: done } = setup((c) => c.path === "/rest/v1/media_jobs" ? [{ ...row, status: "done" }] : []);
  assertEquals((await call(done, act("finish_upload", { job_id: JOB, status: "queued" }))).body.data.status, "done");
  assertEquals((await call(done, act("finish_upload", { job_id: JOB, status: "cancelled" }))).status, 409);
});

Deno.test("hermes media: an oversized upload is deleted and its job cancelled; cancel frees storage", async () => {
  const row = { id: JOB, kind: "short", target_id: "sh", status: "uploading", incoming_key: "incoming/big.mp4" };
  const route = (c: Call) => {
    if (c.path === "/rest/v1/media_jobs" && c.method === "GET") return [row];
    if (c.method === "PATCH") return [{ ...row, ...(c.body as object) }];
    return [];
  };
  // 1024-byte object from the fake storage; limit it to 0.0005 MB.
  const { handler, work, storage } = setup(route, { HERMES_MAX_UPLOAD_MB: "0.0005" });
  const res = await call(handler, act("finish_upload", { job_id: JOB, status: "queued" }));
  assertEquals([res.status, res.body.error], [413, "upload_too_large"]);
  assertEquals(storage.map((s) => s.method), ["HEAD", "DELETE"]);
  assertEquals(storage[1].url, "https://acc.r2.cloudflarestorage.com/kahani-media/incoming/big.mp4");
  const patches = work().filter((c) => c.method === "PATCH");
  assertEquals(patches.map((c) => (c.body as { status: string }).status), ["cancelled"]);
  assert(patches[0].query.endsWith("&status=eq.uploading"));

  // Within the limit (default 2 GB) the job is queued and nothing is deleted.
  const normal = setup(route);
  assertEquals((await call(normal.handler, act("finish_upload", { job_id: JOB, status: "queued" }))).status, 200);
  assertEquals(normal.storage.map((s) => s.method), ["HEAD"]);

  const cancel = setup(route);
  const c = await call(cancel.handler, act("finish_upload", { job_id: JOB, status: "cancelled" }));
  assertEquals(c.body.data.status, "cancelled");
  assertEquals(cancel.storage.map((s) => s.method), ["DELETE"]);
});

Deno.test("hermes media: preview_video signs a short-lived watermarked token", async () => {
  const { handler } = setup((c) =>
    c.path === "/rest/v1/episodes" ? [{ media_path: "v/ep-9/a1b2/master.m3u8", video_url: "" }] : []
  );
  const res = await call(handler, act("preview_video", { id: "ep-9", kind: "episode" }, FULL));
  const data = res.body.data;
  assertEquals([data.protected, data.watermark, data.expires_at], [true, true, "2026-12-05T12:15:00.000Z"]);
  const url = new URL(data.url);
  assertEquals(url.origin + url.pathname, "https://media.kahani.app/v/ep-9/a1b2/master.m3u8");
  const token = await verifyToken(
    MEDIA_SECRET,
    url.searchParams.get("t")!,
    url.pathname.slice(1),
    NOW.getTime() / 1000,
  );
  assert(token, "token must verify");
  assertEquals((await call(handler, act("preview_video", { id: "ep-9", kind: "episode" }))).status, 403);
  // A row whose media path points at another item is refused.
  const { handler: odd } = setup((c) =>
    c.path === "/rest/v1/episodes" ? [{ media_path: "v/other/a1b2/master.m3u8", video_url: "" }] : []
  );
  assertEquals(
    (await call(odd, act("preview_video", { id: "ep-9", kind: "episode" }, FULL))).body.error,
    "invalid_media_path",
  );
});

Deno.test("hermes media: list_media_jobs filters by target and kind", async () => {
  const { handler, work } = setup(() => []);
  await call(handler, act("list_media_jobs", { target_id: "ep-9", kind: "episode", limit: 5 }));
  assertEquals(
    work()[0].query,
    "?select=id,kind,target_id,status,progress,attempts,error,created_at,updated_at,finished_at&order=created_at.desc,id&target_id=eq.ep-9&kind=eq.episode&limit=6&offset=0",
  );
});

Deno.test("hermes content: free launch accepts only free episodes of non-exclusive series", async () => {
  const exclusive: Record<string, boolean> = { s1: false, s2: false, vip: true };
  const route: Route = (c) => {
    if (c.path === "/rest/v1/series" && c.method === "GET") {
      const id = /id=eq\.([^&]+)/.exec(c.query)?.[1] ?? "";
      return id in exclusive ? [{ exclusive: exclusive[id] }] : [];
    }
    if (c.path === "/rest/v1/episodes" && c.method === "GET") {
      return [{ id: "ep-9", series_id: "s1", status: "published", access: "ad", updated_at: "t" }];
    }
    if (c.path === "/rest/v1/shorts" && c.method === "GET") {
      return [{ id: "sh-9", series_id: "s1", status: "pending_review", updated_at: "t" }];
    }
    if (c.method === "POST") return [{ ...(c.body as object), updated_at: "t" }];
    if (c.method === "PATCH") return [{ id: "ep-9", ...(c.body as object) }];
    return [];
  };
  const { handler, work } = setup(route);
  const input = { id: "ep-9", series_id: "s1", episode_number: 4, title: "भाग 4" };
  for (const access of ["ad", "premium"]) {
    const bad = await call(handler, act("create_episode", { ...input, access }));
    assertEquals([bad.status, bad.body.error], [400, "invalid_input"]);
    assert(String(bad.body.detail).includes("only free episodes"), bad.body.detail);
  }
  const vip = await call(handler, act("create_episode", { ...input, series_id: "vip" }));
  assertEquals([vip.status, vip.body.error], [400, "invalid_input"]);
  assert(String(vip.body.detail).includes("exclusive"), vip.body.detail);
  const vipShort = await call(handler, act("create_short", { id: "sh-9", series_id: "vip", title: "x" }));
  assertEquals(vipShort.status, 400);
  // The PREMIUM_PARTS_ALLOWED switch no longer opens anything.
  const { handler: old } = setup(route, { PREMIUM_PARTS_ALLOWED: "true" });
  assertEquals((await call(old, act("create_episode", { ...input, series_id: "vip", access: "premium" }))).status, 400);
  assertEquals(work().filter((c) => c.method === "POST").length, 0);
  assertEquals((await call(handler, act("create_episode", { ...input, access: "free" }))).status, 200);

  // Updates: a published part cannot become restricted or move into an exclusive series, ...
  const toAd = await call(handler, act("update_episode", { id: "ep-9", access: "ad" }, FULL));
  assertEquals([toAd.status, toAd.body.error], [400, "invalid_input"]);
  assertEquals((await call(handler, act("update_episode", { id: "ep-9", series_id: "vip" }, FULL))).status, 400);
  assertEquals((await call(handler, act("update_short", { id: "sh-9", series_id: "vip" }))).status, 400);
  assertEquals(work().filter((c) => c.method === "PATCH").length, 0);
  // ... an older restricted row can still be fixed or set to free, and moved to a normal series.
  assertEquals((await call(handler, act("update_episode", { id: "ep-9", summary: "x" }, FULL))).status, 200);
  assertEquals((await call(handler, act("update_episode", { id: "ep-9", access: "free" }, FULL))).status, 200);
  assertEquals((await call(handler, act("update_episode", { id: "ep-9", series_id: "s2" }, FULL))).status, 200);

  // A short cannot be created on, or moved onto, a restricted episode (ep-9 is "ad").
  const shortToAd = await call(handler, act("update_short", { id: "sh-9", episode_id: "ep-9" }, FULL));
  assertEquals([shortToAd.status, shortToAd.body.error], [400, "invalid_input"]);
  assert(String(shortToAd.body.detail).includes("free episode"), shortToAd.body.detail);
  const newShortOnAd = await call(
    handler,
    act("create_short", { id: "sh-10", series_id: "s1", episode_id: "ep-9", title: "x" }),
  );
  assertEquals(newShortOnAd.status, 400);

  // Series cannot be made exclusive.
  for (const name of ["create_series", "update_series"]) {
    const res = await call(handler, act(name, { id: "s3", title: "x", genre: "g", exclusive: true }, FULL));
    assertEquals([res.status, res.body.error], [400, "invalid_input"]);
  }
  assertEquals(
    (await call(handler, act("create_series", { id: "s3", title: "x", genre: "g", exclusive: false }, FULL)))
      .status,
    200,
  );
});
