/// App settings, passed at build time with --dart-define.
///
/// Without a configured backend, local debug builds use the sample stories
/// and simulated sign-in. Store builds require real content and credentials.
///
/// Example:
///   flutter run \
///     --dart-define=SUPABASE_URL=https://xyz.supabase.co \
///     --dart-define=SUPABASE_PUBLISHABLE_KEY=sb_publishable_... \
///     --dart-define=MEDIA_BASE_URL=https://kahani-media.tracksync.tech \
///     --dart-define=GOOGLE_WEB_CLIENT_ID=123-abc.apps.googleusercontent.com
library;

import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;

class AppConfig {
  AppConfig._();

  static const appName = String.fromEnvironment('APP_NAME', defaultValue: 'Kahani');

  /// Shown in Profile. Keep in sync with `version:` in pubspec.yaml
  /// (or pass --dart-define=APP_VERSION=... from CI).
  static const appVersion = String.fromEnvironment('APP_VERSION', defaultValue: '1.0.0');

  /// Store-screenshot builds only (`--dart-define=KAHANI_STORE_CAPTURE=true`):
  /// turns off the screenshot/recording block so the player can be captured.
  /// Never set for a build that is uploaded to a store.
  static const storeCapture = bool.fromEnvironment('KAHANI_STORE_CAPTURE');

  // ---- Content backend (Supabase). Empty = bundled demo feed. ----
  static const supabaseUrl = String.fromEnvironment('SUPABASE_URL');

  /// Supabase **publishable** key (`sb_publishable_…`, Project Settings › API
  /// Keys). Public: it ships inside the app and only identifies the project;
  /// Row Level Security and the Edge Functions decide what a request may do.
  /// Sent in the `apikey` header only, never as a Bearer token
  /// (services/supabase_headers.dart). `SUPABASE_ANON_KEY` (the legacy anon
  /// JWT) is still read when this is empty, so older build configs keep working.
  // Two separate defines: `--dart-define-from-file` also defines keys whose
  // value is "", and String.fromEnvironment's defaultValue only applies to a
  // key that is not defined at all.
  static const _publishableKeyDefine = String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY');
  static const _legacyAnonKeyDefine = String.fromEnvironment('SUPABASE_ANON_KEY');
  static const supabasePublishableKey = _publishableKeyDefine != '' ? _publishableKeyDefine : _legacyAnonKeyDefine;

  /// Old name of [supabasePublishableKey] (same value).
  static const supabaseAnonKey = supabasePublishableKey;
  static bool get hasBackend => supabaseUrl.isNotEmpty && supabasePublishableKey.isNotEmpty;

  /// Release builds refuse the bundled demo feed unless this is set
  /// (--dart-define=ALLOW_DEMO_FEED=true, e.g. a local `flutter run --release`).
  static const allowDemoFeed = bool.fromEnvironment('ALLOW_DEMO_FEED');

  // ---- Media (Cloudflare Worker in front of the private R2 bucket). ----
  /// e.g. `https://kahani-media.tracksync.tech` (live) — serves `catalog/v1.json`, posters and
  /// token-protected HLS. Empty = no CDN catalog (Supabase REST / demo feed).
  static const mediaBaseUrl = String.fromEnvironment('MEDIA_BASE_URL');
  static bool get hasMediaCdn => mediaBaseUrl.isNotEmpty;

  /// Supabase Edge Functions base. Defaults to `<SUPABASE_URL>/functions/v1`.
  static const _functionsUrl = String.fromEnvironment('FUNCTIONS_URL');
  static String get functionsUrl {
    final raw = _functionsUrl.isNotEmpty ? _functionsUrl : (supabaseUrl.isEmpty ? '' : '$supabaseUrl/functions/v1');
    return raw.endsWith('/') ? raw.substring(0, raw.length - 1) : raw;
  }

  /// Playback goes through the `video-token` function (signed, expiring HLS
  /// URLs). Off in the demo: the bundled feed plays its sample mp4s directly.
  static bool get securePlayback => hasBackend && functionsUrl.isNotEmpty;

