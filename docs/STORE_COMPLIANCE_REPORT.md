# Kahani: pre-submission compliance report

Date: 2026-12-13. Covers the iPhone v1 (with Premium) and Android v1 (no Premium, closed test first) submissions.
This was a read-only audit. No code or docs were changed; the only file written is this report.

How to read it:
- **Who: code** means a developer or agent changes files. **Who: owner** means someone clicks in a console, makes a decision or signs something.
- Each item has an ID (A = Apple, G = Google, B = both, M = AdMob, L = India law, Q = quality) so you can track it.
- Every finding below was checked by a second reviewer. Where the second reviewer changed the severity, this report uses the corrected one.

## The short version

1. **The app itself is in good shape.** Android gating, permissions, release guards, Sign in with Apple, signed-in account deletion, encryption and the "no tracking" answer all check out (section 4).
2. **The biggest risks are around the build, not in it:**
   - The server refuses Apple's sandbox Premium purchases (A1).
   - Guests can't delete their data (A2).
   - Share links on iPhone end at "Coming soon on iPhone" (A3).
   - The only finished screenshots in the repo show features the app doesn't have (B1).
3. **Ads won't earn until three web and console fixes are done:** robots.txt blocks AdMob's crawler, app-ads.txt is empty, and the docs say the website fields can be left blank (M1–M3). Stores won't reject you for this, but you will earn almost nothing.
4. **Several docs give conflicting answers.** Use `docs/store/forms.md` together with section 3 of this report as the only source for console answers. Do not use `docs/legal/README.md` steps 1–6 or the "Google Sites / Gmail / workers.dev" lines anywhere (B3).

---

## 1. MUST FIX before submitting

### Apple (iPhone v1)

**A1. A reviewer's sandbox Premium purchase won't unlock exclusive series.** *Rejection-possible.*
- **What:** The app reads Premium from RevenueCat on the phone, so after buying, the reviewer sees "You're Premium". The server only grants Premium when the RevenueCat webhook writes `entitlements.premium_until`, and `revenuecat-webhook/logic.ts:87` drops SANDBOX events unless `REVENUECAT_ALLOW_SANDBOX=true`. The real `.env` has it set to `false`. App Review always buys in the sandbox, so every exclusive or Premium-only part returns a 403 and shows a lock. Even with sandbox on, there is a race: the client retries a 403 only for ad unlocks (`video_token_service.dart`), so a reviewer who taps an exclusive part a few seconds after paying can still get the lock before the webhook arrives.
- **Why:** Guideline 2.1(b): in-app purchases must be "complete, up-to-date, visible to the reviewer and functional". Guideline 3.1.2(a): subscribers must get what they paid for. https://developer.apple.com/app-store/review/guidelines/#app-completeness
- **Fix:**
  1. **Owner, before submitting:** set the Supabase secret `REVENUECAT_ALLOW_SANDBOX=true` (**done** on the live project, 13 Dec 2026) and set the RevenueCat webhook to **Production and Sandbox**. Leave both on **permanently**. Only sandbox and TestFlight Apple IDs can make sandbox purchases, and sandbox subscriptions expire within minutes or hours. Every later update is reviewed with sandbox purchases too, so switching them off would cause a rejection on the next update.
  2. **Code/docs:**
     - Delete "Switch both back after approval" from `docs/SUBMIT_TODAY.md:75` and `docs/store/forms.md:29-30`.
     - Set `true` in `backend/supabase/functions/.env.example:32` and `docs/SUPABASE_SETUP.md:97`.
     - In `docs/LAUNCH_CHECKLIST.md`: line 225 should keep sandbox on; line 352 should say "Production and Sandbox"; line 505 should say a sandbox purchase *should* create an entitlements row.
  3. **Code (recommended):**
     - In `video-token`, when the result is `needs_premium`, call RevenueCat `GET /v1/subscribers/{userId}`, upsert `entitlements` if the `premium` entitlement is active, and decide again. Rate-limit this per user.
     - In `_fetch`, when the response is 403 `needs_premium` but `isPremium` is true on the phone, retry at 1, 2, 4 and 8 s and show "Activating Premium…" instead of the lock.
  4. **Test:** on a TestFlight build with a sandbox Apple ID, subscribe and then open an exclusive part within 5 s.
- **Who:** owner (steps 1 and 4), code (steps 2 and 3).

**A2. Guests can't delete their account or data.** *Rejection-possible.*
- **What:** Every install gets an anonymous Supabase account. It holds unlocks, an analytics record, sessions and, on iPhone, Premium bought as a guest along with a RevenueCat customer.
  - The Delete row shows only `if (auth.isSignedIn)` (`profile_screen.dart:310-311`), and `auth_service.dart:672/691` refuses guests.
  - The server (`delete-account/handler.ts`) already accepts anonymous users, so only the app blocks them.
  - The review notes say "Guests have no account to delete", which tells the reviewer the exact thing Apple's FAQ says is not acceptable.
- **Why:** Apple's account-deletion FAQ: "People should have the option to delete automatically generated accounts (sometimes called 'guest' accounts) and the data associated with those accounts." https://developer.apple.com/support/offering-account-deletion-in-your-app/ (Guideline 5.1.1(v)).
- **Fix (code):**
  1. Let `deleteAccount()` run for any session. Skip Apple re-auth unless the provider is Apple. After a 200, sign out of RevenueCat (`Purchases.logIn(newId)` or `logOut`) and start a fresh guest.
  2. Show a **"Delete my data"** row to guests in Profile. If the guest has Premium, the confirm sheet must say the App Store subscription keeps billing until cancelled, offer **Manage subscription**, and mention that Restore brings Premium back.
  3. Show a copyable **Kahani ID** in Profile and add it to the Help e-mail body.
  4. Update `docs/legal/delete-account.md` (remove "You only see it when you are signed in"; add the guest path) and the matching privacy-policy lines. Redeploy the legal pages.
  5. Fix the review notes (see the text in section 3).
  6. Add a handler test: an anonymous JWT returns 200.
- **Who:** code. Also an owner check: delete one Apple-signed-in test account and confirm the response says `apple: "revoked"`. That needs the `APPLE_TEAM_ID`, `APPLE_KEY_ID`, `APPLE_CLIENT_ID` and `APPLE_PRIVATE_KEY` secrets set.

