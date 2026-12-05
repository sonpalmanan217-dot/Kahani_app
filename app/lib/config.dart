/// App settings, passed at build time with --dart-define.
///
/// Nothing here is required: with no values the app runs on the bundled
/// demo stories, Google's test ads and a demo Premium switch.
///
/// Example:
///   flutter run \
///     --dart-define=SUPABASE_URL=https://xyz.supabase.co \
///     --dart-define=SUPABASE_ANON_KEY=eyJ... \
///     --dart-define=REVENUECAT_ANDROID_KEY=goog_... \
///     --dart-define=ADMOB_BANNER_ANDROID=ca-app-pub-xxx/yyy
library;

import 'dart:io' show Platform;

class AppConfig {
  AppConfig._();

  static const appName = String.fromEnvironment('APP_NAME', defaultValue: 'कहानी');

  // ---- Content backend (Supabase). Empty = bundled demo feed. ----
  static const supabaseUrl = String.fromEnvironment('SUPABASE_URL');
  static const supabaseAnonKey = String.fromEnvironment('SUPABASE_ANON_KEY');
  static bool get hasBackend => supabaseUrl.isNotEmpty && supabaseAnonKey.isNotEmpty;

  // ---- Subscriptions (RevenueCat). ----
  /// Premium is OFF for the first launch (ads-only MVP). Turn on later with
  /// --dart-define=PREMIUM_ENABLED=true; without RevenueCat keys it then
  /// runs as a demo switch.
  static const premiumEnabled = bool.fromEnvironment('PREMIUM_ENABLED', defaultValue: false);
  static const revenueCatAndroidKey = String.fromEnvironment('REVENUECAT_ANDROID_KEY');
  static const revenueCatIosKey = String.fromEnvironment('REVENUECAT_IOS_KEY');
  static const premiumEntitlement = String.fromEnvironment('PREMIUM_ENTITLEMENT', defaultValue: 'premium');
  static String get revenueCatKey => _isIos ? revenueCatIosKey : revenueCatAndroidKey;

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

  /// Minimum gap between two interstitials.
  /// Full-screen ad after this many stories watched (on swipe to the next).
  static const interstitialEvery = int.fromEnvironment('INTERSTITIAL_EVERY', defaultValue: 2);

  static const interstitialGapMinutes = int.fromEnvironment('INTERSTITIAL_GAP_MINUTES', defaultValue: 3);

  // ---- Offline ----
  /// How many episodes a free viewer may keep downloaded at once.
  static const freeDownloadLimit = int.fromEnvironment('FREE_DOWNLOAD_LIMIT', defaultValue: 5);

  // ---- Sharing / deep links ----
  /// Public link base, e.g. your Branch/OneLink domain or own site:
  /// https://kahani.app.link/e  -> shared as `https://kahani.app.link/e/<episodeId>`
  static const shareBaseUrl = String.fromEnvironment('SHARE_BASE_URL');

  /// Custom scheme that always opens the app: `kahani://episode/<id>`
  static const deepLinkScheme = 'kahani';

  static bool get _isIos {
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
