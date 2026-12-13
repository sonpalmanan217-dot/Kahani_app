# Kahani · Store form answers (Play Console + App Store Connect)

Ready-to-paste answers for the declaration forms, worked out from the code as of 2026-12-13.
Every answer has a short **Why:** line pointing at the code. **OWNER CHECK** means: confirm it in the
console or your prod config before you save.

Fixed decisions behind these answers:

- **Android v1 ships WITHOUT Premium.** `REVENUECAT_ANDROID_KEY` stays empty, so RevenueCat is never configured on Android and no purchase is possible. The Play billing permission is removed from the Android manifest.
- **iPhone v1 ships WITH Premium** (`REVENUECAT_IOS_KEY` set).
- Premium-only content lives **only in Exclusive series** (hidden on Android v1).
- Kahani is for users **18+**.
- The app's screens are in **English only**; the stories (video audio) are in **Hindi**.
- Publishers: Google Play developer **Het Saraiya**, Apple seller **Jay Sohagiya**.
- Live addresses: legal pages and share links on `https://kahani.tracksync.tech` (`/privacy`, `/terms`,
  `/delete-account`, `/support`, built from `docs/legal/` by the share-link Worker), media on
  `https://kahani-media.tracksync.tech`, admin on `https://kahani-admin.tracksync.tech`, Supabase project
  `tewhdppsxegceqlamoqt`. Support e-mail: `hello@tracksync.dev`. Don't use Google Sites, Gmail or `workers.dev`
  addresses anywhere.

This file and section 3 of `docs/STORE_COMPLIANCE_REPORT.md` are the only sources for console answers. Ignore any
other answers you find in older notes.

Only two placeholders are left: `[APP_CODE]` (a published app code, checked on the release build) and
`[REVIEW_SERIES]` (the series you send reviewers to: parts 1–2 free, then at least 3 parts in a row on Ad, and no
Premium-only parts).

### Values to type everywhere

| Field | Value |
|---|---|
| App name | Kahani – Short Video Stories |
| Support e-mail | `hello@tracksync.dev` (send it a test mail first) |
| Support URL (Apple) | https://kahani.tracksync.tech/support |
| Marketing URL (Apple) | https://kahani.tracksync.tech (needed: AdMob reads `app-ads.txt` from this site) |
| Website (Play › Store settings › Contact details) | https://kahani.tracksync.tech (same reason) |
| Privacy policy URL (both) | https://kahani.tracksync.tech/privacy |
| Terms of Use (Apple description) | https://kahani.tracksync.tech/terms |
| Delete account URL (Play) | https://kahani.tracksync.tech/delete-account |
| Category | Entertainment (both) |
| Copyright (Apple) | `2026 Jay Sohagiya`, **without** ©. Apple adds the symbol itself. |

---

## 0. Fix these before you submit (found while checking the code)

1. **App Review cannot get Premium content after a sandbox purchase (iPhone).** The server decides Premium only
   from `entitlements.premium_until`. Only `revenuecat-webhook` writes that table, and it **ignores SANDBOX events**
   unless `REVENUECAT_ALLOW_SANDBOX=true`, and RevenueCat only sends sandbox events when the webhook environment
   is "Production and Sandbox" (LAUNCH_CHECKLIST step 7.4). Apple reviewers always buy in the sandbox. After buying, the app shows them as Premium
   (client-side RevenueCat), but Premium-only parts and exclusive series still fail with `needs_premium`. That
   is a likely Guideline 2.1 rejection. **Done on the live project:** `REVENUECAT_ALLOW_SANDBOX=true`. Keep it
   on **permanently**, because Apple reviews every later update with sandbox purchases too. **OWNER CHECK:** the
   RevenueCat webhook environment is **Production and Sandbox** (leave it that way), and one TestFlight sandbox
   purchase unlocks an Exclusive part (`docs/SUBMIT_TODAY.md` step 9.6). Only TestFlight and sandbox Apple IDs can
   make sandbox purchases, so real users can't get free Premium this way.
   Why: `backend/supabase/functions/revenuecat-webhook/logic.ts:81-88`, `handler.ts:73`; `_shared/access.ts:27-56`; `video-token/handler.ts:118-134`; `docs/LAUNCH_CHECKLIST.md:344`; `docs/SUBMIT_TODAY.md:75`.
2. **Android: "premium" parts in normal series.** The server never accepts an ad for an `access: premium` part.
   The app now **hides** such parts when Premium is unavailable (Android v1) instead of offering an ad, so nobody
   watches an ad for nothing, but the part simply disappears from the middle of the series on Android. The admin
   panel, Hermes and a database trigger now also refuse new Premium-only parts outside Exclusive series.
   **OWNER CHECK:** follow the content rule in `docs/SUBMIT_TODAY.md` step 7 and `docs/CONTENT_CONTRACT.md`
   ("Content rules"): put Premium-only content in an **Exclusive** series only (Android v1 hides it) and use only
   **Free** or **Ad** parts in normal series.
   Why: `app/lib/state/rules.dart:35-55`; `backend/supabase/functions/_shared/access.ts:50-56`; `video-token/handler.ts:131`; `_shared/ad_unlocks.ts:33-41`; `docs/SUBMIT_TODAY.md:55`.
3. **Rewarded ads may not fill during review.** AdMob limits ad serving for a new app until it has reviewed the
   app, so a reviewer may tap the ad button and get no ad. **OWNER CHECK:** link each AdMob app to its store
   listing as soon as that listing exists, send reviewers to `[REVIEW_SERIES]` (its first parts are free, so the
   core flow works without an ad), and keep the "ads may not fill" line in the review notes (sections 1.6 and 2.5).
4. **Redeploy the legal pages.** `docs/legal/*.md` now say Premium is sold only in the iPhone app, describe
   the content honestly (horror is not called "mild"; dramatised history and facts are named) and match the
   code. The live pages update only when you run `cd backend/cloudflare-links && npm run deploy`. Do it before
   the first upload, so the pages match these answers.
5. **Firebase config files are now present locally** (`app/android/app/google-services.json` and
   `app/ios/Runner/GoogleService-Info.plist`, both gitignored, dated 2026-12-13). That means Crashlytics **is
   active** in release builds, and the answers below declare it. If you ship a build without them, Crashlytics is
   off, but declaring it anyway is harmless.
   Why: `app/lib/services/crash_reporting.dart:8-23`; `app/android/settings.gradle.kts:24-26`; `.gitignore:16-17`.

