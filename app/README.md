# Kahani (Flutter app)

Short vertical story videos in Hindi and English, for Android and iOS from one codebase.
The project overview, store publishing steps and the full settings table are in the
[root README](../README.md). This page is the quick developer guide.

## Run

```
flutter pub get
flutter run                                              # demo stories, test ads, demo sign-in (1234)
flutter run --dart-define-from-file=config/prod.json     # your backend, ads and store keys
```

Copy `config/example.json` to `config/prod.json` first. Every key is optional; see `lib/config.dart`.
With no keys at all the app is a self-contained demo: bundled `assets/demo_feed.json`, sample mp4 URLs played
directly, demo OTP `1234`, Google test ads, demo Premium switch (debug builds only).

## Backend keys (phase 2)

| Key | What it turns on |
|---|---|
| `SUPABASE_URL`, `SUPABASE_PUBLISHABLE_KEY` (`sb_publishable_…`; old name `SUPABASE_ANON_KEY` still read as a fallback) | Supabase (key in `apikey` only; `Authorization` = the user's access token or nothing, see `lib/services/supabase_headers.dart`): catalog fallback (REST), anonymous sign-in on first launch, phone OTP that upgrades the anonymous user, account sync, view counts |
| `MEDIA_BASE_URL` | Cloudflare media Worker, e.g. `https://kahani-media.<account>.workers.dev`: catalog from `catalog/v1.json` (ETag), poster paths `p/...` |
| `FUNCTIONS_URL` | Edge Functions base; default `SUPABASE_URL/functions/v1` (`video-token`) |
| `OFFLINE_GRACE_DAYS` | days a downloaded non-free episode plays without re-checking the entitlement (default 7) |

How the app talks to the backend:

- **Catalog**: `MEDIA_BASE_URL/catalog/v1.json` with `If-None-Match` → Supabase REST → last copy cached on the phone
  (`lib/data/content_repository.dart`).
- **Identity**: `signInAnonymously` (`POST /auth/v1/signup`) on first launch, so every install has a user id; phone OTP
  links the number to that same user (`PUT /auth/v1/user` + verify `phone_change`; falls back to a normal SMS sign-in when
  the number already has an account). Tokens are refreshed before expiry (`lib/services/auth_service.dart`).
  RevenueCat runs with `appUserId` = that Supabase user id (`Purchases.logIn`).
- **Playback**: right before play / preload the app asks `video-token` for a signed HLS URL (cached per episode until
  10 minutes before it expires; refreshed after a failed / expired stream). URLs are never logged or stored
  (`lib/services/video_token_service.dart`, `lib/services/video_pool.dart`).
- **Rewarded unlock**: the rewarded ad carries AdMob SSV options `user_id` + `custom_data = userId|episodeId`; the next
  `video-token` call sends `ad_unlocked: true` and retries briefly while Google's SSV callback reaches `admob-ssv`.
- **Anti-piracy**: Android `FLAG_SECURE` while Player / Shorts video is on screen (`MainActivity.kt`, channel
  `kahani/secure`); iOS blurs the video with a message while the screen is recorded or mirrored (`AppDelegate.swift`);
  faint moving viewer-id watermark when `video-token` says `watermark: true` (`lib/design/widgets/secure_video.dart`).
- **Offline**: 480p rendition of the encrypted HLS stream with a 7-day offline token; segments stay AES-128 encrypted,
  the key is sealed with a per-install secret (`secure/`, excluded from backups), and playback goes through a
  `127.0.0.1` server on a random port with a per-session path token (`lib/services/offline_hls.dart`). Non-free
  downloads re-check Premium / ad unlock on open, with the 7-day grace. Cleartext is allowed for 127.0.0.1 only
  (`res/xml/network_security_config.xml`, iOS `NSAllowsLocalNetworking`).
- **Sync** (phone sign-in only): My List, likes (`toggle_like` RPC), progress (batched every 30 s and on app pause).
  `bump_view` after 5 s watched, once per episode per session (`lib/services/user_sync.dart`).

## Release builds

Always obfuscate store builds and keep the symbol files (needed to read crash stack traces; do not ship them):

```
flutter build appbundle --release --obfuscate --split-debug-info=build/symbols/android \
  --dart-define-from-file=config/prod.json
flutter build ipa --release --obfuscate --split-debug-info=build/symbols/ios \
  --dart-define-from-file=config/prod.json
```

- Android release builds are shrunk/obfuscated by R8 (on by default for `flutter build` release; do not pass
  `--no-shrink`). Plugins ship their own keep rules.
- Upload `build/symbols/**` to your crash reporter (or keep them privately with the release tag); to read a stack
  trace locally: `flutter symbolize -i <trace.txt> -d build/symbols/android/app.android-arm64.symbols`.
- The app never prints media URLs or tokens; leave it that way when adding logs (`debugPrint` error *types* only).

## Check

```
flutter analyze     # no issues
flutter test        # 82 tests (incl. test/catalog_fixture_test.dart: the publish-catalog fixture)
```

| Test file | What it covers |
|---|---|
| `test/models_test.dart` | demo feed parse, artwork exists, JSON round-trip, catalog: app codes, search, ordering, From Instagram row, For you |
| `test/rules_test.dart` | lock rules (free / ad / premium / not out yet = hidden), streak maths, ad-break policy, Shorts ad slots, retry backoff, deep-link parsing |
| `test/services_test.dart` | AccessController (ad unlocks persist, Premium opens all), UserPrefs (streak, progress, history, settings), download limit (free vs Premium, in-flight counting, failures), AdService gating, DeepLinkController |
| `test/flows_test.dart` | widget tests: onboarding → Home (Later, and demo OTP), Home sections, Hindi + dark + 1.3× text, Search app-code match, My List tabs, Profile toggles and language |
| `test/phase2_test.dart` | video-token cache (10-min refresh, joined calls, 401 refresh, 403 denial, ad-claim retry, legacy fallback, demo direct), catalog fallback order CDN → REST → cache + ETag/304 + poster paths, HLS playlist rewrite, key vault, loopback server path token / file allow-list / ranges, encrypted HLS download + 7-day grace, watermark visibility rules, FLAG_SECURE holds + iOS capture blur, anonymous sign-in → phone upgrade, token refresh, account sync + bump_view |
| `test/smoke_test.dart` | app boots; returning viewer lands on the tabs; every string works in both languages |

Widget tests start `KahaniApp(platformServices: false)` with the demo feed read from disk
(`test/test_app.dart`), so they never call the ads SDK, RevenueCat, deep-link plugins or the video player.

## Where things live

```
lib/main.dart              bootstrap, providers, theme mode, deep links
lib/config.dart            every --dart-define setting
lib/app/routes.dart        route table + AppNav helpers (screens navigate only through these)
lib/app/shell.dart         bottom tabs: Home, Shorts, My List, Profile
lib/app/deep_links.dart    kahani://, https share links
lib/design/                tokens (colours, type, spacing, KAccent), theme, motion, shared widgets
lib/l10n/strings.dart      every visible string, English + Hindi: S.of(context).xxx
lib/models/                Genre, Series, Episode, Short (see docs/CONTENT_CONTRACT.md)
lib/data/                  Supabase REST or bundled demo feed, offline cache
lib/state/                 Catalog, UserPrefs, AccessController, rules.dart (pure, tested logic)
lib/services/              ads (SSV), premium (RevenueCat), downloads + offline HLS server, auth (anonymous + OTP),
                           video tokens, screen security, account sync, share, video pool
lib/screens/               one folder per screen; lib/SCREENS.md maps them to the designs
```

## House rules

- All copy goes through `S.of(context)` in both languages. No hard-coded user-visible text.
- Colours come from `context.colors` (light/dark tokens). The few fixed colours that are the same in both
  themes (share green, gold on black, liked red) are in `KAccent`.
- Import Material as `package:material_ui/material_ui.dart`. If you also use our `Thumb` widget, add
  `hide Thumb` (Material exports a slider `Thumb` too).
- Video controllers only come from `VideoPool` (at most 3 alive). Wrap video in a `RepaintBoundary`.
- Loading = shimmer skeletons, never spinners. Respect `MediaQuery.disableAnimations` (fades only).
- Heroes on tab screens sit under `HeroMode(enabled: thisTabIsVisible)`, since all tabs share one route.
