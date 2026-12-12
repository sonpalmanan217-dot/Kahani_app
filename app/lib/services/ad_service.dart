import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:material_ui/material_ui.dart' show Color, Colors;

import '../config.dart';
import '../state/rules.dart';
import 'platform_extras.dart';

export 'package:google_mobile_ads/google_mobile_ads.dart' show NativeAd, AdWidget, TemplateType;

/// AdMob wrapper.
///
/// * Asks for consent (Google UMP) before requesting any ad.
/// * Uses Google's test units unless real ids are passed (see config.dart).
/// * Premium viewers never see ads.
/// * Ad breaks only between episodes, after every [AppConfig.interstitialEvery]
///   completed episodes ([AdBreakPolicy]); never mid-story.
/// * Failed loads retry with exponential backoff.
class AdService extends ChangeNotifier {
  AdService({required this.isPremium, this.userId});

  /// Asked fresh each time, so buying Premium stops ads at once.
  final bool Function() isPremium;

  /// Supabase user id for AdMob Server-Side Verification (rewarded ads).
  String? Function()? userId;

  final policy = AdBreakPolicy(
    every: AppConfig.interstitialEvery,
    minGap: const Duration(minutes: AppConfig.interstitialGapMinutes),
  );

  bool _ready = false;
  InterstitialAd? _interstitial;
  RewardedAd? _rewarded;
  int _interstitialAttempt = 0;
  int _rewardedAttempt = 0;
  Timer? _interstitialRetry;
  Timer? _rewardedRetry;
  bool _disposed = false;

  /// SDK initialised and consent allows requesting ads.
  bool get ready => _ready;

  bool get enabled => AppConfig.adsEnabled && _ready && !isPremium();

  bool get interstitialReady => enabled && _interstitial != null;
  bool get rewardedReady => enabled && _rewarded != null;

