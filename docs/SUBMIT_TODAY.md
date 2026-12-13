# Submit Kahani today: step by step

Do the steps in order. Each step says roughly how long it takes. Tell Claude when a step is done or when you have values to paste. Never paste the Supabase **secret** key (`sb_secret_…`), R2 secret keys, keystore passwords or `.p8` files into chat; put those only where the step says.

> **What "submit today" really needs:** the reviewers at Google and Apple will open the app and use it, so the backend must be live and have **real stories in it**. A release build never shows the demo stories. Plan on one long day (about 8–10 hours of work). Two things can cause waits that you can't control:
> - **Apple Paid Apps Agreement** (bank + tax) must say *Active* before Premium can be reviewed.
> - **AdMob app review**: new AdMob apps serve few or no ads until AdMob approves them (link each AdMob app to its store listing as soon as the listing exists).
>
> Start them first (step 1). The Google payments profile is **not** needed today: Android v1 sells nothing.

---

## Step 1 — Start the slow approvals (20 min)
1. **App Store Connect → Business → Paid Apps Agreement**: accept it, add your bank account and fill in the tax forms (W-8BEN as an individual in India).
2. *(Later, not today)* **Play Console → Settings → Payments profile**: only needed for the Android Premium update after the 14-day closed test.
3. **AdMob** (admob.google.com): sign in with the same Google account; finish the **Payments** and **tax info (W-8BEN)** pages.

## Step 2 — Free pages instead of a domain (30 min)
1. Create a Gmail for support, e.g. `kahani.help@gmail.com`.
2. Claude is writing the texts into `docs/legal/` (Privacy Policy, Terms, Delete account, Support).
3. Go to **sites.google.com** → Blank site → name it "Kahani". Make 4 pages: **Privacy**, **Terms**, **Delete account**, **Support**. Paste each text, fill the `[OWNER_NAME]`, `[SUPPORT_EMAIL]`, `[CITY]` placeholders.
4. **Publish** (Anyone can view). Copy the 4 page URLs. (Notion "Share → Publish to web" or Blogger pages work the same way.)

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
1. **supabase.com** → New project → region **Mumbai (ap-south-1)** → save the database password somewhere safe.
2. **SQL Editor** → paste and run `backend/supabase/schema.sql`. Do **not** run the demo part of `seed.sql`; run only its "make me admin" lines after you've signed in to the admin panel once.
3. **Authentication → Providers**: turn on **Anonymous**, **Google** and **Apple** (needs step 1b/1c: Google Cloud OAuth client IDs, and an Apple Sign in key).
4. Deploy the functions and set their secrets (checklist step 3). Remember `AD_CLAIM_MIN_ACCOUNT_AGE_SEC=0` and `ADMOB_SSV_REQUIRED=true`.
5. Turn on the every-minute catalog timer (checklist step 4).
6. Send Claude: **Project URL** and the **Publishable key** (`sb_publishable_…`, Project Settings → API Keys). These two are safe to share. Never the secret key.

## Step 5 — Cloudflare (45 min)
Checklist steps 2, 2b and 5:
1. **R2** → create bucket (location hint **Asia-Pacific**) + CORS from `backend/cloudflare/r2-cors.json`.
2. Deploy the **media Worker** (`backend/cloudflare`).
3. Deploy the **share-link Worker** (`backend/cloudflare-links`) on its free address, e.g. `https://kahani-links.<you>.workers.dev`. This replaces a domain for `…/k482` links and also serves **app-ads.txt**.
4. Deploy the **admin panel** to Cloudflare Pages, sign in once, then run the "make me admin" SQL.
5. Send Claude: the media Worker URL and the share-link Worker URL.

## Step 6 — Video packaging on your server (30 min)
Checklist step 8: install Python + ffmpeg on the 12 GB server and run `backend/media/package_incoming.py` as a service. This machine holds the powerful keys, so keep Hermes agents **off** it.

## Step 7 — Put real stories in (1–2 h)
1. In the admin panel: create genres (already in the schema), then **at least 3–5 complete series** (all parts, posters, app codes), and 1 **Exclusive** series for Premium (iPhone only; Android v1 hides it).
   - **Rule while Android has no Premium:** put Premium-only content in an **Exclusive** series only. Do **not** set single parts of a normal series to access **Premium**: Android offers an ad for those parts, but the server refuses ad unlocks for Premium parts, so the viewer would watch an ad and still be locked out. Use **Free** or **Ad** for parts of normal series.
   - Make the series you name in the App Review notes have **parts 1–2 free** and at least **3 parts in a row on Ad** after that, so a reviewer can try one ad unlock.
