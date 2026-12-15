# Setting up Kahani in AdMob for a later release

**Manan Sonpal · 15 December 2026 · Future update guide for India**

**Skip this for the free launch.** Neither mobile platform requires an AdMob or RevenueCat account now. The free release check rejects advertising and purchase settings. Only follow the technical steps after preparing a [separate monetized update](later/README.md) and deciding which formats and territories to support.

This guide describes the earlier plan for two store apps, one proposed advertising account and ten identifiers. You can choose fewer formats for the update. It assumes Manan owns the app personally and plans to keep the advertising rights. If a company owns those rights or receives the money, follow the company instructions instead. The publisher agreements and accounts have not been inspected.

## 1. Decide who signs and who gets paid

**Recommended if you are starting from scratch.** Publish from developer accounts held by you or the legal entity that owns Kahani. Give Het and Jay the roles they need. This keeps control of updates and proceeds with the owner. If they have already created store records, do the inventory below before changing anything.

| Decision | What to do |
|---|---|
| You personally operate Kahani, control the ad placements and receive the ad income | Use your eligible individual AdMob account under your legal banking name. |
| A registered entity owns the advertising business and receives the ad income | Use its organization profile, legal name and verified business details. Get the authorized representative to complete registration. |
| An agreement gives someone else the right to sell the ad space, or the arrangement is unclear | Resolve this before accepting AdMob's terms. Ask [AdMob support](https://support.google.com/admob/gethelp) to confirm the proposed account structure if the publisher relationship remains uncertain. |
| Het and Jay will continue distributing Kahani | Make their roles genuine and documented. Neither should lend you a login or act only as a name on a form. |

