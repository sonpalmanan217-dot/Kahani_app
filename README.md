# Kahani app (first version)

Hindi mythology **story videos** for **katha.untold** and **ansuni.kathayein**, in one Android app
(iOS from the same code later). Free with AdMob ads. Premium is built but switched off for launch.

## What's in it

- **Look:** dark "temple at dusk" theme, gold and saffron, Tiro Devanagari titles and Mukta text (both bundled, free OFL fonts). Stories without a poster get generated mythic artwork instead of a blank box.
- **Home:** big "आज की कहानी" card, continue watching (with progress), "tomorrow's story" (unlock early with a rewarded ad), one shelf of 9:16 story cards and series per Instagram page.
- **कथाएँ tab:** full-screen vertical feed like Reels: swipe up for the next story, tap to pause, hold for 2x, scrub the progress bar, auto-plays the next part, resumes where you left off. 16:9 stories get a full-screen landscape button.
- **Offline:** save stories (mp4) and watch without internet (5 at a time, change with `FREE_DOWNLOAD_LIMIT`). The app also opens offline with the last loaded list.
- **Search:** Hindi or Hinglish ("kumbhkaran", "shiv", "महाभारत"), with quick tags.
- **Ads (AdMob):** banner on the home screen; a full-screen ad when swiping to a new story after every 2 stories watched (at most every 3 minutes); rewarded ad to unlock tomorrow's story. Never in the middle of a story.
- **Share:** every story shares as a link; `kahani://episode/<id>` opens that story.
- **Content:** bundled demo stories until you connect Supabase; Hermes publishes real episodes (see `docs/CONTENT_CONTRACT.md`).

## Folders

```
app/                     Flutter app
  lib/config.dart        every setting (ads, backend, limits)
  config/example.json    copy to config/prod.json and fill in
  assets/demo_feed.json  demo stories (short placeholder video clips)
  assets/fonts/          Tiro Devanagari Hindi + Mukta (OFL licence files included)
backend/supabase/schema.sql       tables, read rules, storage bucket
backend/hermes/publish_episode.py Hermes upload script (Python, no extra packages)
docs/CONTENT_CONTRACT.md          episode fields and publishing flow
```

## 1. Run it on your Android phone (about 30 minutes the first time)

1. Install **Flutter** (stable, 3.50 or newer): https://docs.flutter.dev/get-started/install
2. Install **Android Studio**, open it once, let it install the Android SDK, then run `flutter doctor --android-licenses` and accept.
3. Check: `flutter doctor` shows a green tick for Flutter and Android.
4. On the phone: Settings > About > tap Build number 7 times > Developer options > USB debugging ON. Plug it in.
5. Run:
   ```
   cd app
   flutter pub get
   flutter run
   ```
   You'll see the demo stories and Google **test** ads (labelled "Test Ad"). That's expected.

Tests: `flutter test` (12 tests: rules, ads policy, feed, deep links, home, story player, search and stories tab).

## 2. Switch to your AdMob account

In AdMob: **Apps > Add app > Android**, then create 3 ad units: **Banner**, **Interstitial**, **Rewarded**.

1. App ID (has a `~`): add to `app/android/gradle.properties`:
   ```
   ADMOB_APP_ID=ca-app-pub-XXXXXXXXXXXXXXXX~YYYYYYYYYY
   ```
2. Ad unit IDs (have a `/`): `cp config/example.json config/prod.json`, then fill
   `ADMOB_BANNER_ANDROID`, `ADMOB_INTERSTITIAL_ANDROID`, `ADMOB_REWARDED_ANDROID`.
3. Run with them: `flutter run --dart-define-from-file=config/prod.json`
4. While testing your own ads, add your phone as a **test device** in AdMob (Settings > Test devices) so you don't click your own live ads, which can get the account suspended.
5. Before going live, AdMob asks for an `app-ads.txt` on the developer website you list in Play Console.

Leave the unit IDs empty and the app falls back to test ads, so a mistake never shows blank screens.