6. **Set `REVENUECAT_SECRET_API_KEY`** (a RevenueCat secret `sk_…` key created with API version **V1**; a V2 key fails quietly) as an Edge Function secret. Without it,
   an Exclusive part bought seconds ago waits for the webhook, and account deletion keeps the RevenueCat customer,
   although the privacy policy says it is deleted. `docs/SUBMIT_TODAY.md` step 9.7.
7. **Supabase plan.** Be on **Pro** before the first upload (the Free plan pauses quiet projects, which would show
   reviewers an empty app), or at least run a 5-minute uptime check: `docs/SUPABASE_SETUP.md`, "Why Pro before the
   stores".

Already done (no action needed):

- `docs/SUBMIT_TODAY.md` now says target audience **18+** (step 11.3).
- `ITSAppUsesNonExemptEncryption = false` is in `app/ios/Runner/Info.plist` (section 2.3).
- `com.android.vending.BILLING` is removed from the Android manifest, so Play doesn't show "In-app purchases"
  (sections 1.1 and 1.5).
- The ATT code is compiled out of the iPhone binary (section 2.1).

---

## 1. GOOGLE PLAY (Android v1, no Premium)

### 1.1 Data safety

**Android v1 collects no purchase history.** `REVENUECAT_ANDROID_KEY` is empty, so `PremiumService.available`
is false in release builds, Purchases is never configured, and no Premium entry point is shown. The manifest also
removes `com.android.vending.BILLING` (`tools:node="remove"`), which `purchases_flutter` would otherwise add, so
Play does not label the listing "In-app purchases". `app/scripts/build_release.sh` refuses a build where the
RevenueCat key and that line disagree.
Why: `app/lib/services/premium_service.dart:44-48, 77-80`; `app/lib/config.dart:112-119`; `app/config/prod.example.json:21-22`; `app/android/app/src/main/AndroidManifest.xml:5-10`; `app/scripts/build_release.sh:267-271`.

**Overview questions**

| Question | Answer |
|---|---|
| Does your app collect or share any of the required user data types? | **Yes** |
| Is all of the user data collected by your app encrypted in transit? | **Yes**. Why: all endpoints are HTTPS. On Android nothing else is allowed; on iOS, ATS permits only `NSAllowsLocalNetworking` for the 127.0.0.1 offline server (`app/ios/Runner/Info.plist:30-36`). |
| Which of the following methods of account creation does your app support? | **OAuth** (Google sign-in). Optional. Every install also gets an automatic anonymous account. Phone OTP is off (`PHONE_LOGIN=false`). Why: `app/lib/services/auth_service.dart:41-75`; `app/config/prod.example.json:16`. Sign in with Apple is iPhone-only (`app/lib/screens/onboarding/login_screen.dart:52`). |
| Delete account URL | `https://kahani.tracksync.tech/delete-account` |
| Do you provide a way for users to request that some or all of their data is deleted, without requiring them to delete their account? | **Yes**, by e-mail to `hello@tracksync.dev` (the delete-account page describes partial deletion). Guests can be found too: the **Support ID** at the bottom of Profile (tap to copy) is added automatically to every e-mail sent from Profile › Help & feedback. Why: `docs/legal/delete-account.md` ("Delete only some data"); `app/lib/screens/profile/profile_screen.dart` (`_mailFooter`, `support-id`). |
| Independent security review | **No** |
| Families policy / Designed for Families | **Not applicable** (18+ only) |

**Data types.** "Shared" follows Play's definition: transfers to service providers that process data on your
behalf (Supabase, Cloudflare, Firebase Crashlytics) are **not** sharing. The Google Mobile Ads SDK (AdMob)
**is** declared as collected **and** shared, as Google's own AdMob Data safety guidance says.
**OWNER CHECK:** open Google's help page "Google Mobile Ads SDK: Data disclosure for Google Play's Data safety
section" and copy any data type it lists that is missing below.

