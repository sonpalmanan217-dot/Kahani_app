/// App settings, passed at build time with --dart-define.
///
/// Nothing here is required: with no values the app runs on the bundled
/// demo stories, Google's test ads, a simulated Google/Apple sign-in (and the
/// demo OTP code 1234 when PHONE_LOGIN=true) and, in debug builds only, a demo
/// Premium switch.
///
/// Example:
///   flutter run \
///     --dart-define=SUPABASE_URL=https://xyz.supabase.co \
///     --dart-define=SUPABASE_PUBLISHABLE_KEY=sb_publishable_... \
///     --dart-define=MEDIA_BASE_URL=https://kahani-media.tracksync.tech \
///     --dart-define=REVENUECAT_IOS_KEY=appl_... \
///     --dart-define=ADMOB_INTERSTITIAL_ANDROID=ca-app-pub-xxx/yyy \
///     --dart-define=GOOGLE_WEB_CLIENT_ID=123-abc.apps.googleusercontent.com
library;

import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb, kReleaseMode, visibleForTesting;

class AppConfig {
  AppConfig._();

  static const appName = String.fromEnvironment('APP_NAME', defaultValue: 'Kahani');

  /// Shown in Profile. Keep in sync with `version:` in pubspec.yaml
  /// (or pass --dart-define=APP_VERSION=... from CI).
  static const appVersion = String.fromEnvironment('APP_VERSION', defaultValue: '1.0.0');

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

  // ---- iPhone ad tracking question (Apple "Allow / Ask App Not to Track"). ----
  /// OFF: Kahani never shows Apple's tracking question or Google's "Our app
  /// wants to stay free" explainer on iPhone; ads still show, just not
  /// personalised (they usually earn less).
  /// To turn it back ON: set the default below to `true` (or build with
  /// `--dart-define=ASK_IOS_TRACKING=true`) AND restore the
  /// `NSUserTrackingUsageDescription` lines in ios/Runner/Info.plist (they are
  /// kept there, commented out) AND add `KAHANI_ATT` to the Runner target's
  /// Active Compilation Conditions (ios/Runner/AppDelegate.swift compiles the
  /// ATT call only with it). Apple rejects apps that ask without that text.
  static const askIosTracking = bool.fromEnvironment('ASK_IOS_TRACKING', defaultValue: false);

  // ---- Subscriptions (RevenueCat). ----
  /// Premium can be switched off entirely (ads-only build) with
  /// --dart-define=PREMIUM_ENABLED=false. Premium-only episodes then become
  /// unlockable with a rewarded ad so nobody is ever stuck.
  static const premiumEnabled = bool.fromEnvironment('PREMIUM_ENABLED', defaultValue: true);
  static const revenueCatAndroidKey = String.fromEnvironment('REVENUECAT_ANDROID_KEY');
  static const revenueCatIosKey = String.fromEnvironment('REVENUECAT_IOS_KEY');
  static const premiumEntitlement = String.fromEnvironment('PREMIUM_ENTITLEMENT', defaultValue: 'premium');
  static String get revenueCatKey => _isIos ? revenueCatIosKey : revenueCatAndroidKey;

  /// Demo Premium (a local switch instead of a store purchase) is only ever
  /// allowed in debug/profile builds without a RevenueCat key.
  static bool get premiumDemoMode => revenueCatKey.isEmpty && !kReleaseMode;

  // ---- Ads (AdMob). Defaults are Google's official TEST unit ids. ----
  static const adsEnabled = bool.fromEnvironment('ADS_ENABLED', defaultValue: true);
  static String get bannerUnitId => _pick(
    const String.fromEnvironment('ADMOB_BANNER_ANDROID'),
    const String.fromEnvironment('ADMOB_BANNER_IOS'),
    'ca-app-pub-3940256099942544/6300978111',
    'ca-app-pub-3940256099942544/2934735716',
  );
  static String get interstitialUnitId => _pick(
    const String.fromEnvironment('ADMOB_INTERSTITIAL_ANDROID'),
    const String.fromEnvironment('ADMOB_INTERSTITIAL_IOS'),
    'ca-app-pub-3940256099942544/1033173712',
    'ca-app-pub-3940256099942544/4411468910',
  );
  static String get rewardedUnitId => _pick(
    const String.fromEnvironment('ADMOB_REWARDED_ANDROID'),
    const String.fromEnvironment('ADMOB_REWARDED_IOS'),
    'ca-app-pub-3940256099942544/5224354917',
    'ca-app-pub-3940256099942544/1712485313',
  );
  static String get nativeUnitId => _pick(
    const String.fromEnvironment('ADMOB_NATIVE_ANDROID'),
    const String.fromEnvironment('ADMOB_NATIVE_IOS'),
    'ca-app-pub-3940256099942544/2247696110',
    'ca-app-pub-3940256099942544/3986624511',
  );

