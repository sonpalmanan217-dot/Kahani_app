# Kahani store forms for the free launch

These are working answers for Android and iPhone. Final answers depend on the signed packages, active server settings and finished Hindi content. The publishers must verify those facts before submitting. See the [owner checklist](independent-audit/owner-checklist.md) and [verification report](independent-audit/free-launch.md). Prior checklists for ads or subscriptions do not apply to this version.

## In both consoles

| Setting | Free release |
|---|---|
| App | Kahani – Short Video Stories · Entertainment · `tech.tracksync.kahani` |
| Publisher | Het Saraiya on Google Play and Jay Sohagiya on the App Store, subject to console verification |
| Price | Free download. No in-app purchases, subscriptions, rewarded videos, banner ads or paid episode unlocks. |
| Territory | India is the proposed first market. Verify availability and publisher obligations before selecting countries. |
| Intended viewer | Teens and adults aged 13 or older. No promotion to younger children. Assess the actual content independently. |
| Sign-in | Guest viewing. Verify which of Google and Apple actually work on the signed builds. Phone sign-in is off. |
| Public links | [Privacy](https://kahani.tracksync.tech/privacy) · [Terms](https://kahani.tracksync.tech/terms) · [Support](https://kahani.tracksync.tech/support) · [Deletion](https://kahani.tracksync.tech/delete-account) |
| Support | hello@tracksync.dev. Verify mailbox delivery, published response times, Apple relay e-mail and the named grievance contact. |

Obtain approval to publish the revised four pages separately. Recheck the public links and the in-app browser. Keep reviewer contact details current. Give each store a working reviewer path for each account-only feature, with instructions in English that do not require a personal phone, expired OTP, purchase or geographic exception. Never place live test credentials in the repository.

## Google Play

- **Contains ads** — No for this build. Confirm that no launch video, embedded sponsorship, placement or cross-promotion changes this answer. Follow [Google’s app content instructions](https://support.google.com/googleplay/android-developer/answer/9859455?hl=en).
- **Advertising ID** — No if asked for this release. Check the Play-generated APK and all active tracks before changing an existing declaration. The release manifest removes AD_ID, AdServices and billing permissions. Never add the permission to silence a warning.
- **Target audience** — Select 13–15, 16–17 and 18+ for the stated audience. Check applicable local definitions and [Families requirements](https://support.google.com/googleplay/android-developer/answer/9893335?hl=en) because the [teen groups](https://support.google.com/googleplay/android-developer/answer/9867159?hl=en) can include children in some territories.
- **Content ratings** — Complete IARC against the actual episodes, clips, trailers, artwork and text. Record frequency and intensity of violence, fear, sexual references, language, substances and other relevant topics. No digital purchases in this release. There is no in-app public chat or viewer-uploaded feed. Share sheets send a link or permitted media to an app chosen by the user. Revisit the [questionnaire](https://support.google.com/googleplay/android-developer/answer/9898843?hl=en) as content changes.
- **App access** — Playback needs no user login. If sign-in enables sync or other limited features, declare the restriction, supply reusable reviewer access through the protected console fields and verify the review instructions on a clean phone.
- **Account deletion** — Provide the public deletion URL. In Profile, verify **Delete my data** as a guest and **Delete account** after sign-in. Test the web request without the app installed. Check the removal of account data and the retention exceptions against [Google's deletion requirements](https://support.google.com/googleplay/android-developer/answer/13327111?hl=en).
- **Other declarations** — The intended app has no financial services, health services or government affiliation. Reassess news or current-affairs declarations if editorial programming changes. Review the actual app category and console prompts.
- **Production access** — Check the publisher's console. If [new personal account testing](https://support.google.com/googleplay/android-developer/answer/14151465?hl=en) applies, at least 12 testers must stay opted in for 14 continuous days before applying for production access. Keep feedback and evidence of fixes.

### Play Data safety and Apple App Privacy

Draft the forms using [Play Data safety](https://support.google.com/googleplay/android-developer/answer/10787469?hl=en) and [Apple’s collection, linkage and tracking definitions](https://developer.apple.com/app-store/app-privacy-details/). Answer **Yes** to collection. Optional features still count. The answers below are worked out from the free-build code (`app/lib/services/auth_service.dart`, `user_sync.dart`, `analytics.dart`, `crash_reporting.dart`, `video_token_service.dart`, `install_handoff.dart`), the iPhone privacy manifest (`app/ios/Runner/PrivacyInfo.xcprivacy`), the Android manifest and [the privacy policy](../legal/privacy-policy.md) section 3. Rows marked **Owner to confirm** depend on facts the code cannot show. Inspect the Xcode privacy report of the signed archive and the release network behavior before submitting, and change the answer and the policy together if either differs.

**What the code does.** After **I agree**, every install gets a random Supabase guest ID (`auth_service.dart`). Playback asks the `video-token` function for a signed link with that ID, and some videos show a moving watermark with a shortened ID. Each view after 5 seconds calls `bump_view` with the episode ID, kept as a rate-limit counter for about 2 days (`user_sync.dart`). Google or Apple sign-in is optional and stores the name, e-mail and provider account ID. Signed-in viewers sync My List, likes and watch progress. Usage events (`analytics.dart`) and Firebase Crashlytics (`crash_reporting.dart`) are off by default and start only after **Profile › Share usage data** is turned on. Crashlytics then receives the Kahani user ID (`setUserIdentifier`). On Android only, the first open reads the Play Install Referrer once (`install_handoff.dart`). The iPhone app never reads the clipboard on its own. Search text, genres, settings, history and downloads stay on the phone. The release Android manifest removes `AD_ID`, AdServices and billing permissions. There is no ad, purchase or tracking SDK.

#### Google Play Data safety

General answers: data is **encrypted in transit** (HTTPS only): **Yes**. Users can **request deletion**: **Yes** (Profile › Delete account or Delete my data, and https://kahani.tracksync.tech/delete-account). **Shared**: **No** for every row, because Supabase, Cloudflare and Firebase process data for Kahani as service providers, sign-in data comes *from* Google or Apple, and the share sheet is a transfer the viewer starts. **Owner to confirm** the service-provider exception against the signed processor terms. Do not mark anything **ephemeral**.

| Play category › data type | Collected? | Required or optional | Purposes | Source in code |
|---|---|---|---|---|
| Personal info › Name | Yes | Optional (Google or Apple sign-in only) | App functionality, Account management | `auth_service.dart` reads `full_name` / `name` from the sign-in response |
| Personal info › Email address | Yes | Optional (sign-in only) | App functionality, Account management | `auth_service.dart` stores the account e-mail, which can be an Apple relay address |
| Personal info › User IDs | Yes | Required (guest ID for every install, plus the Google or Apple account ID after sign-in) | App functionality, Analytics, Fraud prevention, security and compliance, Account management | Guest Supabase ID for tokens, rate limits, watermark and deletion. Analytics only after opt-in |
| Personal info › Other info | **Owner to confirm**. Supabase stores the Google profile photo link that Google sends, but Kahani never shows or uses it. Answer No only if the stored link is removed or Google's guidance treats it as part of the account record | Optional | Account management | Supabase Auth user metadata |
| Personal info › Phone number, Address, Race, Political or religious beliefs, Sexual orientation | No | | | `PHONE_LOGIN=false`. Phone sign-in is off |
| Financial info (all) | No | | | No purchase or payment flow |
| Health and fitness, Messages, Photos and videos, Audio, Files and docs, Calendar, Contacts | No | | | No such permission or upload. Sharing sends a link, poster or clip to an app the viewer picks |
| Location › Approximate and Precise | No. **Owner to confirm** that neither Supabase, Cloudflare, Google Sign-In nor any reporting setting turns IP addresses into a location for Kahani | | | No location permission. IP addresses are used only to connect and secure |
| Web browsing | No | | | |
| App activity › App interactions | Yes | Required (view counts and playback tokens for every viewer). Analytics events are optional | App functionality, Analytics | `bump_view` and `video-token` for every viewer. Opt-in events include app opens, episode start and finish, series and part, link or code opens, shares, the share target and install source |
| App activity › Other actions | Yes | Optional (only after sign-in) | App functionality | My List, likes and watch progress are synced for signed-in viewers (`user_sync.dart`). Guests keep them on the phone only |
| App activity › In-app search history | No | | | Search text and recent searches stay on the phone. Codes are matched against the downloaded catalog |
| App activity › Installed apps, Other user-generated content | No | | | The install source (referrer, link, code or organic) is reported as an opt-in event under App interactions |
| App info and performance › Crash logs | Yes | Optional (Share usage data) | Analytics, App functionality | Firebase Crashlytics after opt-in |
| App info and performance › Diagnostics | Yes | Optional (Share usage data) | Analytics, App functionality | Crashlytics session events: device model, OS, app version and network type |
| App info and performance › Other app performance data | No. **Owner to confirm** in the Firebase console that no Performance Monitoring is enabled | | | Only `firebase_core` and `firebase_crashlytics` are in `pubspec.yaml` |
| Device or other IDs | Yes | Optional (Share usage data) | Analytics, App functionality | Firebase installation ID sent with Crashlytics reports. The Android Advertising ID is not used, and the release manifest removes `AD_ID` |

#### Apple App Privacy

Tracking: **No**. `NSPrivacyTracking` is false, the app does not request ATT and has no advertising SDK. Each collected type below is **Linked to You** and **not used for tracking**. The manifest matches these rows. **Owner to confirm** the final answers against the Xcode privacy report of the signed archive. That report also lists Firebase's own manifest.

| Apple category › data type | Collected? | Linked to the user | Purposes | Manifest key |
|---|---|---|---|---|
| Contact Info › Name | Yes (optional sign-in) | Yes | App Functionality | `NSPrivacyCollectedDataTypeName` |
| Contact Info › Email Address | Yes (optional sign-in, may be a relay address) | Yes | App Functionality | `NSPrivacyCollectedDataTypeEmailAddress` |
| Contact Info › Phone Number, Physical Address, Other User Contact Info | No | | | |
| Identifiers › User ID | Yes (guest ID, Apple or Google account ID) | Yes | App Functionality, Analytics | `NSPrivacyCollectedDataTypeUserID` |
| Identifiers › Device ID | No for Kahani's own code. **Owner to confirm** whether the Xcode report lists the Firebase installation ID or Google Sign-In's declared device identifiers as Device ID. If it does, add the row (Linked, App Functionality and Analytics) to the form and the manifest | | | |
| Usage Data › Product Interaction | Yes | Yes | App Functionality, Analytics | `NSPrivacyCollectedDataTypeProductInteraction` |
| Usage Data › Advertising Data, Other Usage Data | No | | | |
| Diagnostics › Crash Data | Yes (opt-in) | Yes (Crashlytics gets the Kahani user ID) | App Functionality, Analytics | `NSPrivacyCollectedDataTypeCrashData` |
| Diagnostics › Performance Data | Yes (opt-in, Crashlytics session events for crash-free rates) | Yes | App Functionality, Analytics | `NSPrivacyCollectedDataTypePerformanceData` |
| Diagnostics › Other Diagnostic Data | Yes (opt-in, device model, OS and app version with each report) | Yes | App Functionality, Analytics | `NSPrivacyCollectedDataTypeOtherDiagnosticData` |
| Location (Precise, Coarse) | No. **Owner to confirm** as for Play. Google Sign-In's own manifest lists coarse location as a possible category, so check the Xcode report | | | |
| Purchases, Financial Info, Health and Fitness, Sensitive Info, Contacts, User Content, Browsing History, Search History, Body | No | | | |

Use “not shared” only after checking Google's service-provider and other exceptions for each recipient. Use “ephemeral” only when all processing meets its definition. Confirm HTTPS for all off-device transfers, guest and signed-in deletion, support mail handling, backup retention and access logs. Do not claim independent security certification without one.

## App Store Connect

1. **Availability and review** — Set the price to free. Do not attach subscription products or paywall screenshots. Check the App ID, entitlements, signing, seller rights and both reviewer and support contacts. Keep current links in [the iPhone draft](appstore-listing.md). App Store Connect asks for **EU trader status** only to distribute in the European Union. With India-only availability, leave the EU unselected. **Owner to confirm** the answer before adding EU countries, because a trader's address, phone and e-mail are shown on the EU listing.
2. **Age rating** — Complete [Apple’s questionnaire](https://developer.apple.com/help/app-store-connect/manage-app-information/set-an-app-age-rating/) for the actual app. Apply the 13-year terms minimum where a higher override is needed. Keep any higher calculated rating. Do not choose the Kids category. A self-declaration is not parental verification.
3. **Tracking** — This build does not request ATT or integrate an advertising SDK. Confirm there is no qualifying tracking by Kahani or its partners before choosing no tracking. Check each remaining privacy manifest and actual data flow.
4. **Accounts** — Test Sign in with Apple and its revocation when deleting an account. Test Hide My Email, first sign-in, guest upgrade, cancellation, returning viewers and account switching. Check the [account deletion guidance](https://developer.apple.com/support/offering-account-deletion-in-your-app/) and [App Review Guidelines](https://developer.apple.com/app-store/review/guidelines/), especially 2.1, 2.3, 4.8 and 5.1.
5. **Export compliance and rights** — Review the actual HTTPS, encrypted offline HLS and key-storage implementation with the publisher before attesting to an exemption. Confirm rights for each video, poster, voice, music track and shared clip, including any territory limits. Verify the copyright holder separately from the store seller.

## Reviewer walkthrough

Use the actual current series title and a verified live code when available. Remove any step that does not match the signed build. Do not use the local sample catalog in review.

> Open Kahani and select a genre or tap Skip. Review the notice and tap I agree. If sign-in is offered, tap Later to watch as a guest. Select a series on Home and play a released episode. Swipe up to continue to the next available part. Open Shorts and select a clip to enter its story. In My List, check Saved, Downloads and History. Open Profile to find optional usage reporting, support, privacy and data deletion. All published parts in this version are available without payment or watching an advertisement.

Add the tested sign-in and sync path, account access arrangements and a separate disposable identity for deletion testing. Provide reviewer-specific steps where operating systems differ. Avoid relying solely on Apple or Google accounts owned by the reviewer.

## Publication and future updates

Use the [Android draft](play-listing.md) and [iPhone draft](appstore-listing.md) with real screenshots. Validate the reviewer journey on the final, signed phone builds and check for unexpected regional restrictions. Set `PLAY_LIVE = "true"` in the share service only after the public Play listing works and the owner approves the change. Set the actual Apple store URL after it is available. Test both share destinations and the manual code fallback.

For a later monetized update, follow [the restoration notes](independent-audit/later/README.md). Update the forms, privacy disclosures, screenshots, product setup and reviewer notes, and submit new builds for review. Apple requires [the first subscription submission with a new app version](https://developer.apple.com/help/app-store-connect/manage-submissions-to-app-review/submit-an-in-app-purchase/). Follow [Google Play's payments policy](https://support.google.com/googleplay/android-developer/answer/9858738?hl=en) for in-app digital access.
