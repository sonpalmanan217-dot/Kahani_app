# Kahani: scaling and cost estimates

This file estimates how much traffic and cost to expect at **10,000** and **100,000 daily active users (DAU)**. You don't need to be technical to use it. Every number comes from the assumptions in section 1. If your real usage is different, change those numbers and redo the math. The formulas are shown.

> Prices are list prices for Cloudflare Workers Paid, R2 and Supabase Pro as we understand them. Providers change their prices, so check their pricing pages before you budget. Every amount is in **US dollars per month**.

## 1. Assumptions per daily active user

| What a user does each day | Amount | Requests to the media Worker |
|---|---|---|
| Watch episodes (about 90 s each, 4 s HLS segments, so about 23 segments) | 10 | 10 × (23 segments + master + playlist + key) = **260** |
| Watch Shorts (about 30 s each, so about 8 segments) | 20 | 20 × (8 + 3) = **220** |
| Open the app (catalog check, usually a `304 Not Modified`) | 4 | **4** |
| Load posters and art that are not already cached on the phone | ~40 | **40** |
| **Total** | | **≈ 525 Worker requests per DAU per day** |

Supabase calls per DAU per day:

| Call | Amount | Type |
|---|---|---|
| `video-token` (one per episode or short started; tokens are cached per item until 10 min before they expire) | ~30 | Edge Function |
| Sending watch progress (batched every 30 s or on pause) | ~20 | REST (database) |
| Likes, My List, bump_view | ~8 | REST / RPC |
| Auth token refresh / sign-in | ~3 | Auth |
| **Total** | **~60** | about 30 of them are Edge Function calls |

The app does **not** load the catalog from Supabase. It loads it from `MEDIA_BASE_URL/catalog/v1.json` on the Cloudflare edge, so app opens cost Supabase almost nothing.

Data use (bandwidth): one episode is about 90 s × ~1.9 Mbps ≈ 21 MB, and one short is about 7 MB. That is roughly **350 MB per DAU per day**. Cloudflare charges **nothing** for bandwidth out of R2 or Workers.

## 2. Monthly volume

Monthly volume = DAU × daily amount × 30.

| | 10k DAU | 100k DAU |
|---|---|---|
| Worker requests | 10,000 × 525 × 30 = **157.5 M** | **1.575 B** |
| Peak Worker load (evening peak hour ≈ 15 % of DAU, 1 segment per 4 s each) | ≈ 400 req/s | ≈ 3,750 req/s |
| Supabase Edge Function calls | 10,000 × 30 × 30 = **9 M** | **90 M** |
| Supabase REST/RPC calls | ~9 M (~3.5 req/s average, ~35 req/s peak) | ~90 M (~35 req/s average, ~350 req/s peak) |
| Monthly active users for Auth (anonymous sign-ins count) | ~10–30 k | ~100–300 k |
| Video delivered | ~105 TB | ~1 PB |

**Cloudflare's free Workers plan (100,000 requests per day) runs out at about 190 DAU.** That is why **Workers Paid ($5/month)** must be on before launch.

## 3. Cloudflare costs

Workers Paid (standard usage model): $5/month includes 10 M requests and 30 M CPU-ms. After that, it is **$0.30 per extra million requests** and **$0.02 per extra million CPU-ms**. The Worker uses about 1 ms of CPU per request. An edge-cache hit is streamed and never buffered. The token check is a single HMAC.

R2: storage costs $0.015 per GB-month (the first 10 GB are free). Class A operations (writes) cost $4.50 per million (the first 1 M are free). Class B operations (reads) cost $0.36 per million (the first 10 M are free). **Bandwidth out of R2 costs $0.**

| Item | 10k DAU | 100k DAU |
|---|---|---|
| Workers base | $5 | $5 |
| Workers requests: (157.5 M − 10 M) × $0.30, then (1,575 M − 10 M) × $0.30 | $44 | $470 |
| Workers CPU (~1 ms each): (157 M − 30 M) × $0.02, then (1,575 M − 30 M) × $0.02 | $3 | $31 |
| R2 storage (1,000 episodes × ~32 MB for both renditions + shorts ≈ 40 GB) | $0.50 | $0.50 to $2 (a bigger library) |
| R2 reads: the key is read from R2 on every play (no-store). Segments and catalog come from R2 only on an edge-cache miss. | ~9 M key reads + ~1 M misses, about $0 (free tier) | ~90 M + ~3 M ≈ **$30** |
| R2 writes (about 50 files per episode uploaded) | $0 | $0 to $1 |
| **Cloudflare total** | **≈ $53 / month** | **≈ $540 / month** |