2. Upload the videos; wait until each job says done; approve them in **Review**; press **Publish catalog**.
3. Open the debug app against the live backend to check a story plays.

## Step 8 — AdMob (30 min)
Checklist step 6:
1. Add **two apps** (Android `com.kahani.kahani`, iOS), choose "not yet listed in the store".
2. Create in each: **Rewarded**, **Interstitial**, **Native advanced**, **Banner** units.
3. On both rewarded units set the **SSV callback URL** to your `admob-ssv` function; put the numeric unit ids in the `ADMOB_AD_UNIT_IDS` secret.
4. **Privacy & messaging → GDPR** message: create and publish for both apps. Do **not** create the IDFA message.
5. Copy your **app-ads.txt line** into the share-link Worker's `APP_ADS_TXT` setting.
6. Send Claude: the 2 App IDs and the 8 unit IDs (not secret).

## Step 9 — Premium: store products + RevenueCat (45 min)
Checklist step 7:
1. **App Store Connect** → your app → **Subscriptions** → group "Kahani Premium" → **monthly** + **yearly** (prices in ₹), with review screenshot + note.
2. *(Later, not today)* **Play Console** → Monetize → **Subscriptions**: only for the Android Premium update. (Play also needs an uploaded bundle with the billing permission first; v1 removes it.)
3. **RevenueCat** → project → add both apps → import the products → entitlement **`premium`** → offering **default** → webhook to `revenuecat-webhook`.
4. Send Claude: the two RevenueCat **public SDK keys** (they start with `goog_` / `appl_`). Only the `appl_` key goes into v1 (iPhone sells Premium); keep the `goog_` key for the Android update after the closed test.
5. **Let Apple's reviewer actually get Premium.** Reviewers buy with a sandbox Apple ID, and by default the `revenuecat-webhook` function ignores sandbox purchases (and the checklist sets the webhook to *Production only*). The app would show "Premium", but the server would still refuse exclusive parts. While the iPhone build is in review: set the function secret `REVENUECAT_ALLOW_SANDBOX=true` and set the RevenueCat webhook environment to **Production and Sandbox**. Switch both back after approval. (Only TestFlight/sandbox accounts can make sandbox purchases, so real App Store users cannot use this.)

## Step 10 — Claude builds the release app (30 min, mostly Claude)
1. **Config**: `cp app/config/prod.example.json app/config/prod.json` (git-ignored) and replace every `<...>` value: Supabase, the two Workers, AdMob units, the RevenueCat **iOS** key, legal URLs, support Gmail, share URL. Every key is explained by the `_comment_…` line above it. Leave **`REVENUECAT_ANDROID_KEY` empty**: Android v1 ships without Premium (it is turned on in the public-release update after the 14-day closed test).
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
2. **Store listing**: short + full description from `docs/store/play-listing.md`, icon `docs/store/app_icon_512.png` (512 × 512, Play's required size), feature graphic `docs/store/play_feature_graphic.png`, at least 2 phone screenshots (Claude makes them from the live app after step 7).
3. **App content**: privacy policy URL, **Ads: yes**, app access (no login needed), **content rating** questionnaire, **target audience 18+ only** (Kahani is for adults; not children), **Data safety** (answers in `docs/store/forms.md`), **Advertising ID: yes (advertising)**, **account deletion URL** = your Delete account page.
4. **Testing → Closed testing** → create track → testers = a **Google Group** (add your followers/12+ testers) → upload the `.aab` → **Send for review**. After 14 days with 12+ testers you can apply for production.

## Step 12 — App Store submission (45 min)
1. **App Store Connect → New app** → bundle `com.kahani.kahani`, name "Kahani – Short Video Stories", primary language English. Name, subtitle, description, keywords and promo text: `docs/store/appstore-listing.md`.
2. Screenshots: 6.9" (or 6.5") iPhone set (Claude makes them).
3. **Privacy policy URL**, **Support URL** (your Google Site pages).
4. **App Privacy**: data types per `docs/store/forms.md`; **"Used to track you": No**.
5. **Age rating** questionnaire (answers in `docs/store/forms.md`; Kahani is 18+); **Encryption**: standard/exempt (HTTPS + standard HLS encryption).
6. Attach the **two subscriptions** to this version.
7. **Review notes** (Claude writes them): sign-in is optional; how to unlock a part with an ad; how to test Premium with a sandbox account.
8. Choose the build Xcode uploaded → **Submit for Review**.

---

**After submitting:** Apple usually answers in 1–2 days, Google closed testing in hours to a few days. If either rejects, send Claude the message; most first rejections are a one-line fix.
