# Kahani

Kahani is a short vertical video app for Android and iPhone. The intended launch has Hindi stories, English menus, guest playback, no ads and no paid features. The audience is teens and adults aged 13 and up.

Read [the free launch report](docs/store/independent-audit/free-launch.md) and [owner checklist](docs/store/independent-audit/owner-checklist.md) first. The hosted services and previous audit may still reflect the earlier monetized plan.

The product has three parts that live in this one folder:

| Part | What it is | Runs on |
|---|---|---|
| **App** (`app/`) | Flutter app for Android and iOS: Home, series, vertical player, Shorts, downloads | phones |
| **Admin panel** (`admin/`) | web panel to manage genres, series, episodes and shorts, upload videos, approve Hermes uploads, publish the catalog | Cloudflare Pages (static) |
| **Backend** (`backend/`) | Supabase (database, sign-in, Edge Functions), a Cloudflare Worker in front of a **private** R2 bucket (catalog + encrypted HLS video), and a Python packaging worker (ffmpeg) | Supabase, Cloudflare, any Linux box |

How it fits together: the admin panel (or the Hermes agent) uploads a video → the packager turns it into
AES-encrypted HLS on R2 → `publish-catalog` writes `catalog/v1.json` to the CDN → the app reads the catalog
from the CDN and, right before playing, asks `video-token` for a short-lived signed URL that the Worker
checks on every playlist, segment and key. Built for 10k installs on day 1 and 100k later
(see [`docs/SCALING.md`](docs/SCALING.md)).

## Quick start (demo mode, no accounts needed)

**Flutter app** with sample stories and simulated sign-in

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

For production configuration, use the [Flutter guide](app/README.md) and [store forms](docs/store/forms.md).

## Folders

```
app/                          Flutter app (Android + iOS)
  lib/config.dart             every setting (backend, media domain, store, limits, links)
  lib/SCREENS.md              which file is which screen, and what each one uses
  lib/services/               video tokens, downloads (offline HLS), sync, screen security
  config/prod.example.json    template for the private release configuration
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
  store/independent-audit/    current free release report, checklist and verification tools
  CONTENT_CONTRACT.md         catalog format, episode fields, every API
  SCALING.md                  traffic and cost estimates (10k / 100k daily users)
screenshots/                  app screenshots (demo data)
```

## Documentation

| Read this | When |
|---|---|
| [Free launch checklist](docs/store/independent-audit/owner-checklist.md) | current publishing requirements and handoff |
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

- Select an interest or skip setup, review the age and privacy notice and choose whether to sign in. Optional usage and crash reporting start off.
- Explore Home, search by title or code, play vertical episodes, swipe through Shorts and share available stories.
- Watch released free episodes with no ad breaks or payment. The app filters paid and exclusive content even in cached results. It does not grant access to restricted media.
- Save series and watch progress, use light and dark mode, and manage up to five offline downloads in My List.
- Review the terms and privacy policy, get help or delete guest or account data in Profile.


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
   This uses sample videos and simulated sign-in. A store build requires actual media on the configured backend.


### App settings (`app/config/prod.json`)

Start with `app/config/prod.example.json` for a release. Keep private configuration out of source control. Leave phone sign-in and demo content off. The store preflight rejects paid settings.

| Key | Default | What it does |
|---|---|---|
| `APP_NAME` | `Kahani` | name inside the app |
| `APP_VERSION` | `1.0.0` | version shown in Profile (keep in step with `pubspec.yaml`) |
| `SUPABASE_URL`, `SUPABASE_PUBLISHABLE_KEY` | empty = demo stories | content backend, anonymous + phone sign-in, video tokens. The **publishable** key (`sb_publishable_…`), sent in the `apikey` header only (never as a Bearer). The old name `SUPABASE_ANON_KEY` is still read when it is empty (legacy anon key: retired by Supabase in 2027) |
| `MEDIA_BASE_URL` | empty | media Worker domain, e.g. `https://media.yourdomain.com` (catalog, posters, video) |
| `FUNCTIONS_URL` | `<SUPABASE_URL>/functions/v1` | Edge Functions base |
| `GOOGLE_WEB_CLIENT_ID` | empty | Google sign-in when configured with each platform |
| `PHONE_LOGIN` | `false` | phone sign-in is disabled for launch |
| `ADS_ENABLED`, `PREMIUM_ENABLED` | `false` | release guard values only. The plugins, ad placements and purchase routes are absent. |
| `FREE_DOWNLOAD_LIMIT` | `5` | offline episodes a free viewer keeps at once |
| `SHARE_BASE_URL` | empty | share-link Worker, e.g. `https://kahani-links.<account>.workers.dev`; shares look like `<base>/k482` (empty = app code + store link) |
| `SUPPORT_EMAIL` | empty | Help & feedback address; empty or malformed = the row is hidden |
| `TERMS_URL`, `PRIVACY_URL` | empty | legal pages (both stores require a privacy policy; set them for every store build). Empty or malformed = those links are hidden (Profile, paywall, first-run notice show plain text) and release builds log a warning |

### Verification

Run `bash app/scripts/build_release.sh --check` from the project root before a store build. See [the free launch report](docs/store/independent-audit/free-launch.md) for automated checks and remaining manual work. A signed device test and actual reviewable stories are required before submission.

[Reintroducing monetization](docs/store/independent-audit/later/README.md) requires a separately built and reviewed update. The backend retains its earlier access controls.