For comparison, Cloudflare Stream bills about $1 per 1,000 minutes delivered. At 100k DAU watching about 15 min a day, that is about 45 M min/month, or roughly **$45,000/month**. Our R2 + Worker design costs about 1 % of that.

### Ways to cut the Cloudflare bill (in order of impact)

1. **Use 6 s segments instead of 4 s.** Set `SEGMENT_SECONDS = 6` in `package_hls.py`. This cuts segment requests by about a third, from about 525 to about 385 requests per DAU. At 100k DAU the Workers request bill drops from about $470 to about $345. The cost is that the first frame takes slightly longer to start.
2. **Serve posters from a separate public R2 custom domain.** For example `img.<domain>` pointing at a second, public bucket, with no Worker in front. This removes about 40 Worker requests per DAU (about 8 %).
3. **Cache the AES key inside the edge cache.** The cache is internal and never shown to clients; the token is still checked on every request. This removes about 90 M R2 reads per month at 100k DAU, saving about $30.
4. Shorts could get only the 480p rendition. That makes the data smaller but does not change the request count.

## 4. Supabase costs (Pro plan)

Pro costs **$25/month**. It includes 100,000 auth monthly active users (then **$0.00325 per extra MAU**), 2 M Edge Function calls (then **$2 per extra million**), 8 GB of database, 250 GB of egress, and a $10 compute credit, which covers the Micro instance.

| Item | 10k DAU | 100k DAU |
|---|---|---|
| Pro plan | $25 | $25 |
| Edge Functions: (9 M − 2 M) × $2, then (90 M − 2 M) × $2 | $14 | $176 |
| Auth monthly active users (about 30 k, then about 300 k, assuming about 3 MAU per DAU) | $0 | (300 k − 100 k) × $0.00325 ≈ $650 (see the note) |
| Compute add-on | Micro, included ($0) | Medium ≈ $60 − $10 credit = $50 |
| Database size and egress (JSON only, no video) | included | included |
| **Supabase total** | **≈ $40 / month** | **≈ $250 / month, plus MAU overage** |

**Note on MAU:** Every phone signs in anonymously, so each install that opens the app in a month counts as one MAU. At 100k DAU, the monthly users could be 2–3× higher, which adds about $325–650. To keep this down, sign-in should happen only when the app is actually used, which it already does: the app signs in at first launch, and Supabase reuses the same session on that phone.

### Ways to cut the Supabase bill

- **Batch the tokens for Shorts.** One `video-token` call could return tokens for the next 5 shorts in the feed. This cuts Edge Function calls from about 30 to about 14 per DAU. At 100k DAU that saves about $95/month.
- Keep progress sync batched as designed (every 30 s or on pause, never once per second).
- Keep the catalog on the CDN. Never let the app read the content tables directly at startup.

## 5. Totals

| | 10k DAU | 100k DAU |
|---|---|---|
| Cloudflare (Workers Paid + R2) | ~$53 | ~$540 (~$370 with 6 s segments and a separate poster domain) |
| Supabase Pro | ~$40 | ~$250 + MAU overage (~$155 + MAU with batched short tokens) |
| **Total** | **≈ $95 / month** | **≈ $790 / month (≈ $525 optimised), + MAU overage if it applies** |
| Per DAU per month | ~$0.0095 | ~$0.008 (~$0.005 optimised) |

At these numbers, one rewarded or interstitial ad per DAU per day (India eCPM is roughly $0.5–2) brings in about $0.015–0.06 per DAU per month. That covers the infrastructure about 2–6 times over, before any subscriptions.

## 6. Launch-day readiness (10k installs on day 1, built for 100k)

The complete, ordered owner checklist is **[`docs/LAUNCH_CHECKLIST.md`](LAUNCH_CHECKLIST.md)**. This section explains why.

