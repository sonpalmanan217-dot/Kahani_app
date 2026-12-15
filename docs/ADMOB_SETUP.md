# AdMob setup for Kahani (step by step)

> **Free launch update, 15 December 2026.** The advertising, subscriptions, paid content and related store steps below describe the previous plan. Do not configure them for this version. The linked checklist supersedes conflicting setup and submission advice. See the [current release checklist](store/independent-audit/owner-checklist.md) and follow it for this release.

Ads are Kahani's only income on Android v1, so set this up on the Google account that should
**receive the ad money** (AdMob pays the account owner). About 45 minutes.

Safe to send Claude: App IDs (`ca-app-pub-…~…`), ad unit IDs (`ca-app-pub-…/…`), your publisher ID
(`pub-…`). Never send: Google passwords, bank details.

---

## 1. Create the AdMob account (10 min)
1. Open **https://admob.google.com** → **Get started** with the chosen Google account.
2. Country **India**, time zone **(GMT+05:30) India Standard Time**, currency **INR**.
3. Accept the terms → **Create AdMob account**.
4. **Payments** (left menu): add the payee name and address exactly as on the bank account / PAN.
5. **Payments → Manage settings → Tax info**: fill **W-8BEN** (individual, India, PAN as foreign TIN).
   Bank account can be added now or once earnings reach the verification threshold (AdMob asks then).
6. Note your **publisher ID** (Settings → Account information, `pub-XXXXXXXXXXXXXXXX`).

## 2. Add the two apps (5 min)
**Apps → Add app** — do it twice:

| | Android | iPhone |
|---|---|---|
| Platform | Android | iOS |
| "Is the app listed on a supported app store?" | **No** (not published yet) | **No** |
| App name | Kahani | Kahani |
| User metrics | leave on | leave on |

Copy each **App ID** (`ca-app-pub-XXXXXXXXXXXXXXXX~YYYYYYYYYY`) → send both to Claude.
(When the apps go live you'll "link" each to its store listing: Apps → App settings → Add store.)

## 3. Create 4 ad units per app = 8 (10 min)
For **each** app: **Ad units → Add ad unit**:

| Format | Name | Settings |
|---|---|---|
| **Rewarded** | `kahani-rewarded` | Reward amount **1**, item **"unlock"**. **Server-side verification: ON** → callback URL below |
| **Interstitial** | `kahani-interstitial` | defaults (image + video allowed) |
| **Native advanced** | `kahani-native` | defaults |
| **Banner** | `kahani-banner` | defaults |

**Server-side verification (SSV) callback URL** (both rewarded units):
```
https://tewhdppsxegceqlamoqt.supabase.co/functions/v1/admob-ssv
```
(AdMob → the rewarded unit → Advanced settings → Server-side verification → paste → Verify URL.)

Send Claude all **8 ad unit IDs** (`ca-app-pub-…/…`). Claude puts them in the app's release
settings and the numeric IDs of the two rewarded units into the server (`ADMOB_AD_UNIT_IDS`).

## 4. Privacy & messaging (10 min) — required for Europe/UK users
**Privacy & messaging** (left menu):
1. **European regulations (GDPR) → Create message** → select **both apps** → language English →
   options: **Consent** + **"Do not consent"** button **ON** → privacy policy URL
   `https://kahani.tracksync.tech/privacy` → **Publish**.
2. **US state regulations → Create message** (optional, recommended) → both apps → Publish.
3. **Do NOT create the "IDFA explainer" message** (Kahani never shows Apple's tracking prompt).

## 5. Brand safety (5 min)
Set **Blocking controls → Content ratings** to **T (Teen)** or stricter for both apps. Review sensitive categories, especially dating and gambling. If the final rating or local rules require a stricter cap, set the same or a stricter cap in app configuration.

Kahani requests [teen treatment](https://support.google.com/admob/answer/6219315?hl=en) and non-personalised ads for every banner, interstitial, rewarded and native ad. It does so for all viewers, including adults on shared devices. The app does not collect a birthday. Check consent, inventory and SDK participation for the audience in each country. Review [Play Families requirements](https://support.google.com/googleplay/android-developer/answer/9893335?hl=en) where applicable. Confirm the final build and SDK data transfers in both stores' disclosures, including device identifiers. Test only with registered test devices or test units.

## 6. app-ads.txt (2 min + Claude)
1. AdMob → **Apps → View all apps → app-ads.txt** → copy the line, e.g.
   `google.com, pub-XXXXXXXXXXXXXXXX, DIRECT, f08c47fec0942fa0`.
2. Send it to Claude → it goes live at `https://kahani.tracksync.tech/app-ads.txt`.
3. In **both** store listings set the developer **website** to `https://kahani.tracksync.tech`.
   AdMob re-checks within ~24 h after the apps are published and linked.

## 7. Your own test phones (2 min)
Never tap real ads on your own phones (AdMob can suspend the account for invalid clicks).
**Settings → Test devices → Add test device** for each team phone (the device ID shows in the app's
debug log), or ask Claude to add them to `ADMOB_TEST_DEVICE_IDS`.

---

## What Claude does after you send the IDs
- Android App ID → `app/android/gradle.properties` (`ADMOB_APP_ID=`); iOS App ID → `app/ios/Flutter/AdMob.xcconfig`.
- 8 unit IDs → `app/config/prod.json`; rewarded unit numbers → Supabase secret `ADMOB_AD_UNIT_IDS`.
- app-ads.txt line → share-link Worker `APP_ADS_TXT`, redeploy.
- Run `app/scripts/build_release.sh --check` to confirm no test IDs are left.
