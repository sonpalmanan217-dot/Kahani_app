import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

import '../config.dart';
import '../state/rules.dart';

/// AdMob wrapper. Uses Google's test ad units unless real ids are passed
/// with --dart-define (see config.dart). Premium viewers never see ads,
/// and an interstitial only ever shows between stories.
class AdService {
  AdService({required this.isPremium});

  /// Asked fresh each time, so buying Premium stops ads at once.
  final bool Function() isPremium;

  final policy = InterstitialPolicy(
    minGap: Duration(minutes: AppConfig.interstitialGapMinutes),
    every: AppConfig.interstitialEvery,
  );

  bool _ready = false;
  InterstitialAd? _interstitial;
  RewardedAd? _rewarded;

  bool get enabled => AppConfig.adsEnabled && _ready && !isPremium();

  Future<void> init() async {
    if (!AppConfig.adsEnabled || kIsWeb) return;
    try {
      await MobileAds.instance.initialize();
      _ready = true;
      _loadInterstitial();
      _loadRewarded();
    } catch (e) {
      debugPrint('Ads disabled: $e');
    }
  }

  BannerAd? createBanner({required void Function() onFailed}) {
    if (!enabled) return null;
    return BannerAd(
      adUnitId: AppConfig.bannerUnitId,
      size: AdSize.banner,
      request: const AdRequest(),
      listener: BannerAdListener(
        onAdFailedToLoad: (ad, err) {
          ad.dispose();
          onFailed();
        },
      ),
    )..load();
  }

  void _loadInterstitial() {
    InterstitialAd.load(
      adUnitId: AppConfig.interstitialUnitId,
      request: const AdRequest(),
      adLoadCallback: InterstitialAdLoadCallback(
        onAdLoaded: (ad) => _interstitial = ad,
        onAdFailedToLoad: (_) => _interstitial = null,
      ),
    );
  }

  void _loadRewarded() {
    RewardedAd.load(
      adUnitId: AppConfig.rewardedUnitId,
      request: const AdRequest(),
      rewardedAdLoadCallback: RewardedAdLoadCallback(
        onAdLoaded: (ad) => _rewarded = ad,
        onAdFailedToLoad: (_) => _rewarded = null,
      ),
    );
  }

  void onStoryWatched() => policy.onStoryWatched();

  /// Call when the viewer moves to the next story. Completes when the ad is closed
  /// (or at once if no ad is due / loaded).
  Future<void> maybeShowInterstitial() async {
    final now = DateTime.now();
    if (!enabled || !policy.shouldShow(now: now, isPremium: isPremium())) return;
    final ad = _interstitial;
    if (ad == null) return;
    _interstitial = null;
    final done = Completer<void>();
    ad.fullScreenContentCallback = FullScreenContentCallback(
      onAdDismissedFullScreenContent: (ad) {
        ad.dispose();
        _loadInterstitial();
        if (!done.isCompleted) done.complete();
      },
      onAdFailedToShowFullScreenContent: (ad, _) {
        ad.dispose();
        _loadInterstitial();
        if (!done.isCompleted) done.complete();
      },
    );
    policy.onShown(now);
    await ad.show();
    return done.future;
  }

  bool get rewardedReady => enabled && _rewarded != null;

  /// Shows a rewarded ad. Returns true only if the viewer earned the reward.
  Future<bool> showRewarded() async {
    final ad = _rewarded;
    if (!enabled || ad == null) return false;
    _rewarded = null;
    var earned = false;
    final done = Completer<bool>();
    ad.fullScreenContentCallback = FullScreenContentCallback(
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
}
