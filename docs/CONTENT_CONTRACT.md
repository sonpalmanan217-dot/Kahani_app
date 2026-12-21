# Content contract: how content gets into the app (v4)

For the free launch, use only non-exclusive series and explicit `free` access for all released episodes. The app hides restricted rows from cached and fresh catalogs. Server entitlement rules and monetization endpoints below describe backend compatibility with other clients. Do not use them in this launch.

The app reads content from four Supabase tables, `genres`, `series`,
`episodes` and `shorts` (schema: `backend/supabase/schema.sql`, demo rows:
`backend/supabase/seed.sql`). Every episode is one 1–2 minute **vertical
video**. Every short is a short clip that sends viewers to a series ("Watch
full story").

Text comes in pairs: `title` is **Hindi**, `title_en` is **English** (same for
`description`, `summary`, `cliffhanger`, `part_label`, `caption`). The app
shows the viewer's language and falls back to the other one when empty.

What changed in v4:

- Videos live on **Cloudflare R2** (private bucket `kahani-media`) as
  **encrypted HLS**. A row points at its stream with `media_path`
  (`v/<episodeId>/<ver>/master.m3u8`); nobody can play it without a
  short-lived token from the `video-token` function. `video_url` is only for
  old/demo public mp4s.
- The app loads one **public catalog file** (`catalog/v1.json` on the media
  CDN) instead of querying Supabase. It is rebuilt by the `publish-catalog`
  function — **after changing content, press "Publish catalog now"** in the
  admin panel (Hermes and the packager do it automatically).
- An **admin panel** (`admin/`) edits everything; admins are listed in the
  `admins` table.
- New Home flags: `featured`, `todays_pick_date`, `instagram_part2`.

## Ways content arrives

1. **Admin panel** (recommended): create the series, create the episode,
   upload the video file. The upload goes straight to R2 (`incoming/…`), a
   `media_jobs` row tracks packaging, and the packager
   (`backend/media/package_incoming.py`) fills in `media_path`, `media_ver`,
   `duration_sec` (and a poster if none). Approve, then publish the catalog.
2. **Hermes agents**: `backend/hermes/kahani.py submit` with a scoped agent key
   (`backend/hermes/README.md`). Drafts wait for review.
3. **Owner scripts** (`backend/hermes/publish_episode.py`, needs the Supabase secret key and R2 keys;
   never give it to an agent):
   - `python3 publish_episode.py --meta ep.json --video ep.mp4 [--poster poster.jpg] [--clip clip15s.mp4]`
     packages the video to encrypted HLS, uploads it to R2 and writes
     `media_path`/`media_ver` (needs ffmpeg).
   - `--video-url https://…` still works (LEGACY: public, not protected).
   - Shorts: the same with `--short --meta short.json`.
   - New rows land as `status = pending_review`; `--approve` publishes at once,
     `--approve-id <id>` approves later. The script calls `publish-catalog`
     at the end (`--no-catalog` to skip).
4. **SQL / Table Editor** for one-off fixes. Remember to publish the catalog.

### Safety rules

- **Re-running never unpublishes.** If a row is already `published`, a re-run
  (to fix a typo or replace the poster) keeps it live.
- **`publish_at` must have a timezone** (`+05:30` or `Z`). The admin panel
  shows and enters times in IST.
- **Cache-busting names.** Every packaged video gets a new `<ver>` folder and
  every poster a content hash in its name, so phones and the CDN never show a
  stale copy (files are cached "immutable").
- **One Today's pick per date.** Clear the old episode's `todays_pick_date`
  before giving the same date to another one.

## Content rules (stores and Indian law)

These rules apply to every episode, short, poster and Part 1 reel, whoever makes it. The approver in the admin panel checks them before pressing Approve. `docs/VIDEO_BOT_BRIEF.md` gives the same rules to video makers.

### Who may approve

- **Only a person approves and publishes.** Never give a Hermes agent key the **"Review and edit live content"** permission (`review.write`). With it, an agent can approve and publish episodes with nobody looking at them. Agent keys keep the default permissions: Read catalog, Prepare drafts, Upload media.
- Episodes in **Mythology**, **Devotional**, **Facts**, **History** and **Explained** (id `news`) need the checklists below. If you are unsure, don't approve: ask a second person.

### Free release eligibility

- Verify the right to distribute each episode for free. Do not change a restricted draft merely to make it appear. Shorts must lead to a released series and any referenced episode must belong to that series.

### Mythology and Devotional (religious sensitivity)

Stories about gods, saints, scriptures and holy places can lead to police complaints in India (BNS sections 298 and 299), takedown orders under the IT Rules Code of Ethics, and removal from the stores. Before approving, check:

- [ ] **No horror framing of the sacred.** Don't put deities, saints or scriptures in a Horror series, and don't use jump scares, horror music or "cursed" framing with them.
- [ ] **No mockery.** No jokes at the expense of any faith, and no insulting, sexualised or gory depictions of deities, saints, scriptures, places of worship or communities. Battle and death scenes stay non-graphic.
- [ ] **Sources for "untold" claims.** An "untold" or "secret" story must come from a real source (a scripture, a known regional retelling, a folk tradition), and the description says which ("From a folk retelling…"). Never present invented events as scripture.
- [ ] **No present-day disputes.** Don't link stories to current religious or political disputes, or to real living people or groups.
- [ ] **Same respect for every faith.**

If someone complains (a grievance e-mail), **hide the series or return the episode to review first, then look at it**, within 24 hours. The Terms promise this.

### Facts, History and Explained: dramatised and AI-made content

- [ ] **Say when it is dramatised.** If a video acts out or reconstructs real events or people, show **"Dramatised retelling"** on screen in the first 5 seconds and add "(dramatised)" to the English summary.
- [ ] **Say when it is AI-made.** If faces, scenes or voices are AI-generated, show **"AI-generated visuals"** (or "AI voice") on screen at the start and add it to the English summary. This follows India's 2026 IT Rules amendment on synthetic content and both stores' rules against deceptive content.
- [ ] **No synthetic real people.** Never make AI or look-alike images, video or voices of real living people, in any genre. No made-up quotes from real people.
- [ ] **Facts must be checkable.** Keep a short source list for every Facts and History episode. No health, legal or money advice.
- [ ] **"Explained" is not news.** The genre with id `news` is now labelled **Explained / जानिए**. Use it only for evergreen explainers: no breaking news or current events, and nothing about recent tragedies, disasters, attacks, elections or communal incidents. Publishing real current news would make Kahani a news app under Google Play's News policy and a news publisher under India's IT Rules.
- [ ] **Art too.** Posters and store art follow the same rules. Keep a note of which image generator made AI art and its terms.

There is no separate "AI" or "dramatised" field in the database yet, so the on-screen label and the summary are the label for now.

## Genres (`genres`)

| Field | Example | Notes |
|---|---|---|
| `id` | `mythology` | Lowercase. Used by series and by viewers' interests. |
| `title` / `title_en` | `पौराणिक` / `Mythology` | Shown as a word label (never a colour). |
| `art` | URL | Tile image (9:16). Poster uploads give `https://<media>/p/genre/<id>/<hash>.webp`. |
| `sort_order` | `1` | |

Starter genres: mythology, suspense, romance, facts, news (labelled "Explained /
जानिए": explainers only, never current affairs), horror, history, motivation, devotional. Admins can add, rename and reorder genres.

## Series (`series`)

| Field | Example | Notes |
|---|---|---|
| `id` | `mahabharat-untold` | Permanent. |
| `genre` | `mythology` | Must exist in `genres`. |
| `title` / `title_en` | `महाभारत की अनकही कथाएँ` / `Untold Tales of the Mahabharat` | |
| `description` / `description_en` | | One or two lines. |
| `poster_url` | URL | Vertical 9:16 (1080 x 1920). |
| `trailer_url` | URL | Optional mp4/HLS, ~45 s. |
| `total_episodes` | `40` | Planned length. `0` = count published ones. |
| `app_only` | `true` | "APP ONLY" badge; its episodes play with the moving watermark. |
| `new_ep_daily` | `true` | "NEW EP DAILY" badge. |
| `views` | `210000` | Counted by the app (`bump_view`), shown as "2.1L views". |
| `tags` | `["karna","krishna"]` | Extra Hinglish search words. |
| `sort_order` | `1` | |
| `hidden` | `false` | v4. `true` = only admins see it (prepare a series before launch). |
| `exclusive` | `false` | Keep false for both mobile platforms. |

## Episodes (`episodes`, `episode.json`)

| Field | Required | Example | Notes |
|---|---|---|---|
| `id` | yes | `mahabharat-untold-09` | lowercase, digits, `-` or `_`. Permanent: used in share links and R2 paths. |
| `series_id` | yes | `mahabharat-untold` | Must exist in `series`. |
| `episode_number` | yes | `9` | Order inside the series (unique per series). |
| `title` / `title_en` | yes / recommended | `कर्ण का अंतिम दान` / `Karna's Last Gift` | |
| `summary` / `summary_en` | no | | One line under the title in the player. |
| `cliffhanger` / `cliffhanger_en` | no | | Episode-end screen + share caption hook. |
| `app_code` | no | `K482` | `K` + 2–5 digits, unique. Typing it in Search, `kahani://code/K482` or `https://kahani.tracksync.tech/k482` jumps here. |
| `part_label` / `part_label_en` | with `app_code` | `भाग 2` / `Part 2` | |
| `instagram_part2` | no | `true` | v4. Show in Home › "From Instagram · Part 2s". |
| `featured` | no | `false` | v4. Promote on Home. |
| `todays_pick_date` | no | `2026-12-06` | v4. Home "Today's pick" for that **IST** date (one per date). |
| `access` | yes for launch | `free` | Set explicitly for every episode. Check the saved value before publishing, particularly with older upload tools. |
| `likes` / `views` | no | `12000` | Starting counts; the app increments them. |
| `duration_sec` | yes | `108` | Filled by the packager when you upload through the admin panel. |
| `aspect_ratio` | no | `0.5625` | width / height. |
| `tags` | no | `["karna","daan"]` | |
| `publish_at` | no | `2026-12-06T06:00:00+05:30` | Goes live then, for everyone at once. Before that it is hidden from everyone, Premium included. |
| `status` | — | `pending_review` | `pending_review` → `published` (or `rejected`). |

Set by the pipeline, not by hand: `media_path` (`v/<id>/<ver>/master.m3u8`),
`media_ver`, `video_url` (legacy only), `poster_url`, `clip_url` (public 15 s
share clip), `source`.

## Shorts (`shorts`, `short.json` with `--short`)

| Field | Required | Example | Notes |
|---|---|---|---|
| `id` | yes | `sh-karna` | |
| `series_id` | yes | `mahabharat-untold` | "Watch full story" opens this series at episode 1. |
| `episode_id` | no | `mahabharat-untold-09` | The episode the clip comes from. |
| `title` / `title_en` | yes / recommended | | |
| `caption` / `caption_en` | no | | |
| `featured`, `likes`, `views`, `duration_sec`, `publish_at` | no | | As for episodes. |

Set by the pipeline: `media_path` (`s/<shortId>/<ver>/master.m3u8`), `media_ver`, `video_url` (legacy), `poster_url`.

## Media on R2 (bucket `kahani-media`, private)

| Path | What | Who can read |
|---|---|---|
| `v/<episodeId>/<ver>/master.m3u8`, `…/<rendition>/index.m3u8`, `…/seg_00001.ts` | encrypted HLS (480p first, then 720p, 360p, 240p) | Worker, with a valid token |
| `s/<shortId>/<ver>/…` | shorts, same layout | Worker, with a valid token |
| `k/<id>/<ver>/key.bin` | 16-byte AES-128 key (episodes and shorts) | Worker, with a valid token, `no-store` |
| `p/<kind>/<id>/<hash>.webp` | posters / art / share clips | public via Worker, cached 1 year |
| `incoming/<uuid>.mp4` | raw admin uploads waiting for the packager | nobody (deleted after packaging) |
| `catalog/v1.json` | public catalog snapshot | public via Worker, cached 60 s |

## The public catalog (`GET <MEDIA_BASE_URL>/catalog/v1.json`)

Built by `publish-catalog`; the app loads it at start (ETag), falls back to
Supabase REST, then to its bundled copy.

```json
{
  "version": "3f9c0a7b1d2e4f60",            // hash of the content
  "generated_at": "2026-12-05T06:30:00.000Z",
  "genres":   [{ "id", "title", "title_en", "art", "sort_order" }],
  "series":   [{ "id", "genre", "title", "title_en", "description", "description_en", "poster_url",
                 "trailer_url", "total_episodes", "app_only", "exclusive", "new_ep_daily", "views", "tags", "sort_order" }],
  "episodes": [{ "id", "series_id", "episode_number", "title", "title_en", "summary", "summary_en",
                 "cliffhanger", "cliffhanger_en", "app_code", "part_label", "part_label_en", "access",
                 "likes", "views", "clip_url", "duration_sec", "poster_url", "aspect_ratio", "tags",
                 "publish_at", "featured", "todays_pick_date", "instagram_part2",
                 "media": "hls" | "legacy" }],
  "shorts":   [{ "id", "series_id", "episode_id", "title", "title_en", "caption", "caption_en",
                 "poster_url", "likes", "views", "duration_sec", "publish_at", "featured",
                 "media": "hls" | "legacy" }]
}
```

- Contains **no video URLs, media paths or keys**. To play anything the app
  calls `video-token`.
- Episodes: `published`, `publish_at` ≤ now (no early access: scheduled
  episodes are hidden from everyone, Premium included), series not hidden, has a video. Ordered by series,
  then episode number. Shorts: published and live, newest first. Rows with no
  video yet are left out.
- `"media": "legacy"` = old public mp4 (downloadable for offline as before);
  `"hls"` = protected stream.
- Scheduled episodes appear once the catalog is rebuilt after their
  `publish_at`. The admin panel re-publishes 15 s after every save (while its
  tab is open), and the **required** cron (schema.sql, end;
  `docs/LAUNCH_CHECKLIST.md` step 4) checks every minute in SQL with
  `catalog_publish_due()` and calls `publish-catalog` only when needed:
  - a published episode/short with a video, in a visible series, whose
    `publish_at` is in `(built_at of the last successful publish, now()]`;
  - content edited since that build and at least 1 minute ago (Hermes
    approvals/edits and SQL fixes, which do not publish by themselves; the
    minute lets the admin panel's own publish land first). Deletions are not
    seen by this check: the admin panel publishes after a delete, otherwise
    press "Publish catalog now" (or wait for the 6-hour refresh);
  - no successful publish yet, the last one failed, or it is 6 h old
    (fresh views/likes, safety net).
  Idle minutes cost no Edge Function call. Post the Instagram reel for a part a
  few minutes after its `publish_at`.
- The builder pages through every table (PostgREST returns at most 1000 rows
  per request), so large libraries are never cut off.
- Public REST reads (`/rest/v1/episodes`) never return episodes of hidden
  series, and legacy rows with a public `video_url` only when they are `free`
  and already released. Re-package legacy premium/ad mp4s to HLS.

## Edge Functions (`backend/supabase/functions/`)

All live at `https://<PROJECT_REF>.supabase.co/functions/v1/<name>`; each
checks its caller itself (`verify_jwt = false` in `config.toml`).

### `video-token` (app + admin preview)

`POST {"kind": "episode" | "short", "id": "<id>", "offline": false, "ad_completed": false, "refresh_premium": false, "no_fill": false}`
(`"ad_unlocked": true` is accepted as an alias of `ad_completed`; the Flutter app sends `ad_unlocked`;
every flag is optional, and older servers ignore the ones they don't know)
with `Authorization: Bearer <user access token>` (anonymous sessions are fine).

- `200 {"url", "expires_at", "expires_in", "watermark", "protected", "kind", "id", "offline"}`
  - `url` = `<MEDIA_BASE_URL>/<media_path>?t=<token>`; the Worker adds the
    same token to every playlist, segment and key URL. Cache it per episode
    until 10 min before `expires_at`; ask again on 403.
  - Legacy/demo rows: `url` = public `video_url`, `protected: false`, `expires_at: null`.
  - `watermark: true` for `premium` episodes, `exclusive` series and `app_only` series → show the moving user-id watermark.
- `401 unauthorized` (bad/expired JWT only) · `503 auth_unavailable` + `Retry-After`
  (Supabase Auth failing: retry, do not show "locked") ·
  `404 not_found` (missing, unpublished, not out yet, hidden series) ·
  `429 rate_limited` + `Retry-After` (per user per hour: episodes 300
  `VIDEO_TOKEN_PER_HOUR`, shorts 1500 `SHORT_TOKEN_PER_HOUR`; the app shows "try again", not a lock) ·
  `403 {"error": "locked", "reason": …}` where reason is
  `needs_ad` (show the unlock sheet), `needs_premium` or `offline_needs_premium`.
- Access rules: `free` → everyone; `ad` → a row in `ad_unlocks` or Premium;
  `premium` → `entitlements.premium_until > now`. Every episode of an `exclusive`
  series counts as `premium` (`needs_premium`; ad unlocks and ad claims never open it).
  Admins can preview anything.
- One rewarded ad unlocks a **batch**: the episode it was watched for plus the
  next `ad` episodes of the same series (by `episode_number`; `published`,
  `publish_at <=` the time of the ad, and with a video, i.e. in the catalog),
  `AD_UNLOCK_EPISODES` (default 3) in total. `free` and `premium` episodes are
  skipped and don't count; near the end of a series the batch is smaller. The
  batch ignores earlier unlocks, and `admob-ssv` uses the callback's signed
  `timestamp`, so a retry or duplicate delivery gives the same rows. The app sends
  `ad_unlocked` at once only for the episode the ad was watched for; the rest of
  the batch sends it only on a retry after a 403, so one ad costs one claim. The app uses the same rule
  (`adUnlockBatch` in `app/lib/state/rules.dart`, `AD_UNLOCK_EPISODES` dart-define):
  keep both values equal, or the app shows parts as unlocked that the server refuses.
- Rewarded ads: the app sets AdMob server-side verification options
  `userId = <Supabase user id>`, `customData = "<user id>|<episode id>"` (the app's format;
  `"<user id>:<episode id>"`, JSON `{"u","e"}` or a bare episode id are accepted too).
  Google then calls `admob-ssv`, which records the unlock. If that callback has
  not arrived yet, the app calls `video-token` again with
  `"ad_unlocked": true` (or `"ad_completed": true`): the part the ad was watched for
  retries after 1, 2, 3, 4 and 5 s (about 15 s, the player shows "Confirming your
  unlock…"), the rest of its batch twice, 1.5 s apart.
  With `ADMOB_SSV_REQUIRED=true` (the default) that claim alone unlocks nothing;
  with `false` (temporary fallback only) it is accepted up to `AD_CLAIMS_PER_DAY`
  (10) times a day. `AD_CLAIM_MIN_ACCOUNT_AGE_SEC` (default 0 = no wait) can refuse
  claims from accounts younger than that many seconds.
  An accepted claim records the whole batch and counts as one claim; the
  following parts then play without a claim.
- `admob-ssv` only accepts callbacks for Kahani's own rewarded ad units
  (`ADMOB_AD_UNIT_IDS`) that are at most `ADMOB_SSV_MAX_AGE_SEC` (6 h) old.
- **Shorts in a batch** (the app, since this version): `POST {"kind": "short", "ids": ["sh-1", …]}`
  (1–10 ids, body ≤ 8 KB) → `200 {"kind": "short", "items": [<one object per playable id, exactly
  as the single answer>], "missing": ["<id>", …]}`. `missing` = not found, not published, not out
  yet or hidden series (admins get those too, as with single requests). Each id counts against
  `SHORT_TOKEN_PER_HOUR` (a batch of 10 = 10; `hit_rate_limit_n` in schema.sql); over the limit the
  whole batch gets `429`. Offline tokens are never batched (`400`). The app asks for
  the next 10 Shorts once fewer than 3 ahead have a token (`VideoTokenService.prefetchShorts`), so
  swiping costs about one call per 7–10 Shorts; on `400` (an older function) it goes back to one
  request per Short. The single-id request above is unchanged (older apps).
- **Episodes in a batch** (token prefetch before a tap): `POST {"kind": "episode", "ids": ["ep-1", …]}`
  (1–30 ids, `MAX_EPISODE_BATCH_IDS`) → `200 {"kind": "episode", "items": [<one object per
  playable id, exactly as the single answer>], "missing": ["<id>", …], "denied": [{"id", "reason":
  "needs_ad"|"needs_premium"}, …]}`. Each id gets the same access decision as a single request
  (admin, Premium, ad unlocks already recorded), so the free-only rules hold per id; nothing is
  unlocked here (no ad claims, no no-fill pass, no RevenueCat lookup). The whole batch is **one**
  hit against `VIDEO_TOKEN_PER_HOUR`. Offline tokens and claim flags (`ad_completed`,
  `ad_unlocked`, `no_fill`, `refresh_premium`) are never batched (`400`). The app
  (`VideoTokenService.prefetchEpisodes`) prefetches Home's next parts, Today's pick, the first
  Stories reels and a series' parts; a missing or denied id is not prefetched again for 10 minutes
  and a tap asks for it with the single request. Older functions answer `400` and the app goes
  back to single requests.
- **Premium right after a purchase** (`refresh_premium`): when the store already says Premium
  but the server answers 403 (`needs_ad` or `needs_premium`: the RevenueCat webhook can arrive
  seconds to a minute later), the app retries after 1, 2, 4 and 8 s (about 15 s, the player
  shows "Activating Premium…") with `"refresh_premium": true`. With `REVENUECAT_SECRET_API_KEY`
  set (a **V1** secret key), the server then asks RevenueCat directly (`GET /v1/subscribers/<user id>`),
  saves a running entitlement to `entitlements` and plays, for `ad` parts as well as
  Premium-only ones (Premium opens both). Without the flag only a `needs_premium` refusal asks,
  with a 60 s cool-down after a "no"; at most `REVENUECAT_REFRESH_PER_HOUR` (20) lookups per user
  per hour. Sandbox purchases count (`REVENUECAT_ALLOW_SANDBOX=true`, permanently). If it is still
  refused after the retries, the player says "Premium is still activating" only for a 403
  `needs_ad`/`needs_premium`; a 401 or any other reason shows the normal lock.
- **No-fill pass** (`no_fill`, server side only for now): with `NOFILL_PASS_ENABLED=true`
  (off by default) a request with `"no_fill": true` for an `ad` part unlocks that one part (never a
  batch) at most `NOFILL_PER_DAY` (2) times per user per day, logged as `ad_unlocks.source = 'nofill'`;
  exclusive and Premium-only parts never open this way. **The app does not send `no_fill` yet**
  (audit finding #60, deferred to the next app update: the unlock sheet should offer it when AdMob
  reports no fill for the rewarded ad). Keep `NOFILL_PASS_ENABLED` off until that app ships.
- Offline: `"offline": true` returns a 24-hour token (`"o": 1`) for anything the
  viewer may watch (`OFFLINE_REQUIRES_PREMIUM=true` makes it Premium-only; the
  app then shows "unlock this episode first" instead of "download failed").
  The app downloads at once and seals the AES key on the phone, so the token is
  only needed during the download. At most `OFFLINE_PER_DAY` (default 20) offline
  tokens per user per day (admins exempt): 429 `{"error":"rate_limited","reason":"offline_per_day"}`.
- Episode batches also count each id against `EPISODE_PREFETCH_IDS_PER_HOUR`
  (default 1200, its own bucket); over it the batch gets 429 and the app asks one
  by one on tap.

Token format (shared with the Cloudflare Worker, secret `MEDIA_TOKEN_SECRET`):
`t = base64url(JSON) + "." + base64url(HMAC_SHA256(secret, base64url(JSON)))`,
JSON `{"s": "v/<id>/<ver>/", "k": "k/<id>/<ver>/", "u": "<user id>", "exp": <unix s>, "w": 0|1, "o"?: 1}`.
Playback tokens last 4 h, offline tokens 24 h. `<id>` is `[A-Za-z0-9_-]{1,100}` and
`<ver>` `[A-Za-z0-9._-]{1,40}` (the Worker rejects anything wider as `bad_scope`).
Shared test vector (checked by both the Deno and the Worker test suites, see
`backend/supabase/functions/tests/cross_component_test.ts`): secret `kahani-test-secret`,
payload `{"s":"v/mahabharat-untold-09/a1b2c3/","k":"k/mahabharat-untold-09/a1b2c3/","u":"00000000-0000-0000-0000-000000000003","exp":1767225600,"w":1}`
→ signature `gBRmVJtxsM1fAfv_7MX4UfnoyeTpjbjiPohXOlNThaQ`.

### `publish-catalog` (admin panel, Hermes, packager, cron)

`POST {}` (optional `{"trigger": "hermes", "dry_run": true}`) with an admin's
access token (`Authorization: Bearer <JWT>`) or a Supabase secret key in the
`apikey` header (`sb_secret_…`: cron, packager, Hermes) → builds the catalog, PUTs it to R2
`catalog/v1.json` (`Cache-Control: public, max-age=60, stale-while-revalidate=600`),
logs to `catalog_publish_log` (with `built_at` = the moment the content was
read; the cron's `catalog_publish_due()` compares `publish_at` with it).
`200 {"ok", "version", "bytes", "counts": {"genres", "series", "episodes", "shorts"}, "published_at", "key"}`;
`dry_run` returns the catalog without uploading.
If nothing but `views`/`likes` changed since the stored copy (R2 metadata
`x-amz-meta-content-hash`) and that copy is younger than
`CATALOG_COUNTS_REFRESH_MIN` (default 360 min), the upload is skipped and the
answer adds `"unchanged": true`, so the CDN ETag stays the same and app
refreshes get a 304. `{"force": true}` always uploads.

### `r2-upload-url` (admin panel)

- `target_id` may also be sent as `id` (the admin panel sends both).
- Video: `POST {"purpose": "video", "kind": "episode" | "short", "target_id", "ext": "mp4" | "mov" | "m4v" | "webm" | "mkv"}` →
  `{"upload_url", "method": "PUT", "key": "incoming/<uuid>.mp4", "expires_in", "job_id"}`.
  The row must already exist. A `media_jobs` row is created with
  `status = 'uploading'`; after the browser's PUT succeeds, the panel sets it
  to `queued` and the packager takes it from there. If the PUT fails or is
  cancelled the panel sets it to `cancelled`; an `uploading` job older than
  6 h (the URL lifetime) is treated as abandoned, and the panel shows a Cancel
  button for an unfinished upload (tab closed). The packager claims jobs with
  `claim_media_job()` (sets `started_at`, `attempts`); a job stuck in
  `processing` for 1 h is re-queued (failed after 3 attempts).
- Poster/art: `POST {"purpose": "poster", "kind": "series" | "episode" | "short" | "genre", "target_id", "ext": "webp", "hash": "<sha256 hex>"}` →
  `{"upload_url", "method": "PUT", "key": "p/<kind>/<id>/<hash>.webp", "public_url"}`;
  save `public_url` into `poster_url` / `art`.
- The R2 bucket needs a CORS rule allowing `PUT` from the admin origin.

### `revenuecat-webhook` (RevenueCat)

RevenueCat → Integrations → Webhooks: URL `…/functions/v1/revenuecat-webhook`,
Authorization header = the `REVENUECAT_WEBHOOK_AUTH` secret. The app logs in
to RevenueCat with the Supabase user id. Purchases/renewals set
`entitlements.premium_until` to the expiration; cancellations keep access until
then; expirations end it; transfers move it. A longer complimentary grant by
an admin is never shortened. `SANDBOX` events (TestFlight / Play testers) are
ignored unless `REVENUECAT_ALLOW_SANDBOX=true`. Production keeps it `true` permanently, because Apple's
reviewers buy with sandbox accounts for every release. First purchases (`premium_purchase:trial|paid`)
and renewals (`premium_renewal`) are also counted for admin › Analytics.

### `admob-ssv` (Google AdMob)

AdMob → ad unit → Server-side verification → callback URL
`…/functions/v1/admob-ssv`. Verifies Google's ECDSA signature (keys from
`gstatic.com/admob/reward/verifier-keys.json`), then ignores callbacks whose
`ad_unit` is not in `ADMOB_AD_UNIT_IDS` (Google signs every publisher's
callbacks with the same keys) or that are older than 6 h, inserts
`ad_unlocks(user, episode, source='ssv')` for the episode's batch (see above;
`AD_UNLOCK_EPISODES`) and only then records the
transaction in `admob_ssv_log` (so an AdMob retry after a failed insert still
unlocks; replays are harmless).

### `delete-account` (app: Profile › Delete account, or › Delete my data for guests)

`POST {"apple_authorization_code"?: "<one-time code from Apple's sheet>"}` with
`Authorization: Bearer <user access token>` (guests' anonymous sessions too).
Deletes the Auth user; every row of that user goes with it (`ON DELETE CASCADE`, plus the
`on_auth_user_deleted` trigger for `admob_ssv_log` and `rate_limits`), including the analytics record.

- `200 {"deleted": true, "guest": <bool>, "apple": "revoked" | "not_configured" | "wrong_account" | "failed" | "no_code" | "not_apple",
  "subscription": "none" | "active", "subscription_note"?, "manage_url"?, "revenuecat": "deleted" | "kept_active_subscription" | "not_configured" | "failed"}`
  - `guest`: the caller was an anonymous session. (The app checks only the status code today; the fields
    below are for support and future app versions.)
  - `subscription: "active"`: a paid store subscription (`entitlements.store_until`) is still running. Store
    subscriptions are **never** cancelled here; `manage_url` is the store's subscription page
    (`https://apps.apple.com/account/subscriptions` or Google Play's) and `subscription_note` says to cancel
    there; Restore Purchases attaches it to a new account. Both fields are only present when `"active"`.
  - `revenuecat`: with `REVENUECAT_SECRET_API_KEY` (a **V1** secret key) and no running store subscription the
    RevenueCat customer is deleted (`"deleted"`); with one running it is kept (`"kept_active_subscription"`);
    `"failed"` when RevenueCat refused or the state could not be read (a V2 key is refused: 401/403 in the logs).
  - `apple`: Sign in with Apple users send a fresh one-time code; the refresh token is revoked at Apple first
    (needs `APPLE_TEAM_ID`, `APPLE_KEY_ID`, `APPLE_PRIVATE_KEY`, `APPLE_CLIENT_ID`). A problem is logged but never
    blocks the deletion.
- `401 unauthorized` · `503 auth_unavailable` + `Retry-After`.

### `track` (app analytics)

`POST {"batch": "<id>", "events": [{"n": "<name>", "t": <epoch ms>, "p": {…}}]}` with
`Authorization: Bearer <user access token>` (anonymous is fine). The app
(`app/lib/services/analytics.dart`) queues events on the phone and sends them
when it goes to the background, every 5 minutes while it is open (only if
something is waiting), or at 200 events; max 200 events (128 KB) per batch.
A batch that was sent but not confirmed is resent with the same `batch` id
(also after a restart); the server ignores a repeat of the user's last batch.
Nothing is queued or sent while the viewer has turned off "Share usage data". Turning it off also
calls `POST <SUPABASE_URL>/rest/v1/rpc/analytics_forget` with the viewer's token (best effort), which
deletes that viewer's `analytics_users` row at once.

| Event | `p` |
|---|---|
| `app_open` | `{"first": true}` on a new install's first open |
| `install_source` | `{"source": "referrer" \| "clipboard" \| "code" \| "link" \| "organic"}` |
| `from_insta_open` | `{"via": "link" \| "code"}` |
| `episode_start` / `episode_complete` | `{"series": "<seriesId>", "ep": <number>}` (first time per phone) |
| `part2_start` | `{"series": …}` (episode 2 or `instagram_part2`) |
| `ad_unlock`, `interstitial_shown`, `paywall_view`, `search_code_used` | — |
| `premium_purchase` | `{"plan": "monthly" \| "yearly"}` |
| `share` | `{"target": "whatsappStatus" \| "instagramStory" \| "whatsappChat" \| "copyLink" \| "system"}` |

Unknown names or values are dropped; events older than 7 days are dropped.
`200 {"ok", "counted", "dropped", "duplicate"?}` · `400` · `401` · `413` ·
`429 rate_limited` (600 batches per user per day) · `503 auth_unavailable`.
Stored only as daily counts (`analytics_daily`, IST days) plus one row per
user (`analytics_users`: first/last active day, install source, funnel bits);
read by admins with `select admin_analytics(30)`.

Function secrets: `backend/supabase/functions/.env.example`.

## Users and library (signed-in, incl. anonymous)

The app calls `signInAnonymously()` on first start; phone OTP later links the
same user. A `profiles` row is created automatically.

| Table / RPC | Use |
|---|---|
| `profiles(id, phone, display_name, language, interests, …)` | own row: read/update |
| `entitlements(user_id, premium_until, source, …)` | own row: read only (`is_premium()` RPC) |
| `ad_unlocks(user_id, episode_id, source, created_at)` | own rows: read only |
| `user_list(user_id, series_id, created_at)` | own rows: read/insert/delete (`user_id` defaults to you) |
| `user_progress(user_id, episode_id, position_sec, completed, updated_at)` | own rows: upsert with `on_conflict=user_id,episode_id`, batched every 30 s / on pause |
| `user_likes(user_id, episode_id, kind, created_at)` | own rows: read; change only via `toggle_like` |
| `rpc/bump_view {"p_episode_id": id, "p_kind": "episode"\|"short"}` | +1 view (once per user per item per 6 h); returns the count |
| `rpc/toggle_like {"p_episode_id": id, "p_kind": "episode"\|"short"}` | returns `{"liked": bool, "likes": n}`; 120 per hour |

## Admins

- `admins(user_id, role 'owner' | 'editor')`. Admins read everything (incl.
  pending/hidden rows) and write genres, series, episodes, shorts and media
  jobs; owners also add/remove admins (`admin_add(email, role)`).
- Make yourself the first owner: snippet at the bottom of `backend/supabase/seed.sql`.
- Admin RPCs: `admin_find_users(query)` (phone digits, e-mail or user id →
  user, premium status), `admin_set_premium(user_id, until)` (complimentary
  Premium; `until = null` revokes), `catalog_status` view
  (`last_published_at` vs `content_changed_at` → "catalog out of date").
- `media_jobs(id, kind, target_id, incoming_key, status, error, progress, media_path, media_ver, result, attempts, …)`:
  `uploading` → `queued` → `processing` → `done` | `failed` (`cancelled`).
  Set a failed job back to `queued` to retry.

## Files

- **Video:** any mp4/mov, ideally 9:16 1080 x 1920 or 720 x 1280. The packager
  makes 480p (listed first), 720p, 360p and 240p encrypted HLS (capped CRF; episodes 2 s, 2 s, then 4 s segments, Shorts 2 s).
- **Poster:** jpg/webp/png 1080 x 1920. Default: a frame from the video.
- **Share clip:** 15 s mp4 with the app link (auto-made if not given).

## Links

- `kahani://episode/<id>`, `kahani://code/K482`, `kahani://series/<id>` always open the app.
- `https://<SHARE_BASE_URL>/k482` (app code) and `https://<SHARE_BASE_URL>/e/<id>` are the shareable links.

## Keys

Supabase's new API keys are not JWTs: they go in the `apikey` header only. `Authorization: Bearer` carries a user's access token (a JWT, checked by Supabase Auth, so asymmetric signing keys work) or nothing. Every function has `verify_jwt = false` and checks its caller itself.

- Secret key `sb_secret_…` (Supabase › API Keys › Secret keys): full access. Only on servers: Edge Functions read it from `SUPABASE_SECRET_KEYS` (set by Supabase), the packager / `publish_episode.py` from `SUPABASE_SECRET_KEY`, the cron from Vault (`kahani_secret_key`). Never in the app, the admin panel or on a machine where an AI agent runs (agents use a scoped `kh_` key). The legacy `SUPABASE_SERVICE_ROLE_KEY` is only a fallback where no secret key exists (old projects, local tests); once a secret key exists the functions ignore it.
- Publishable key `sb_publishable_…`: public. In the app (`SUPABASE_PUBLISHABLE_KEY`) and the admin panel (`VITE_SUPABASE_PUBLISHABLE_KEY`); row level security decides what it can do. The old names `SUPABASE_ANON_KEY` / `VITE_SUPABASE_ANON_KEY` are still read as fallbacks.
- `MEDIA_TOKEN_SECRET`: same value in the Worker and the Edge Functions. Changing it logs every player out of current streams (they just fetch a new token).
- R2 access keys: only in Edge Function secrets and on the packager machine.
