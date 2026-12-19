# Kahani media Worker (Cloudflare)

Serves everything in the **private** R2 bucket `kahani-media` on your media
domain (e.g. `media.example.com`). Videos are encrypted HLS; every playlist,
segment and key request must carry a short-lived token minted by the Supabase
`video-token` function.

| Path | Who can read | Cache |
|---|---|---|
| `/catalog/v1.json` | everyone | client `public, max-age=60, stale-while-revalidate=600` + ETag/304; the edge keeps a copy 24 h and, once it is older than 60 s, serves it and refreshes it from R2 in the background (only a cold data centre waits for R2) |
| `/p/...` (posters, share clips) | everyone | `public, max-age=31536000, immutable` |
| `/v/<episode>/<ver>/...?t=` | valid token whose `s` covers the path | segments: edge-cached by path (token not in cache key), client `private, max-age=14400, immutable`; a miss is streamed while it fills the cache; playlists: rewritten per viewer, `private, no-store` |
| `/s/<short>/<ver>/...?t=` | same, for Shorts | same |
| `/k/<id>/<ver>/key.bin?t=` | valid token whose `k` + `key.bin` equals the path | client `private, no-store`; the Worker keeps it 5 min (isolate memory + edge cache under an internal path), always after the token check |
| `/healthz` | everyone | `private, no-store`, body `ok` (liveness and the app's connection warm-up) |
| `/incoming/...`, anything else | nobody | 404 |

Invalid/missing/expired/wrong-scope tokens get **403** `{"error":"<reason>"}`
(the app then asks `video-token` for a new URL). Range requests (206/416),
HEAD, `If-None-Match` and CORS for the admin panel origin(s) are supported.
Every response gets `nosniff`, `no-referrer`, `DENY` framing, a strict CSP and HSTS.

**Inline key (`ik=1`, Android only).** When the master URL carries `&ik=1`, the
Worker passes it on to the child playlist URIs, and the variant playlist gets
`#EXT-X-KEY:METHOD=AES-128,URI="data:application/octet-stream;base64,…"` instead
of the key.bin URL, saving one round trip. It only does this when the same token
would be accepted for key.bin, and the playlist is per viewer and `no-store`, so
the key is exposed no more than today. Without `ik=1`, or if anything is off
(missing key, other key scope), the output is the usual key URL. iOS never sends
it: AVPlayer does not accept `data:` keys. The key read starts in parallel with
the variant playlist read, and a key.bin missing from R2 is remembered as
missing for 60 s in isolate memory (no R2 read per playlist for broken content).
That memory is used only by the inline-key path: the plain `/k/…/key.bin` route
(iOS, requests without `ik=1`) always asks R2, so a key uploaded right after an
early inline read is served at once.

Token: `base64url(JSON) + "." + base64url(HMAC-SHA256(MEDIA_TOKEN_SECRET, base64url(JSON)))`,
payload `{ s, k, u, exp, w, o? }` — see `src/token.ts` (signature checked in constant time).

## One-time setup (copy-paste)

You need: a Cloudflare account with your domain added, and Node.js 20+.

```sh
cd backend/cloudflare
npm install
npx wrangler login                                # opens the browser once

# 1. Private bucket (do NOT enable public access or r2.dev). --location apac keeps
#    the data in Asia-Pacific, close to Indian viewers (cache misses and keys read R2).
npx wrangler r2 bucket create kahani-media --location apac
npx wrangler r2 bucket info kahani-media          # check: location should be APAC

# 2. Let the admin panel upload raw videos with presigned URLs:
#    edit r2-cors.json -> put your admin panel address in "origins", then:
npx wrangler r2 bucket cors set kahani-media --file r2-cors.json

# 3. Shared token secret (generate once, keep it in a password manager):
openssl rand -base64 48                           # copy the output
npx wrangler secret put MEDIA_TOKEN_SECRET        # paste it
#    ...and set the SAME value in Supabase:  supabase secrets set MEDIA_TOKEN_SECRET=...
```

4. Edit `wrangler.toml`:
   - `MEDIA_BASE_URL` = `https://media.<your-domain>` (same value as the Supabase secret `MEDIA_BASE_URL`)
   - `ADMIN_ORIGIN` = your admin panel URL, e.g. `https://kahani-admin.pages.dev` (comma-separate several)
   - uncomment `routes = [{ pattern = "media.<your-domain>", custom_domain = true }]`

5. Deploy: `npx wrangler deploy`. Check: open `https://media.<your-domain>/healthz` → `ok`.

6. Cloudflare dashboard → Workers & Pages → **Plans** → Workers **Paid** ($5/month).
   The free plan (100k requests/day) runs out with ~200 daily viewers — see `docs/SCALING.md`.

7. R2 API token for the packaging server and Supabase functions:
   R2 → *Manage R2 API Tokens* → *Create API token* → **Object Read & Write**, only bucket
   `kahani-media`. Save the Access Key ID / Secret (shown once) as `R2_ACCESS_KEY_ID` /
   `R2_SECRET_ACCESS_KEY` on the Hermes server (`backend/media/.env.example`) and as Supabase
   function secrets.

## Develop & test

```sh
npm test                 # vitest inside the Workers runtime (tokens, playlist rewrite, cache, range, CORS)
npm run typecheck
npm run dev              # local Worker on :8787 with a local R2 (copy .dev.vars.example -> .dev.vars)
npm run loadtest         # seeds local R2, starts wrangler dev, runs security checks + 200 concurrent viewers
npm run loadtest -- --users 1000 --concurrency 200
```

The load test prints PASS/FAIL per check, latency percentiles and the segment
cache hit ratio (each segment is fetched from R2 once; every other viewer —
whatever their token — is served from the edge cache).

## Notes

- **Bucket location.** A bucket created without `--location` is placed near whoever created it.
  If `wrangler r2 bucket info kahani-media` does not say APAC, create a new bucket with
  `--location apac`, copy the objects over (e.g. `rclone sync` between the two buckets, or
  re-run the packager), point `bucket_name` in `wrangler.toml` and the `R2_BUCKET` secrets at
  it, then delete the old one. The location cannot be changed in place.

- New uploads always get a new `<ver>` folder, so cached segments are never stale; old
  versions can be deleted from R2 later (`python3 backend/media/r2.py ls v/<id>/`).
- Playlists are not cacheable by browsers/CDNs because they contain the viewer's token.
- `incoming/` (raw admin uploads) is never served by the Worker.
- `compatibility_date` is pinned; bump it only after running `npm test`.
