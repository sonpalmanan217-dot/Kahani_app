# Restoring monetization in a later update

The Android and iPhone launch app has no ad or billing SDK. **Leave this folder out of mobile release assets.** No server or configuration switch should enable a paywall in an installed free build.

## What is saved

[The patch](restore-monetization.patch) preserves the earlier implementation, including unfinished work that was already present in this checkout. It covers the ad and purchase services, paywall, unlock sheet, ad placements, native projects, dependencies, build rules, templates, demo data, local publishing defaults and tests. The previous plan had ads on both platforms and Premium on iPhone. Enabling Android purchases would be separate work.

The patch has no private build configuration or signing material. It retains the new app privacy resource, the unsigned-build safeguard, the updated consent version and the responsive layout fixes. It does not revert the current public-facing documents. It replaces the free-only build guard and free-only tests in the working copy where applied. Preserve the free release as its own version. Review each change, particularly paid content rules and privacy settings.

## When developing the next version

1. Work on a separate development branch or copy of the saved free release. Keep other people's uncommitted changes safe. Examine the patch before applying it. From that copy's project root, run

   ```sh
   patch_file=docs/store/independent-audit/later/restore-monetization.patch
   git apply --stat "$patch_file"
   git apply --check "$patch_file"
   ```

   If files have changed since the free version, reconcile the affected changes individually. Do not force the patch over new fixes.

2. After choosing the features for the new update, use the patch as a source for the needed changes. To reconstruct the entire earlier implementation in a separate copy where the check passed, use

   ```sh
   git apply "$patch_file"
   cd app
   flutter pub get
   dart analyze
   flutter test
   ```

3. Keep existing free stories accessible on older versions. Reserve new paid access for titles with the necessary rights and a clear upgrade path. Check story codes, sharing, offline copies, missed purchases and reinstalls across app versions. Never relabel restricted catalog rows automatically.
4. Reassess what user data the new build will send before initiating any ad or purchase SDK. Version the agreement and opt-in choices again where appropriate. Handle unknown ages and local rules for teenagers. Revisit both store declarations, public pages, consent mechanisms, age ratings, Apple privacy reasons, tracking and SDK manifests. Test actual device network activity. The [AdMob guide](../admob-owner-guide.md) covers the previous proposed formats and payee setup.
5. Document how any paid viewing entitlement works. Verify publisher agreements and payout ownership first. For iPhone, check the [Paid Apps Agreement](https://developer.apple.com/help/app-store-connect/manage-agreements/sign-and-update-agreements/) and [first subscription submission](https://developer.apple.com/help/app-store-connect/manage-submissions-to-app-review/submit-an-in-app-purchase/). For a paid Android update, use the applicable [Play payments policy](https://support.google.com/googleplay/android-developer/answer/9858738?hl=en).
6. Test new installs, upgrades, account changes, deletion, cancelled flows, refunds, expiration, restore, offline playback, no-fill and server-verified rewards. Ensure cross-account privacy and that paying customers receive the right benefits. Verify the update on physical phones. Use test accounts, sandbox purchases and approved test ads only.
7. Prepare fresh signed builds with higher build numbers and clear review notes. Submit the new behavior for review. A one-week target can be used for planning, with launch dependent on testing and store approval.

## Verification on 15 December 2026

The reverse patch checked cleanly against this free checkout. In a separate temporary copy, applying it restored all 75 file changes to the intended bytes. Dependencies resolved from the local cache, Dart analysis passed, and 89 selected identity, consent, playback, reward, purchase and paywall tests passed with test doubles. This verifies recoverability of the source. Live ad serving, billing, signed builds and a future store submission still require separate testing.
