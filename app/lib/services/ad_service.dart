import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState, WidgetsBinding, WidgetsBindingObserver;
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:material_ui/material_ui.dart' show Color, Colors;

import '../config.dart';
import '../state/rules.dart';
import 'analytics.dart';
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
/// * Cached ads older than [maxAdAge] are thrown away and reloaded (Google
///   stops counting impressions on ads loaded over an hour ago).
/// * If consent/init failed (e.g. first launch offline) it retries on app
///   resume, without showing a consent form twice.
/// * Off on Firebase Test Lab devices (Google Play's pre-launch report
///   robots): no SDK, no consent form, no ad requests, so robots never load
///   or tap live ads.
/// * Every request is capped at [AppConfig.adMaxContentRating] (T by default).
class AdService extends ChangeNotifier with WidgetsBindingObserver {
  AdService({required this.isPremium, this.userId, Future<bool> Function()? testLabCheck})
    : _testLabCheck = testLabCheck ?? PlatformExtras.isTestLab;

  final Future<bool> Function() _testLabCheck;
  bool? _onTestLab;

  /// This device is a Firebase Test Lab / Play pre-launch robot: ads stay off.
  bool get onTestLab => _onTestLab ?? false;

  /// Applied before the SDK starts: the ad content rating cap and the owners'
  /// test devices ([AppConfig.adTestDeviceIds]).
  static RequestConfiguration requestConfiguration({
    String rating = AppConfig.adMaxContentRating,
    String testDevices = AppConfig.adTestDeviceIds,
  }) {
    final r = rating.trim().toUpperCase();
    final ids = testDevices.split(',').map((x) => x.trim()).where((x) => x.isNotEmpty).toList();
    return RequestConfiguration(
      maxAdContentRating: const {'G', 'PG', 'T', 'MA'}.contains(r) ? r : 'T',
      testDeviceIds: ids.isEmpty ? null : ids,
    );
  }

  /// Asked fresh each time, so buying Premium stops ads at once.
  final bool Function() isPremium;

  /// Supabase user id for AdMob Server-Side Verification (rewarded ads).
  String? Function()? userId;

  final policy = AdBreakPolicy(
    every: AppConfig.interstitialEvery,
    minGap: const Duration(minutes: AppConfig.interstitialGapMinutes),
  );

  /// Preloaded ads older than this are disposed and reloaded.
  static const maxAdAge = Duration(minutes: 55);

  /// True when an ad loaded at [loadedAt] is too old to show at [now].
  static bool isStale(DateTime loadedAt, DateTime now) => now.difference(loadedAt) >= maxAdAge;

  bool _ready = false;
  bool _initRunning = false;
  bool _initFailed = false;
  bool _observing = false;

  /// The consent form step already ran once (shown or not required).
  bool _formAttempted = false;
  InterstitialAd? _interstitial;
  RewardedAd? _rewarded;
  DateTime? _interstitialAt;
  DateTime? _rewardedAt;
  Timer? _expiry;
  int _interstitialAttempt = 0;
  int _rewardedAttempt = 0;
  Timer? _interstitialRetry;
  Timer? _rewardedRetry;
  bool _disposed = false;

  /// SDK initialised and consent allows requesting ads.
  bool get ready => _ready;

  /// Tests: pretend the SDK is ready (consent given), without loading the
  /// full-screen ads, so ad slots render.
  @visibleForTesting
  void debugMarkReady() {
    _ready = true;
    notifyListeners();
  }

  /// Bumped (with a notify) each time consent info was fetched, so Profile can
  /// re-check whether its Privacy settings row is needed.
  int get consentChecks => _consentChecks;
  int _consentChecks = 0;

  bool get enabled => AppConfig.adsEnabled && _ready && !isPremium();

  bool get interstitialReady => enabled && _interstitial != null && !_old(_interstitialAt);

  /// Also needs the viewer's user id when playback is server-checked: the
  /// rewarded ad's SSV callback carries it, so an ad watched without it would
  /// never unlock anything.
  bool get rewardedReady => enabled && _rewarded != null && !_old(_rewardedAt) && ssvUserReady;