## 3. Connect real content (Supabase, free tier is enough)

1. Create a project at https://supabase.com.
2. SQL Editor > paste `backend/supabase/schema.sql` > Run.
3. Project Settings > API: copy the **URL** and **anon** key into `config/prod.json` (`SUPABASE_URL`, `SUPABASE_ANON_KEY`).
4. On the Hermes server, set `SUPABASE_URL` and `SUPABASE_SERVICE_ROLE_KEY` as environment variables, then after each story:
   ```
   python3 backend/hermes/publish_episode.py --meta episode.json --video story.mp4 --poster poster.jpg
   ```
   Approve in Supabase (status = published) or add `--approve`. Details: `docs/CONTENT_CONTRACT.md`.
5. **Video hosting:** Supabase's free plan has small storage and bandwidth limits, and video uses a lot.
   It's fine for testing. Before real traffic, put videos on a video CDN (for example Bunny Stream or
   Cloudflare R2/Stream) and publish with `--video-url https://...` instead of `--video`. Check their current prices.

## 4. Build for Google Play

1. **Pick the app id now**: in `app/android/app/build.gradle.kts` change `applicationId = "com.kahani.kahani"` to your own (e.g. `com.yourname.kahani`). It can never change after the first upload.
2. App name: `android:label` in `app/android/app/src/main/AndroidManifest.xml` and `APP_NAME` in `config/prod.json`.
3. Icon: replace `app/android/app/src/main/res/mipmap-*/ic_launcher.png` (or use the `flutter_launcher_icons` package).
4. Signing key (once, keep it safe forever):
   ```
   keytool -genkey -v -keystore ~/kahani-upload.jks -keyalg RSA -keysize 2048 -validity 10000 -alias upload
   ```
   Create `app/android/key.properties`:
   ```
   storeFile=/full/path/to/kahani-upload.jks
   storePassword=...
   keyAlias=upload
   keyPassword=...
   ```
5. Build: `flutter build appbundle --dart-define-from-file=config/prod.json`
   Upload `app/build/app/outputs/bundle/release/app-release.aab` to Play Console.
   New personal Play accounts need a closed test with 12 testers for 14 days first.

## Settings (`config/prod.json`)

| Key | Default | What it does |
|---|---|---|
| `ADMOB_*_ANDROID` | Google test ids | your ad units |
| `ADS_ENABLED` | `true` | turn all ads off |
| `INTERSTITIAL_EVERY` | `2` | full-screen ad after this many stories watched (30 s or more counts) |
| `INTERSTITIAL_GAP_MINUTES` | `3` | minimum gap between full-screen ads |
| `FREE_DOWNLOAD_LIMIT` | `5` | offline stories kept at once |
| `SUPABASE_URL`, `SUPABASE_ANON_KEY` | empty = demo stories | content backend |
| `SHARE_BASE_URL` | empty | your link domain (Branch/OneLink or site), shares as `<base>/<episodeId>` |
| `PREMIUM_ENABLED` | `false` | turns on the Premium tab (₹99/₹499 plans) |
| `REVENUECAT_ANDROID_KEY` | empty | real subscriptions once Premium is on; without it Premium is a demo switch |

## Not in this version

- **Daily push notification:** needs Firebase Cloud Messaging; add after launch.
- **Premium payments:** code is ready (RevenueCat); needs Play billing setup and `PREMIUM_ENABLED=true`.
- **Clickable share links for people without the app:** needs a link domain (Branch, AppsFlyer OneLink or your own site). Until then shares use `kahani://`, which only opens for people who have the app.
- **Streaks, English UI, iOS release.**
- **Locking video files:** video URLs are public. Fine for a free app; add signed URLs when Premium-only content matters.
- **Picture-in-picture and background play:** videos pause when the app is closed.

## Not verified yet

The code passes `flutter analyze` and `flutter test`, but no Android APK was built where it was written
(the Android SDK wasn't installed there). The first `flutter run` on your machine is the first real device test.
If it fails, send the error.