  /// Google's sample publisher id used by every TEST ad unit above.
  static const testAdPublisher = 'ca-app-pub-3940256099942544';

  /// Premium prices shown ONLY in demo mode (no store: web QA, debug builds
  /// without a RevenueCat key), so the paywall has its real feel. Real
  /// prices always come from the store via RevenueCat and are never
  /// replaced by these.
  static const demoPrices = DemoPrices(
    monthly: '₹199',
    yearly: '₹999',
    yearlyPerMonth: '₹83',
    savePercent: 58,
    trialDays: 7,
  );

  /// True when any ad unit is still one of Google's TEST units.
  static bool get usesTestAdUnits =>
      [bannerUnitId, interstitialUnitId, rewardedUnitId, nativeUnitId].any((id) => id.startsWith(testAdPublisher));

  /// Release builds refuse to run on TEST ad units (they earn nothing) unless
  /// --dart-define=ALLOW_TEST_ADS=true (e.g. a local `flutter run --release`).
  static const allowTestAds = bool.fromEnvironment('ALLOW_TEST_ADS');

  /// Highest ad content rating AdMob may serve: G, PG, T or MA (default T,
  /// "Teen", in line with the store age ratings; the AdMob console's
  /// Blocking controls should say the same). Anything else falls back to T.
  static const adMaxContentRating = String.fromEnvironment('ADMOB_MAX_AD_RATING', defaultValue: 'T');

  /// AdMob test-device ids (comma-separated hashes from logcat / Xcode
  /// console) of the owners' own phones: they get test ads from the real
  /// units, so the owners never tap live ads. Never the testers' phones.
  static const adTestDeviceIds = String.fromEnvironment('ADMOB_TEST_DEVICE_IDS');

  /// One rewarded ad unlocks this many parts: the locked one the viewer
  /// tapped plus the next ad-locked parts of the same series. Keep it the
  /// same as AD_UNLOCK_EPISODES in the Edge Functions' secrets.
  static const adUnlockEpisodes = int.fromEnvironment('AD_UNLOCK_EPISODES', defaultValue: 3);

  /// Full-screen ad break after this many completed episodes (never mid-story).
  static const interstitialEvery = int.fromEnvironment('INTERSTITIAL_EVERY', defaultValue: 3);

  /// Minimum gap between two ad breaks.
  static const interstitialGapMinutes = int.fromEnvironment('INTERSTITIAL_GAP_MINUTES', defaultValue: 3);

  /// A native ad card after every N clips in the Shorts feed.
  static const shortsNativeAdEvery = int.fromEnvironment('SHORTS_NATIVE_AD_EVERY', defaultValue: 6);

  // ---- Offline ----
  /// How many episodes a free viewer may keep downloaded at once (Premium: unlimited).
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
  static const androidPackage = String.fromEnvironment('ANDROID_PACKAGE', defaultValue: 'com.kahani.kahani');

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

  /// First open after installing from a share link: open that part (Play
  /// Install Referrer on Android, a clipboard marker on iPhone). Runs once,
  /// for new viewers only. `--dart-define=INSTALL_HANDOFF=false` turns it off.
  static const installHandoff = bool.fromEnvironment('INSTALL_HANDOFF', defaultValue: true);

  // ---- Support & legal ----
  // No defaults: pass the real pages (e.g. the Google Sites pages) at build
  // time. A missing or malformed value hides that link instead of opening a
  // dead page (Profile, Premium, Login, the first-run notice); release builds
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

  static String _pick(String android, String ios, String testAndroid, String testIos) {
    if (_isIos) return ios.isNotEmpty ? ios : testIos;
    return android.isNotEmpty ? android : testAndroid;
  }
}

/// Demo-mode Premium prices ([AppConfig.demoPrices]): ₹199/month and
/// ₹999/year (≈₹83/month, save 58 %) with a 7-day trial.
class DemoPrices {
  const DemoPrices({
    required this.monthly,
    required this.yearly,
    required this.yearlyPerMonth,
    required this.savePercent,
    required this.trialDays,
  });

  /// "₹199" (format with `s.perMonth`).
  final String monthly;

  /// "₹999" (format with `s.perYear`).
  final String yearly;

  /// "₹83" (format with `s.perMonthApprox`).
  final String yearlyPerMonth;

  /// 58 → `s.bestValueSave(58)`.
  final int savePercent;
  final int trialDays;
}
