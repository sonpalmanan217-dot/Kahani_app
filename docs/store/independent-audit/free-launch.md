# Kahani free launch review

**15 December 2026 · Android and iPhone · 1.0.0+1 · tech.tracksync.kahani**

**Free builds prepared locally. Hold both store submissions.** The public catalog still has no shows, episodes or Shorts. The four public help and legal pages describe the previous monetized version. Signing and real account tests are outstanding. No store, website, backend, publishing tool or account was updated remotely as part of this work.

Use the [owner checklist](owner-checklist.md) for the next steps and the [store forms and reviewer walkthrough](../forms.md) for submission. This report supersedes the earlier ad-supported release checks.

## What viewers get

- All released parts marked **Free** in a non-exclusive series are available to guests. No ad breaks, rewarded unlocks, upgrade badges, Premium page, purchase, restore or subscription controls. No AdMob, Google consent form or RevenueCat integration is needed for either phone.
- Viewers can browse, search by story or code, watch episodes and Shorts, save favorites, view history, share and keep **five offline downloads at a time**. I retained the existing free storage limit. There is no paid way to increase it.
- The app only presents content the publisher has marked as free. It hides paid, ad-gated, exclusive, scheduled and orphaned items, including links and stale cache entries. Missing or unknown access is rejected. An older download without usable access metadata must be downloaded again. Old ad rewards and Premium flags cannot unlock a story. The server continues enforcing playback rights.
- The first-run notice addresses viewers aged 13 and over. Previous versions’ acceptance and reporting choices do not automatically opt anyone into the new version. Usage reporting and crash reports start off. The profile switch controls optional reporting. Functional guest IDs and playback requests still exist.
- Local publishing defaults and checks, testing data, [Google Play copy](../play-listing.md), [App Store copy](../appstore-listing.md) and [the four legal drafts](../../legal/README.md) now cover free viewing. Existing public publishing tools can still default later parts to ad access. Check **Free** explicitly on every part before releasing it. No restricted media was reclassified on a live service.

## What still blocks launch

