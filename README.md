# Kahani

Short vertical **story videos** in Hindi and English (mythology, suspense, romance, facts, horror, history,
motivation, devotional) in 1–2 minute episodes. Free with ads, plus an optional **Premium** subscription.

The product has three parts that live in this one folder:

| Part | What it is | Runs on |
|---|---|---|
| **App** (`app/`) | Flutter app for Android and iOS: Home, series, vertical player, Shorts, downloads, ads, Premium | phones |
| **Admin panel** (`admin/`) | web panel to manage genres, series, episodes and shorts, upload videos, approve Hermes uploads, publish the catalog, give complimentary Premium | Cloudflare Pages (static) |
| **Backend** (`backend/`) | Supabase (database, sign-in, Edge Functions), a Cloudflare Worker in front of a **private** R2 bucket (catalog + encrypted HLS video), and a Python packaging worker (ffmpeg) | Supabase, Cloudflare, any Linux box |

How it fits together: the admin panel (or the Hermes agent) uploads a video → the packager turns it into
AES-encrypted HLS on R2 → `publish-catalog` writes `catalog/v1.json` to the CDN → the app reads the catalog
from the CDN and, right before playing, asks `video-token` for a short-lived signed URL that the Worker
checks on every playlist, segment and key. Built for 10k installs on day 1 and 100k later
(see [`docs/SCALING.md`](docs/SCALING.md)).

## Quick start (demo mode, no accounts needed)

**App** (needs Flutter; plays bundled demo stories with Google test ads):

```sh
cd app
flutter pub get
flutter run
```

**Admin panel** (needs Node.js 20+; fake in-memory data, any e-mail/password signs in):

```sh
cd admin
npm install
npm run demo          # http://localhost:5173
```

Going live (Supabase, Cloudflare, AdMob, RevenueCat, the stores): follow
**[`docs/LAUNCH_CHECKLIST.md`](docs/LAUNCH_CHECKLIST.md)** step by step.

## Folders

```
app/                          Flutter app (Android + iOS)
  lib/config.dart             every setting (backend, media domain, ads, store, limits, links)
  lib/SCREENS.md              which file is which screen, and what each one uses
  lib/services/               video tokens, downloads (offline HLS), ads, Premium, sync, screen security
  config/example.json         copy to config/prod.json and fill in
  assets/                     demo feed, artwork, fonts (Poppins + Noto Sans Devanagari)
  test/                       unit + widget tests
admin/                        admin panel (Vite + React + TypeScript), see admin/README.md
backend/
  supabase/schema.sql         database v4: tables, row level security, RPCs (re-runnable)
  supabase/seed.sql           demo content + the "make me admin" SQL
  supabase/functions/         Edge Functions: video-token, publish-catalog, r2-upload-url,
                              revenuecat-webhook, admob-ssv, delete-account, merge-guest, track,
                              hermes (AI agent API: JSON + MCP) (+ .env.example for their secrets)
  supabase/tests/             SQL + RLS tests on a throwaway local Postgres
  cloudflare/                 media Worker (tokens, playlist rewrite, edge cache) + load test
  cloudflare-links/           share-link Worker: landing page for /k482 and /e/<id>, App/Universal Links files
  media/                      packaging: package_hls.py, package_incoming.py (job worker), r2.py
  hermes/                     Hermes agents: README (keys, MCP setup), kahani.py upload client, e2e test
docs/
  LAUNCH_CHECKLIST.md         every owner step, in order, copy-paste
  CONTENT_CONTRACT.md         catalog format, episode fields, every API
  SCALING.md                  traffic and cost estimates (10k / 100k daily users)
screenshots/                  app screenshots (demo data)
```

## Documentation

| Read this | When |
|---|---|
| [`docs/LAUNCH_CHECKLIST.md`](docs/LAUNCH_CHECKLIST.md) | setting everything up for real, launch-day checks, costs |
| [`docs/CONTENT_CONTRACT.md`](docs/CONTENT_CONTRACT.md) | what an episode looks like, how Hermes publishes, every API |
| [`docs/SCALING.md`](docs/SCALING.md) | how the system handles 10k–100k users and what it costs |
| [`admin/README.md`](admin/README.md) | running and deploying the admin panel |
| [`backend/supabase/README.md`](backend/supabase/README.md) | schema, functions, tests |
| [`backend/cloudflare/README.md`](backend/cloudflare/README.md) | the media Worker, R2, load test |
| [`backend/cloudflare-links/README.md`](backend/cloudflare-links/README.md) | the share-link page (Instagram → install → that part) |
| [`backend/media/worker_package.md`](backend/media/worker_package.md) | the video packaging server |
| [`backend/hermes/README.md`](backend/hermes/README.md) | giving Hermes AI agents a key, MCP setup, uploading videos from an agent |
| [`app/lib/SCREENS.md`](app/lib/SCREENS.md) | the app's screens and code map |

