# Kahani (Flutter app)

Kahani for Android and iPhone launches with guest playback, optional social sign-in and five offline downloads. Both apps have no ads, in-app purchases or subscriptions. Start with the [release report](../docs/store/independent-audit/free-launch.md) and [owner checklist](../docs/store/independent-audit/owner-checklist.md).

## Run

From this directory, use `flutter pub get` and then `flutter run` for the local sample catalog. The debug app simulates sign-in and streams public sample files. It needs internet access for these videos. The [native smoke entry point](test/native_free_smoke.dart) is only for isolated debug devices. Never upload a package built with a test entry point.

## Production configuration

- Create the git-ignored `config/prod.json` from `config/prod.example.json` only if it does not already exist. Retain the current production identifiers on configured machines.
- Configure the Supabase URL and publishable key, media and share services, legal URLs and support address. Never bundle a service key, signing credentials or a provider secret.
- Configure Google OAuth on both platforms if offered. Use `ios/Flutter/Google.local.xcconfig` for the iPhone client and reversed ID. Test Sign in with Apple against the intended team, app ID and server configuration.
- Leave phone sign-in, demo catalog and QA settings off. Exclude ad unit and RevenueCat keys. The release configuration explicitly leaves `ADS_ENABLED` and `PREMIUM_ENABLED` false. No runtime flag can install these SDKs.
- Publish only free episodes and non-exclusive series with cleared rights. The catalog and offline services ignore restricted rows and stale purchase or reward state. Launch app access never overrides the server.
- Use the real story catalog and real credentials for the store. The debug sample assets and simulated login are unavailable via the normal release entry point.

## Checks and release packaging

```sh
dart analyze
flutter test --no-pub
(cd scripts && python3 -B -m unittest test_free_build.py)
bash scripts/build_release.sh --check
```

For a signed build after configuration, use `bash scripts/build_release.sh android` or `bash scripts/build_release.sh ios`. Keep versioned symbols. The script checks the actual bundle or exported IPA for known stale plugins, offer text, permissions and privacy declarations. Never upload development builds. If the scan reports a leftover framework, build in a clean output directory and repeat the scan before submission.

The release script only checks local prerequisites. Confirm real mobile playback, downloads, permissions, account isolation and deletion on the signed builds. Check [store declarations](../docs/store/forms.md) against observed behavior.



## Where things live

```
lib/main.dart              bootstrap, providers, theme mode, deep links
lib/config.dart            every --dart-define setting
lib/app/routes.dart        route table + AppNav helpers (screens navigate only through these)
lib/app/shell.dart         bottom tabs: Home, Shorts, My List, Profile
lib/app/deep_links.dart    kahani://, https share links
lib/design/                tokens (colours, type, spacing, KAccent), theme, motion, shared widgets
lib/l10n/strings.dart      every visible string, English + Hindi: S.of(context).xxx
lib/models/                Genre, Series, Episode, Short (see docs/CONTENT_CONTRACT.md)
lib/data/                  Supabase REST or bundled demo feed, offline cache
lib/state/                 Catalog, UserPrefs, AccessController, rules.dart (pure, tested logic)
lib/services/              downloads, offline HLS, auth, video tokens, account sync, screen security, sharing
lib/screens/               one folder per screen; lib/SCREENS.md maps them to the designs
```

## House rules

- All copy goes through `S.of(context)` in both languages. No hard-coded user-visible text.
- Colours come from `context.colors` (light/dark tokens). The few fixed colours that are the same in both
  themes (share green, gold on black, liked red) are in `KAccent`.
- Import Material as `package:material_ui/material_ui.dart`. If you also use our `Thumb` widget, add
  `hide Thumb` (Material exports a slider `Thumb` too).
- Video controllers only come from `VideoPool` (at most 3 alive). Wrap video in a `RepaintBoundary`.
- Loading = shimmer skeletons, never spinners. Respect `MediaQuery.disableAnimations` (fades only).
- Heroes on tab screens sit under `HeroMode(enabled: thisTabIsVisible)`, since all tabs share one route.