1. **Actual stories.** A fresh read of the [catalog](https://kahani-media.tracksync.tech/catalog/v1.json) returned 9 genres, 0 series, 0 episodes and 0 Shorts. There is no working reviewer story code. Supply rights-cleared finished media, test continuous playback including parts 3 and 4, and prepare screenshots using the real catalog. Sample footage and an empty service create a material completeness risk under [Apple’s review guidelines](https://developer.apple.com/app-store/review/guidelines/) and [Google Play’s functionality policy](https://support.google.com/googleplay/android-developer/answer/9898783?hl=en).
2. **Publisher and privacy approval.** Manan Sonpal identified himself as owner. The drafts still identify Het Saraiya as Play publisher and Jay Sohagiya as App Store seller. Confirm distribution rights, the actual data controller, support and grievance contacts, and the intended launch territories before approving the text. Review the [privacy](https://kahani.tracksync.tech/privacy), [terms](https://kahani.tracksync.tech/terms), [support](https://kahani.tracksync.tech/support) and [deletion](https://kahani.tracksync.tech/delete-account) pages after the revised drafts are authorized for publication. The currently live pages still refer to ads or Premium.
3. **Build configuration.** The local production check reports **two errors**. The Google web OAuth client ID is a placeholder and the Android upload signing configuration is missing. Eleven former ad and purchase settings no longer apply. The iOS Google OAuth configuration is also a placeholder, so that provider stays hidden on iPhone. Confirm the intended providers and register the production signing identities. Apple team selection, provisioning, entitlements and signed export are separate checks. An empty App Store URL can wait until the page exists.
4. **Real phone and account verification.** Use internal Play distribution and TestFlight after separate approval. Confirm guest access, actual Google and Apple sign-in where offered, account switching, sync, revocation, deletion, startup, buffering, retries, interruptions, app updates and reinstall. Test offline HLS, storage quota, sharing and denial of photo permission. Check install links and manual code fallback. Both optional HTTPS association files returned 404. Avoid promising automatic verified links until those paths work.
5. **Accurate store declarations.** The free release has no ads or in-app purchases. Match the [Play declarations](https://support.google.com/googleplay/android-developer/answer/9859455?hl=en) and both privacy forms to the final signed app, including any functional IDs or processed logs. Confirm access requirements in the publisher’s console. If [Google’s new personal account rule](https://support.google.com/googleplay/android-developer/answer/14151465?hl=en) applies, at least 12 testers must stay opted in to a closed test for 14 continuous days before applying for production access.

## Age, privacy and content

**13+ is the intended audience.** The content rating must follow the finished episodes, audio, trailers, Shorts and artwork. Use [Apple’s age-rating questions](https://developer.apple.com/help/app-store-connect/manage-app-information/set-an-app-age-rating/) and [Google’s content-rating process](https://support.google.com/googleplay/android-developer/answer/9898843?hl=en). Apply the higher rating where the content or terms warrant it. Do not infer an adult rating from the publisher’s privacy obligations. Review [Play’s target groups](https://support.google.com/googleplay/android-developer/answer/9867159?hl=en) for each selected territory.

**India is the proposed first market.** The app’s notice is a self-declaration. It cannot verify a guardian. India’s [DPDP Act, sections 2 and 9](https://www.meity.gov.in/static/uploads/2024/02/Digital-Personal-Data-Protection-Act-2023.pdf#page=8) treats users under 18 as children and addresses verifiable parental consent, tracking and targeted advertising. The [commencement notification](https://www.meity.gov.in/static/uploads/2025/11/c56ceae6c383460ca69577428d36828b.pdf#page=2) schedules section 9 for the 18-month stage in May 2027. Review [Rule 10](https://www.meity.gov.in/static/uploads/2025/11/53450e6e5dc0bfa85ebd78686cadad39.pdf#page=27), applicable exceptions and any changes with Indian counsel before launch. Include guest identifiers, viewing history, engagement features and optional reporting in that review. Removing ads alone cannot resolve these questions.

For a service covered by India’s [online curated content rules](https://mib.gov.in/sites/default/files/2026-05/it-rules-2021-2.pdf#page=31), check title-level ratings and content descriptors, parental locks for U/A 13+ and above, age verification for adult titles and publisher grievance obligations. The first-run notice does not implement those controls. Establish applicability, classify each cut and resolve any required controls before releasing that content. No final cut was available for a rating decision.

## What was tested

| Area | Local result and scope |
|---|---|
| Flutter | Dart and Flutter analysis clean. 388 tests passed, including 9 free-launch regressions. The new tests reproduced incorrectly accepting incomplete access records and now prevent it. |
| UI and accessibility | 58 responsive cases, including small phones, notches, large type, light and dark appearances, landscape and tablet stress tests. Captured 222 images covering 37 screen and modal states across 6 configurations. Reviewed selected images at full size. |
| Android and iPhone | Fresh Android API 36 emulator and iOS 27.2 simulator runs passed first-run notice, cancel and accept, guest navigation, actual sample playback of parts 3 and 4 and a Short, History, empty Downloads, usage choices, simulated provider login and sign-out. |
| Admin and backend | Admin lint, production build and 67 tests passed. 334 SQL assertions across 9 suites and 157 Deno tests passed, including access checks. |
| Publishing and media | Local Postgres, PostgREST, test object storage and FFmpeg run passed upload, packaging, review, catalog publication, role enforcement and key revocation. All 41 JSON tools passed. Media Worker 25 tests, media scripts 38 tests and link service 32 tests passed. |
| Build and submission tools | 13 release-tool tests and 12 public-check tests passed. Store copy validation passed. The live public check and production preflight correctly remain blocked. |
| Future update | The restoration patch applied cleanly in a separate scratch copy. All 75 affected files matched their intended targets. The restored Dart code analyzed cleanly and passed 89 focused tests. |

**Limits of the evidence.** The native smoke tests used a debug-only entry point, public sample video, simulated social accounts and disabled crash reporting. They preceded the last metadata and layout refinements, which were covered by the Flutter and package checks. On iPhone the first run timed out at 20 seconds. With a 60-second observation window, the same sample sources started after about 24, 11 and 37 seconds. The production player was unchanged. Measure startup on real networks using the final encoded files. No working production account, real phone, finished episode, store review or final network capture was part of these results.

**Text and modals.** The earlier montage combined a 300-pixel-wide layout, 2× system text and a further scaled-down preview. The app currently limits text scaling to 1.6×. Compact labels and spacing were revised, including the Shorts title, reel header and player controls. Finishing the last part no longer promises a new episode tomorrow without a schedule. Long text can still wrap, scroll or shorten. Check screen readers, large type and real story titles on signed devices. The gallery uses sample content and includes test-only states such as phone sign-in. Do not use it as store marketing material.

## Package and permission evidence

- **Android.** Local release-mode AAB and arm64 APK, signed with the Android debug certificate for inspection only. Minimum API 24, target API 36. The target matches [Google’s current phone requirement](https://developer.android.com/google/play/requirements/target-sdk). All eight 64-bit native libraries in the bundle have compatible [16 KB load alignment](https://developer.android.com/guide/practices/page-sizes). APK ZIP alignment passed. Confirm Play-generated splits and playback on a 16 KB device.
- The APK requests internet, network state and wake-lock permissions, Install Referrer binding, a package-scoped receiver permission and the biometric and fingerprint permissions inherited through Google sign-in and AndroidX Credentials. No direct biometric feature was identified. The merged package contains no advertising ID, AdServices or Play billing permission. Check every provider prompt on a signed installation.
- **iPhone.** Unsigned device app built with Xcode 27.2 and the iOS 27.2 SDK, minimum iOS 15, iPhone only. Check [Apple’s submission requirements](https://developer.apple.com/app-store/submitting/) again for the signed archive. Photos add-only permission describes saving a poster or clip. No tracking prompt, SKAdNetwork list or AdMob app ID was present.
- **Privacy.** The iOS package contains 27 privacy manifests including the [app declaration](../../../app/ios/Runner/PrivacyInfo.xcprivacy). No manifest declared tracking or tracking domains. The app declares name, e-mail, user ID, product interactions and, since this audit, crash data, performance data and other diagnostic data (linked, not tracking, for opt-in Crashlytics), with [API reasons](https://developer.apple.com/documentation/bundleresources/app-privacy-configuration/nsprivacyaccessedapitypes/nsprivacyaccessedapitypereasons?language=objc) for file timestamps and local preferences. Google Sign-In also declares potential data categories including device identifiers and coarse location. Confirm actual processing using the final Xcode report and traffic before answering [App Privacy](https://developer.apple.com/app-store/app-privacy-details/) and [Data safety](https://support.google.com/googleplay/android-developer/answer/10787469?hl=en).
- **Package scan.** Both Android packages and the iPhone app passed checks for known ad and purchase SDKs, permission keys, purchase copy and tracking declarations. The same check rejected the older iPhone app containing paid SDK resources. This is a targeted static check, with no implication that all possible runtime behavior was tested.

## Reproduce locally

From the project root, use the normal production checks below. The first two should continue to report the outstanding configuration and public issues until resolved. No credentials belong in a report or commit.

```sh
bash app/scripts/build_release.sh --check
python3 -B docs/store/independent-audit/check_public.py
python3 -B docs/store/check_store_texts.py
(cd app && dart analyze && flutter analyze --no-pub && flutter test --no-pub)
(cd app/scripts && python3 -B -m unittest test_free_build.py)
(cd docs/store/independent-audit && python3 -B -m unittest test_check_public.py)
QA_OUTPUT_DIR="$PWD/app/build/store-audit/free-qa" bash docs/store/independent-audit/capture_ui.sh
```

The gallery is written to `app/build/store-audit/free-qa/gallery.html`. Recheck each newly signed AAB, APK, app or IPA using [the package scanner](../../../app/scripts/verify_free_build.py). The normal [release script](../../../app/scripts/build_release.sh) runs the scan on the generated store artifacts. The QA builds used a temporary configuration that omitted the unfinished OAuth ID. Do not upload them.

## Later update

The [restoration notes](later/README.md) preserve the earlier source for ads on both phones and Premium on iPhone. Android purchases would require additional work. A later release should keep the current free stories available to earlier versions, refresh the privacy choices and disclosures, test purchases and ad behavior, and go through store review. Apple requires the [first subscription to accompany a new app version](https://developer.apple.com/help/app-store-connect/manage-submissions-to-app-review/submit-an-in-app-purchase/). There is no remote switch that turns on paid viewing in this version. A week is a planning target only. Store approval and timing cannot be guaranteed.