**A3. iPhone share links end at "Coming soon on iPhone".** *Rejection-possible.*
- **What:**
  - Live today, `https://kahani.tracksync.tech/k482` on an iPhone shows "Coming soon on iPhone", and `/.well-known/apple-app-site-association` returns 404.
  - In `backend/cloudflare-links/wrangler.toml`, `APP_STORE_URL` and `IOS_APP_ID` are both empty. When `APP_STORE_URL` is empty, `page.ts:124-134` also hides the "Already have the app? Open it" (`kahani://`) button.
  - `Runner.entitlements` has no Associated Domains entry.
  - The App Store description says "Open a Kahani link and the app goes to that part" (`appstore-listing.md:68, 78`), and the app's own Share and Invite produce exactly these links.
  - The iOS clipboard handoff can't work either, because the page never copies its marker when `APP_STORE_URL` is empty.
- **Why:** 2.1(a) says features must work and placeholder or temporary content must be removed. 2.3.1 says metadata must not promise features the app lacks. https://developer.apple.com/app-store/review/guidelines/#app-completeness
- **Fix:**
  1. **Code (`page.ts`):** whenever there is a target, show an **"Open in the Kahani app"** `kahani://` button plus the code box, even if `APP_STORE_URL` is empty. Never show "Coming soon" on a page that has a target. Update the Worker tests.
  2. **Owner:** create the App Store Connect app record. Then set `APP_STORE_URL=https://apps.apple.com/app/id<AppleID>` in wrangler.toml and in `app/config/prod.json`, and `IOS_APP_ID=<TeamID>.com.kahani.kahani`. Run `wrangler deploy`.
  3. **Code + owner (Universal Links):**
     - Add `com.apple.developer.associated-domains = applinks:kahani.tracksync.tech` to `Runner.entitlements`.
     - Enable Associated Domains on the App ID and regenerate the provisioning profiles, otherwise signing fails.
     - Check that the AASA file returns 200 JSON with no redirect.
  4. If step 3 doesn't make this build, change `appstore-listing.md:68/78` so it only promises code entry, and say in the review notes that share links open a page with an "Open in Kahani" button.
  5. **Test:** on a TestFlight device, tap the link in Notes or WhatsApp.
- **Who:** code and owner.

**A4. Owner checks that must be done before pressing Submit.** *Rejection-possible if skipped.*
- **Apple provider on in Supabase Auth.** The Sign in with Apple button always shows on iPhone. Turn the Apple provider ON with bundle id `com.kahani.kahani`, or sign-in fails in review (Guideline 2.1).
- **Real AdMob unit ids and `ALLOW_TEST_ADS=false` in prod.json.** A release build with test ids shows no ads at all.
- **Both rewarded unit ids in `ADMOB_AD_UNIT_IDS`.** That secret must contain the iOS and the Android rewarded unit id. Each rewarded unit must have the `admob-ssv` URL as its server-side verification callback. After one ad, confirm an `ad_unlocks` row with `source=ssv` appears. Otherwise every unlock fails on that platform, which breaks AdMob's rewarded policy (https://support.google.com/admob/answer/7313578) and Guideline 2.1.
- **Supabase plan.** `docs/SUPABASE_SETUP.md` starts the project on the Free plan, which pauses after about 7 quiet days and caps Edge Function calls at 500k a month. LAUNCH_CHECKLIST says Pro is required. A paused backend during review means an empty app and a 2.1 rejection. **Upgrade to Pro before the first upload**, and add a 5-minute uptime ping on the catalog URL and `video-token`.

### Google Play (Android v1)

**G1. Android offers "Watch one ad" for Premium-only parts, but the server never accepts it.** *Rejection-possible.*
- **What:** With no Premium, `rules.dart:54` turns `access: premium` into "Watch one ad". The server (`access.ts:56`, `video-token/handler.ts:160`) refuses those parts no matter how many ads are watched. The viewer watches a full rewarded ad, sees "Unlocked", and gets a lock. The only thing preventing this is a content rule (SUBMIT_TODAY step 7). The demo `seed.sql` already has such rows (monsoon-letters-04, hill-road-house-04, itihas-ke-panne-04), and the admin panel accepts "Premium only" on any series.
- **Why:** AdMob rewarded policy: "Publishers must deliver the promised reward(s) to the user upon completion of the required action(s)." https://support.google.com/admob/answer/7313578. Play Deceptive Behavior: the app must work as expected. https://support.google.com/googleplay/android-developer/answer/9888077
- **Fix:**
  1. **Owner, today:** run `delete from public.episodes where source='demo'` on production, if the demo seed was ever run. Confirm that no non-exclusive series has a part set to `access='premium'`.
  2. **Code (pick one):**
     - (a) `rules.dart:54`: `premiumAvailable ? Gate.premiumOnly : Gate.hidden`, and update `rules_test.dart:84` and `premium_off_test.dart:207`. Simple, but it can leave a gap in the middle of a series.
     - (b) Better for viewers: add a server flag `PREMIUM_PARTS_AD_FALLBACK=true` so `video-token` accepts an ad unlock for non-exclusive `premium` parts while Android has no Premium.

     Don't trust a client-sent "no Premium" header, because iOS users could abuse it.
  3. **Code:** in admin `EpisodeEdit.tsx` and `validation.ts`, block or warn on "Premium only" in a non-exclusive series. Make the Hermes upsert and `publish-catalog` refuse it too.
- **Who:** owner (step 1), code (steps 2 and 3).

**G2. Production access for the new personal account is not planned.** *Rejection-possible (production access refused).*
- **What:** `SUBMIT_TODAY` treats production as automatic after 14 days. Accounts created after 13 Nov 2023 must pass identity, phone and Android device verification. Identity verification uses the payments profile created at sign-up, which you said is **not verified yet**. The account also needs 12 or more testers opted in for **14 days in a row**, plus a production-access questionnaire. Google often refuses production when testers weren't really engaged.
- **Why:** Play testing requirements for new personal accounts: https://support.google.com/googleplay/android-developer/answer/14151465
- **Fix (owner):**
  1. Check that Play Console › Account details shows identity, phone and device as **verified**. This is separate from the merchant profile that Premium needs later.
  2. Recruit **15–20** testers through the Google Group, so drop-outs still leave 12 or more for 14 days in a row. Ask them to open the app most days.
  3. Collect their feedback and ship at least one closed-test update that responds to it.
  4. Write the production-access answers early: how you found testers, what they said, and what you changed.
- **Who:** owner.

### Both stores

