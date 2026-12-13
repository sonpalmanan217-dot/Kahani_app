# Submit Kahani today: step by step

Do the steps in order. Each step says roughly how long it takes. Tell Claude when a step is done or when you have values to paste. Never paste the Supabase **secret** key (`sb_secret_…`), R2 secret keys, keystore passwords or `.p8` files into chat; put those only where the step says.

> **What "submit today" really needs:** the reviewers at Google and Apple will open the app and use it, so the backend must be live and have **real stories in it**. A release build never shows the demo stories. Plan on one long day (about 8–10 hours of work). Two things can cause waits that you can't control:
> - **Apple Paid Apps Agreement** (bank + tax) must say *Active* before Premium can be reviewed.
> - **AdMob app review**: new AdMob apps serve few or no ads until AdMob approves them (link each AdMob app to its store listing as soon as the listing exists).
>
>
> Start them first (step 1). The Google payments profile for **selling** is not needed today (Android v1 sells nothing), but the Play **account verification** in step 1.2 is.
>
> **Already live (don't redo):** Supabase project `tewhdppsxegceqlamoqt`, media `https://kahani-media.tracksync.tech`, share links and legal pages `https://kahani.tracksync.tech` (`/privacy`, `/terms`, `/delete-account`, `/support`), admin panel `https://kahani-admin.tracksync.tech`, support e-mail `hello@tracksync.dev`. Don't create a Gmail, a Google Site or a `workers.dev` address: those older instructions are gone.

---

## Step 1 — Start the slow approvals (20 min)
1. **App Store Connect → Business → Paid Apps Agreement**: accept it, add your bank account and fill in the tax forms (W-8BEN as an individual in India).
2. **Play Console → Account details / Home:** check that **identity**, **phone number** and **Android device** all show as **verified** (the device check is done in the Play Console app on an Android phone). New personal accounts can't get production access without this, and identity is checked against the payments profile made when you signed up. Also confirm the app id `com.kahani.kahani` shows as **registered**.
   *(Later, not today)* Setting up the payments profile to **sell** subscriptions is only needed for the Android Premium update.
3. **AdMob** (admob.google.com): sign in with the same Google account; finish the **Payments** and **tax info (W-8BEN)** pages.

## Step 2 — Legal pages (5 min, already live)
1. The four pages are built from `docs/legal/*.md` and served by the share-link Worker: https://kahani.tracksync.tech/privacy, `/terms`, `/delete-account` and `/support`. Support e-mail: `hello@tracksync.dev` (send it a test mail and check it arrives).
2. After any change in `docs/legal/`, redeploy them: `cd backend/cloudflare-links && npm run deploy` (it rebuilds the pages first). Do this before the first upload so the live pages match the store answers (for example "Premium is iPhone only").

## Step 3 — Firebase for crash reports (15 min)
1. Go to **console.firebase.google.com** → **Add project** → name **Kahani** → you can turn Google Analytics off → **Create**.
2. Click the **Android** icon → package name **`com.kahani.kahani`** → nickname "Kahani Android" → **Register** → **Download `google-services.json`** → skip the remaining screens.
3. Back on the project page → **Add app** → **iOS** → bundle ID **`com.kahani.kahani`** → **Register** → **Download `GoogleService-Info.plist`** → skip the rest.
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
4. Deploy the functions and set their secrets (checklist step 3). Remember `AD_CLAIM_MIN_ACCOUNT_AGE_SEC=0`, `ADMOB_SSV_REQUIRED=true` and `REVENUECAT_ALLOW_SANDBOX=true` (already set on the live project; keep it on for good, see step 9.5).
5. Turn on the every-minute catalog timer (checklist step 4).
6. Send Claude: **Project URL** and the **Publishable key** (`sb_publishable_…`, Project Settings → API Keys). These two are safe to share. Never the secret key.

## Step 5 — Cloudflare (45 min)
Checklist steps 2, 2b and 5:
1. **R2** → create bucket (location hint **Asia-Pacific**) + CORS from `backend/cloudflare/r2-cors.json`.
2. Deploy the **media Worker** (`backend/cloudflare`).
3. Deploy the **share-link Worker** (`backend/cloudflare-links`). It is live at `https://kahani.tracksync.tech`: it serves the `…/k482` share links, the legal pages and **app-ads.txt**.
4. Deploy the **admin panel** to Cloudflare Pages, sign in once, then run the "make me admin" SQL. (Live at `https://kahani-admin.tracksync.tech`.)

## Step 6 — Video packaging on your server (30 min)
Checklist step 8: install Python + ffmpeg on the 12 GB server and run `backend/media/package_incoming.py` as a service. This machine holds the powerful keys, so keep Hermes agents **off** it.

## Step 7 — Put real stories in (1–2 h)
1. In the admin panel: create genres (already in the schema), then **at least 3–5 complete series** (all parts, posters, app codes), and 1 **Exclusive** series for Premium (iPhone only; Android v1 hides it). Follow the content rules in `docs/VIDEO_BOT_BRIEF.md` (religious stories, dramatised and AI-made content, News).
   - **Rule while Android has no Premium:** put Premium-only content in an **Exclusive** series only. Do **not** set single parts of a normal series to access **Premium**: the server never opens those with an ad, so on Android (no Premium) they would be missing from the middle of the story. The admin panel now refuses it. Use **Free** or **Ad** for parts of normal series.
   - Make the series you name in the App Review notes have **parts 1–2 free** and at least **3 parts in a row on Ad** after that, so a reviewer can try one ad unlock.
2. Upload the videos; wait until each job says done; approve them in **Review**; press **Publish catalog**.
3. Open the debug app against the live backend to check a story plays.

## Step 8 — AdMob (30 min)
Checklist step 6:
1. Add **two apps** (Android `com.kahani.kahani`, iOS), choose "not yet listed in the store".
2. Create in each: **Rewarded**, **Interstitial**, **Native advanced**, **Banner** units.
3. On both rewarded units set the **SSV callback URL** to your `admob-ssv` function; put the numeric unit ids in the `ADMOB_AD_UNIT_IDS` secret.
4. **Privacy & messaging → GDPR** message: create and publish for both apps. Do **not** create the IDFA message.
5. Copy your **app-ads.txt line** into the share-link Worker's `APP_ADS_TXT` setting and redeploy. Check `https://kahani.tracksync.tech/app-ads.txt` shows it. AdMob finds this file only through the **Website** (Play) and **Marketing URL** (App Store) fields, so set both to `https://kahani.tracksync.tech` (steps 11 and 12).
6. Register only **your own phones** as AdMob test devices (Settings → Test devices), so you never tap your own live ads.
7. Send Claude: the 2 App IDs and the 8 unit IDs (not secret).

## Step 9 — Premium: store products + RevenueCat (45 min)
Checklist step 7:
1. **App Store Connect** → your app → **Subscriptions** → group "Kahani Premium" → **monthly** + **yearly** (prices in ₹), with review screenshot + note.
2. *(Later, not today)* **Play Console** → Monetize → **Subscriptions**: only for the Android Premium update. (Play also needs an uploaded bundle with the billing permission first; v1 removes it.)
3. **RevenueCat** → project → add both apps → import the products → entitlement **`premium`** → offering **default** → webhook to `revenuecat-webhook`.
4. Send Claude: the two RevenueCat **public SDK keys** (they start with `goog_` / `appl_`). Only the `appl_` key goes into v1 (iPhone sells Premium); keep the `goog_` key for the Android update after the closed test.
5. **Let Apple's reviewer actually get Premium.** Reviewers buy with a sandbox Apple ID. The `revenuecat-webhook` function only counts sandbox purchases when `REVENUECAT_ALLOW_SANDBOX=true`. **This is already set on the live project. Leave it on permanently.** Also set the RevenueCat webhook environment to **Production and Sandbox** and leave that on too. Every future app update is reviewed with sandbox purchases as well, so switching either off would make the next review fail ("Premium" shows in the app, but exclusive parts stay locked). This is safe: only TestFlight and sandbox Apple IDs can make sandbox purchases, and sandbox subscriptions expire within minutes or hours.
6. **Test it once:** on a TestFlight build with a sandbox Apple ID, subscribe, then open a part of the Exclusive series. It must play.
7. **RevenueCat secret key:** put a RevenueCat **secret** API key (Project settings → API keys → Secret API keys → **+ New**, choose API version **V1**, `sk_…`; never a V2 key, which the functions cannot use, and never the public `appl_` key) in the function secret `REVENUECAT_SECRET_API_KEY` and run `supabase secrets set`. It lets a reviewer's Exclusive part play seconds after buying (before the webhook arrives), and lets account deletion remove the RevenueCat customer, which the privacy policy promises. Never paste it into chat.

## Step 10 — Claude builds the release app (30 min, mostly Claude)
1. **Config**: `app/config/prod.json` (git-ignored) already has the live Supabase, media, share, legal and support values (`https://kahani.tracksync.tech/...`, `hello@tracksync.dev`). Fill in only what is still missing: the AdMob unit ids, `ALLOW_TEST_ADS=false` and the RevenueCat **iOS** key. Every key is explained by the `_comment_…` line above it in `prod.example.json`. Leave **`REVENUECAT_ANDROID_KEY` empty**: Android v1 ships without Premium (it is turned on in a later update after the closed test).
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
3. **AdMob app ids** (the ids with `~`, not the unit ids with `/`):
   - Android: add this line to `app/android/gradle.properties`: `ADMOB_APP_ID=ca-app-pub-XXXXXXXXXXXXXXXX~YYYYYYYYYY`
   - iOS: in `app/ios/Flutter/AdMob.xcconfig` replace the TEST id: `ADMOB_APP_ID = ca-app-pub-XXXXXXXXXXXXXXXX~ZZZZZZZZZZ` (Info.plist `GADApplicationIdentifier` reads it).
4. **Build** (from `app/`): `./scripts/build_release.sh` (both), or `./scripts/build_release.sh android` / `ios`. Add `--check` to only run the checks. It refuses while anything is still a placeholder, a Google test ad id, empty, or Android has a RevenueCat key, and says what to fix. The Play upload is `app/build/app/outputs/bundle/release/app-release.aab`.
5. **iPhone**: if `flutter build ipa` fails for signing (no Apple Team set), the script prints the fallback: `flutter build ios --release --config-only --dart-define-from-file=config/prod.json`, then open `ios/Runner.xcworkspace` → **Signing & Capabilities** → Team (Apple seller "Jay Sohagiya") → **Product → Archive → Distribute → App Store Connect**.

## Step 11 — Google Play submission (45 min)
1. **Create app** → name "Kahani – Short Video Stories", app, free.
2. **Store listing**: short + full description from `docs/store/play-listing.md`, icon `docs/store/app_icon_512.png` (512 × 512, Play's required size), feature graphic `docs/store/play_feature_graphic.png` (rebuild it from live series posters once they exist), at least 2 phone screenshots. Screenshots wait until real stories are live; follow the rules in `docs/store/play-listing.md` → "Screenshots". **Never upload anything from `design-proposals/store-assets/`**: those drafts show an old Hindi screen design, an early-access feature and Premium.
3. **Store settings → Contact details**: e-mail `hello@tracksync.dev`, **Website `https://kahani.tracksync.tech`** (needed for app-ads.txt).
4. **App content**: privacy policy URL `https://kahani.tracksync.tech/privacy`, **Ads: yes**, app access (no login needed), **content rating** questionnaire, **target audience 18+ only** (Kahani is for adults; not children), **Data safety** (answers in `docs/store/forms.md`), **Advertising ID: yes**, **account deletion URL** `https://kahani.tracksync.tech/delete-account`.
5. **Countries:** India only for v1 (see `docs/store/forms.md` → "Countries and availability").
6. **Before the first upload:** turn **off** the pre-launch report (Test and release → Pre-launch report → Settings). Its robots tap through the release build, which shows live ads.
7. **Testing → Closed testing** → create track → testers = a **Google Group** → upload the `.aab` → **Send for review**. Then follow the tester plan in `docs/store/forms.md` → "Getting production access": 15–20 testers so at least 12 stay opted in for **14 days in a row**, real use and feedback, one update that answers it, and the production-access questions written down as you go. Production access is not automatic after 14 days.
8. **The day production is approved:** set `PLAY_LIVE = "true"` in `backend/cloudflare-links/wrangler.toml` and run `npx wrangler deploy` in `backend/cloudflare-links`. Until then the share pages say "Coming soon on Google Play" and never offer a Play install (on purpose: during the closed test the listing is "item not found" for the public). Check `https://kahani.tracksync.tech/k482` on an Android phone without Kahani shows the Google Play button.

## Step 12 — App Store submission (45 min)
1. **App Store Connect → New app** → bundle `com.kahani.kahani`, name "Kahani – Short Video Stories", primary language English. Name, subtitle, description, keywords and promo text: `docs/store/appstore-listing.md`.
2. Screenshots: 6.9" (or 6.5") iPhone set, once real stories are live. Follow the rules in `docs/store/appstore-listing.md` → "Screenshots". Never upload anything from `design-proposals/store-assets/`.
3. **Privacy policy URL** `https://kahani.tracksync.tech/privacy`, **Support URL** `https://kahani.tracksync.tech/support`, **Marketing URL** `https://kahani.tracksync.tech` (needed for app-ads.txt). Copyright: `2026 Jay Sohagiya` (no ©: Apple adds it).
4. **App Privacy**: data types per `docs/store/forms.md`; **"Used to track you": No**.
5. **Age rating** questionnaire (answers in `docs/store/forms.md`; Kahani is 18+); **Encryption**: standard/exempt (HTTPS + standard HLS encryption).
6. Attach the **two subscriptions** to this version.
7. **Review notes**: paste them from `docs/store/forms.md` section 2.5 and fill in the two brackets.
8. **Pricing and Availability**: countries as in `docs/store/forms.md` (India only for v1). **Untick** "Make this app available on Mac" (Apple silicon) and "Apple Vision Pro": the app was only tested on iPhone. Answer the **EU trader status** question (section 2.7 of forms.md).
9. Choose the build Xcode uploaded → **Submit for Review**.

---

**After submitting:** Apple usually answers in 1–2 days, Google closed testing in hours to a few days. If either rejects, send Claude the message; most first rejections are a one-line fix. While a build is in review, keep the backend awake (step 4.1) and don't change `REVENUECAT_ALLOW_SANDBOX`.
