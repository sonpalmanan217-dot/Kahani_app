import { assert, assertEquals } from "./assert.ts";
import { createUploadHandler } from "../r2-upload-url/handler.ts";
import { envOf, fakeRest, SERVICE_KEY } from "./fakes.ts";

const NOW = new Date("2026-12-05T12:00:00Z");

function setup(env: Record<string, string> = {}) {
  const { rest, calls } = fakeRest((c) => {
    if (c.path === "/rest/v1/episodes" && c.method === "GET") {
      return c.query.includes("id=eq.ep-1") ? [{ id: "ep-1" }] : [];
    }
    if (c.path === "/rest/v1/media_jobs") return [{ id: "job-1", ...(c.body as object) }];
    return [];
  });
  const handler = createUploadHandler({
    rest,
    env: envOf({
      SUPABASE_SERVICE_ROLE_KEY: SERVICE_KEY,
      R2_ACCOUNT_ID: "acc",
      R2_ACCESS_KEY_ID: "AK",
      R2_SECRET_ACCESS_KEY: "SK",
      MEDIA_BASE_URL: "https://media.kahani.app",
      ...env,
    }),
    now: () => NOW,
    uuid: () => "0d8f0000-1111-2222-3333-444455556666",
  });
  return { handler, calls };
}
const post = (body: unknown, auth = "Bearer jwt-admin") =>
  new Request("https://fn/r2-upload-url", {
    method: "POST",
    headers: { authorization: auth },
    body: JSON.stringify(body),
  });

Deno.test("r2-upload-url: video -> presigned PUT to incoming/ + media job", async () => {
  const { handler, calls } = setup();
  const res = await handler(post({ purpose: "video", kind: "episode", target_id: "ep-1" }));
  assertEquals(res.status, 200);
  const j = await res.json();
  assertEquals(j.key, "incoming/0d8f0000-1111-2222-3333-444455556666.mp4");
  assertEquals(j.job_id, "job-1");
  const u = new URL(j.upload_url);
  assertEquals(
    u.origin + u.pathname,
    "https://acc.r2.cloudflarestorage.com/kahani-media/incoming/0d8f0000-1111-2222-3333-444455556666.mp4",
  );
  assertEquals(u.searchParams.get("X-Amz-Credential"), "AK/20261205/auto/s3/aws4_request");
  assertEquals(u.searchParams.get("X-Amz-Expires"), String(6 * 3600));
  assert(/^[0-9a-f]{64}$/.test(u.searchParams.get("X-Amz-Signature")!));
  const job = calls.find((c) => c.path === "/rest/v1/media_jobs")!.body as Record<string, unknown>;
  assertEquals(job, {
    kind: "episode",
    target_id: "ep-1",
    incoming_key: j.key,
    status: "uploading",
    created_by: "00000000-0000-0000-0000-000000000002",
  });
});

Deno.test("r2-upload-url: poster key has hash and public URL", async () => {
  const { handler } = setup();
  const j = await (await handler(
    post({ purpose: "poster", kind: "series", target_id: "s1", ext: "webp", hash: "abcdef0123456789ff" }),
  )).json();
  assertEquals(j.key, "p/series/s1/abcdef0123456789.webp");
  assertEquals(j.public_url, "https://media.kahani.app/p/series/s1/abcdef0123456789.webp");
  const r = await (await handler(post({ purpose: "poster", kind: "genre", target_id: "news", ext: "jpeg" }))).json();
  assert(/^p\/genre\/news\/[0-9a-f]{16}\.jpg$/.test(r.key), r.key);
});

Deno.test("r2-upload-url: poster variant shares the poster's hash name", async () => {
  const { handler } = setup();
  const base = { purpose: "poster", kind: "episode", target_id: "ep-1", ext: "webp", hash: "abcdef0123456789ff" };
  for (const variant of ["w240", "w720"]) {
    const res = await handler(post({ ...base, variant }));
    assertEquals(res.status, 200);
    const j = await res.json();
    assertEquals(j.key, `p/episode/ep-1/abcdef0123456789_${variant}.webp`);
    assertEquals(j.public_url, `https://media.kahani.app/p/episode/ep-1/abcdef0123456789_${variant}.webp`);
  }
  // no variant (or null): the poster's own key, as before
  assertEquals(
    (await (await handler(post({ ...base, variant: null }))).json()).key,
    "p/episode/ep-1/abcdef0123456789.webp",
  );
});

Deno.test("r2-upload-url: refuses a bad poster variant", async () => {
  const { handler } = setup();
  const base = { purpose: "poster", kind: "episode", target_id: "ep-1", ext: "webp", hash: "abcdef0123456789" };
  const { hash: _h, ...noHash } = base;
  for (
    const body of [
      { ...noHash, variant: "w240" }, // no hash: a random name would not match the poster
      { ...base, hash: "not-hex!", variant: "w240" },
      { ...base, ext: "jpg", variant: "w240" },
      { ...base, variant: "w999" },
      { ...base, variant: 240 },
    ]
  ) {
    const res = await handler(post(body));
    assertEquals(res.status, 400, JSON.stringify(body));
    assertEquals((await res.json()).detail, "variant");
  }
});

Deno.test("r2-upload-url: refuses viewers, bad input, missing target, missing config", async () => {
  const { handler } = setup();
  assertEquals(
    (await handler(post({ purpose: "video", kind: "episode", target_id: "ep-1" }, "Bearer jwt-viewer"))).status,
    401,
  );
  assertEquals((await handler(post({ purpose: "video", kind: "episode", target_id: "ep-1", ext: "exe" }))).status, 400);
  assertEquals((await handler(post({ purpose: "video", kind: "series", target_id: "ep-1" }))).status, 400);
  assertEquals((await handler(post({ purpose: "video", kind: "episode", target_id: "../x" }))).status, 400);
  assertEquals((await handler(post({ purpose: "video", kind: "episode", target_id: "ep-404" }))).status, 404);
  assertEquals((await handler(post({ purpose: "zip", kind: "episode", target_id: "ep-1" }))).status, 400);
  const bare = setup({ R2_ACCESS_KEY_ID: "" });
  assertEquals((await bare.handler(post({ purpose: "poster", kind: "series", target_id: "s1" }))).status, 500);
  assertEquals(
    (await handler(post({ purpose: "video", kind: "episode", target_id: "ep-1" }, `Bearer ${SERVICE_KEY}`))).status,
    200,
  );
});