**B1. Do not upload the screenshots in `design-proposals/store-assets/`.** *Rejection-possible if uploaded.*
- **What:** These are the only finished, correctly sized screenshots in the repo, but they come from an older build:
  - All ten frames show a **Hindi UI**, while the app has been English-only since Dec 2026 (`user_prefs.dart:112`).
  - iphone-3/android-3 show an **early-access screen** ("कल की कहानी, आज", tomorrow's story today), and iphone-5/android-5 show a "जल्दी" (early) badge. The app has no early access (`rules.dart:27`), and the App Store description says so.
  - Slide 5 says "Watch stories in Hindi and English", but the content is Hindi and the UI is English.
  - Parts are shown as 5–9 minutes, but the listing says 1–2 minutes.
  - **android-4 advertises Premium, exclusive series and ad-free viewing**, which Android v1 doesn't have.
  - `design-proposals/store-assets/listing.md` has the same problems: "Hindi or English", and a Premium block that isn't split by platform.
- **Why:**
  - Apple 2.3.3 (screenshots must show the app in use) and 2.3.1 (accurate metadata): https://developer.apple.com/app-store/review/guidelines/#accurate-metadata
  - Play Metadata policy ("screenshots and videos that reflect your app's actual experience"): https://support.google.com/googleplay/android-developer/answer/9898842
  - Play Deceptive Behavior: https://support.google.com/googleplay/android-developer/answer/9888077
- **Fix:**
  1. **Owner:** rename the folder to `design-proposals/store-assets-SUPERSEDED-DO-NOT-UPLOAD`, or put a banner at the top of `index.html` and `listing.md`. Take all store text only from `docs/store/play-listing.md` and `docs/store/appstore-listing.md`.
  2. **Code/owner:** capture new screenshots from the **release-config build** against the **live catalog**. Use a capture-only build that turns off Android FLAG_SECURE (`kahani/secure` in `MainActivity.kt`) and the iOS capture blur and watermark. Never ship that build.
     - Frames: Home with "Came from Instagram?", Search with a code, Series, Player, the real unlock sheet ("Watch one ad · unlock the next 3 parts"), Shorts or Downloads. Add the Premium paywall **in the iPhone set only**.
     - Sizes: iPhone 6.9" at 1320x2868, or 6.5" at 1242x2688, opaque PNG. Android phone at least 1080x1920.
     - Part lengths shown must match "1 to 2 minutes".
     - No "early" frames, no "Hindi and English" claim, and no Instagram logo or glyph in any frame or the feature graphic (see Q9).
  3. Store the final screenshots under `docs/store/screenshots/`.
- **Who:** owner and code.

**B2. Review and access notes must be corrected before pasting.** *Quality on its own, but a 5.1.1(v) risk because of A2.*
- **What:** The notes in `forms.md` 1.6 and 2.5 still contain `[REVIEW_SERIES]` and `[APP_CODE]`. They don't mention that screen recording or mirroring blurs the video, and reviewers often record their session. They also say "Guests have no account to delete".
- **Why:** Guideline 2.1: explain non-obvious features in the review notes. https://developer.apple.com/app-store/review/guidelines/#app-completeness
- **Fix:** use the corrected notes in section 3. Fill `[REVIEW_SERIES]` with a series whose parts 1–2 are free, followed by at least 3 parts in a row on Ad and no Premium parts. Fill `[APP_CODE]` with a published code such as K482, after checking it on the release build.
- **Who:** owner.

**B3. Conflicting and stale docs could put wrong answers or URLs into the consoles.** *Quality, but it directly affects what you type.*
- **What:**
  - `docs/legal/README.md` steps 5–6 give Data safety and App Privacy answers that contradict `forms.md` and the code: Purchase history Yes, Search history Yes, Crash logs shared No, Apple Device ID not linked, "Expect 12+".
  - `docs/LAUNCH_CHECKLIST.md:459` gives a deletion URL on `kahani.app`, a domain you don't own, and says "purchases".
  - `appstore-listing.md:65` and `play-listing.md:32` tell you to *replace* the working tracksync URLs and `hello@tracksync.dev` with Google Sites pages and a Gmail address.
  - `SUBMIT_TODAY.md` step 2 still says to create a Gmail and a Google Site. `prod.example.json` uses Gmail, Google Sites and workers.dev examples.
  - The real `app/config/prod.json` is already correct.
- **Why:** Play Data safety must be accurate (https://support.google.com/googleplay/android-developer/answer/10787469). Apple App Privacy must be accurate (https://developer.apple.com/app-store/app-privacy-details/). Contact details must be consistent (Apple 1.5).
- **Fix:**
  - **Owner, now:** use only the values in section 3.
  - **Code/docs, after the release-config agent finishes:**
    - Delete README steps 1, 2, 5 and 6 and point them to `forms.md`.
    - Remove every "Google Sites / Gmail / workers.dev / replace with" line from `forms.md:12,15,44,244`, `appstore-listing.md:33-39,65`, `play-listing.md:32,91-92`, `SUBMIT_TODAY.md` steps 2, 5.3, 8 and 12.3, and `LAUNCH_CHECKLIST.md:459`.
    - In `prod.example.json`, set `https://kahani.tracksync.tech` and `hello@tracksync.dev`.
    - Change the commented App Link host in `AndroidManifest.xml` to `kahani.tracksync.tech`.
- **Who:** owner now, code later.

### AdMob (not a store rejection, but ads won't fully serve)

AdMob requires new apps to be verified with app-ads.txt before it fully serves ads ("Apps won't be able to fully serve ads until they're verified"). https://support.google.com/admob/answer/14538460 and https://support.google.com/admob/answer/9363762. On Android v1, ads are your only revenue.

**M1. robots.txt blocks Google's app-ads.txt crawler.** *Certain verification failure.*
- **What:** The share Worker answers `/robots.txt` with `User-agent: * Disallow: /` (`backend/cloudflare-links/src/index.ts:92-94`). That is the same host that must serve `/app-ads.txt`. The crawler obeys robots.txt (https://support.google.com/admob/answer/9776740).
- **Fix (code):** change the body to `"User-agent: *\nAllow: /app-ads.txt\nDisallow: /\n"` and add a unit test. The landing pages keep their `noindex` meta tag.
- **Who:** code.

**M2. app-ads.txt is empty (404).**
- **What:** `wrangler.toml` has `APP_ADS_TXT = ""`, so the live URL returns 404.
- **Fix (owner):** set `APP_ADS_TXT = "google.com, pub-<your 16 digits>, DIRECT, f08c47fec0942fa0"` (from AdMob › Apps › app-ads.txt) and redeploy. Check that `curl -A Google-adstxt https://kahani.tracksync.tech/app-ads.txt` returns 200 text/plain. Optional: `tracksync.tech/app-ads.txt` currently returns a Hostinger parked page with status 200; make it serve the same file or a real 404.
- **Who:** owner.

**M3. Store website fields are documented as "leave empty".**
- **What:** `play-listing.md:91` and `appstore-listing.md:34` say the Website and Marketing URL can be left empty. AdMob reads app-ads.txt only through those fields.
- **Fix (owner):** set Play › Store settings › Contact details › Website = `https://kahani.tracksync.tech`, and App Store Connect › Marketing URL = `https://kahani.tracksync.tech`. After each listing is **public** (App Store release; Play production, not closed test), link the app in AdMob and press **Verify app**. Until then, expect low fill. The review notes already cover that.
- **Who:** owner.

**M4. Live ads during the closed test.** *Account-health risk.*
- **What:**
  - Every closed-test upload starts Play's **pre-launch report**. Its robots tap through the release build, which serves real ads, on Google's Test Lab devices. Nothing in the code checks the `firebase.test.lab` setting.
  - The 12+ closed testers are your followers, the people most likely to tap ads "to help".
- **Why:** AdMob invalid traffic policy: https://support.google.com/admob/answer/3342054
- **Fix:**
  1. **Owner, before the first upload:** turn off pre-launch reports (Play Console › Test and release › Pre-launch report › Settings).
  2. **Owner:** send all testers this note: "Ads are live. Please don't tap or replay ads to help us; it can get our ad account suspended." Never write "watch or tap ads to support us" in reels or captions.
  3. **Owner:** register only your own phones as AdMob test devices.
  4. **Code (later):** read `Settings.System "firebase.test.lab"` in `MainActivity` and turn ads off when it is `"true"`. Optionally add an `ADMOB_TEST_DEVICE_IDS` dart-define fed into `RequestConfiguration`.
- **Who:** owner (steps 1–3), code (step 4).

---

## 2. Fix soon (no rejection expected now, but a policy risk later)

Grouped by area. Items marked **(cheap, do before iOS)** take an hour or less.

### Ads and monetisation

| ID | What | Why (rule) | Exact fix | Who |
|---|---|---|---|---|
| F1 | No way to report an inappropriate ad **(cheap, do before iOS)** | Apple 2.5.18: apps with ads "must also include the ability for users to report any inappropriate or age-inappropriate ads". https://developer.apple.com/app-store/review/guidelines/#software-requirements | Add a "Report an ad" row in Profile next to Help & feedback, opening `supportMailto(subject: 'Report an ad')`. Optionally add a small "Report" text button beside the SPONSORED label on the native cards, kept outside the ad view. Add one line to `/support`. Mention it in the review notes (section 3 already includes it). | code |
| F2 | No maximum ad content rating. AdMob's default allows MA ads, but the Play IARC rating will be about Teen | Play Ads policy: ads must suit the app's content rating. https://support.google.com/googleplay/android-developer/answer/9857753 | AdMob › Blocking controls › Max ad content rating = **T**. Block dating, gambling, sexual-health and get-rich-quick categories. Optional code: `RequestConfiguration(maxAdContentRating: MaxAdContentRating.t)` before `initialize()`. Do **not** set any child-directed tags. | owner |
| F3 | The unlock is celebrated before the server confirms it, with only about 3 s of retries | AdMob rewarded policy (deliver the reward) https://support.google.com/admob/answer/7313578 | For the episode the ad was watched for, retry with backoff for about 15 s (1, 2, 3, 4, 5 s) and show "Confirming your unlock…" instead of "locked". If there is no Supabase uid, create the session before showing a rewarded ad. | code |
| F4 | If AdMob has no ad, parts 3+ can't be unlocked at all (Android has no other way) | Product risk; AdMob and Play only if a reviewer reads it as broken | Add a server-capped "No ad right now: watch this part free" pass: 1 part, 2 per day, flag `NOFILL_PASS_ENABLED`, logged as `source='nofill'`. **Status:** server pass shipped (off); the app does not send `no_fill` yet. **Deferred to the next app update** (owner: app lane): the unlock sheet offers it when the rewarded ad reports no fill, then turn `NOFILL_PASS_ENABLED=true`. Until then keep it off. | code |
| F5 | The Shorts native ad is clipped by `ClipRRect` (14 dp), which can trim the AdChoices corner | AdMob native guidelines https://support.google.com/admob/answer/6329638 | Put the rounding on an outer padded container, as `ad_break_screen.dart` does. Fix the wrong "template rounds itself" comments. | code |
| F6 | The Home banner grows about 110 dp when it loads and pushes the shelves down | Accidental-click hygiene https://support.google.com/admob/answer/6128877 | Reserve the 320x50 slot whenever ads are enabled and swap only the inner child. | code |

### Privacy and accounts

| ID | What | Why (rule) | Exact fix | Who |
|---|---|---|---|---|
| F7 | Live `/privacy`, `/terms`, `/support` and `/delete-account` describe Google Play Billing and Android Premium | Play Data safety accuracy https://support.google.com/googleplay/android-developer/answer/10787469 | Add "currently iPhone only" qualifiers. Privacy :25 "Premium is currently sold only in the iPhone app…". :170 "Google Play Billing (only once Premium is offered on Android)". ToS §7 opening line. support.md and delete-account.md:50. Run `npm run build:legal` and redeploy. Do it **before the Play production rollout**. | code (legal-docs owner) |
| F8 | The policy says analytics and crash reports are "based on your consent… by continuing", but they start before the notice. `acceptOnLeave` counts leaving the screen as acceptance. "Share usage data" is on by default | Apple 5.1.1(ii) https://developer.apple.com/app-store/review/guidelines/#data-collection-and-storage; DPDP Act s.6 (enforceable around May 2027) | **Now (text only):** rewrite privacy-policy.md:141 as "Usage statistics and crash reports start on first launch and are on by default; turn them off any time in Profile › Share usage data." Extend `consentNotice` with "We collect usage stats and crash reports to improve Kahani (turn off in Profile)." **v1.1:** keep analytics, Crashlytics and `ads.init()` off until `legalAccepted`. Replace `acceptOnLeave` with acceptance on an explicit Play tap. | code |
| F9 | Turning off "Share usage data" doesn't delete the `analytics_users` row, but privacy-policy.md:149 implies it does | DPDP s.8(7) (around May 2027) | **Now:** reword line 149 (the switch stops collection; the record is deleted with the account or within 30 days on e-mail request). **Later:** add an `analytics_forget()` RPC called when the switch goes off. | code |
| F10 | Retention promises aren't enforced: `rate_limits` view rows ("about 2 days") and Auth audit logs ("up to 90 days") | Accuracy of the privacy policy; DPDP retention | Add `delete from public.rate_limits where window_start < now() - interval '2 days'` to `retention_cleanup()`. Turn off the Auth audit-log table in Supabase, or prune it inside an exception block. **Never** add an audit-log delete to the user-delete trigger without a guard, because a permission error there would break all account deletion. | code / owner |
| F11 | Small policy mismatches with the code: queue "500" (code says 1000); "an app code searched for" (no code is sent); "watch history not sent" (view counters are sent); Crashlytics "only if it crashes" (Firebase Sessions sends session events) | Apple 5.1.1(i); Play User Data https://support.google.com/googleplay/android-developer/answer/10144311 | Make the four wording fixes in privacy-policy.md:80, 90, 111 and 188. Test that with Share usage data OFF, no firebase-sessions traffic is sent. | code |
| F12 | A RevenueCat customer is created for every iPhone user and kept after account deletion | Apple deletion guidance ("all data associated"); DPDP s.8(7) | After `deleteUser`, call RevenueCat `DELETE /v1/subscribers/{id}` when there is no active store subscription. Read `store_until` before deleting. Call `Purchases.logIn(newId)` first so the old customer isn't recreated. Add one sentence to privacy-policy 3c. | code |
| F13 | First launch on iPhone reads the clipboard whenever any text is on it, so organic installs see "Allow Paste" | UX and trust (not a guideline breach; disclosed in policy and notes) | Make the share page copy the full https link instead of `kahani:K482`. Add `clipboardHasWebURL` (`UIPasteboard.detectPatterns(.probableWebURL)`, no prompt) on the `kahani/platform` channel and only read when it returns true. Skip the read when the app was opened by a link. | code |

### Subscriptions (iPhone)

| ID | What | Why (rule) | Exact fix | Who |
|---|---|---|---|---|
| F14 | Paywall says "Download and watch offline" (free users get 5 downloads) and "no waiting" (reads like early access) | 3.1.2(c) describe what users get https://developer.apple.com/app-store/review/guidelines/#subscriptions | `perkOffline` → "Unlimited downloads to watch offline". `perkAllParts` → "Every released part unlocked, no ads first". `goPremiumSub` → "No ads · every part · unlimited downloads". Match the IAP description in forms.md:359. | code |
| F15 | Ask to Buy shows "Purchase failed", and a network error on Restore shows "Nothing to restore" | 2.1(b) quality | Add `PurchaseOutcome.pending` (from `paymentPendingError`) with "Waiting for approval…". Make `restore()` return restored, none or error, and show "Something went wrong" on error. | code |
| F16 | No "Manage subscription" action once Premium is active | Apple subscriptions guidance https://developer.apple.com/app-store/subscriptions/ | Add a button that opens `customerInfo.managementURL`, falling back to `https://apps.apple.com/account/subscriptions`. Show it on the Premium screen, the Profile card and the delete confirm sheet. | code |

### Content, brand and listing

| ID | What | Why (rule) | Exact fix | Who |
|---|---|---|---|---|
| F17 | The "News" genre (`ख़बरें`) is seeded in production (`schema.sql:1266`) and shows in onboarding | Play Sensitive Events https://support.google.com/googleplay/android-developer/answer/9878810; IT Rules 2021 Part III, news-publisher duties if real news is posted | Before seeding prod, remove the genre, or rename it "Did You Know / जानिए" with id kept as `news`. Remove it from `interests_screen.dart:39`. Add a rule to CONTENT_CONTRACT: no breaking news, nothing cashing in on tragedies. | code / owner |
| F18 | Legal pages say "original fiction", "Stories are fiction" and "mild horror", but you have Facts and History genres and the rating answers say horror is intense. `docs/legal/README.md:152/180` tells you to answer IARC and Apple with "mild" | Honest rating answers: Apple 2.3.6, Play IARC https://support.google.com/googleplay/android-developer/answer/9898843 | ToS:11 → "Our videos include original drama, romance, suspense and horror stories, mythological and devotional retellings, dramatised history, and short facts and motivation videos." ToS:110 → "Fiction and retellings are made for entertainment; history and facts videos are general information, not professional advice." Privacy:248 the same, with no "mild". Fix README:152/180 to point to forms.md. Rebuild and redeploy the pages. | code |
| F19 | The Instagram logo glyph is used as Kahani's own UI icon (recoloured saffron in `reel_code.dart:41,80`) and appears on every Part-1 Home card, so it will end up in screenshots | Play listing assets (no third-party logos) https://support.google.com/googleplay/android-developer/answer/9866151; Meta brand rules | Swap `reel_code.dart`'s glyph for a ticket icon (or ink colour). Swap the Home card badge (`home_screen.dart:812`) for a neutral icon. Keep the glyph only as a share target. Before capturing screenshots, check that no frame shows the glyph. | code |
| F20 | Descriptions lean on "Instagram" but have no non-affiliation line | Play Impersonation https://support.google.com/googleplay/android-developer/answer/9888374; Apple 5.2.1 | Add to both full descriptions: "Kahani is an independent app. It is not affiliated with, endorsed by or sponsored by Instagram or Meta. Instagram is a trademark of Instagram, LLC." | owner (listing text) |
| F21 | Listings never say the videos are in Hindi | Apple 2.3 / Play Metadata (accurate description) | Add "Stories are told in Hindi; menus are in English." to both descriptions. | owner |
| F22 | No written rights chain from the Instagram page owners to the two store publishers. Reels may also use **Instagram-library music**, which is licensed for Instagram only | Apple 5.2.1/5.2.2 (authorisation on request) https://developer.apple.com/app-store/review/guidelines/#intellectual-property; Play IP https://support.google.com/googleplay/android-developer/answer/9888072 | Sign a one-page licence from whoever controls @katha.untold and @ansuni.kathayein to Jay Sohagiya and Het Saraiya (worldwide streaming, downloads, ads and subscriptions, store marketing). **Replace any Instagram-library audio** in uploaded episodes with original or commercially licensed music. Add one line to the review notes (included in section 3). | owner |
| F23 | The share page always says "You watched Part 1 on Instagram", even for WhatsApp shares | Accuracy (minor) | Show that line only when the User-Agent contains "Instagram" or the URL has `?src=ig`; otherwise show "Someone shared a Kahani story with you". | code |
| F24 | During the closed test, the Android share page sends people to a Play listing they can't see | UX | Add a Worker flag `PLAY_LIVE=false` that shows "Coming soon on Android" plus the code box and an Open-in-app link. **Don't put app codes or links on public reels until Play production is live.** | code / owner |
| F25 | The feature graphic uses demo-series posters that release builds never show | Quality | Rebuild it from posters of series that are live in the catalog, or use variant A. | owner |
| F26 | Tablets and foldables on Android 16 ignore the portrait lock (targetSdk 36) | Play large-screen quality | Test Home, Player, Shorts and the unlock sheet in landscape on a tablet emulator. For v1, either add `PROPERTY_COMPAT_ALLOW_RESTRICTED_RESIZABILITY` or exclude tablets in the device catalog. | code / owner |

### Legal and regional (mostly 2027)

| ID | What | Why (rule) | Exact fix | Who |
|---|---|---|---|---|
| L1 | US states (Utah from May 2026, Louisiana from Jul 2026) require store age signals. Android has no Play Age Signals and iOS has no Declared Age Range | State App Store Accountability Acts; https://developer.apple.com/support/age-assurance | Either leave the US out for v1, or add Declared Age Range (iOS) and Play Age Signals (Android) and block unverified minors in covered states. Get a legal check. | owner / code |
| L2 | India IT Rules 2021 Part III: Kahani is probably a "publisher of online curated content" | IT Rules 2021 Rules 11, 18, 19 and the Appendix Code of Ethics | Within 30 days of launch, send MIB the Rule 18 publisher information. Publish a monthly grievance count on `/support`, even when it is zero. Add a per-series rating (U/UA7/UA13/UA16) with descriptors, shown on the series page and briefly at the start of each part. Get a lawyer's view. | owner / code |
| L3 | Mythology and Devotional sit next to Horror, and Hermes agents with `review.write` can publish with no human review | BNS s.298/299; IT Rules Code of Ethics; Apple 1.1.1 | Give `review.write` to human editors only. Add a short pre-publish checklist for religious content (no horror framing of deities, no mockery, sources for "untold" claims). | owner |
| L4 | No policy on labelling AI-generated or dramatised content | IT Rules 2026 amendment on synthetic content; Play Deceptive Behavior | Decide a policy. Add a "Dramatisation" or "AI-generated visuals" field shown in the player. Ban synthetic depictions of real living people in Facts and History. | owner / code |
| L5 | DPDP rights: guests need an identifier (Rule 14). Notice and age gate (Rules 3 and 10) from about 13 May 2027 | DPDP Rules 2025 https://dpdpa.com/DPDP_Rules_2025_English_only.pdf | A2 (Kahani ID) covers Rule 14. Before May 2027, add a standalone itemised notice, a neutral birth-year screen and an unticked analytics choice. | code |
| L6 | Google Play trader status for the personal account; ad income counts as trading | https://support.google.com/googleplay/android-developer/answer/17594752 | Decide before **1 Feb 2027**. Options: declare as a trader with a business address and phone; move to an organisation account; or leave out EEA and UK and declare non-trader. Never declare non-trader while distributing in the EEA or UK. Confirm `com.kahani.kahani` shows "Registered". | owner |

---

## 3. Owner console answers (consistent with the code as of today)

Source: `docs/store/forms.md`, corrected where this audit found problems. Corrections are marked ⚠.

### 3.1 Values to type everywhere (one canonical set)

| Field | Value |
|---|---|
| App name | Kahani – Short Video Stories |
| Support e-mail | hello@tracksync.dev (check it actually receives mail) |
| Support URL (Apple) | https://kahani.tracksync.tech/support |
| Marketing URL (Apple) ⚠ required for AdMob | https://kahani.tracksync.tech |
| Website (Play contact details) ⚠ required for AdMob | https://kahani.tracksync.tech |
| Privacy policy URL (both) | https://kahani.tracksync.tech/privacy |
| Terms / EULA link (Apple description) | https://kahani.tracksync.tech/terms |
| Delete account URL (Play) | https://kahani.tracksync.tech/delete-account |
| Category | Entertainment (both) |
| Copyright (Apple) ⚠ | `2026 Jay Sohagiya` with **no ©**. Apple adds the symbol, so pasting it gives "© © 2026 Jay Sohagiya". |

### 3.2 Google Play Console (Android v1, no Premium)

**Data safety: overview**
- Collects or shares required data: **Yes**.
- Encrypted in transit: **Yes**.
- Account creation: **OAuth (Google sign-in)**, optional. Every install also gets an automatic anonymous account.
- Delete account URL: https://kahani.tracksync.tech/delete-account
- Users can request deletion of some data without deleting the account: **Yes, by e-mail.** ⚠ This is only practical for guests once A2's Kahani ID ships. Until then it is accurate only for signed-in users.
- Independent security review: **No**. Families: **Not applicable**.

**Data safety: data types**

| Data type | Collected | Shared | Purposes | Required? |
|---|---|---|---|---|
| Approximate location | Yes | Yes | Advertising; Analytics; Fraud prevention | Required (AdMob, from IP) |
| Precise location | No | | | |
| Name | Yes | No | App functionality; Account management | Optional (Google sign-in) |
| Email address | Yes | No | App functionality; Account management | Optional |
| User IDs | Yes | No | App functionality; Analytics; Account management; Fraud prevention | Required |
| Phone number | No | | | (`PHONE_LOGIN=false`; confirm in prod.json) |
| Purchase history | **No** (Android v1) | | | |
| App interactions | Yes | Yes | Analytics; App functionality; Advertising; Fraud prevention | Required |
| In-app search history | **No** (⚠ ignore README "Yes") | | | |
| Other user-generated content | No | | | |
| Other actions (My List, likes) | Yes | No | App functionality | Optional |
| Crash logs | Yes | **Yes** (⚠ ignore README "No"; AdMob) | Analytics; App functionality; Advertising; Fraud prevention | Required |
| Diagnostics | Yes | Yes | Analytics; App functionality; Advertising; Fraud prevention | Required |
| Device or other IDs | Yes | Yes | Advertising; Analytics; Fraud prevention | Required |
| Photos, videos, audio, files, contacts, calendar, messages, health, web browsing, installed apps | No | | | |

Before saving, compare against Google's "Google Mobile Ads SDK: Data disclosure for Google Play's Data safety section" page and add any type it lists that is missing here.

**Ads and advertising ID**
- Contains ads: **Yes**.
- Uses advertising ID: **Yes**. Purposes: Advertising or marketing; Analytics; Fraud prevention, security and compliance. Keep `AD_ID` in the manifest.

**Target audience and content**
- Age groups: **18 and over only**.
- Could the listing unintentionally appeal to children: **No**.
- Don't claim age verification anywhere (the gate is a continue-to-accept notice).

**Content rating (IARC)**

| Question | Answer |
|---|---|
| Category | Non-game "all other app types" (not "commercial streaming store") |
| Violence | Yes, non-graphic (mythological battles and deaths) |
| Fear / horror | **Yes, frightening** |
| Sexuality / nudity | No |
| Language | No (check your videos) |
| Drugs, alcohol, tobacco | No |
| Gambling | No (if asked about *depictions*: Yes, story reference only) |
| Users interact or exchange content | No |
| Shares location | No |
| Digital purchases | **No** (Android v1) |
| Unrestricted web | No |
| Ads | Yes |

Expected result: about Teen / PEGI 12–16. Don't soften the answers.

**App access**
- **All functionality is available without restrictions.** If Play asks for instructions, use:
  ```text
  No login is needed. Kahani creates a guest account automatically on first launch. Signing in with Google (Profile tab > Sign in) is optional and only syncs My List, likes and watch progress.

  Locked parts: open the series [REVIEW_SERIES] from Home. Parts 1-2 are free. Tapping Part 3 opens the unlock sheet; tap "Watch one ad" to unlock the next 3 parts for free.

  Kahani is a new app and AdMob may limit ad serving while it reviews it, so a rewarded ad may sometimes not load ("Retry"). Parts 1-2 still play without an ad.

  Instagram code: on Home, tap "Came from Instagram?" or type a code into Search. Example code: [APP_CODE].

  Screen recording blacks out or blurs the video to protect our original content; this is intentional.

  There are no purchases in this version.
  ```

**Other declarations**
- News app: **No** (and remove or rename the News genre, F17).
- Government: No. Financial features: none. Health: No. COVID: No.

**Countries** ⚠
- Choose deliberately. Suggested: **India**, plus the diaspora markets you have checked.
- Leave out China mainland.
- Leave out the US until L1 is decided.
- If you include the EEA or UK, see L6 (trader status).

**Before the first upload**
- Pre-launch report **off** (M4).
- Check account verification (G2).
- Testers group of 15–20 people.

### 3.3 App Store Connect (iPhone v1, with Premium)

**App Privacy**
- **Data Used to Track You: none.** Keep `ASK_IOS_TRACKING` unset.

| Data type | Purposes | Linked | Tracking |
|---|---|---|---|
| Email address | App Functionality | Yes | No |
| Name | App Functionality | Yes | No |
| User ID | App Functionality; Analytics | Yes | No |
| Device ID | App Functionality; Analytics; Third-Party Advertising | **Yes** (⚠ ignore README "No") | No |
| Purchase history | App Functionality; Analytics | Yes | No |
| Coarse location | Third-Party Advertising; Analytics | No | No |
| Product interaction | Third-Party Advertising; Analytics; App Functionality | Yes | No |
| Advertising data | Third-Party Advertising; Analytics | Yes | No |
| Crash data | App Functionality; Analytics; Third-Party Advertising | Yes | No |
| Performance data | Third-Party Advertising; Analytics | No | No |
| Other diagnostic data | App Functionality; Analytics; Third-Party Advertising | Yes | No |
| Search history, browsing, contacts, user content, photos/videos, audio, health, sensitive, phone, precise location, financial info | Not collected | | |

Before saving, run Xcode › Archive › Generate Privacy Report and make sure the label covers everything it lists.

**Age rating**
- Parental controls: No. Age assurance: No. Unrestricted web: No. UGC: No. Messaging: No. Advertising: **Yes**.
- Cartoon/fantasy violence: Infrequent/Mild. Realistic violence: Infrequent/Mild. Prolonged graphic violence: None.
- Horror/fear: **Frequent/Intense**.
- Mature/suggestive themes: Infrequent/Mild.
- Profanity, sexual content, drugs, medical, gambling, contests, loot boxes: None.
- Then set the **age rating override to 18+**. Note that Apple blocks 18+ downloads in Australia, Brazil and Singapore for users who haven't verified their age. That's expected.

**Export compliance**
- `ITSAppUsesNonExemptEncryption=false` is already in Info.plist, so the per-build question won't appear. If asked: uses encryption **Yes**, exempt **Yes**.
- The one custom piece, `OfflineKeyVault`, only protects copyrighted video keys, which falls under the content-protection exclusion. No French declaration needed.
- Optional: fix the Info.plist:9 comment so it mentions this piece.

**Content rights**
- "Contains, shows or accesses third-party content?" **No.** All videos are your own; keep the F22 licence letter ready.

**Pricing and availability**
- Free with in-app purchases.
- Countries chosen deliberately, as in 3.2.
- ⚠ **Untick "Make available on Mac (Apple silicon)" and "Apple Vision Pro"** for v1. Neither has been tested: portrait lock, the capture blur and the local HLS server all behave differently there.

**EU Digital Services Act trader status** (asked at submission, required)
- Either (a) leave out all 27 EU storefronts and declare non-trader, or (b) declare trader with a P.O. Box or business address and phone.
- Don't declare non-trader while selling in the EU. If you declare trader with a personal address, Jay's home address and phone become public.

**Sign-in for review**
- "Sign-in required: No." Make sure the Apple provider is on in Supabase.

**In-app purchases**
- Group "Kahani Premium", Monthly and Yearly, 7-day trial. Submit them **with** the 1.0 build.
- Description: "Every released part unlocked, no ads, exclusive series, unlimited offline downloads."
- Review screenshot: the Premium screen.
- Review note: "Home > Premium pill (or Profile > Premium card) > choose plan > subscribe. Restore purchases is on the same screen."
- Before submitting, A1 must be done (sandbox on, permanently).

**App Review notes** ⚠ (corrected; fill the two brackets)
```text
Sign-in is optional. Kahani gives each install an anonymous guest ID automatically on first launch (no sign-up, no name, e-mail or phone), so every feature can be reviewed without logging in. Optional sign-in (Profile tab > Sign in) offers Sign in with Apple and Google; it only syncs My List, likes and watch progress.

Unlocking a locked part with an ad: open the series [REVIEW_SERIES] from Home. Parts 1-2 are free. Tap Part 3: the unlock sheet opens. Tap "Watch one ad" to unlock the next 3 parts for free.

Kahani is a new app and AdMob may limit ad serving while it reviews it, so a rewarded ad may sometimes not load ("Retry"). Parts 1-2 still play without an unlock; Premium also unlocks every part without ads.

Premium (auto-renewable subscription, group "Kahani Premium", Monthly and Yearly with a 7-day free trial): tap the "Premium" pill at the top of Home, or Profile > Premium card, or "Get Premium" in the unlock sheet. "Restore purchases" is on the Premium screen below the plan cards. Premium removes ads, unlocks every released part and the exclusive series, and allows unlimited offline downloads.

Instagram code: Kahani continues stories whose Part 1 is posted on our own Instagram pages (@katha.untold, @ansuni.kathayein). On Home tap "Came from Instagram?" or type a code into Search. Try the code [APP_CODE]. Share links open a page with an "Open in Kahani" button. All videos, scripts and music are our own or licensed to us; we can provide written authorization on request.

Clipboard: on the very first launch only, iOS may show "Allow Paste". Kahani checks the clipboard on the device for a Kahani story link copied before installing, so it can open that part. Nothing from the clipboard is sent anywhere.

Screen recording / AirPlay mirroring: while the screen is recorded or mirrored, the story video is blurred with a message to protect our original content. This is intentional; please review playback without screen recording.

Account deletion: signed-in users: Profile tab > Delete account (bottom of the page) > Delete account; Sign in with Apple tokens are revoked. Guests: Profile tab > Delete my data, which erases the guest ID and its data on our servers.

Reporting ads: Profile > Report an ad (e-mails hello@tracksync.dev), or the AdChoices "Report this ad" option on every ad.

Kahani is for users 18+. Ads use Google AdMob without App Tracking Transparency; the app never requests tracking permission.

Contact: hello@tracksync.dev
```
Keep the "Delete my data" and "Report an ad" sentences only if A2 and F1 ship in this build. Otherwise remove them, and A2 remains an open rejection risk.

---

## 4. Checked and already compliant

- **Android Premium gating.** No RevenueCat Android key. `PremiumService.available=false` hides the Home pill, unlock-sheet Premium, ad break, Profile card and login benefit. Exclusive series are hidden. BILLING is removed with `tools:node="remove"`, and `build_release.sh` enforces the pairing. This matches Data safety "Purchase history: No" and IARC "Digital purchases: No".
- **Android build.** The current release APK has targetSdk 36 and minSdk 24, passes the 16 KB `zipalign -P 16` check, and declares only non-restricted permissions (no restricted-permission forms needed). AD_ID is present, matching the "Yes" answer. ⚠ Re-check 16 KB alignment and the merged manifest on the final **AAB**; none has been built yet.
- **Release guards.** The demo feed is refused in release (`ALLOW_DEMO_FEED`), test ad units are refused in release, the debug banner is off, the QA gallery is compiled out, and `flutter analyze` and `flutter test` pass. `app/config/prod.json` has the correct live URLs, support e-mail and share host.
- **Legal pages live.** `/privacy`, `/terms`, `/delete-account` and `/support` all return 200, name the developer and give hello@tracksync.dev. The in-app Terms and Privacy links match the console URLs.
- **Sign in with Apple.** Present and required (Guideline 4.8), with entitlement, nonce and iOS-only button. Signed-in account deletion exists in the app, is subscription-aware and revokes Apple tokens once the secrets are set.
- **Tracking.** No ATT prompt, ATT code compiled out, IDFA all zeros. Google's own SDK privacy manifest marks only the IDFA as tracking, so "Data Used to Track You: none" is correct. UMP consent gates ad requests. SKAdNetwork IDs are not tracking.
- **Rewarded-ad user ID to Google (SSV).** This is service-provider use, so "User IDs shared: No" is defensible on Play.
- **Encryption and export.** All traffic is HTTPS (ATS allows only localhost for offline playback). The exemption claim is correct.
- **Paywall disclosures (3.1.2).** Price per period, trial and billing note, auto-renew text, Restore, and Terms and Privacy links are all present.
- **Ad placement.** Interstitials come only between episodes, every 3 or more completed parts and at least 3 minutes apart, never mid-story or on launch or exit, and never for Premium. The ad-break fallback has a 5 s skip (Play bans only ads that can't be closed after 15 s). Shorts pre-building the next ad page doesn't create fake impressions, since AdMob counts on first visible pixel.
- **Rating answers.** The IARC and Apple answers are honest and on the strict side (horror frightening or intense), and Apple gets the 18+ override.
- **Play store text.** `docs/store/play-listing.md` has no Premium, ad-free or exclusive wording, uses Instagram only as descriptive text, and forbids the Instagram logo.
- **Hermes agent API.** It is operator-only, scoped, and returns no personal data by default. Not a store issue.
- **Content safety.** The current posters and screenshots show respectful, abstract devotional art with no deity gore. Religious content rules exist in `VIDEO_BOT_BRIEF.md`, and uploads land as `pending_review` (but see L3 about agent approval rights).

---

### Suggested order for the next 48 hours

1. **Owner:**
   - A1 step 1 (sandbox on), A4 (Supabase Pro, Apple provider, AdMob ids and SSV), M2 and M3 (app-ads.txt, website fields).
   - G2 (account verification, testers), M4 (pre-launch report off).
   - Rename the screenshot folder (B1 step 1).
2. **Code, once the other two agents finish:**
   - A2 (guest deletion and Kahani ID), A3 (page.ts open button, then Universal Links), M1 (robots.txt), G1 (premium gate).
   - F1 (report ad), F7 and F18 (legal wording), F14 (paywall strings).
   - B3 doc cleanup.
3. **Owner:**
   - Capture new screenshots from the release build (B1).
   - Paste the corrected notes and answers from section 3, choose countries and trader status, untick Mac and Vision Pro.
   - On TestFlight: make one sandbox purchase and play an exclusive part. Delete one Apple test account and confirm it says `apple: "revoked"`.