  /// Call once after the first frame. Safe to call on platforms without ads.
  Future<void> init() async {
    if (!AppConfig.adsEnabled || kIsWeb) return;
    if (defaultTargetPlatform != TargetPlatform.android && defaultTargetPlatform != TargetPlatform.iOS) return;
    if (kReleaseMode && AppConfig.usesTestAdUnits && !AppConfig.allowTestAds) {
      // A store build without real unit ids would serve Google test ads and
      // earn nothing: fail loudly and keep ads off.
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: StateError(
            'Release build uses Google TEST ad units. Pass the ADMOB_*_ANDROID/_IOS ids '
            '(config/prod.json) or --dart-define=ALLOW_TEST_ADS=true. Ads are disabled.',
          ),
          library: 'ads',
        ),
      );
      return;
    }
    try {
      // iPhone with the tracking question off (AppConfig.askIosTracking): skip
      // Google's consent screens (they include the "stay free" tracking
      // explainer) unless the law requires consent first (EEA/UK viewers).
      final quietIos = _isIos && !AppConfig.askIosTracking;
      await _gatherConsent(showForm: !quietIos);
      if (quietIos && !await ConsentInformation.instance.canRequestAds()) {
        await _gatherConsent(showForm: true);
      }
      // iOS: Apple's tracking prompt right after the consent form, before any
      // ad request (no-op if already answered or on Android).
      if (AppConfig.askIosTracking) await PlatformExtras.requestTracking();
      if (!await ConsentInformation.instance.canRequestAds()) {
        debugPrint('Ads: consent does not allow requesting ads');
        return;
      }
      await MobileAds.instance.initialize();
      _ready = true;
      notifyListeners();
      _loadInterstitial();
      _loadRewarded();
    } catch (e) {
      debugPrint('Ads disabled: $e');
    }
  }

  static bool get _isIos => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  Future<void> _gatherConsent({bool showForm = true}) {
    final done = Completer<void>();
    ConsentInformation.instance.requestConsentInfoUpdate(
      ConsentRequestParameters(),
      () async {
        if (!showForm) {
          if (!done.isCompleted) done.complete();
          return;
        }
        try {
          await ConsentForm.loadAndShowConsentFormIfRequired((FormError? error) {
            if (error != null) debugPrint('Consent form: ${error.message}');
            if (!done.isCompleted) done.complete();
          });
        } catch (e) {
          if (!done.isCompleted) done.complete();
        }
      },
      (FormError error) {
        debugPrint('Consent info: ${error.message}');
        if (!done.isCompleted) done.complete();
      },
    );
    return done.future.timeout(const Duration(seconds: 20), onTimeout: () {});
  }

  /// Whether the privacy options entry point should be shown in Profile.
  Future<bool> privacyOptionsRequired() async =>
      await ConsentInformation.instance.getPrivacyOptionsRequirementStatus() ==
      PrivacyOptionsRequirementStatus.required;

  /// Opens the consent form again (Profile > Privacy).
  Future<void> showPrivacyOptions() async {
    final done = Completer<void>();
    ConsentForm.showPrivacyOptionsForm((_) => done.complete());
    return done.future;
  }

  // ---- Loading with backoff ----

  void _loadInterstitial() {
    if (_disposed || !_ready || _interstitial != null) return;
    InterstitialAd.load(
      adUnitId: AppConfig.interstitialUnitId,
      request: const AdRequest(),
      adLoadCallback: InterstitialAdLoadCallback(
        onAdLoaded: (ad) {
          _interstitial = ad;
          _interstitialAttempt = 0;
          notifyListeners();
        },
        onAdFailedToLoad: (err) {
          _interstitial = null;
          _interstitialRetry?.cancel();
          _interstitialRetry = Timer(adRetryDelay(_interstitialAttempt++), _loadInterstitial);
        },
      ),
    );
  }

  void _loadRewarded() {
    if (_disposed || !_ready || _rewarded != null) return;
    RewardedAd.load(
      adUnitId: AppConfig.rewardedUnitId,
      request: const AdRequest(),
      rewardedAdLoadCallback: RewardedAdLoadCallback(
        onAdLoaded: (ad) {
          _rewarded = ad;
          _rewardedAttempt = 0;
          notifyListeners();
        },
        onAdFailedToLoad: (err) {
          _rewarded = null;
          _rewardedRetry?.cancel();
          _rewardedRetry = Timer(adRetryDelay(_rewardedAttempt++), _loadRewarded);
        },
      ),
    );
  }

  // ---- Ad breaks between episodes ----

  /// Call when an episode plays to the end (or the viewer moves on after ≥30 s).
  void onEpisodeCompleted() => policy.onEpisodeCompleted();

  /// True when the next episode should be preceded by an ad break.
  bool get breakDue => enabled && policy.isDue(now: DateTime.now(), isPremium: isPremium());

  /// Shows the interstitial. Completes when it is closed.
  /// Returns false (at once) if none is loaded; the break still counts as
  /// served so the viewer isn't hit again right after.
  Future<bool> showInterstitial() async {
    final ad = _interstitial;
    policy.onShown(DateTime.now());
    if (!enabled || ad == null) {
      _loadInterstitial();
      return false;
    }
    _interstitial = null;
    final done = Completer<bool>();
    ad.fullScreenContentCallback = FullScreenContentCallback(
      onAdDismissedFullScreenContent: (ad) {
        ad.dispose();
        _loadInterstitial();
        if (!done.isCompleted) done.complete(true);
      },
      onAdFailedToShowFullScreenContent: (ad, _) {
        ad.dispose();
        _loadInterstitial();
        if (!done.isCompleted) done.complete(false);
      },
    );
    await ad.show();
    return done.future;
  }

  // ---- Rewarded unlock ----

  /// Shows a rewarded ad. Returns true only if the viewer earned the reward.
  /// In debug builds with ads unavailable (simulator, no consent) it returns
  /// true after a short delay so the unlock flow can be tried.
  ///
  /// With [episodeId] and a signed-in (or anonymous) user, the ad carries
  /// AdMob SSV options: `user_id` = the user id and
  /// `custom_data` = `userId|episodeId`. Google then calls the `admob-ssv` function,
  /// which records the unlock server-side; `video-token` checks it.
  Future<bool> showRewarded({String? episodeId}) async {
    final ad = _rewarded;
    if (!enabled || ad == null) {
      _loadRewarded();
      if (!kReleaseMode && !_ready) {
        await Future<void>.delayed(const Duration(milliseconds: 600));
        return true;
      }
      return false;
    }
    _rewarded = null;
    final uid = userId?.call();
    if (uid != null && uid.isNotEmpty && episodeId != null) {
      try {
        await ad.setServerSideOptions(
          ServerSideVerificationOptions(userId: uid, customData: ssvCustomData(uid, episodeId)),
        );
      } catch (e) {
        debugPrint('Rewarded SSV options failed: ${e.runtimeType}');
      }
    }
    var earned = false;
    final done = Completer<bool>();
    ad.fullScreenContentCallback = FullScreenContentCallback(
      // A rewarded ad counts as an ad break: no interstitial right after it.
      onAdShowedFullScreenContent: (_) => policy.onShown(DateTime.now()),
      onAdDismissedFullScreenContent: (ad) {
        ad.dispose();
        _loadRewarded();
        if (!done.isCompleted) done.complete(earned);
      },
      onAdFailedToShowFullScreenContent: (ad, _) {
        ad.dispose();
        _loadRewarded();
        if (!done.isCompleted) done.complete(false);
      },
    );
    await ad.show(onUserEarnedReward: (_, _) => earned = true);
    return done.future;
  }

  /// AdMob SSV `custom_data` the `admob-ssv` function parses: `userId|episodeId`.
  static String ssvCustomData(String userId, String episodeId) => '$userId|$episodeId';

  // ---- Native ads (Shorts every Nth clip, NextUp sponsored card, AdBreak fallback) ----

  /// Creates and starts loading a native ad rendered with Google's template
  /// (no platform view factory needed). Show it with
  /// `SizedBox(height: ..., child: AdWidget(ad: ad))` once [onLoaded] fires;
  /// dispose it when the widget goes away. Returns null when ads are off.
  ///
  /// [templateType]: `TemplateType.medium` (full card, Shorts/AdBreak) or
  /// `TemplateType.small` (row, NextUp). Pure-black styling to match the players.
  NativeAd? createNativeAd({
    TemplateType templateType = TemplateType.medium,
    required void Function(NativeAd ad) onLoaded,
    void Function()? onFailed,
    bool dark = true,
  }) {
    if (!enabled) return null;
    final bg = dark ? Colors.black : Colors.white;
    final fg = dark ? Colors.white : const Color(0xFF111113);
    final muted = dark ? const Color(0xFFA1A1AA) : const Color(0xFF6B6B70);
    return NativeAd(
      adUnitId: AppConfig.nativeUnitId,
      request: const AdRequest(),
      listener: NativeAdListener(
        onAdLoaded: (ad) => onLoaded(ad as NativeAd),
        onAdFailedToLoad: (ad, err) {
          ad.dispose();
          onFailed?.call();
        },
      ),
      nativeTemplateStyle: NativeTemplateStyle(
        templateType: templateType,
        mainBackgroundColor: bg,
        cornerRadius: 14,
        callToActionTextStyle: NativeTemplateTextStyle(
          textColor: const Color(0xFFFFFFFF),
          backgroundColor: const Color(0xFFD2600F),
          size: 15,
        ),
        primaryTextStyle: NativeTemplateTextStyle(textColor: fg, size: 15),
        secondaryTextStyle: NativeTemplateTextStyle(textColor: muted, size: 13),
        tertiaryTextStyle: NativeTemplateTextStyle(textColor: muted, size: 13),
      ),
    )..load();
  }

  @override
  void dispose() {
    _disposed = true;
    _interstitialRetry?.cancel();
    _rewardedRetry?.cancel();
    _interstitial?.dispose();
    _rewarded?.dispose();
    super.dispose();
  }
}