| Category > Data type | Collected | Shared | Purposes | Required / optional | Ephemeral | Who / why |
|---|---|---|---|---|---|---|
| **Location > Approximate location** | Yes | Yes | Advertising or marketing; Analytics; Fraud prevention, security, and compliance | Required | No | **AdMob only**: Google derives coarse location from the IP address. The app itself requests no location permission and has no location plugin. Why: `app/pubspec.yaml`; `app/android/app/src/main/AndroidManifest.xml:3-4`. |
| Location > Precise location | **No** | No | | | | No location permission and no location code. |
| **Personal info > Name** | Yes | No | App functionality; Account management | Optional | No | Only if the user signs in with Google: Supabase Auth stores the Google display name. Why: `app/lib/services/auth_service.dart:191-204, 399-408`. |
| **Personal info > Email address** | Yes | No | App functionality; Account management | Optional | No | Only with Google sign-in. Supabase Auth (`auth.users`) holds it. Why: `app/lib/services/auth_service.dart:191-204`. |
| **Personal info > User IDs** | Yes | No | App functionality; Analytics; Account management; Fraud prevention, security, and compliance | Required | No | A random Supabase user id is created for every install (anonymous). It authenticates every request, keys analytics (`analytics_users`), rate limits and ad unlocks, is the Crashlytics user identifier, and is passed to Google as the rewarded-ad SSV `userId` so the reward reaches our server. Why: `app/lib/services/auth_service.dart:41-75`; `app/lib/services/crash_reporting.dart:77-93`; `app/lib/services/ad_service.dart:345-373`; `backend/supabase/schema.sql:700-719`. **OWNER CHECK:** the SSV `userId` goes to Google only to verify the reward, which we treat as service-provider use. If you want to be conservative, also tick Shared = Yes for this type. |
| Personal info > Phone number | **No** | | | | | `PHONE_LOGIN=false` in prod. **OWNER CHECK** prod.json. Why: `app/lib/config.dart:82`. |
| Personal info > Address, race, religion, etc. | No | | | | | |
| **Financial info > Purchase history** | **No (Android v1)** | | | | | No RevenueCat key on Android, so no purchase is ever possible, and the `BILLING` permission is removed from the manifest. See "When Premium arrives on Android" below. |
| Financial info > Payment info, credit score, other | No | | | | | Payments would go through Google Play, not the app. |
| **App activity > App interactions** | Yes | Yes | Analytics; App functionality; Advertising or marketing; Fraud prevention, security, and compliance | Required | No | **Our analytics** (optional, see note 1) sends first-party events such as app open, episode start/complete, part-2 start, ad unlock, interstitial shown, share target and install source. These go to our own Supabase function, roll up into daily counts and one row of funnel flags per user, and raw events are never stored. **View counts** (`bump_view`) and, when signed in, **watch progress** sync to Supabase. **AdMob** collects ad interactions and shares them with Google. Why: `app/lib/services/analytics.dart:207-276, 340-349`; `backend/supabase/functions/track/events.ts:66-111`; `app/lib/services/user_sync.dart:11-29, 146-148`. |
| App activity > In-app search history | **No** | | | | | Search runs on the phone over the local catalog. Recent searches stay on the phone. Only the event `search_code_used` is sent, without the code or query. Why: `app/lib/screens/search/search_screen.dart:102-107, 134-136`; `app/lib/services/analytics.dart:207-276`. |
| App activity > Installed apps | No | | | | | |
| App activity > Other user-generated content | **No** | | | | | No comments, chat, uploads or profile photos. The share caption is never sent. Why: `app/lib/screens/share/share_sheet.dart:425-445`. |
| **App activity > Other actions** | Yes | No | App functionality | Optional | No | Only when signed in with Google: **My List** (`user_list`) and **likes** (`user_likes`) sync to the account. Why: `app/lib/services/user_sync.dart:11-29`; `backend/supabase/schema.sql:286-341`. |
| Web browsing | No | | | | | |
| **App info and performance > Crash logs** | Yes | Yes | Analytics; App functionality; Advertising or marketing; Fraud prevention, security, and compliance | Required | No | **Firebase Crashlytics** (collected, not shared, can be switched off with Profile > Share usage data) **plus AdMob** (Google's guidance: collected and shared, with the advertising and fraud purposes). Mark it Required because the AdMob part cannot be switched off. Why: `app/lib/services/crash_reporting.dart:41-69`; `app/lib/main.dart:49, 225, 238-239`. **OWNER CHECK** the purposes against Google's "Data disclosure for Google Play's Data safety section" page for the Google Mobile Ads SDK. |
| **App info and performance > Diagnostics** | Yes | Yes | Analytics; App functionality; Advertising or marketing; Fraud prevention, security, and compliance | Required | No | Crashlytics device and OS state with each crash, plus AdMob ad SDK diagnostics. **OWNER CHECK** the purposes against Google's "Data disclosure for Google Play's Data safety section" page for the Google Mobile Ads SDK. |
| App info and performance > Other app performance data | No | | | | | **OWNER CHECK** against Google's AdMob guidance. |
| **Device or other IDs** | Yes | Yes | Advertising or marketing; Analytics; Fraud prevention, security, and compliance | Required | No | **Advertising ID** and App set ID are read by AdMob and shared with Google. The **Firebase installation ID** is used by Crashlytics (collected, not shared). Our own code reads no device ID: analytics batches carry only a random 6-character salt and a sequence number. Why: merged manifest has `AD_ID` from play-services-ads; `app/lib/services/analytics.dart:335, 348`. |
| Photos and videos | **No** | | | | | The app only *saves* a poster or clip to the gallery when the user shares it. Nothing is read or uploaded. |
| Audio, Files and docs, Calendar, Contacts, Messages, Health and fitness | **No** | | | | | No such permission or plugin. Why: `app/pubspec.yaml`; `app/android/app/src/main/AndroidManifest.xml:3-4`. |

Notes for the reviewer-facing explanation (Play doesn't ask, but keep them consistent with the privacy policy):

1. **"Share usage data"** (Profile) is **ON by default** and controls our analytics **and** Crashlytics. Nothing is
   saved or sent, and ads don't start, until the viewer continues past the first-run notice, which now also says
   "We collect app usage stats and crash reports to improve Kahani; turn this off in Profile." When the switch is
   off, nothing is queued, the stored queue is deleted and unsent crash reports are deleted. It doesn't change ads.
   Why: `app/lib/state/user_prefs.dart:82, 178-182`; `app/lib/services/analytics.dart:23-24, 126-147`; `app/lib/services/crash_reporting.dart:41-69`.
2. **Install referrer:** on a new viewer's first launch only, Android reads the Play Install Referrer. Only the
   `kahani_ep` / `kahani_code` values are used, on the phone, and only the label `referrer` reaches analytics.
   This is not a separate data type.
   Why: `app/lib/services/install_handoff.dart:45-68, 93-115`.
3. **Retention:** daily analytics counts with no user id are kept for 120 days (per-episode rows) or 400 days
   (other rows). The per-user analytics row lives until the account is deleted. Rewarded-ad logs are kept for 30
   days. Inactive anonymous guests are purged after 12 months.
   Why: `backend/supabase/schema.sql:801-806, 1114-1189`.

**When Premium arrives on Android (public-release update), change:**

- **Delete** the `<uses-permission android:name="com.android.vending.BILLING" tools:node="remove"/>` line in
  `app/android/app/src/main/AndroidManifest.xml`, and build with `--allow-android-premium`.
  `app/scripts/build_release.sh` enforces the pairing: it refuses a Premium build that still removes BILLING, and a
  build without Premium that no longer removes it. Play will then show "In-app purchases" on the listing.
- Financial info > **Purchase history: Collected = Yes, Shared = No** (RevenueCat and Google Play act as service
  providers). Purposes: **App functionality; Account management**. Optional.
  The `revenuecat-webhook` writes `entitlements` (`product_id`, `store`, `premium_until`, `store_until`, `source`).
  Why: `backend/supabase/schema.sql:233-249`; `app/lib/services/premium_service.dart:88-143`.
- Personal info > User IDs: add that the Supabase id is sent to RevenueCat as the `appUserID`.
- IARC questionnaire: **digital purchases = Yes** (re-submit it).
- Store listing / privacy policy: describe the Google Play subscription and how to cancel it.
- App access notes: add how to reach Premium (section 1.6).
- Content: `access: premium` parts in normal series become possible again (blocker 2 no longer applies).

### 1.2 Ads

| Question | Answer |
|---|---|
| Does your app contain ads? | **Yes** |

Why: `google_mobile_ads ^9.2.0` (`app/pubspec.yaml:21`). The app shows interstitials (after every 3 completed
episodes, at least 3 minutes apart, never mid-story), rewarded ads (unlock parts), native ads (a Shorts card every
6 clips, a NextUp card, the ad-break fallback) and a Home banner.
(`app/lib/services/ad_service.dart`; `app/lib/config.dart:126-188`; `app/lib/screens/home/home_screen.dart:1318-1328`).
**OWNER CHECK:** the prod config must contain real AdMob unit ids and `ALLOW_TEST_ADS=false`. A release build with
test ids shows no ads at all (`app/lib/config.dart:168-174`).

### 1.3 Advertising ID

| Question | Answer |
|---|---|
| Does your app use advertising ID? | **Yes** |
| Purposes | **Advertising or marketing.** If you follow Google's AdMob SDK guidance, also tick **Analytics** and **Fraud prevention, security, and compliance** (the SDK's own uses). Keep this list identical to the Device or other IDs row in Data safety. |
| `AD_ID` permission | **Present.** The source manifest declares only `INTERNET` and `WAKE_LOCK` (and removes `BILLING`), but the merged manifest adds `com.google.android.gms.permission.AD_ID` (plus `ACCESS_ADSERVICES_AD_ID`, `_ATTRIBUTION`, `_TOPICS`) from `play-services-ads-api`. The only `tools:node="remove"` line is for `BILLING`; nothing removes `AD_ID`. Keep it: AdMob needs it. |

Why: `app/android/app/src/main/AndroidManifest.xml:3-10`; merged manifest `app/build/app/intermediates/merged_manifests/debug/processDebugManifest/AndroidManifest.xml:15-16, 88-96`.
Our own code never reads the advertising ID (`app/lib/services/analytics.dart:335, 348`).

### 1.4 Target audience and content

| Question | Answer |
|---|---|
| Target age groups | **18 and over** only. Leave every younger group unticked. |
| Could your store listing unintentionally appeal to children? | **No** |
| Appeals to children | No. The app is short mature drama: horror and ghost stories, suspense, romance, and mythological battle and death scenes. It has no cartoons, games or child characters as a hook. The first screen says "By continuing, you confirm you are 18 or older…". |

Why: `app/lib/l10n/strings.dart:159`; `app/lib/screens/onboarding/legal_notice.dart:25`; genres in `app/assets/demo_feed.json`; `docs/SUBMIT_TODAY.md:101`.
Note that the 18+ notice is a continue-to-accept line with **no birthdate gate or checkbox**. Don't claim age
verification anywhere. That is also why the US stays out of v1 (see "Countries, age laws and trader status").

### 1.5 Content rating questionnaire (IARC)

| Section | Answer and reason |
|---|---|
| Category | The **non-game** category for apps (e.g. "All other app types" / entertainment, whichever the form shows). **Don't** choose "Game", "Social/communication" or "Commercial streaming service / store": Kahani produces its own content, so the content questions must be answered. **OWNER CHECK** the exact label. |
| Violence | **Yes, non-graphic.** Mythological battle and death scenes (Karna dying, Bhishma's bed of arrows, the Lac Palace "built to burn", Eklavya's thumb). Not realistic gore, no blood detail. If the form separates fantasy from realistic violence, pick the mild/implied option that matches the actual videos. |
| Fear / horror | **Yes.** Horror is a genre (ghost woman in a mirror, a haunted house, a passenger who vanishes). Choose the option for frightening scenes, not the "mild cartoon" level. |
| Sexuality / nudity | **No** (romance without sexual content; the privacy policy says "no explicit sexual content"). |
| Language (profanity / crude humour) | **No**. **OWNER CHECK** your real videos. |
| Controlled substances (drugs, alcohol, tobacco) | **No**. Meera's poisoned cup is a devotional story, not drug use. |
| Gambling / simulated gambling | **No**. The Mahabharat dice game is told as a story, not played. If the form asks about *depictions* of gambling in content, answer Yes (story reference only). |
| Users can interact or exchange content | **No**: no chat, comments, uploads or profiles. Sharing only hands a link to other apps. |
| Shares the user's location with others | **No** |
| Digital purchases | **No (Android v1)**: no RevenueCat key and the `BILLING` permission is removed. Re-answer Yes when Android Premium ships. |
| Unrestricted internet / web browser | **No** |
| Contains ads | **Yes** (if asked) |

Why: `app/assets/demo_feed.json` (series `hill-road-house`, `last-train`, `mahabharat-untold`); `docs/legal/privacy-policy.md` section 10; `app/lib/services/share_service.dart:13-80`.
Expected outcome: about **ESRB Teen / PEGI 12–16 / USK 12–16** (fear and non-graphic violence). The IARC rating
is separate from the 18+ target audience; both are fine. **OWNER CHECK** the certificate you get.

**Horror wording:** these answers (and Apple's in 2.2) treat horror as frightening, which is the stricter and safer
choice. The Terms and the privacy policy now say "horror" without "mild", so they agree. Don't soften the rating
answers.

### 1.6 App access

| Question | Answer |
|---|---|
| App access | **All functionality is available without any access restrictions.** No login is needed: the app creates an anonymous account by itself, and sign-in (Google) is optional. |

Why: `app/lib/services/auth_service.dart:41-75`.

If Play asks for instructions anyway (or you choose "some functionality is restricted"), paste this:

```text
No login is needed. Kahani creates a guest account automatically on first launch. Signing in with Google (Profile tab > Sign in) is optional and only syncs My List, likes and watch progress.

Locked parts: open the series [REVIEW_SERIES] from Home. Parts 1-2 are free (no unlock needed). Tapping Part 3 opens the unlock sheet; tap "Watch one ad" to unlock the next 3 parts for free (when only one part is left to unlock, the button reads "Watch a short ad").

Kahani is a new app and AdMob may limit ad serving while it reviews it, so a rewarded ad may sometimes not load ("Retry"). Parts 1-2 of that series still play without an ad, so the core flow can be reviewed either way.

Instagram code: on Home, a new viewer sees "Came from Instagram?" in the search bar; you can also type a code into Search. Example code: [APP_CODE].

Screen recording and screenshots show a black screen while a story video plays. This protects our original videos and is intentional.

Deleting data: signed-in users use Profile tab > Delete account; guests use Profile tab > Delete my data (both at the bottom of Profile).

There are no purchases in this version.
```

Why: `app/lib/app/routes.dart:207-219`; `app/lib/screens/money/unlock_sheet.dart:350, 444-450`; `app/lib/l10n/strings.dart:346-353, 635-636`; `app/lib/screens/home/home_screen.dart:311`.
**OWNER CHECK:**

- `[REVIEW_SERIES]` must have **parts 1–2 free** and at least **3 parts in a row on Ad** after that, and no
  `access: premium` parts (`docs/SUBMIT_TODAY.md` step 7; blocker 2). The admin default is parts 1–2 free and
  parts 3+ ad (`docs/CONTENT_CONTRACT.md:90, 107`).
- `[APP_CODE]` must be a real, published code.
- As soon as the Play listing exists, link the Android app in AdMob to it (AdMob > Apps > App settings > add the
  store listing), so AdMob can review the app and lift the limited ad serving (blocker 3).

### 1.7 Account deletion (Data safety + "Delete account URL")

- **In-app path, signed in:** **Profile** tab > **Delete account** (last card, at the bottom) > **Delete account**
  in the confirmation sheet.
- **In-app path, guests:** every install has an automatic guest account on our server (guest ID, ad unlocks,
  analytics record, rate-limit and ad-confirmation rows). Guests see **Profile** tab > **Delete my data** in the
  same place > **Delete my data** in the confirmation sheet. It calls the same `delete-account` function, which
  deletes anonymous users the same way, and the app then continues as a new guest. Unused guest records are also
  purged after 12 months.
  Why: `app/lib/screens/profile/profile_screen.dart` (`delete-account-row`, `isServerGuest`); `app/lib/services/auth_service.dart` (`deleteAccount`); `backend/supabase/functions/delete-account/handler.ts`.
- **Web URL:** `https://kahani.tracksync.tech/delete-account` (built from `docs/legal/delete-account.md`). It covers the in-app steps and an e-mail request to
  `hello@tracksync.dev`, done within 7 days (signed-in users give their Google/Apple e-mail; guests give the
  Support ID from Profile). **No web form exists**; the e-mail is the web path.
  Why: `docs/legal/delete-account.md:7-28`.
- **Deleted immediately:** the auth user (Google e-mail, name, linked identities) and, through foreign-key cascade,
  `profiles`, `user_list` (My List), `user_likes`, `user_progress` (watch progress), `ad_unlocks`,
  `entitlements`, `analytics_users`. A trigger and the function also remove `admob_ssv_log` and `rate_limits`.
  The app then clears the local session and continues as a new guest.
  Why: `backend/supabase/functions/delete-account/handler.ts:62-79`; `backend/supabase/schema.sql:1099-1112`; `app/lib/services/auth_service.dart:666-711`.
- **Kept:** daily analytics counts with **no user id** (120 / 400 days). Crash reports at Firebase Crashlytics
  (deleted automatically after 90 days). Sign-in audit logs with IP (pruned after 90 days by the daily clean-up).
  Ad data held by Google under Google's policies. Nothing else. (On iPhone the RevenueCat customer is also
  deleted when no store subscription is running, if `REVENUECAT_SECRET_API_KEY` is set.)
- Store subscriptions are **not** cancelled by deletion (not relevant on Android v1, which has no Premium).

### 1.8 Other declarations

| Declaration | Answer |
|---|---|
| Government app | **No** |
| Financial features | **My app doesn't provide any financial features** |
| Health apps | **No** health features |
| News app | **No**. Kahani is a short-video story app. The genre with id `news` is now labelled **"Explained / जानिए"** (`backend/supabase/schema.sql` renames the starter label) and carries evergreen explainers only, never current events: see `docs/CONTENT_CONTRACT.md` ("Content rules"). **OWNER CHECK:** after re-running `schema.sql` on production, the genre shows as "Explained" in the app. If you ever publish real news, this answer becomes Yes and Play's News policy applies. |
| COVID-19 contact tracing / status | **No** |
| Data safety > Families | Not applicable |

### 1.9 Getting production access (new personal account)

Production access is **not** automatic after 14 days. Google checks the account and how the closed test went,
and often refuses when testers didn't really use the app.
Rule: https://support.google.com/googleplay/android-developer/answer/14151465

Before the first upload:

- [ ] Play Console › Account details: **identity**, **phone number** and **Android device** all show **verified**.
  The device check is done in the Play Console app on an Android phone. Identity is checked against the payments
  profile made at sign-up; that is separate from the merchant profile needed later to sell Premium.
- [ ] `com.kahani.kahani` shows as **registered** (Android developer verification).
- [ ] Pre-launch report **off** (Test and release › Pre-launch report › Settings): its robots tap live ads.

Tester plan:

- [ ] Recruit **15–20** testers into the Google Group, so drop-outs still leave **at least 12 opted in for 14 days
  in a row**. Google counts testers who have each stayed opted in, without a break, for the last 14 days.
- [ ] Testers must be in a country the closed test is available in (India for v1) and install from the Play
  testing link.
- [ ] Ask them to open Kahani **on most days**: watch a series to Part 3, unlock with an ad, try a code, a share link,
  Shorts and a download. A short daily reminder in the group helps.
- [ ] Send them this about ads: "Ads are live. Please don't tap or replay ads to help us; it can get our ad
  account suspended." Never ask anyone to "watch or tap ads to support us".
- [ ] Collect feedback in one place (a Google Form or the group): what broke, what was confusing, what they liked.
  Play also shows private feedback from testers in the console.
- [ ] Ship **at least one closed-test update** that fixes or improves something testers reported.

Production-access questions (write the answers as you go):

- How you found testers (for example: followers of our Instagram pages and friends, through a Google Group).
- How engaged they were (roughly how many used it most days; what they did).
- What feedback you got, and what you changed in response (name the update).
- Why the app is ready (crash-free sessions from Crashlytics, the fixes made).

When production is approved:

- [ ] Set `PLAY_LIVE = "true"` in `backend/cloudflare-links/wrangler.toml` and `npx wrangler deploy` (in
  `backend/cloudflare-links`). Until then the share pages say "Coming soon on Google Play" and offer no Play install.

---

## 2. APPLE APP STORE (iPhone v1, with Premium)

### 2.1 App Privacy ("nutrition label")

**Data Used to Track You: none. Leave this section empty.**
Why: `AppConfig.askIosTracking` defaults to false, so the app never asks for tracking permission.
`NSUserTrackingUsageDescription` is commented out in Info.plist. The ATT code in `AppDelegate.swift` is compiled
only with the `KAHANI_ATT` Swift flag (Active Compilation Conditions), which is not set (the project sets only
`DEBUG`), so the binary does not reference `ATTrackingManager` at all and App Store Connect does not ask for the
tracking text (ITMS-90683). Without ATT permission the IDFA is all zeros, so Google cannot target ads with it.
(`app/lib/config.dart:100-110`; `app/ios/Runner/Info.plist:162-166`; `app/ios/Runner/AppDelegate.swift:1-8, 68-84`; `app/ios/Runner.xcodeproj/project.pbxproj:553`.)
The 45 `SKAdNetworkItems` (count of `<key>SKAdNetworkIdentifier</key>` in Info.plist) are Apple's
privacy-preserving attribution, not tracking. **OWNER CHECK:** keep `ASK_IOS_TRACKING` unset in prod. If you ever
turn it on (it also needs `KAHANI_ATT` and the Info.plist text), this whole section must change.

"Data Linked to You" and "Data Not Linked to You":

| Apple data type | Collected | Purposes | Linked to user | Tracking | Who / why |
|---|---|---|---|---|---|
| **Contact Info > Email Address** | Yes | App Functionality | **Yes** | No | Only with Google or Apple sign-in (optional). Apple may give a private relay address. Why: `app/lib/services/auth_service.dart:191-204, 616-622`. |
| **Contact Info > Name** | Yes | App Functionality | **Yes** | No | Google display name. The Apple given and family name (first sign-in only) is saved to `user_metadata.full_name`. Why: `app/lib/services/auth_service.dart:713-729`. |
| Contact Info > Phone Number | No | | | | `PHONE_LOGIN=false`. |
| **Identifiers > User ID** | Yes | App Functionality; Analytics | **Yes** | No | The random Supabase user id (every install). Used for requests, analytics, the Crashlytics user identifier, the RevenueCat `appUserID`, and the rewarded-ad verification id. Why: `app/lib/services/premium_service.dart:88-143`; `app/lib/services/crash_reporting.dart:77-93`; `app/lib/services/ad_service.dart:345-373`. |
| **Identifiers > Device ID** | Yes | App Functionality; Analytics; Third-Party Advertising | **Yes** | No | AdMob may use the IDFV for frequency capping and fraud checks, and Crashlytics uses a Firebase installation id, which sits next to the Crashlytics user id (`CrashReporting.setUser`), so declare it Linked. The IDFA is never available. Our own code reads no device id. **OWNER CHECK** against Google's "Google Mobile Ads SDK: App Store data disclosure" and Firebase's Apple privacy guidance. |
| **Purchases > Purchase History** | Yes | App Functionality; Analytics | **Yes** | No | RevenueCat (`appUserID` = Supabase id) and our `entitlements` table (`product_id`, `store`, `premium_until`, `store_until`). The app also sends a `premium_purchase` analytics event (with the plan), which the `track` function counts in the funnel. Why: `backend/supabase/schema.sql:233-249`; `app/lib/services/analytics.dart:289`; `backend/supabase/functions/track/events.ts:95-99`. |
| Financial Info | No | | | | Apple handles payment. |
| **Location > Coarse Location** | Yes | Third-Party Advertising; Analytics | **No** | No | **AdMob only**: Google derives coarse location from the IP. The app has no location permission or plugin. Why: `app/ios/Runner/Info.plist:159-166`; `app/pubspec.yaml`. |
| Location > Precise Location | No | | | | |
| **Usage Data > Product Interaction** | Yes | Third-Party Advertising; Analytics; App Functionality | **Yes** | No | First-party events such as app open, episode start/complete, share target and paywall view (optional, Profile > Share usage data, on by default). Also view counts, and when signed in, watch progress, My List and likes synced to the account. The AdMob SDK also collects interaction data (taps, ad interactions) for advertising. Why: `app/lib/services/analytics.dart:207-276`; `app/lib/services/user_sync.dart:11-29`. |
| **Usage Data > Advertising Data** | Yes | Third-Party Advertising; Analytics | **No** (AdMob) / **Yes** (our events) | No | AdMob ad impressions and clicks, plus our `ad_unlock` and `interstitial_shown` counts in `analytics_users`. Declare it as **Linked** (the stricter answer, because our funnel flags sit on the user row). |
| Usage Data > Other Usage Data | No | | | | |
| **Diagnostics > Crash Data** | Yes | App Functionality; Analytics; Third-Party Advertising | **Yes** | No | Firebase Crashlytics (release builds, switchable), which gets the Supabase id as user identifier via `CrashReporting.setUser`, plus AdMob SDK crash data. Why: `app/lib/main.dart:225, 239`; `app/lib/services/crash_reporting.dart:77-93`. |
| **Diagnostics > Performance Data** | Yes | Third-Party Advertising; Analytics | **No** | No | AdMob SDK performance data (per Google's disclosure). **OWNER CHECK**. |
| **Diagnostics > Other Diagnostic Data** | Yes | App Functionality; Analytics; Third-Party Advertising | **Yes** | No | Crashlytics device and OS state with crashes (linked through the same user id), plus AdMob SDK diagnostics. |
| Search History | **No** | | | | Search runs on the phone. Only the event "code used" is sent, without the query. |
| Browsing History, Contacts, User Content, Photos or Videos, Audio, Health, Fitness, Sensitive Info, Other Data | **No** | | | | No UGC. Photos are write-only (`NSPhotoLibraryAddUsageDescription`, "Save Kahani posters and clips to your Photos."). The clipboard is read on the phone only (see 2.5). Why: `app/ios/Runner/Info.plist:159-161`. |

"Product Personalization" is **not** used: no recommendations are built from user data on the server, and
interests stay on the phone (`app/lib/services/user_sync.dart:11-29`).

**Privacy manifest:** there is no app-level `PrivacyInfo.xcprivacy` (0 references in `project.pbxproj`). The SDKs
(Flutter, Firebase, Google Mobile Ads, RevenueCat, shared_preferences) ship their own. **OWNER CHECK:** in Xcode,
run Product > Archive > Generate Privacy Report and make sure the label above covers everything it lists.

### 2.2 Age rating questionnaire (Apple's 2025 age ratings: 4+, 9+, 13+, 16+, 18+)

| Question | Answer |
|---|---|
| Parental controls | No |
| Age assurance | No (continue-to-accept notice only, no age check). Leave the US, Brazil and other age-assurance markets out of v1 (section 3). |
| Unrestricted web access | No |
| User-generated content | No |
| Messaging and chat | No |
| Advertising | **Yes** |
| Cartoon or fantasy violence | **Infrequent/Mild** (mythological battles, divine weapons) |
| Realistic violence | **Infrequent/Mild** (dramatized deaths and battle injuries, no gore). **OWNER CHECK** the actual videos. |
| Prolonged graphic or sadistic realistic violence | None |
| Horror/fear themes | **Frequent/Intense**. Horror is a standing genre (ghosts, haunted house, a vanishing passenger), so "Infrequent" would understate it. The Terms and privacy policy agree (no "mild"); see the horror wording note in 1.5. |
| Mature or suggestive themes | **Infrequent/Mild** (romance, poisoning and death in mythology/devotional stories) |
| Profanity or crude humor | None (**OWNER CHECK**) |
| Sexual content or nudity / graphic sexual content | None |
| Alcohol, tobacco or drug use or references | None |
| Medical or treatment information | None |
| Simulated gambling / gambling / contests / loot boxes | None |

Then set the **age rating override to 18+** (Kahani is for adults; the honest answers above give about 16+).
**OWNER CHECK** that App Store Connect offers the override in your version of the form. Apple blocks 18+ downloads
in Australia, Brazil and Singapore for users who haven't verified their age; that is expected and another reason
to launch in India only.
Why: `app/assets/demo_feed.json`; `docs/legal/privacy-policy.md:248`; `app/lib/l10n/strings.dart:159`.

### 2.3 Encryption / export compliance

| Question | Answer |
|---|---|
| Does your app use encryption? | **Yes** (HTTPS) |
| Does it qualify for an exemption / use only exempt encryption? | **Yes, exempt.** Only standard encryption from the OS: HTTPS/TLS via the system stack, and HLS AES-128 media decrypted by the system player (AVPlayer via `video_player`). The app implements no cipher of its own for user data. |
| Proprietary or non-standard algorithms? | **No** for communication. The one custom piece is `OfflineKeyVault`, which seals downloaded HLS *content keys* at rest with an HMAC-SHA256 keystream (`package:crypto`). It exists only to protect copyrighted video, and the user cannot access it, which falls under the EAR exclusion for copy and content protection. **OWNER CHECK** if Apple asks follow-ups. |
| French encryption declaration | **Not needed** (exempt encryption only). |
| `ITSAppUsesNonExemptEncryption` in Info.plist | **Done:** set to `false`, so App Store Connect doesn't ask the export question for each build. |

Why: `app/ios/Runner/Info.plist:9-11` (the key; ATS `:30-36`); `backend/media/package_hls.py:274-322`; `app/lib/services/offline_hls.dart:130-176`; `app/lib/services/social_sign_in.dart:84-92` (SHA-256 nonce only); `docs/SUBMIT_TODAY.md:109`.

### 2.4 In-App Purchases / subscriptions checklist

- [ ] Subscription group **"Kahani Premium"** with two auto-renewable products: **Monthly** and **Yearly**, each
  with a **7-day free trial** introductory offer. The app shows a trial only when the store offers this viewer
  one: on the Premium screen, and in the "Try free" pill on the Profile Premium card.
  Why: `app/lib/services/premium_service.dart:61-62`; `app/lib/screens/money/premium_screen.dart:184-190`; `app/lib/screens/profile/profile_screen.dart:223-228, 497`; `docs/LAUNCH_CHECKLIST.md:326`.
- [ ] RevenueCat: entitlement id **`premium`** (`PREMIUM_ENTITLEMENT` default), both products attached, one default
  offering with the yearly and monthly packages. Why: `app/lib/config.dart:119`.
- [ ] Display name and description for each product, for example "Kahani Premium (Monthly)": "Every released part unlocked, no ads, exclusive series, unlimited offline downloads." Keep it in line with the perks on the Premium screen (`perk…` strings in `app/lib/l10n/strings.dart`). Free viewers already get up to 5 downloads, so the Premium perk is **unlimited** downloads.
- [ ] Prices set; availability = the same countries as the app (India only for v1, section 3).
- [ ] **Review screenshot** for each product: the Premium screen with the plan cards (iPhone).
- [ ] **Review notes** for each product: "Open Kahani > tap the Premium pill at the top of Home (or Profile > Premium card) > choose Yearly or Monthly > subscribe. Restore purchases is on the same screen."
- [ ] Submit the products **with** the 1.0 build (first IAPs must go with a binary).
- [ ] Paid Applications agreement, tax and banking set up (Jay Sohagiya).
- [ ] Description or EULA field has the Terms link (Guideline 3.1.2), see `docs/store/appstore-listing.md:36-43`.
- [ ] Sandbox purchases must give Premium on the server during review: `docs/SUBMIT_TODAY.md` step 9.5 (blocker 1).

### 2.5 App Review notes (paste into "Notes")

```text
Sign-in is optional. Kahani gives each install an anonymous guest ID automatically on first launch (no sign-up, no name, e-mail or phone), so every feature can be reviewed without logging in. Optional sign-in (Profile tab > Sign in) offers Sign in with Apple and Google; it only syncs My List, likes and watch progress.

Unlocking a locked part with an ad: open the series [REVIEW_SERIES] from Home. Parts 1-2 are free (no unlock needed). Tap Part 3: the unlock sheet opens. Tap "Watch one ad" to watch a rewarded ad and unlock the next 3 parts for free (when only one part is left to unlock, the button reads "Watch a short ad").

Kahani is a new app and AdMob may limit ad serving while it reviews it, so a rewarded ad may sometimes not load ("Retry"). Parts 1-2 of that series still play without an unlock, so the core flow can be reviewed either way; Premium also unlocks every part without ads.

Premium (auto-renewable subscription, group "Kahani Premium", Monthly and Yearly with a 7-day free trial): tap the "Premium" pill at the top of Home, or Profile > the Premium card, or "Get Premium" in the unlock sheet. Choose a plan and subscribe with a sandbox Apple ID. "Restore purchases" is on the Premium screen, below the plan cards. Premium removes ads, unlocks every released part and the exclusive series, and allows unlimited offline downloads. Right after buying, the player may show "Activating Premium..." for a few seconds while our server confirms the purchase. Once subscribed, "Manage subscription" opens the App Store subscription page.

Instagram code: Kahani continues stories whose Part 1 is posted on our own Instagram pages (@katha.untold, @ansuni.kathayein). On Home, a new viewer sees "Came from Instagram?" in the search bar; you can also type the code into Search. Try the code [APP_CODE]. A Kahani share link opens a web page with an "Open in the Kahani app" button. All videos, scripts and music are our own or licensed to us; we can provide written authorization on request.

Clipboard: on the very first launch only, and only if the clipboard holds a web link, iOS may show "Allow Paste". Kahani checks it on the device for a Kahani story link copied by our share page before installing, so it can open that part. Nothing from the clipboard is sent anywhere.

Screen recording / AirPlay mirroring: while the screen is recorded or mirrored, the story video is blurred with the message "Video is hidden while your screen is being recorded or mirrored." This protects our original videos and is intentional; please review playback without screen recording.

Account deletion: signed-in users: Profile tab > Delete account (bottom of the page) > Delete account; for Sign in with Apple, Apple asks to confirm once more and the Sign in with Apple token is revoked. Guests (no sign-in): Profile tab > Delete my data (same place), which erases the guest ID and its data on our servers.

Reporting ads: Profile tab > Report an ad (opens an e-mail to us), or the AdChoices icon on each ad.

Kahani is for users 18+. Ads use Google AdMob without App Tracking Transparency; the app never requests tracking permission.

Contact: hello@tracksync.dev
```

Why: `app/lib/services/auth_service.dart:41-75`; `app/lib/screens/onboarding/login_screen.dart:49-55`; `app/lib/app/routes.dart:207-219`; `app/lib/screens/money/unlock_sheet.dart:350, 444-450`; `app/lib/screens/home/home_screen.dart:205, 250-253, 311`; `app/lib/screens/profile/profile_screen.dart:131-173, 216-228`; `app/lib/screens/money/premium_screen.dart:395`; `app/lib/services/install_handoff.dart:70-89, 117-147`; `backend/supabase/functions/delete-account/handler.ts:1-17`.
**OWNER CHECK:**

- `[REVIEW_SERIES]` must have parts 1–2 free and at least 3 parts in a row on Ad after that
  (`docs/SUBMIT_TODAY.md` step 7). Fill `[APP_CODE]` with a published code.
- As soon as the App Store listing exists, link the iOS app in AdMob to it (AdMob > Apps > App settings > add the
  store listing), so AdMob can review the app and lift the limited ad serving (blocker 3).
- Apple token revocation needs the `APPLE_TEAM_ID`, `APPLE_KEY_ID`, `APPLE_CLIENT_ID` and `APPLE_PRIVATE_KEY`
  Edge Function secrets. Without them the account is still deleted, but the token is not revoked and the
  "token is revoked" sentence above is false. Set them and test one deletion: the `delete-account` response must
  say `apple: "revoked"` (section 2.6).
- Before pasting, check on the release build that Profile shows **Report an ad**, **Delete my data** (as a guest)
  and the **Support ID**, and that a share link on an iPhone shows the "Open in the Kahani app" button. If any of
  them is missing from the build you submit, delete that sentence from the notes.
- Sandbox purchases unlock Premium on the server only because `REVENUECAT_ALLOW_SANDBOX=true` (permanent) and the
  RevenueCat webhook is on "Production and Sandbox" (section 0, item 1).
- "Restore purchases" location: the button sits below the plan cards, above the renewal note; if the layout changes, update the text.

### 2.6 Sign in with Apple

**Present and required** (Guideline 4.8: Google sign-in is offered, so Apple must be too).
The app uses `sign_in_with_apple` with the `email` and `fullName` scopes and a SHA-256 nonce. The
`com.apple.developer.applesignin` entitlement is in `Runner.entitlements`. The button shows on iOS only, and
account deletion revokes the Apple token when the server is configured for it (see below).
Why: `app/lib/services/social_sign_in.dart:84-92, 158-194`; `app/ios/Runner/Runner.entitlements:5-8`; `app/lib/screens/onboarding/login_screen.dart:52`; `backend/supabase/functions/delete-account/handler.ts:1-17, 62-79`.
**OWNER CHECK:**

- The button always shows on iPhone (`appleReady` = iOS, `app/lib/services/social_sign_in.dart:119`), so the
  Apple provider must be ON in Supabase Auth with the bundle id `com.kahani.kahani`, or sign-in fails in review.
- Token revocation on deletion (Guideline 5.1.1(v)) works only when the `APPLE_TEAM_ID`, `APPLE_KEY_ID`,
  `APPLE_CLIENT_ID` and `APPLE_PRIVATE_KEY` Edge Function secrets are set. Otherwise `delete-account` returns
  `apple: "not_configured"` and only logs a warning. Set them, then delete one test account that signed in with
  Apple and check that the response says `apple: "revoked"`.

### 2.7 Pricing and availability, trader status, content rights

| Question | Answer |
|---|---|
| Price | Free (with in-app purchases) |
| Countries | **India only** for v1 (section 3) |
| Make this app available on Mac (Apple silicon) | **Untick.** Never tested there: portrait lock, the screen-capture blur, the local server for offline downloads, Google Sign-In and AdMob all behave differently on a Mac. |
| Apple Vision Pro | **Untick**, for the same reason. Turn either on only after testing on that device. |
| EU Digital Services Act trader status | Asked at submission. With **India only** there are no EU storefronts, so declare **not a trader**. If you ever add EU countries, you must declare **trader** first, and the address and phone you give are shown publicly on the EU listing (use a business address or P.O. box, not a home address). |
| Content rights: does the app contain, show or access third-party content? | **No.** All videos are our own. Keep a short signed licence ready from whoever runs @katha.untold and @ansuni.kathayein to Jay Sohagiya and Het Saraiya (streaming, downloads, ads, subscriptions, store marketing), in case Apple asks. Never use Instagram's in-app music library in app episodes: it is licensed for Instagram only. |
| Copyright | `2026 Jay Sohagiya` (no ©) |
| Marketing URL | https://kahani.tracksync.tech |

---

## 3. Both stores: countries, age laws and trader status

### Countries and availability: India only for v1

Recommendation: **launch in India only** on both stores, and add other countries one at a time later.

Why:

- **The stories are in Hindi.** Most viewers outside India and its diaspora can't follow them, which brings bad
  reviews. The listings say "the stories are told in Hindi".
- **US state age laws.** Utah (from May 2026) and Louisiana (from July 2026), with more states following, require
  apps to use the store's age signals (Google's **Play Age Signals** API, Apple's **Declared Age Range**). Kahani
  has only a continue-to-accept 18+ notice. Leave the US out until that is built and checked by a lawyer.
- **Other age-assurance markets.** Brazil's ECA Digital (from March 2026) needs real age assurance for 18+ content;
  Apple also blocks unverified 18+ downloads in Australia, Brazil and Singapore.
- **EU and UK trader status.** Selling in the EU or UK means declaring **trader** status on both stores, which puts
  an address and phone number on the public listing.
- **China mainland** needs an ICP filing number, and Google sign-in and AdMob don't work there.

How:

- **Play Console:** Test and release › Production (and each testing track) › Countries / regions › add **India**
  only. The closed test also uses India, so testers must be in India.
- **App Store Connect:** Pricing and Availability › Edit availability › only **India**.
- Adding a country later: check it for age laws, trader rules and ad fill first, then add it to both stores and
  the IAP availability (Apple).

### Play Age Signals (Android)

Not needed for an India-only v1. **Before adding the US** (or any market with an app-store age law), add Google's
Play Age Signals API to the Android app, block or limit users the store reports as under 18 or unverified in the
covered states, and do the same on iPhone with Apple's Declared Age Range. Until then, answer "Age assurance: No"
(section 2.2) and never claim age verification.

### Google Play trader status (EU / UK)

Google asks every developer to declare trader status (ad income counts as trading). Decide **before
1 February 2027**:

- **India only (recommended for v1):** declare **not a trader**. That is only allowed while the app is not
  distributed in the EEA or UK.
- **If you add EEA or UK countries:** declare **trader** with a business address and phone (they become public),
  or move to an organisation account first.

Never declare "not a trader" while the app is available in the EEA or UK.