What absorbs the spike:

- **Catalog:** It is served from the Cloudflare edge (60 s cache plus stale-while-revalidate, with ETag/304). 10k app opens in an hour make about 3 req/s, which hits only the edge. Supabase never sees it.
- **Video:** Each segment is read from R2 about once per Cloudflare data centre. Every other viewer is served from the edge cache, whatever their token. The local load test (below) measured a **97–99 % segment cache hit ratio** with 200–300 concurrent viewers.
- **Per-user calls:** Only auth, `video-token`, progress, likes and the list reach Supabase. At peak 10k DAU that is about 35 req/s, which a Pro Micro instance handles comfortably. Move up to Small or Medium compute around 50k DAU, and watch the Supabase "Database → Reports" CPU graph.
- **Abuse:** Requests without a valid token are rejected at the edge with 403 after a single HMAC check, without touching R2. Tokens are rate-limited per user (`video-token`: episodes 300/h, Shorts 1500/h in a separate bucket; a 429 or 503 makes the app wait and retry, never show "locked").
- **Auth hiccups:** if Supabase Auth itself fails (5xx, 429, timeout), `video-token` answers 503 + Retry-After instead of 401, so phones do not start a refresh-token storm.
- **Catalog size:** `publish-catalog` and the app's REST fallback page through results (PostgREST caps responses at 1000 rows), and the app keeps the catalog in a file, not in SharedPreferences.

Settings to change **before** launch:

1. **Supabase → Billing → upgrade to Pro.** The free plan pauses after a week of inactivity and has very low Edge Function and egress quotas.
2. **Cloudflare → Workers → upgrade to Workers Paid ($5).** Without it, video stops at about 100k requests/day.
3. **Supabase → Authentication → Rate Limits:** raise **"anonymous sign-ins per hour per IP"**. The default is low, and many Indian mobile users share one public IP behind carrier NAT (Jio/Airtel). A setting around 1,000–3,000/hour is reasonable. Turn on CAPTCHA (Turnstile) for sign-ins if you see abuse.
4. **Supabase → Edge Functions:** check that `video-token` responds in under 200 ms from India. Use a Supabase project in the **Mumbai (ap-south-1)** region.
5. **Cloudflare → R2 bucket:** keep **public access OFF** (no r2.dev URL). Everything must go through the Worker.
6. Optional: **Cloudflare → Security → WAF → Rate limiting rule** on the media domain. For example, more than 600 requests per 10 s from one IP to `/k/*` gets blocked for 1 minute.

## 7. How the numbers were checked locally

```sh
cd backend/cloudflare
npm test                                            # 19 Worker tests (tokens, rewrite, cache, range, CORS)
npm run loadtest                                    # starts wrangler dev with a local R2
npm run loadtest -- --users 300 --concurrency 60
```

Example output from a laptop (local `wrangler dev`, one process, so this is **not** production capacity):

```
== token & routing checks ==       15/15 PASS (403 for missing/forged/expired/wrong-scope tokens)
== load: 300 viewers x 8 requests, concurrency 60 ==
requests 2400 in 4.30 s  => 558 req/s, 313.7 MB/s
latency ms p50 107.1  p95 161.5  p99 278.5
status {"200":2400}  segment cache {"HIT":1484,"MISS":16}   (98.9 % HIT)
== abuse: 600 requests with bad tokens ==  all 403, p95 ~90 ms
```

The MISSes come from the first wave of concurrent viewers, who arrive before the first copy has finished going into the cache. In production, Cloudflare runs the Worker in hundreds of locations, each with its own cache, so the Workers limit is the plan's request budget, not throughput.

## 8. Recalculating

- Worker requests per DAU per day ≈ `episodes × (episode_seconds / segment_seconds + 3) + shorts × (short_seconds / segment_seconds + 3) + app_opens + posters`
- Workers cost/month ≈ `5 + max(0, DAU × req_per_DAU × 30 / 1e6 − 10) × 0.30 + CPU (about 10 % of the request cost)`
- Supabase Edge Function cost/month ≈ `max(0, DAU × tokens_per_DAU × 30 / 1e6 − 2) × 2`