Google requires a [direct publisher relationship](https://support.google.com/admob/answer/2753860?hl=en) and [verification of monetization authorization](https://support.google.com/admob/answer/14538460?hl=en). Owning source code alone cannot establish who controls the ad inventory. Google's cited guidance does not guarantee acceptance of three different names. A seller file does not replace a distribution agreement.

### Before creating new store records

1. Have Het check **Play Console → All apps → Kahani**. Record the package name, track, uploaded builds, app signing status and production access. Check whether the package has already been registered. The code uses `tech.tracksync.kahani`.
2. Have Jay check **App Store Connect → Apps → Kahani** and the team's **Certificates, Identifiers & Profiles**. Record the seller, bundle ID, numeric Apple ID, TestFlight uploads, release status and subscriptions. The configured bundle ID is also `tech.tracksync.kahani`. The numeric Apple ID is a separate value.
3. If you will publish directly and the identifiers are available, enroll with your own verified details in [Play Console](https://play.google.com/console/signup) and the [Apple Developer Program](https://developer.apple.com/help/account/membership/program-enrollment/). In India, Apple directs applicants to the Apple Developer app. Open **Account → Sign In → Enroll Now**. Choose the legal account type you qualify for. Individual Apple enrollment displays your legal name as seller. Check [Play's testing rules](https://support.google.com/googleplay/android-developer/answer/14151465?hl=en) for new personal accounts. Eligible accounts need at least 12 continuously opted-in closed testers for 14 days before applying for production access.
4. If the identifiers are already tied to another team, preserve the existing records, keys and certificates. Check [Google’s app transfer process](https://support.google.com/googleplay/android-developer/answer/6230247?hl=en). [Apple’s standard app transfer](https://developer.apple.com/help/app-store-connect/transfer-an-app/app-transfer-criteria/) requires at least one version released on the App Store. A TestFlight upload alone is insufficient. For an unreleased record, ask Apple Developer Support about the existing identifier before creating a replacement. Do not rush a release just to enable a transfer.
5. If the accounts stay with Het and Jay, use **Play Console → Users and permissions** and **App Store Connect → Users and Access** to invite named users with only the necessary app permissions. An invitation does not change the seller or confer ownership. Apple individual memberships have [access limits](https://developer.apple.com/help/app-store-connect/manage-your-team/add-and-edit-users/).
6. Document who licenses the app, logo, video, audio and artwork, who can distribute it on each platform, which territories and term are covered, who controls advertising, who receives subscriptions, who handles refunds, taxes, support and personal data, and what happens on termination. Keep signed evidence for [Apple review](https://developer.apple.com/help/app-review/before-submitting-for-review/complete-review) and [Google Play](https://support.google.com/googleplay/android-developer/answer/9888072?hl=en). [Play also requires accurate ownership representations](https://support.google.com/googleplay/android-developer/answer/9888374/).
7. Review the public [Privacy Policy](https://kahani.tracksync.tech/privacy) and [Terms](https://kahani.tracksync.tech/terms) before launch. Confirm who publishes the app, who operates the service, who controls personal data and which parties sell the inventory. Confirm the final wording and obtain approval before any public change.

**iPhone Premium is separate.** Apple pays through the selling team's agreements, tax and banking configuration. If Jay's account remains the seller, check those settings with Jay and document how proceeds are handled. AdMob registration and RevenueCat entitlement settings do not redirect [Apple's payments](https://developer.apple.com/help/app-store-connect/getting-paid/overview-of-receiving-payments/).

## 2. Open the correct AdMob account

- [ ] Check eligibility. Google requires the [participating adult to be at least 18](https://support.google.com/admob/answer/2785008). This concerns the account holder. Kahani's intended viewing audience remains 13 and over.
- [ ] Check for an existing AdMob account first. If you already use AdSense, including through YouTube, start with the Google account linked to that publisher profile. Follow the existing account flow. [Duplicate AdMob accounts are prohibited](https://support.google.com/admob/answer/7356424?hl=en).
- [ ] Secure that account with two-step verification and recovery options you control. Keep passwords, codes and identity documents private.
- [ ] Open [admob.google.com](https://admob.google.com/). Check the email at the top right. Choose **Get started** or **Sign up**, then select the optional email preference.
- [ ] Select **India** only if that accurately represents your residence or relevant payments profile. The signup country cannot be changed later. Review the applicable terms yourself and click **Start using AdMob** if you agree. Complete SMS or voice verification if prompted. See [Google's signup flow](https://support.google.com/admob/answer/7356219?hl=en).
- [ ] Open **Settings → Account**. Record your publisher ID, which starts with `pub-`. Check the displayed time zone and currency. Existing publisher settings can determine these values. Do not assume INR will be available. See [account settings](https://support.google.com/admob/answer/7034161?hl=en) and [publisher ID](https://support.google.com/admob/answer/2784578?hl=en).

## 3. Complete payments privately

1. Select **Payments → Set up payments**, or **Manage settings** if a profile exists. Check the selected profile before submitting it.
2. For an **Individual** account, use Manan Sonpal only if that is exactly how your bank records your full legal name. Include any middle name shown there. For an **Organization**, use the registered entity name matching its tax records. Google says the [account type cannot be changed](https://support.google.com/admob/answer/12835021?hl=en) and [account ownership cannot be transferred](https://support.google.com/admob/answer/2772306?hl=en).
3. Enter a complete postal address where you can reliably receive mail, including city, state and postal code. Submit the profile. Respond to Google’s identity and address checks when requested.
4. Follow the tax questionnaire in Payments. Answer for the actual payee, residence and tax status. Do not select a tax form or treaty rate just because the app launches in India. If uncertain, ask an Indian chartered accountant before signing.
5. When eligible, select the payment method Google offers and enter the payee's bank details directly in Google. Some options appear only after earnings reach a [payment threshold](https://support.google.com/admob/answer/2772208). Follow the [payment verification steps](https://support.google.com/admob/answer/3001017?hl=en), including the mailed PIN if requested.
6. If Het or Jay needs dashboard access, use **Settings → Users → Add user**, choose the appropriate role and restrict access to Kahani where possible. Invitations are optional. [Google's invitation procedure](https://support.google.com/admob/answer/10838527?hl=en) explains account eligibility and permissions.

## 4. Create the two Kahani apps

First check **Apps → All apps** for existing entries. Reuse a correct entry. Create a separate platform entry only if missing.

1. Click **Apps → Add app → Android**.
2. If the public listing is not available, answer **No** to the supported-store listing question. Enter **Kahani** and select **Add**. A private test release alone does not give AdMob a public listing.
3. If it is already public, select **Yes** instead, paste the exact Play listing URL and confirm the name, developer and package before adding it. Ignore similarly named apps.
4. Repeat for **iOS** in the same AdMob account. If already public, use the App Store link and the numeric Apple ID.
5. In **Apps → All apps**, copy the **App ID** for each row. They must be different. Label them Android and iOS immediately.
6. Do not add Google Analytics just for this setup. Google says its earlier [user metrics toggle is deprecated](https://support.google.com/admob/answer/9263723?hl=en). Review any optional analytics integration against Kahani's consent design before enabling it.

[App setup instructions](https://support.google.com/admob/answer/9989980?hl=en) · [Find app and ad unit IDs](https://support.google.com/admob/answer/7356431?hl=en)

## 5. Create four standard ad units per platform

Open **Apps → Kahani (Android) → Ad units → Add ad unit**. Pick one format, enter its name, create it and copy the ad unit ID. Repeat for all four, then switch to the iOS entry and repeat. The names below are suggestions. The ID and format determine how the app uses each one.

| Format | Android name | iOS name | Purpose |
|---|---|---|---|
| Rewarded | `kahani_android_rewarded` | `kahani_ios_rewarded` | Optional episode unlock |
| Interstitial | `kahani_android_interstitial` | `kahani_ios_interstitial` | Between completed episodes |
| Native / Native advanced | `kahani_android_native` | `kahani_ios_native` | In-feed and next-up placement |
| Banner | `kahani_android_banner` | `kahani_ios_banner` | Banner placement |

- Choose standard units. Leave [partner bidding](https://support.google.com/admob/answer/12374122) off for this direct integration. Use **Rewarded** for unlocks. **Rewarded interstitial** and **App open** are different formats and are unused here.
- For the [rewarded unit](https://support.google.com/admob/answer/7311747?hl=en), enter amount **1** and item **unlock**. One unlock covers the selected ad-locked episode and up to two more eligible parts in the same series. The app and server determine the actual count. The reward must be clear before opting in. Never offer money or require clicking an ad. See [rewarded inventory rules](https://support.google.com/admob/answer/7313578?hl=en).
- Record **eight distinct IDs** under their platform and format. If the same name appears twice, use the platform icon and the app ID to identify the correct entry. Keep using [Google sample units](https://developers.google.com/admob/flutter/test-ads) for development.

## 6. Connect rewarded ads to episode unlocks

**Engineering and account holder together.** Create both rewarded units first. Use the callback configured for this project, after confirming the intended production project is still the same.

```text
https://tewhdppsxegceqlamoqt.supabase.co/functions/v1/admob-ssv
```

1. The engineer sets `ADMOB_AD_UNIT_IDS` in the intended backend to the two rewarded unit numbers after the slash, separated by a comma. Confirm `ADMOB_SSV_REQUIRED=true` and `AD_UNLOCK_EPISODES=3` match the intended behavior. Do not send a backend key or the full environment file.
2. For Android, open **Apps → Kahani → Ad units → the rewarded unit → Advanced settings → Server-side verification → Set up and verify callback URL**.
3. Paste the URL above with no extra parameters. Leave the optional User ID and custom data test fields empty for the basic check. Choose **Verify URL**, then save. Repeat on iOS. Follow [Google's verification instructions](https://support.google.com/admob/answer/9603226).
4. For an actual integration test, use an authorized test device, a disposable test viewer and a real eligible test episode. Confirm that closing early gives no reward, watching successfully grants exactly the expected parts, duplicate delivery gives no extra unlock, and another account does not inherit the reward. Test a slow callback and no available ad.
5. A green URL check alone is insufficient. The [server handler](../../../backend/supabase/functions/admob-ssv/handler.ts) can acknowledge a request without granting anything. The previous implementation in the [restoration patch](later/restore-monetization.patch) sent a pseudonymous viewer ID and an episode reference for verification. Check this disclosure and the signed result end to end. No launch videos are currently available for that test.

## 7. Set ad suitability and privacy

- [ ] In **both** app entries open **Blocking controls → Manage Ad content rating**. The earlier paid build requested teen treatment, non-personalised ads and a maximum rating of **T**. For a more conservative initial cap, use **PG** in both dashboards and set `ADMOB_MAX_AD_RATING` to `PG` in the build too. [The SDK value takes priority over the dashboard](https://support.google.com/admob/answer/7562142?hl=en). Do not describe PG as active until the build changes and is retested.
- [ ] Review sensitive categories including gambling, dating, sexual references and alcohol. Confirm local suitability for viewers aged 13–17 and test the in-app ad reporting option.
- [ ] Assess [Play Families rules](https://support.google.com/googleplay/android-developer/answer/9893335?hl=en) for the actual countries and audience. Google distinguishes [teen and child ad treatment](https://support.google.com/admob/answer/6219315?hl=en). A PG cap alone does not resolve child treatment, consent or tracking obligations. See the [India and teen review](verification-2026-12-15.md#teen-access-in-india).
- [ ] Check **Privacy & messaging** for where users will actually be served ads. Use the live [privacy URL](https://kahani.tracksync.tech/privacy). Configure applicable messages and choices before serving ads in those regions. Confirm [UMP eligibility](https://developers.google.com/admob/flutter/privacy) before requests and again after choices change. Keep tracking off for this release and verify SDK behavior against [Apple's tracking rules](https://developer.apple.com/app-store/user-privacy-and-data-use/).
- [ ] Never click live ads, ask testers to generate revenue or use a live ad to see whether payment works. Use [registered test devices](https://support.google.com/admob/answer/9691433?hl=en) when testing your own units. Confirm the device is in test mode before interacting.

## 8. Verify the developer website and link the stores

**Before launch**

1. Open **Apps → app-ads.txt → How to set up app-ads.txt**. Some layouts place this tab under **All apps**. Copy Google's full personalized seller line. Confirm the publisher ID is yours and that the relationship correctly describes the account. Do not invent a seller number or change the relationship to work around a failed verification.
2. The engineer publishes the approved line as plain text at [kahani.tracksync.tech/app-ads.txt](https://kahani.tracksync.tech/app-ads.txt). It returned HTTP **404** on 15 December. The [existing service](../../../backend/cloudflare-links/README.md) uses `APP_ADS_TXT`. Preserve the existing shared-link code, four legal pages and other settings. This needs a separate approved production change.
3. Confirm HTTP **200**, the exact seller text and unrestricted crawler access. Use the developer website **https://kahani.tracksync.tech** in both listings. In Play Console, use the app’s store listing contact website. In App Store Connect, use **Marketing URL** in the iOS version details. Keep **Support URL** as [the support page](https://kahani.tracksync.tech/support). The website field should point to the site, without the filename. See [Google's website instructions](https://support.google.com/admob/answer/9363762?hl=en).

**When the listings become public**

4. Open the existing AdMob platform entry → **App settings → App stores → Add store**. Paste the exact listing URL and verify the package or numeric Apple ID. Repeat for the other platform. [Store linking instructions](https://support.google.com/admob/answer/10037806?hl=en).
5. For each entry, open **App settings → Verify app → Check for updates** when prompted. If verification fails, compare the public developer website, file content, publisher ID, crawl status and selected store record. Allow for propagation.
6. Check **Apps → All apps** for [app readiness](https://support.google.com/admob/answer/10564477?hl=en) and check **Policy center**. AdMob verification and review are separate from Apple and Google Play approval. Full inventory can be unavailable while pending. Test the free playback path and no-ad behavior before store review.

## 9. What to give the engineer

Copy this list into a private project handoff and fill in only the app identifiers and public seller record. The ten settings are the two app IDs and eight unit IDs. The publisher ID and seller line are additional verification details.

```text
Publisher ID                     pub-…
Exact app-ads.txt line           [paste Google's full line]

Android App ID                   ca-app-pub-…~…
ADMOB_REWARDED_ANDROID           ca-app-pub-…/…
ADMOB_INTERSTITIAL_ANDROID       ca-app-pub-…/…
ADMOB_NATIVE_ANDROID             ca-app-pub-…/…
ADMOB_BANNER_ANDROID             ca-app-pub-…/…

iOS App ID                       ca-app-pub-…~…
ADMOB_REWARDED_IOS               ca-app-pub-…/…
ADMOB_INTERSTITIAL_IOS           ca-app-pub-…/…
ADMOB_NATIVE_IOS                 ca-app-pub-…/…
ADMOB_BANNER_IOS                 ca-app-pub-…/…
```

Never include passwords, verification codes, account recovery information, bank details, PAN, Aadhaar scans, tax forms, keystores, signing passwords, private API keys or screenshots of payments pages.

### Engineering checks

| Item | Destination |
|---|---|
| Android App ID containing `~` | Android Gradle properties after restoring the ads integration, `ADMOB_APP_ID` |
| iOS App ID containing `~` | `app/ios/Flutter/AdMob.xcconfig` after restoring the iPhone integration, `ADMOB_APP_ID` |
| Eight ad unit IDs containing `/` | Private `app/config/prod.json` for the later release, using the eight names above |
| Rewarded unit suffixes only | Backend `ADMOB_AD_UNIT_IDS`, as described in [the configuration example](../../../backend/supabase/functions/.env.example) |
| Public seller line | `APP_ADS_TXT` on the shared-link service |

Check each ID belongs to the intended platform, publisher and format. Only in a separately prepared paid branch with its own release checks, run `bash app/scripts/build_release.sh --check` from the repository root. This validates configuration without publishing. It cannot authenticate the ad account or certify delivery. The earlier configuration check had three issues in addition to the ten ad identifiers — Google web sign-in, the RevenueCat iOS public SDK key and Android upload signing. Apple signing, iPhone Google sign-in, content, privacy and review access also need checks. See the [remaining checklist](owner-checklist.md).