  /// Offline (downloaded) episodes stay playable this long without the app
  /// re-checking the viewer's entitlement online.
  static const offlineGraceDays = int.fromEnvironment('OFFLINE_GRACE_DAYS', defaultValue: 7);

  /// Phone OTP length when Supabase Auth is configured (Supabase default: 6).
  /// The offline demo always uses the 4-digit code [demoOtpCode].
  static const otpLength = int.fromEnvironment('OTP_LENGTH', defaultValue: 6);
  static const demoOtpCode = '1234';

  // ---- Sign-in (optional; the app always works without it). ----
  /// Phone number + SMS code sign-in. OFF at launch (Indian DLT registration
  /// for SMS takes weeks); all OTP code stays in place. Turn it back on with
  /// `--dart-define=PHONE_LOGIN=true` once the SMS provider is approved.
  static const phoneLogin = bool.fromEnvironment('PHONE_LOGIN', defaultValue: false);

  /// Google OAuth **Web** client id (`….apps.googleusercontent.com`). Used as
  /// `serverClientId`, so Google's ID token is issued for this audience: it
  /// must be the same id as in Supabase › Auth › Providers › Google.
  /// Not a secret (it ships inside every app), but kept out of the repo.
  static const googleWebClientId = String.fromEnvironment('GOOGLE_WEB_CLIENT_ID');

  /// The web client id is set. Android needs nothing else in code (its
  /// OAuth client is matched by package name + SHA-1 in Google Cloud). The
  /// iPhone also needs its **iOS** client id, which has ONE source of truth:
  /// ios/Flutter/Google.xcconfig (`GOOGLE_IOS_CLIENT_ID` → Info.plist
  /// `GIDClientID`, plus `GOOGLE_REVERSED_CLIENT_ID` → the callback URL
  /// scheme). The app reads it from Info.plist at run time and only offers
  /// Google when both values are real and match (a missing URL scheme would
  /// crash the Google SDK). See `NativeSocialSignIn.googleReady`.
  static bool get googleConfigured => googleWebClientId.isNotEmpty;

  // ---- Offline ----
  /// How many episodes a viewer may keep downloaded at once.
  static const freeDownloadLimit = int.fromEnvironment('FREE_DOWNLOAD_LIMIT', defaultValue: 5);

  // ---- Sharing / deep links ----
  /// Public link base: the share-link Worker (backend/cloudflare-links) on its
  /// custom domain, live `https://kahani.tracksync.tech`. Shared links look like
  /// `<base>/k482` (app code) or `<base>/e/<episodeId>`.
  /// No default (there is no kahani.app domain): empty or malformed = no
  /// share links; sharing falls back to the app code + store page
  /// ([shareBaseUri], [storeUri], [inviteUrl]). Read it through
  /// [shareBaseUri], never raw.
  static const shareBaseUrl = String.fromEnvironment('SHARE_BASE_URL');

  /// Tests: stand-in for SHARE_BASE_URL (null = use the build-time value).
  @visibleForTesting
  static String? debugShareBaseUrl;

  /// The share-link base without a trailing slash, or null when not set /
  /// not a usable https(http) address.
  static Uri? get shareBaseUri {
    final u = webUri(debugShareBaseUrl ?? shareBaseUrl);
    if (u == null) return null;
    final path = u.path.replaceAll(RegExp(r'/+$'), '');
    return Uri(scheme: u.scheme, host: u.host, port: u.hasPort ? u.port : null, path: path);
  }

  /// Share links (`<base>/k482`) can be built in this build.
  static bool get hasShareLinks => shareBaseUri != null;

  /// Custom scheme that always opens the app: `kahani://episode/<id>`, `kahani://code/K482`.
  static const deepLinkScheme = 'kahani';

