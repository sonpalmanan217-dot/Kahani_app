#!/usr/bin/env node
// Local load test for the media Worker (no Cloudflare account needed).
//
//   npm run loadtest                       # seeds local R2, starts `wrangler dev`, runs, stops
//   npm run loadtest -- --users 500 --concurrency 100
//   npm run loadtest -- --url http://127.0.0.1:8787 --secret <dev secret>   # against a running `wrangler dev`
//                                                                          # (seed first with --seed-only)
// What it proves:
//   1. protected paths reject missing / forged / expired / wrong-scope tokens (403)
//   2. playlists are rewritten with the caller's token (segments + EXT-X-KEY)
//   3. segments are served from the edge cache keyed WITHOUT the token
//      (first viewer = MISS, every other viewer = HIT, whatever their token)
//   4. latency / throughput under concurrent "viewers", each with its own token
//
// Local `wrangler dev` numbers are a functional smoke test, not production
// capacity (production runs on Cloudflare's edge, see docs/SCALING.md).

import { spawn, execFileSync } from "node:child_process";
import { createHmac, randomBytes } from "node:crypto";
import { mkdtempSync, writeFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
const args = Object.fromEntries(
  process.argv.slice(2).reduce((acc, a, i, all) => {
    if (a.startsWith("--")) acc.push([a.slice(2), all[i + 1] && !all[i + 1].startsWith("--") ? all[i + 1] : "1"]);
    return acc;
  }, []),
);
const PORT = Number(args.port ?? 8799);
const USERS = Number(args.users ?? 200);
const CONC = Number(args.concurrency ?? 50);
const SEGMENTS = 5;
const SECRET = args.secret ?? `loadtest-${randomBytes(8).toString("hex")}`;
let BASE = args.url ?? `http://127.0.0.1:${PORT}`;
const EP = "loadtest-ep";
const VER = "lt1";

const b64u = (buf) => Buffer.from(buf).toString("base64url");
function sign(payload, secret = SECRET) {
  const body = b64u(JSON.stringify(payload));
  return `${body}.${b64u(createHmac("sha256", secret).update(body).digest())}`;
}
const now = () => Math.floor(Date.now() / 1000);
const token = (over = {}) =>
  sign({ s: `v/${EP}/${VER}/`, k: `k/${EP}/${VER}/`, u: "u", exp: now() + 4 * 3600, w: 0, ...over });

// ------------------------------------------------------------------ seed --
function seed() {
  const dir = mkdtempSync(join(tmpdir(), "kahani-lt-"));
  const files = {
    [`v/${EP}/${VER}/master.m3u8`]:
      "#EXTM3U\n#EXT-X-VERSION:6\n#EXT-X-STREAM-INF:BANDWIDTH=1980000,RESOLUTION=720x1280\n720p/index.m3u8\n",
    [`v/${EP}/${VER}/720p/index.m3u8`]:
      "#EXTM3U\n#EXT-X-VERSION:6\n#EXT-X-TARGETDURATION:4\n#EXT-X-MEDIA-SEQUENCE:1\n#EXT-X-PLAYLIST-TYPE:VOD\n" +
      `#EXT-X-KEY:METHOD=AES-128,URI="/k/${EP}/${VER}/key.bin",IV=0x00000000000000000000000000000001\n` +
      Array.from({ length: SEGMENTS }, (_, i) => `#EXTINF:4.000000,\nseg_${String(i + 1).padStart(5, "0")}.ts\n`).join("") +
      "#EXT-X-ENDLIST\n",
    [`k/${EP}/${VER}/key.bin`]: randomBytes(16),
    "catalog/v1.json": JSON.stringify({ version: 1, generated_at: new Date().toISOString(), series: [] }),
  };
  // ~900 KB per segment = 4 s at 1.8 Mbps
  for (let i = 1; i <= SEGMENTS; i++) files[`v/${EP}/${VER}/720p/seg_${String(i).padStart(5, "0")}.ts`] = randomBytes(900_000);
  for (const [key, data] of Object.entries(files)) {
    const f = join(dir, "obj");
    writeFileSync(f, data);
    execFileSync("npx", ["wrangler", "r2", "object", "put", `kahani-media/${key}`, "--file", f, "--local"], {
      cwd: ROOT,
      stdio: "ignore",
    });
  }
  rmSync(dir, { recursive: true, force: true });
  console.log(`seeded ${Object.keys(files).length} objects into local R2`);
}

async function startWorker() {
  const child = spawn(
    "npx",
    ["wrangler", "dev", "--port", String(PORT), "--ip", "127.0.0.1",
      "--var", `MEDIA_TOKEN_SECRET:${SECRET}`, "--var", `MEDIA_BASE_URL:${BASE}`, "--var", "ADMIN_ORIGIN:http://localhost:5173"],
    { cwd: ROOT, stdio: ["ignore", "pipe", "pipe"], detached: true },
  );
  let log = "";
  child.stdout.on("data", (d) => (log += d));
  child.stderr.on("data", (d) => (log += d));
  for (let i = 0; i < 120; i++) {
    try {
      const r = await fetch(`${BASE}/healthz`);
      if (r.ok) return child;
    } catch {}
    await new Promise((r) => setTimeout(r, 500));
  }
  process.kill(-child.pid);
  throw new Error(`wrangler dev did not start:\n${log.slice(-2000)}`);
}

// ---------------------------------------------------------------- checks --
let failures = 0;
function check(name, cond, extra = "") {
  console.log(`${cond ? "PASS" : "FAIL"}  ${name}${extra ? `  (${extra})` : ""}`);
  if (!cond) failures++;
}

async function securityChecks() {
  console.log("\n== token & routing checks ==");
  const seg = `/v/${EP}/${VER}/720p/seg_00001.ts`;
  const good = token();
  const forged = good.slice(0, -2) + (good.endsWith("AA") ? "BB" : "AA");
  const cases = [
    ["no token -> 403", seg, 403],
    ["forged signature -> 403", `${seg}?t=${forged}`, 403],
    ["wrong secret -> 403", `${seg}?t=${sign({ s: `v/${EP}/${VER}/`, k: `k/${EP}/${VER}/`, u: "x", exp: now() + 60 }, "nope")}`, 403],
    ["expired -> 403", `${seg}?t=${token({ exp: now() - 1 })}`, 403],
    ["other episode's token -> 403", `${seg}?t=${token({ s: "v/other/lt1/", k: "k/other/lt1/" })}`, 403],
    ["key without token -> 403", `/k/${EP}/${VER}/key.bin`, 403],
    ["incoming/ never served -> 404", "/incoming/x.mp4", 404],
  ];
  for (const [name, path, want] of cases) {
    const r = await fetch(BASE + path);
    await r.arrayBuffer();
    check(name, r.status === want, `got ${r.status}`);
  }
  const m = await fetch(`${BASE}/v/${EP}/${VER}/master.m3u8?t=${good}`);
  check("master playlist 200 + rewritten", m.status === 200 && (await m.text()).includes(`720p/index.m3u8?t=${good}`));
  const p = await fetch(`${BASE}/v/${EP}/${VER}/720p/index.m3u8?t=${good}`);
  const pt = await p.text();
  check("EXT-X-KEY carries token", pt.includes(`URI="/k/${EP}/${VER}/key.bin?t=${good}"`));
  check("segments carry token", pt.includes(`seg_00001.ts?t=${good}`));
  check("playlist is private, no-store", p.headers.get("cache-control") === "private, no-store");
  const k = await fetch(`${BASE}/k/${EP}/${VER}/key.bin?t=${good}`);
  const kb = await k.arrayBuffer();
  check("key 200, 16 bytes, no-store", k.status === 200 && kb.byteLength === 16 && k.headers.get("cache-control") === "private, no-store");
  const c1 = await fetch(`${BASE}/catalog/v1.json`);
  await c1.arrayBuffer();
  const c2 = await fetch(`${BASE}/catalog/v1.json`);
  await c2.arrayBuffer();
  check("catalog public 60s + edge HIT", c1.headers.get("cache-control")?.startsWith("public, max-age=60") && c2.headers.get("x-kahani-cache") === "HIT",
    `2nd: ${c2.headers.get("x-kahani-cache")}`);
  const etag = c2.headers.get("etag");
  const c3 = await fetch(`${BASE}/catalog/v1.json`, { headers: { "If-None-Match": etag } });
  check("catalog If-None-Match -> 304", c3.status === 304);
  const rg = await fetch(`${BASE}${seg}?t=${good}`, { headers: { Range: "bytes=0-1023" } });
  const rb = await rg.arrayBuffer();
  check("range request -> 206", rg.status === 206 && rb.byteLength === 1024, rg.headers.get("content-range") ?? "");
}

// ------------------------------------------------------------------ load --
function pct(sorted, p) {
  return sorted.length ? sorted[Math.min(sorted.length - 1, Math.floor((p / 100) * sorted.length))] : 0;
}

async function viewer(i, stats) {
  const t = token({ u: `user-${i}` });
  const timed = async (path, kind) => {
    const t0 = performance.now();
    const r = await fetch(BASE + path);
    const body = await r.arrayBuffer();
    const ms = performance.now() - t0;
    stats.lat.push(ms);
    stats.status[r.status] = (stats.status[r.status] ?? 0) + 1;
    stats.bytes += body.byteLength;
    if (kind === "seg") stats.cache[r.headers.get("x-kahani-cache") ?? "none"] = (stats.cache[r.headers.get("x-kahani-cache") ?? "none"] ?? 0) + 1;
    return r;
  };
  await timed(`/v/${EP}/${VER}/master.m3u8?t=${t}`);
  await timed(`/v/${EP}/${VER}/720p/index.m3u8?t=${t}`);
  await timed(`/k/${EP}/${VER}/key.bin?t=${t}`);
  for (let s = 1; s <= SEGMENTS; s++) await timed(`/v/${EP}/${VER}/720p/seg_${String(s).padStart(5, "0")}.ts?t=${t}`, "seg");
}

async function runPool(n, conc, fn) {
  let next = 0;
  await Promise.all(Array.from({ length: Math.min(conc, n) }, async () => {
    while (next < n) await fn(next++);
  }));
}

async function loadPhase() {
  console.log(`\n== load: ${USERS} viewers x ${3 + SEGMENTS} requests, concurrency ${CONC} ==`);
  const stats = { lat: [], status: {}, cache: {}, bytes: 0 };
  const t0 = performance.now();
  await runPool(USERS, CONC, (i) => viewer(i, stats));
  const secs = (performance.now() - t0) / 1000;
  const lat = stats.lat.sort((a, b) => a - b);
  const total = lat.length;
  console.log(`requests ${total} in ${secs.toFixed(2)} s  => ${(total / secs).toFixed(0)} req/s, ${(stats.bytes / secs / 1e6).toFixed(1)} MB/s`);
  console.log(`latency ms p50 ${pct(lat, 50).toFixed(1)}  p95 ${pct(lat, 95).toFixed(1)}  p99 ${pct(lat, 99).toFixed(1)}  max ${lat[total - 1].toFixed(1)}`);
  console.log(`status ${JSON.stringify(stats.status)}  segment cache ${JSON.stringify(stats.cache)}`);
  const hits = stats.cache.HIT ?? 0;
  const segs = USERS * SEGMENTS;
  check("all viewer requests 200", (stats.status[200] ?? 0) === total);
  // Every segment can MISS at most a handful of times (concurrent first viewers), never per-user.
  check("segments served from edge cache (token-independent key)", hits >= segs - CONC * SEGMENTS && hits / segs > 0.7,
    `${hits}/${segs} HIT = ${((100 * hits) / segs).toFixed(1)}%`);

  console.log(`\n== abuse: ${USERS * 2} requests with bad tokens ==`);
  const bad = { lat: [], status: {}, cache: {}, bytes: 0 };
  const b0 = performance.now();
  await runPool(USERS * 2, CONC, async (i) => {
    const t1 = performance.now();
    const r = await fetch(`${BASE}/v/${EP}/${VER}/720p/seg_00001.ts?t=${i % 2 ? token({ exp: now() - 10 }) : "garbage." + i}`);
    await r.arrayBuffer();
    bad.lat.push(performance.now() - t1);
    bad.status[r.status] = (bad.status[r.status] ?? 0) + 1;
  });
  const bl = bad.lat.sort((a, b) => a - b);
  console.log(`${bl.length} in ${((performance.now() - b0) / 1000).toFixed(2)} s, p95 ${pct(bl, 95).toFixed(1)} ms, status ${JSON.stringify(bad.status)}`);
  check("all bad-token requests rejected with 403", (bad.status[403] ?? 0) === USERS * 2);
}

// ------------------------------------------------------------------ main --
let child = null;
try {
  if (args["seed-only"]) {
    seed();
    process.exit(0);
  }
  if (!args.url) {
    seed();
    console.log("starting wrangler dev ...");
    child = await startWorker();
  }
  await securityChecks();
  await loadPhase();
} catch (e) {
  console.error(e);
  failures++;
} finally {
  if (child) {
    try {
      process.kill(-child.pid, "SIGTERM");
    } catch {}
  }
}
console.log(failures ? `\n${failures} check(s) FAILED` : "\nALL CHECKS PASSED");
process.exit(failures ? 1 : 0);