## Checks (all must stay green)

```sh
cd app && flutter analyze && flutter test                      # app
cd admin && npm run lint && npm test && npm run build           # admin panel
backend/supabase/run_all_tests.sh                               # seed + SQL/RLS + Edge Functions (needs postgresql@16, deno)
cd backend/cloudflare && npm test                               # media Worker
python3 -m unittest discover -s backend/media/tests            # packaging (needs ffmpeg)
```

## The app

### What viewers get

- **Look:** clean white/grey/near-black chrome so the artwork does the talking. Saffron only for play,
  progress and links; gold only for Premium. Light and dark mode (System / Light / Dark). Poppins + Noto Sans
  Devanagari are bundled (free OFL fonts), so Hindi looks right everywhere.
- **First open:** Splash → Language (English / हिंदी) → pick 3+ genres → optional phone sign-in ("Later" skips it)
  → Home. If someone arrives from an Instagram link, setup is skipped and that episode opens first.
- **Home:** search bar (stories or app codes like `K482`), genre chips that filter in place, Today's pick,
  **From Instagram · Part 2s**, Continue watching (with progress), a banner ad, "Popular in …" shelves and
  New episodes. Pull to refresh; grey shimmer while loading, never spinners.
- **Series page:** poster header (with trailer if there is one), Continue / Play, My List, Download, Share and
  the full episode list showing what's watched, in progress, free, ad-unlockable or Premium.
- **Player:** full-screen vertical swipe between episodes (next one preloaded), tap to pause, double-tap to like,
  hold for 2×, scrub bar, Episodes sheet, EN · हिं switch, share. At the end: **Next up** with a 3-second
  autoplay ring, cancel / play now, "Put it on your Status" and a small sponsored card.
- **Ads (AdMob):** a short ad break after every 3 finished episodes (at most one every 3 minutes, never
  mid-story), a rewarded ad that unlocks the next 3 locked parts of a series (`AD_UNLOCK_EPISODES`), a
  native ad after every 6th Short, a banner on Home. Google's consent form (UMP) is shown before any ad. Premium viewers never see ads.
- **Unlock sheet & Premium:** "Watch a short ad" or "Get Premium" (every part, no ads, exclusive series).
  Yearly / monthly plans with a 7-day trial; prices come from the store through RevenueCat, with restore
  purchases and the auto-renew notice. New episodes come out for everyone at `publish_at` (no early access).
- **Shorts tab:** endless vertical clips, each with **Watch full story · N episodes** (opens episode 1).
- **App codes & links:** reels show a code like `K482`. Typing it in Search jumps to that episode, and
  `kahani://episode/<id>`, `kahani://code/K482` and `https://<your domain>/k482` open it straight away.
- **Share sheet:** poster image or 15-second clip, editable caption with the link, WhatsApp Status /
  Instagram Story / WhatsApp chat / Copy link.
- **My List:** Saved, Downloads (watch without internet; 5 at a time for free viewers, unlimited for Premium)
  and History.
- **Profile:** watch streak (days in a row with a week view), language, daily reminder (saved as a setting for
  now), autoplay, dark mode, invite friends, help, privacy options, terms, sign in / out.
- **Smooth:** shared-element zooms from thumbnails, springy sheets, press feedback with a light haptic, at most
  3 video players alive at once. "Reduce motion" in phone settings swaps every animation for a simple fade.
- **Content:** bundled demo stories until you connect the backend; then the catalog comes from the CDN and
  every video is an encrypted, token-protected stream.

### Run the app on a phone (about 30 minutes the first time)

1. Install **Flutter** (stable, 3.50 or newer): https://docs.flutter.dev/get-started/install
2. **Android:** install Android Studio, open it once so it installs the Android SDK, then run
   `flutter doctor --android-licenses` and accept. On the phone: Settings > About > tap Build number 7 times >
   Developer options > USB debugging ON. Plug it in.
3. **iPhone (Mac only):** install Xcode from the App Store and CocoaPods (`brew install cocoapods`). Open
   `app/ios/Runner.xcworkspace` once, pick your team under Signing & Capabilities, and plug the phone in.
4. Check: `flutter doctor` shows green ticks for what you installed.
5. Run:
   ```
   cd app
   flutter pub get
   flutter run
   ```
   You'll see the demo stories and Google **test** ads (labelled "Test Ad"). That's expected. The demo sign-in
   code is **1234**, and in debug builds Premium is a demo switch (no real payment).

Checks: `flutter analyze` (clean) and `flutter test` (unit + widget tests: feed parsing, lock rules, ad policy,
streaks, search and app codes, deep links, downloads, video tokens, catalog sources, offline HLS, anti-piracy).
Tests use the demo feed and never touch ads, the store or video plugins.