  // ---- Stores / install handoff (share page: backend/cloudflare-links). ----
  /// Android applicationId (android/app/build.gradle.kts). Same value as
  /// ANDROID_PACKAGE in backend/cloudflare-links/wrangler.toml.
  static const androidPackage = String.fromEnvironment('ANDROID_PACKAGE', defaultValue: 'tech.tracksync.kahani');

  /// Play Store page. Defaults to the page for [androidPackage].
  static const _playStoreUrl = String.fromEnvironment('PLAY_STORE_URL');
  static String get playStoreUrl =>
      _playStoreUrl.isNotEmpty ? _playStoreUrl : 'https://play.google.com/store/apps/details?id=$androidPackage';

  /// App Store page, e.g. https://apps.apple.com/app/id1234567890 (empty until the app is live).
  static const appStoreUrl = String.fromEnvironment('APP_STORE_URL');

  /// This platform's store page: Play on Android (always known), the App
  /// Store on iPhone only once APP_STORE_URL is set; else null.
  static Uri? get storeUri => _isIos ? webUri(appStoreUrl) : webUri(playStoreUrl);

  /// Link for "Invite friends": the share-link Worker's home page when set
  /// (it sends each visitor to the right store), else [storeUri], else ''.
  static String get inviteUrl => (shareBaseUri ?? storeUri)?.toString() ?? '';

  /// Android only. The Play Install Referrer can identify the requested
  /// story once on a new install. iPhone paste always requires user input.
  static const installHandoff = bool.fromEnvironment('INSTALL_HANDOFF', defaultValue: true);

  // ---- Support & legal ----
  // No defaults: pass the real pages (e.g. the Google Sites pages) at build
  // time. A missing or malformed value hides that link instead of opening a
  // dead page (Profile, Login, the first-run notice); release builds
  // print a warning at start-up ([missingLegalConfig]).
  static const supportEmail = String.fromEnvironment('SUPPORT_EMAIL');
  static const termsUrl = String.fromEnvironment('TERMS_URL');
  static const privacyUrl = String.fromEnvironment('PRIVACY_URL');

  /// Tests: stand-ins for the build-time values (null = use the real ones).
  @visibleForTesting
  static String? debugSupportEmail, debugTermsUrl, debugPrivacyUrl;

  /// Terms of use page, or null when not configured.
  static Uri? get termsUri => webUri(debugTermsUrl ?? termsUrl);

  /// Privacy policy page, or null when not configured.
  static Uri? get privacyUri => webUri(debugPrivacyUrl ?? privacyUrl);

  /// Support address, or null when not configured.
  static String? get supportAddress => emailAddress(debugSupportEmail ?? supportEmail);

  /// `mailto:` link to support (optional subject and body), or null.
  static Uri? supportMailto({String? subject, String? body}) {
    final to = supportAddress;
    if (to == null) return null;
    final q = [
      if (subject != null && subject.isNotEmpty) 'subject=${Uri.encodeComponent(subject)}',
      if (body != null && body.isNotEmpty) 'body=${Uri.encodeComponent(body)}',
    ];
    return Uri(scheme: 'mailto', path: to, query: q.isEmpty ? null : q.join('&'));
  }

  /// A usable https/http page address, else null.
  static Uri? webUri(String raw) {
    final u = Uri.tryParse(raw.trim());
    if (u == null || (u.scheme != 'https' && u.scheme != 'http') || u.host.isEmpty) return null;
    return u;
  }

  /// A plausible e-mail address (one @, a dot in the domain), else null.
  static String? emailAddress(String raw) {
    final v = raw.trim();
    return RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(v) ? v : null;
  }

  /// Legal / support values missing from this build (empty = all set).
  static List<String> get missingLegalConfig => [
    if (termsUri == null) 'TERMS_URL',
    if (privacyUri == null) 'PRIVACY_URL',
    if (supportAddress == null) 'SUPPORT_EMAIL',
  ];

  static bool get _isIos {
    if (kIsWeb) return false;
    try {
      return Platform.isIOS;
    } catch (_) {
      return false;
    }
  }
}
