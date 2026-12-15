# Kahani owner checklist for the free launch

**15 December 2026 · Android and iPhone · tech.tracksync.kahani**

Both apps are free to watch. No advertising, Premium, paid episode access or in-app purchases are planned for this version. The intended audience is teens and adults aged 13 and over. The mobile app, local publishing defaults and submission drafts have changed. Nothing has been submitted or deployed as part of this change.

## What Manan and the publishers need to arrange

1. **Finished content and rights.** Supply the cleared episodes, Shorts, trailers, artwork, music and voice permissions when available. Include episode order, spoken language, content warnings and which episodes each Short should open. Check the right to offer offline copies, posters and clips for sharing. Use real editorial material for store screenshots.
2. **Publisher and privacy responsibilities.** Manan owns Kahani. Het Saraiya is the stated Play publisher and Jay Sohagiya the stated App Store seller. Confirm each store account is authorized to publish, identify the copyright holder, establish who actually controls personal data, and confirm the support and grievance contacts. The legal drafts still name the two store publishers. Resolve any mismatch before publication.
3. **Audience and launch region.** Confirm the proposed India-only availability. Review the actual cuts and age-related obligations, including guest data and parental permissions. The current declaration cannot verify age or parental consent. Do not select a final content rating before reviewing the finished library. [Detailed assessment](free-launch.md#age-privacy-and-content).
4. **Grant the release engineer access through project roles.** Check the intended Play Console and Apple Developer accounts, Google Cloud / Firebase project, Apple signing team and private build environment. Use existing roles or secure configuration where possible. Keep passwords, keystores, recovery codes, private keys and OTPs out of chat and the repository.
5. **Approve public actions separately.** First approve the reviewed legal pages and content publishing, then internal testing or TestFlight. Decide on store submission after the signed-device checks. This checkout has not changed any public service or store setting.

## Engineering work before submission

- [ ] **Google sign-in.** Replace the placeholder `GOOGLE_WEB_CLIENT_ID` in the private build configuration. Register the actual Android package and Play app-signing SHA-1 for production. Configure the matching iOS OAuth client and reversed ID privately in `app/ios/Flutter/Google.local.xcconfig`. Verify the enabled identity providers and allowed client IDs at the backend. If a provider is intentionally omitted, remove the placeholder and align the app, disclosure and reviewer instructions with the tested feature set.
- [ ] **Android signing.** Check Play Console → App integrity for the registered upload certificate. Use the established upload key if present. For a new registration only, prepare a new protected upload key and back it up. Configure the ignored `app/android/key.properties` using `storeFile`, `storePassword`, `keyAlias` and `keyPassword`. Ensure the bundle is signed with the intended upload certificate. Check any [production access requirement](https://support.google.com/googleplay/android-developer/answer/14151465?hl=en).
- [ ] **Apple signing.** Select Jay's authorized release team for Runner, confirm the registered App ID and profile, and test Sign in with Apple and deletion revocation. Validate the Xcode privacy report and export compliance. Neither an unsigned app nor a simulator build can be submitted.
- [ ] **Catalog.** Explicitly choose **Free** for every launch episode in a non-exclusive series, including part 3 onward. Older live authoring tools may default to ad access. Verify published status, schedule, media, episode order and each Short's link. Do not convert restricted content without permission to distribute it free. Publish cleared material only after authorization.
- [ ] **Public pages.** Publish the four approved free drafts separately. Check [Privacy](https://kahani.tracksync.tech/privacy), [Terms](https://kahani.tracksync.tech/terms), [Support](https://kahani.tracksync.tech/support) and [Deletion](https://kahani.tracksync.tech/delete-account) from both phones. Test hello@tracksync.dev, identity verification for deletion requests, retention and backup claims. Confirm the four web pages match the final sign-in setup.
- [ ] **Store access.** Supply current reviewer instructions with an actual in-catalog story, live code and a reusable path to any account-only feature. Use disposable identities to test guest upgrade, sign-out, account switching and deletion. Check both installation-link paths on signed devices. The verified HTTPS association files were absent at the audit. Use the working code fallback and make only tested claims.
- [ ] **Final device checks.** Confirm production HLS startup, low bandwidth, retries, interruptions, returning from background, offline viewing, a sixth download, deletion, sharing with and without permission, and reinstall. Inspect optional telemetry before acceptance, before opt-in, after opt-out and after account changes. No ad SDK initialization, billing prompt, purchase, restore or paid content should appear.
- [ ] **Commit the new files with the project change.** Several files of the free launch are new and still untracked, so `git commit -a` leaves them out. Stage them in the **same commit** as `app/ios/Runner.xcodeproj/project.pbxproj`, which already lists the privacy manifest in the Runner resources: `app/ios/Runner/PrivacyInfo.xcprivacy`, the new tests (`app/test/catalog_states_test.dart`, `app/test/free_launch_test.dart`, `app/test/native_free_smoke.dart`, `app/test/privacy_review/*.dart`), the verify scripts (`app/scripts/verify_free_build.py`, `app/scripts/test_free_build.py`) and this `docs/store/independent-audit/` folder. Without the manifest, a clean checkout fails the iPhone build or ships without it. Check `git status` shows no untracked file under `app/` before tagging the release.
- [ ] **Submit an accurately described free app.** Use [both forms and review notes](../forms.md), [Play text](../play-listing.md) and [App Store text](../appstore-listing.md). Check current target API, Xcode and SDK requirements and required store testing in each console. Validate only the final signed artifacts.

## Checks you can run from the project root

```sh
bash app/scripts/build_release.sh --check
python3 -B docs/store/check_store_texts.py
python3 -B docs/store/independent-audit/check_public.py
```

The local preflight initially reported 13 items for the previous model. Ten advertising settings and one RevenueCat key no longer apply. Two current configuration failures remain, covering Google sign-in and Android signing. Passing these checks alone cannot establish app readiness.

**Later.** Leave AdMob, app-ads.txt, RevenueCat, subscription products, pricing and payout setup for a separate reviewed update. See the [restoration notes](later/README.md) and [optional AdMob guide](admob-owner-guide.md).