  /// A user id exists (or no server check needs one: demo builds).
  bool get ssvUserReady {
    if (!AppConfig.securePlayback) return true;
    final uid = userId?.call();
    return uid != null && uid.isNotEmpty;
  }

  /// Call when the signed-in user changes, so [rewardedReady] listeners update.
  void userChanged() => notifyListeners();

  bool _old(DateTime? at) => at != null && isStale(at, DateTime.now());

  /// Call once after the first frame. Safe to call on platforms without ads.
  Future<void> init() async {
    if (!AppConfig.adsEnabled || kIsWeb) return;
    if (defaultTargetPlatform != TargetPlatform.android && defaultTargetPlatform != TargetPlatform.iOS) return;
    if (_ready || _initRunning || _disposed) return;
    if (!_observing) {
      _observing = true;
      WidgetsBinding.instance.addObserver(this);
    }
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
    _initRunning = true;
    _initFailed = false;
    try {
      // Play's pre-launch report: robots on Test Lab devices must never see
      // a live ad (their taps count as invalid traffic). Checked once.
      _onTestLab ??= await _testLabCheck();
      if (_onTestLab! || _disposed) {
        if (_onTestLab!) debugPrint('Ads off: Firebase Test Lab device (pre-launch report)');
        return;
      }
      // iPhone with the tracking question off (AppConfig.askIosTracking): skip
      // Google's consent screens (they include the "stay free" tracking
      // explainer) unless the law requires consent first (EEA/UK viewers).
      final quietIos = _isIos && !AppConfig.askIosTracking;
      await _gatherConsent(showForm: !quietIos && !_formAttempted);
      if (quietIos && !_formAttempted && !await ConsentInformation.instance.canRequestAds()) {
        await _gatherConsent(showForm: true);
      }
      // iOS: Apple's tracking prompt right after the consent form, before any
      // ad request (no-op if already answered or on Android).
      if (AppConfig.askIosTracking) await PlatformExtras.requestTracking();
      if (_disposed) return;
      _consentChecks++;
      notifyListeners();
      if (!await ConsentInformation.instance.canRequestAds()) {
        debugPrint('Ads: consent does not allow requesting ads');
        _initFailed = true;
        return;
      }
      await MobileAds.instance.updateRequestConfiguration(requestConfiguration());
      await MobileAds.instance.initialize();
      if (_disposed) return;
      _ready = true;
      notifyListeners();
      _loadInterstitial();
      _loadRewarded();
    } catch (e) {
      _initFailed = true;
      debugPrint('Ads disabled: $e');
    } finally {
      _initRunning = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed || _disposed) return;
    if (_initFailed) {
      unawaited(init());
    } else {
      dropStaleAds();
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
            if (error != null) {
              debugPrint('Consent form: ${error.message}');
            } else {
              _formAttempted = true;
            }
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

  /// Disposes cached ads older than [maxAdAge] and loads fresh ones. Runs on
  /// resume, before showing, and from a timer.
  void dropStaleAds() {
    final now = DateTime.now();
    var changed = false;
    if (_interstitial != null && _interstitialAt != null && isStale(_interstitialAt!, now)) {
      _interstitial!.dispose();
      _interstitial = null;
      _interstitialAt = null;
      changed = true;
      _loadInterstitial();
    }
    if (_rewarded != null && _rewardedAt != null && isStale(_rewardedAt!, now)) {
      _rewarded!.dispose();
      _rewarded = null;
      _rewardedAt = null;
      changed = true;
      _loadRewarded();
    }
    if (_nextUpAd != null && _nextUpAt != null && isStale(_nextUpAt!, now)) {
      _nextUpAd!.dispose();
      _nextUpAd = null;
      _nextUpAt = null;
    }
    _scheduleExpiry();
    if (changed && !_disposed) notifyListeners();
  }

  /// One timer for the oldest cached ad.
  void _scheduleExpiry() {
    _expiry?.cancel();
    if (_disposed) return;
    final times = [_interstitialAt, _rewardedAt, _nextUpAt].whereType<DateTime>();
    if (times.isEmpty) return;
    final oldest = times.reduce((a, b) => a.isBefore(b) ? a : b);
    final left = maxAdAge - DateTime.now().difference(oldest);
    _expiry = Timer(left.isNegative ? Duration.zero : left, dropStaleAds);
  }

  void _loadInterstitial() {
    if (_disposed || !_ready || _interstitial != null) return;
    InterstitialAd.load(
      adUnitId: AppConfig.interstitialUnitId,
      request: const AdRequest(),
      adLoadCallback: InterstitialAdLoadCallback(
        onAdLoaded: (ad) {
          if (_disposed) {
            ad.dispose();
            return;
          }
          _interstitial = ad;
          _interstitialAt = DateTime.now();
          _interstitialAttempt = 0;
          _scheduleExpiry();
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
          if (_disposed) {
            ad.dispose();
            return;
          }
          _rewarded = ad;
          _rewardedAt = DateTime.now();
          _rewardedAttempt = 0;
          _scheduleExpiry();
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
    dropStaleAds();
    final ad = _interstitial;
    policy.onShown(DateTime.now());
    if (!enabled || ad == null) {
      _loadInterstitial();
      return false;
    }
    _interstitial = null;
    _interstitialAt = null;
    final done = Completer<bool>();
    ad.fullScreenContentCallback = FullScreenContentCallback(
      onAdDismissedFullScreenContent: (ad) {
        ad.dispose();
        _loadInterstitial();
        Analytics.I.interstitialShown();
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
    dropStaleAds();
    final ad = _rewarded;
    if (!enabled || ad == null) {
      _loadRewarded();
      if (!kReleaseMode && !_ready) {
        await Future<void>.delayed(const Duration(milliseconds: 600));
        return true;
      }
      return false;
    }
    // No user id yet: keep the ad for when SSV can be attached.
    if (!ssvUserReady) return false;
    _rewarded = null;
    _rewardedAt = null;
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
        // Rounds the template's icon / call-to-action (iOS), not the ad view:
        // never clip the AdWidget itself (AdChoices sits in its corner).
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

  // ---- NextUp sponsored card: loaded while the episode plays ----

  NativeAd? _nextUpAd;
  DateTime? _nextUpAt;
  bool _nextUpLoading = false;
  DateTime? _nextUpFailedAt;

  /// Starts loading the small NextUp native ad (call near the end of an
  /// episode). No-op when one is cached or loading, ads are off, or the
  /// last try failed under a minute ago.
  void preloadNextUpAd() {
    if (_disposed || _nextUpLoading || !enabled) return;
    final failed = _nextUpFailedAt;
    if (failed != null && DateTime.now().difference(failed) < const Duration(minutes: 1)) return;
    final at = _nextUpAt;
    if (_nextUpAd != null && at != null && !isStale(at, DateTime.now())) return;
    _nextUpAd?.dispose();
    _nextUpAd = null;
    _nextUpAt = null;
    _nextUpLoading = true;
    final ad = createNativeAd(
      templateType: TemplateType.small,
      dark: false,
      onLoaded: (ad) {
        _nextUpLoading = false;
        if (_disposed) {
          ad.dispose();
          return;
        }
        _nextUpAd = ad;
        _nextUpAt = DateTime.now();
        _scheduleExpiry();
      },
      onFailed: () {
        _nextUpLoading = false;
        _nextUpFailedAt = DateTime.now();
      },
    );
    if (ad == null) _nextUpLoading = false;
  }

  /// The preloaded NextUp ad if it is loaded and fresh, else null. The
  /// caller owns it from now on and must dispose it.
  NativeAd? takeNextUpAd() {
    final ad = _nextUpAd;
    final at = _nextUpAt;
    if (ad == null || at == null) return null;
    _nextUpAd = null;
    _nextUpAt = null;
    if (!enabled || isStale(at, DateTime.now())) {
      ad.dispose();
      return null;
    }
    return ad;
  }

  @override
  void dispose() {
    _disposed = true;
    if (_observing) WidgetsBinding.instance.removeObserver(this);
    _expiry?.cancel();
    _interstitialRetry?.cancel();
    _rewardedRetry?.cancel();
    _interstitial?.dispose();
    _rewarded?.dispose();
    _nextUpAd?.dispose();
    super.dispose();
  }
}