### App settings (`app/config/prod.json`)

Nothing is required: leave everything empty and the app runs on demo stories, test ads, demo sign-in and demo
Premium. Fill in what you have and run or build with `--dart-define-from-file=config/prod.json`.

| Key | Default | What it does |
|---|---|---|
| `APP_NAME` | `Kahani` | name inside the app |
| `APP_VERSION` | `1.0.0` | version shown in Profile (keep in step with `pubspec.yaml`) |
| `SUPABASE_URL`, `SUPABASE_PUBLISHABLE_KEY` | empty = demo stories | content backend, anonymous + phone sign-in, video tokens. The **publishable** key (`sb_publishable_…`), sent in the `apikey` header only (never as a Bearer). The old name `SUPABASE_ANON_KEY` is still read when it is empty (legacy anon key: retired by Supabase in 2027) |
| `MEDIA_BASE_URL` | empty | media Worker domain, e.g. `https://media.yourdomain.com` (catalog, posters, video) |
| `FUNCTIONS_URL` | `<SUPABASE_URL>/functions/v1` | Edge Functions base |
| `OTP_LENGTH` | `6` | digits in the SMS code (demo always uses 4: `1234`) |
| `ADS_ENABLED` | `true` | turn all ads off |
| `ADMOB_BANNER_ANDROID` / `_IOS` | Google test id | Home banner |
| `ADMOB_INTERSTITIAL_ANDROID` / `_IOS` | Google test id | ad break between episodes |
| `ADMOB_REWARDED_ANDROID` / `_IOS` | Google test id | "watch a short ad" unlock |
| `ADMOB_NATIVE_ANDROID` / `_IOS` | Google test id | Shorts, Next up and ad-break cards |
| `AD_UNLOCK_EPISODES` | `3` | parts one rewarded ad unlocks (same value as the Edge Function secret) |
| `INTERSTITIAL_EVERY` | `3` | ad break after this many finished episodes |
| `INTERSTITIAL_GAP_MINUTES` | `3` | minimum gap between ad breaks |
| `SHORTS_NATIVE_AD_EVERY` | `6` | a native ad after every N Shorts |
| `PREMIUM_ENABLED` | `true` | `false` = ads-only build; Premium-only episodes become ad-unlockable |
| `REVENUECAT_ANDROID_KEY`, `REVENUECAT_IOS_KEY` | empty | real subscriptions; empty = demo switch in debug, Premium hidden in release |
| `PREMIUM_ENTITLEMENT` | `premium` | RevenueCat entitlement id |
| `FREE_DOWNLOAD_LIMIT` | `5` | offline episodes a free viewer keeps at once |
| `SHARE_BASE_URL` | empty | share-link Worker, e.g. `https://kahani-links.<account>.workers.dev`; shares look like `<base>/k482` (empty = app code + store link) |
| `SUPPORT_EMAIL` | empty | Help & feedback address; empty or malformed = the row is hidden |
| `TERMS_URL`, `PRIVACY_URL` | empty | legal pages (both stores require a privacy policy; set them for every store build). Empty or malformed = those links are hidden (Profile, paywall, first-run notice show plain text) and release builds log a warning |

The AdMob **App IDs** (with a `~`) are not in this file; they go into the platform projects (`docs/LAUNCH_CHECKLIST.md` step 6).

Ads, subscriptions, Supabase, Cloudflare and the two stores: [`docs/LAUNCH_CHECKLIST.md`](docs/LAUNCH_CHECKLIST.md)
(steps 1–11) has the complete, ordered instructions, including the AdMob server-side verification URL and the
RevenueCat webhook.

## Not in this version

- **Push notifications:** the daily reminder is only a saved setting; sending it needs Firebase Cloud Messaging.
- **Google sign-in:** shows "coming soon". Phone OTP works through Supabase.
- **Direct posting to WhatsApp Status / Instagram Story:** both open the system share sheet with the poster
  or clip attached; the viewer picks the app.
- **Voice search** (the mic in the design): no speech-to-text package yet.
- **Undo after removing from My List, removing single History items, listing downloads still in progress.**
- **Trailer length** on the series page (the content contract has no trailer duration yet).
- **Picture-in-picture and background play:** videos pause when the app is closed.
- **The ad-break count** only goes up when an episode plays to the end, not when you swipe away early.

## Not verified yet

Every test suite passes (see "Checks" above), but no Android or iOS build was made where it was written
(no Android SDK or Xcode there), and the backend was tested against a local Postgres, a local Worker
(`wrangler dev`) and fakes, not a live Supabase/Cloudflare account. Real ads, purchases, video playback, downloads and share targets need a phone.
The first `flutter run` on your machine is the first real device test. If something fails, send the error.
