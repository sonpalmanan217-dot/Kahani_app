# Submit Kahani today: step by step

> **Free launch update, 15 December 2026.** This version is free: no ads, no subscriptions, no in-app purchases and no paid parts. Advertising and Premium steps are kept only under [Later update (not this release)](#later-update-not-this-release) at the end of this file. Do not configure them for this version. The linked checklist supersedes conflicting setup and submission advice. See the [current release checklist](store/independent-audit/owner-checklist.md) and follow it for this release.

Do the steps in order. Each step says roughly how long it takes. Tell Claude when a step is done or when you have values to paste. Never paste the Supabase **secret** key (`sb_secret_…`), R2 secret keys, keystore passwords or `.p8` files into chat; put those only where the step says.

> **What "submit today" really needs:** the reviewers at Google and Apple will open the app and use it, so the backend must be live and have **real stories in it**. A release build never shows the demo stories. Plan on one long day (about 8–10 hours of work). The wait you can't control is the Play **account verification** (step 1.1), so start it first. The free version needs no Apple Paid Apps Agreement, no AdMob account and no Google payments profile for selling.
>
> **Already live (don't redo):** Supabase project `tewhdppsxegceqlamoqt`, media `https://kahani-media.tracksync.tech`, share links and legal pages `https://kahani.tracksync.tech` (`/privacy`, `/terms`, `/delete-account`, `/support`), admin panel `https://kahani-admin.tracksync.tech`, support e-mail `hello@tracksync.dev`. Don't create a Gmail, a Google Site or a `workers.dev` address: those older instructions are gone.

---

## Step 1 — Start the slow approvals (20 min)
1. **Play Console → Account details / Home:** check that **identity**, **phone number** and **Android device** all show as **verified** (the device check is done in the Play Console app on an Android phone). New personal accounts can't get production access without this, and identity is checked against the payments profile made when you signed up. Also confirm the app id `tech.tracksync.kahani` shows as **registered**.
2. **App Store Connect → Business:** check that no agreement is waiting for acceptance (the free-apps terms are part of the Apple Developer Program License Agreement). The Paid Apps Agreement is not needed for this version.

## Step 2 — Legal pages (publish the free drafts before submitting)
1. The four pages are built from `docs/legal/*.md` and served by the share-link Worker: https://kahani.tracksync.tech/privacy, `/terms`, `/delete-account` and `/support`. Support e-mail: `hello@tracksync.dev` (send it a test mail and check it arrives).
2. The pages published on 15 December 2026 still describe advertising and iPhone subscriptions ([verified versions](store/independent-audit/verification-2026-12-15.md)). Get the four free drafts in `docs/legal/` approved, publish them (owner checklist → Public pages) and run `python3 -B docs/store/independent-audit/check_public.py` before steps 11 and 12. The store forms must say "no ads" only once the live privacy page says the same. A full Worker deployment also includes share-link code. For future legal-only updates, stage the approved HTML with the unchanged production Worker, compare the code and settings before switching traffic, and verify the public URLs.

## Step 3 — Firebase for crash reports (15 min)
1. Go to **console.firebase.google.com** → **Add project** → name **Kahani** → you can turn Google Analytics off → **Create**.
2. Click the **Android** icon → package name **`tech.tracksync.kahani`** → nickname "Kahani Android" → **Register** → **Download `google-services.json`** → skip the remaining screens.
3. Back on the project page → **Add app** → **iOS** → bundle ID **`tech.tracksync.kahani`** → **Register** → **Download `GoogleService-Info.plist`** → skip the rest.
4. Put the files here (they are git-ignored, never committed):
   - `app/android/app/google-services.json`
   - `app/ios/Runner/GoogleService-Info.plist` (just put the file there; do **not** drag it into Xcode or add it to the Runner target: a build step already copies it, and adding it twice fails the build with "Multiple commands produce …GoogleService-Info.plist")
5. In Firebase → **Crashlytics** → click **Enable** for both apps.

## Step 4 — Supabase (45 min)
Follow `docs/LAUNCH_CHECKLIST.md` steps 1, 1b, 1c, 3, 4 and 5. In short:
1. **supabase.com** → New project → region **Mumbai (ap-south-1)** → save the database password somewhere safe. (Already done: project `tewhdppsxegceqlamoqt`.)
   - **Upgrade to Pro before the first store upload.** The Free plan pauses a project after about a week with little traffic and caps Edge Function calls at 500,000 a month. App Review and the 14-day closed test can be quiet for days, and a paused backend shows reviewers an empty app (a Guideline 2.1 rejection). If you stay on Free for now, keep it busy: set up a free uptime monitor (for example UptimeRobot) that opens `https://kahani-media.tracksync.tech/catalog/v1.json` and the `video-token` function every 5 minutes and e-mails you when they fail, and check the Supabase dashboard every day while a build is in review.
2. **SQL Editor** → paste and run `backend/supabase/schema.sql`. Do **not** run the demo part of `seed.sql`; run only its "make me admin" lines after you've signed in to the admin panel once.
3. **Authentication → Providers**: turn on **Anonymous**, **Google** and **Apple** (needs step 1b/1c: Google Cloud OAuth client IDs, and an Apple Sign in key).
4. Deploy the functions and set their secrets (checklist step 3). The free app does not use the AdMob or RevenueCat secrets: leave the values already on the live project as they are and do not add ad unit ids or RevenueCat keys for this release.
5. Turn on the every-minute catalog timer (checklist step 4).
6. Send Claude: **Project URL** and the **Publishable key** (`sb_publishable_…`, Project Settings → API Keys). These two are safe to share. Never the secret key.

## Step 5 — Cloudflare (45 min)
Checklist steps 2, 2b and 5:
1. **R2** → create bucket (location hint **Asia-Pacific**) + CORS from `backend/cloudflare/r2-cors.json`.
2. Deploy the **media Worker** (`backend/cloudflare`).
3. Deploy the **share-link Worker** (`backend/cloudflare-links`). It is live at `https://kahani.tracksync.tech`: it serves the `…/k482` share links and the legal pages.
4. Deploy the **admin panel** to Cloudflare Pages, sign in once, then run the "make me admin" SQL. (Live at `https://kahani-admin.tracksync.tech`.)

## Step 6 — Video packaging on your server (30 min)
Checklist step 8: install Python + ffmpeg on the 12 GB server and run `backend/media/package_incoming.py` as a service. This machine holds the powerful keys, so keep Hermes agents **off** it.

## Step 7 — Put real stories in (1–2 h)
1. In the admin panel: create genres (already in the schema), then **at least 3–5 complete series** (all parts, posters, app codes). Follow the content rules in `docs/VIDEO_BOT_BRIEF.md` (religious stories, dramatised and AI-made content, News).
   - **Every launch part is Free.** Explicitly choose access **Free** for every episode of every series, including part 3 onward (older authoring tools may default to Ad). The free app shows only Free parts of non-exclusive series: an **Ad** or **Premium** part, or any part of an **Exclusive** series, is hidden, so the story stops early and the app codes of later parts do not open. Do not create Exclusive series for this release.
   - The series you name in the review notes needs **at least 3 Free parts in a row** from part 1 and a **working app code**: type the code in the app's reel code field on a release build and check it opens that part.
2. Upload the videos; wait until each job says done; approve them in **Review**; press **Publish catalog**.
3. Open the debug app against the live backend to check a story plays.

## Steps 8 and 9 — skipped for this release
AdMob and Premium (RevenueCat and store subscriptions) are not part of the free launch. Do not set them up, and do not add any AdMob or RevenueCat value to `app/config/prod.json` (the release build refuses them). The old instructions are kept under [Later update (not this release)](#later-update-not-this-release).

## Step 10 — Claude builds the release app (30 min, mostly Claude)
1. **Config**: `app/config/prod.json` (git-ignored) already has the live Supabase, media, share, legal and support values (`https://kahani.tracksync.tech/...`, `hello@tracksync.dev`). Fill in only what is still missing, such as `GOOGLE_WEB_CLIENT_ID` for Google sign-in (see the owner checklist). Every key is explained by the `_comment_…` line above it in `prod.example.json`. Keep `ADS_ENABLED` and `PREMIUM_ENABLED` at `"false"` and leave out every `ADMOB_…`, `ALLOW_TEST_ADS` and `REVENUECAT_…` key: the free build refuses them.
2. **Android upload key** (you run this once, on your Mac, in Terminal). Keep the key **outside the repo**:
   ```sh
   mkdir -p ~/kahani-keys
   keytool -genkeypair -v -keystore ~/kahani-keys/kahani-upload.jks -keyalg RSA -keysize 2048 -validity 10000 -alias upload
   ```
   It asks for a password (use one password for both store and key) and your name/organisation (e.g. "Het Saraiya", city, `IN`). Then create `app/android/key.properties` (git-ignored) with exactly these 4 lines, using the **absolute** path (`echo ~` shows your home folder):
   ```properties
   storeFile=/Users/<your-mac-user>/kahani-keys/kahani-upload.jks
   storePassword=<the password>
   keyAlias=upload
   keyPassword=<the password>
   ```
   (A relative `storeFile` is read from `app/android/`, not `app/android/app/`.) This is the **upload key**: in Play Console keep **Play App Signing** on (the default for new apps), so Google holds the real app-signing key and a lost upload key can be reset through Play support. Still: **back up `kahani-upload.jks` and its password** (password manager + a copy of the file on a USB stick or private cloud drive). Never commit it or paste the password into chat.
3. **Build** (from `app/`): `./scripts/build_release.sh` (both), or `./scripts/build_release.sh android` / `ios`. Add `--check` to only run the checks. It refuses while anything is still a placeholder or empty, or while an ad, billing or RevenueCat setting is present, and says what to fix. The Play upload is `app/build/app/outputs/bundle/release/app-release.aab`.
4. **iPhone**: if `flutter build ipa` fails for signing (no Apple Team set), the script prints the fallback: `flutter build ios --release --config-only --dart-define-from-file=config/prod.json --obfuscate --split-debug-info=build/debug-info/ios` (run it again right before every Archive: without `--obfuscate` the Dart code ships readable), then open `ios/Runner.xcworkspace` → **Signing & Capabilities** → Team (Apple seller "Jay Sohagiya") → **Product → Archive → Distribute → App Store Connect**.

## Step 11 — Google Play submission (45 min)
1. **Create app** → name "Kahani – Short Video Stories", app, free.
2. **Store listing**: short + full description from `docs/store/play-listing.md`, icon `docs/store/app_icon_512.png` (512 × 512, Play's required size), feature graphic `docs/store/play_feature_graphic.png` (rebuild it from live series posters once they exist), at least 2 phone screenshots. Screenshots wait until real stories are live; follow `docs/store/play-listing.md` → "Before using this draft". **Never upload anything from `design-proposals/store-assets/`**: those drafts show an old Hindi screen design, an early-access feature and Premium.
3. **Store settings → Contact details**: e-mail `hello@tracksync.dev`, **Website `https://kahani.tracksync.tech`**.
4. **App content** — Use `https://kahani.tracksync.tech/privacy` and `https://kahani.tracksync.tech/delete-account` after checking the live disclosures. **Contains ads: No. Advertising ID: No.** No in-app purchases. Supply guest steps and review access for restricted flows. Select **13–15**, **16–17** and **18 and over**. Fill in Data safety from the table in `docs/store/forms.md` → "Google Play Data safety", and review artwork, Families rules and the final content rating using the rest of that file.
5. **Countries:** India only for v1 (see the Territory row in `docs/store/forms.md` → "In both consoles").
6. **Pre-launch report** (Test and release → Pre-launch report → Settings): the free build shows no ads, so you can leave it on and read its crash and accessibility results.
7. **Testing → Closed testing** → create track → testers = a **Google Group** → upload the `.aab` → **Send for review**. Then follow `docs/store/forms.md` → Google Play → "Production access" and this tester plan: 15–20 testers so at least 12 stay opted in for **14 days in a row**, real use and feedback, one update that answers it, and the production-access questions written down as you go. Production access is not automatic after 14 days.
8. **The day production is approved:** set `PLAY_LIVE = "true"` in `backend/cloudflare-links/wrangler.toml` and run `npx wrangler deploy` in `backend/cloudflare-links`. Until then the share pages say "Coming soon on Google Play" and never offer a Play install (on purpose: during the closed test the listing is "item not found" for the public). Check `https://kahani.tracksync.tech/k482` on an Android phone without Kahani shows the Google Play button.

## Step 12 — App Store submission (45 min)
1. **App Store Connect → New app** → bundle `tech.tracksync.kahani`, name "Kahani – Short Video Stories", primary language English. Name, subtitle, description, keywords and promo text: `docs/store/appstore-listing.md`.
2. Screenshots: 6.9" (or 6.5") iPhone set, once real stories are live. Follow `docs/store/appstore-listing.md` → "Before using this draft". Never upload anything from `design-proposals/store-assets/`.
3. **Privacy policy URL** `https://kahani.tracksync.tech/privacy`, **Support URL** `https://kahani.tracksync.tech/support`, **Marketing URL** `https://kahani.tracksync.tech`. Copyright: `2026 Jay Sohagiya` (no ©: Apple adds it).
4. **App Privacy** — Keep tracking disabled. Complete the disclosure only after reconciling the signed archive, SDK agreements and actual data flows with [Apple’s tracking definition](https://developer.apple.com/app-store/user-privacy-and-data-use/). Fill it in from the table in `docs/store/forms.md` → "Apple App Privacy" (it matches `app/ios/Runner/PrivacyInfo.xcprivacy`).
5. **Age rating** — Complete the questionnaire using the actual catalogue. Apply the Terms minimum of 13 if the calculated rating is lower and retain a higher result. Verify the encryption exemption for the shipped app. See `docs/store/forms.md`.
6. **No in-app purchases:** do not create or attach any subscription or in-app purchase to this version. The free app has no purchase screen, so an attached product would fail review (Guideline 2.1).
7. **Review notes**: paste the reviewer walkthrough from `docs/store/forms.md` → "Reviewer walkthrough" and put in the real series title (3+ Free parts in a row) and its working app code from step 7.
8. **Pricing and Availability**: price **Free**, countries as in `docs/store/forms.md` (India only for v1). **Untick** "Make this app available on Mac" (Apple silicon) and "Apple Vision Pro": the app was only tested on iPhone. For the **EU trader status** question, see `docs/store/forms.md` → App Store Connect → "Availability and review".
9. Choose the build Xcode uploaded → **Submit for Review**.

---

**After submitting:** Apple usually answers in 1–2 days, Google closed testing in hours to a few days. If either rejects, send Claude the message; most first rejections are a one-line fix. While a build is in review, keep the backend awake (step 4.1).

---

## Later update (not this release)

Everything below is for a separate, reviewed monetized update. **Do none of it for the free launch.** Start from [the restoration notes](store/independent-audit/later/README.md): the free build has no ad or billing SDK, and files named below (for example `app/ios/Flutter/AdMob.xcconfig`) exist only after the restoration patch is applied. Before that update, also: accept the Apple **Paid Apps Agreement** (bank and tax), finish the AdMob **Payments** and **tax info** pages, set up the Google payments profile for selling, put the AdMob unit ids and RevenueCat key in the config, set the AdMob app ids (Android `gradle.properties`, iOS `AdMob.xcconfig`), and update the forms, privacy policy, privacy manifest and review notes.

### Later step 8 — AdMob (30 min)
Checklist step 6:
1. Add **two apps** (Android `tech.tracksync.kahani`, iOS), choose "not yet listed in the store".
2. Create in each: **Rewarded**, **Interstitial**, **Native advanced**, **Banner** units.
3. On both rewarded units set the **SSV callback URL** to your `admob-ssv` function; put the numeric unit ids in the `ADMOB_AD_UNIT_IDS` secret.
4. **Privacy & messaging → GDPR** message: create and publish for both apps. Do **not** create the IDFA message.
5. Copy your **app-ads.txt line** into the share-link Worker's `APP_ADS_TXT` setting and redeploy. Check `https://kahani.tracksync.tech/app-ads.txt` shows it. AdMob finds this file only through the **Website** (Play) and **Marketing URL** (App Store) fields, so set both to `https://kahani.tracksync.tech` (steps 11 and 12).
6. Register only **your own phones** as AdMob test devices (Settings → Test devices), so you never tap your own live ads.
7. Send Claude: the 2 App IDs and the 8 unit IDs (not secret).

### Later step 9 — Premium: store products + RevenueCat (45 min)
Checklist step 7:
1. **App Store Connect** → your app → **Subscriptions** → group "Kahani Premium" → **monthly** + **yearly** (prices in ₹), with review screenshot + note.
2. *(Later, not today)* **Play Console** → Monetize → **Subscriptions**: only for the Android Premium update. (Play also needs an uploaded bundle with the billing permission first; v1 removes it.)
3. **RevenueCat** → project → add both apps → import the products → entitlement **`premium`** → offering **default** → webhook to `revenuecat-webhook`.
4. Send Claude: the two RevenueCat **public SDK keys** (they start with `goog_` / `appl_`). Only the `appl_` key goes into v1 (iPhone sells Premium); keep the `goog_` key for the Android update after the closed test.
5. **Let Apple's reviewer actually get Premium.** Reviewers buy with a sandbox Apple ID. The `revenuecat-webhook` function only counts sandbox purchases when `REVENUECAT_ALLOW_SANDBOX=true`. **This is already set on the live project. Leave it on permanently.** Also set the RevenueCat webhook environment to **Production and Sandbox** and leave that on too. Every future app update is reviewed with sandbox purchases as well, so switching either off would make the next review fail ("Premium" shows in the app, but exclusive parts stay locked). This is safe: only TestFlight and sandbox Apple IDs can make sandbox purchases, and sandbox subscriptions expire within minutes or hours.
6. **Test it once:** on a TestFlight build with a sandbox Apple ID, subscribe, then open a part of the Exclusive series. It must play.
7. **RevenueCat secret key:** put a RevenueCat **secret** API key (Project settings → API keys → Secret API keys → **+ New**, choose API version **V1**, `sk_…`; never a V2 key, which the functions cannot use, and never the public `appl_` key) in the function secret `REVENUECAT_SECRET_API_KEY` and run `supabase secrets set`. It lets a reviewer's Exclusive part play seconds after buying (before the webhook arrives), and lets account deletion remove the RevenueCat customer, which the privacy policy promises. Never paste it into chat.
8. **App Store Connect:** attach the subscriptions to the new app version that first offers them.
