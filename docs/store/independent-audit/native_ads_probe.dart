// Historical probe for the previous paid implementation. For the free app use app/test/native_free_smoke.dart.
// Debug-only, isolated device probe. Copy into lib/ in a disposable build.
// Use Google's sample app IDs in both native hosts. Do not use a production
// configuration, attach an account, display ads or simulate ad interaction.
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:kahani/config.dart';
import 'package:kahani/services/ad_service.dart';

void logProbe(String message) => debugPrintSynchronously('KAHANI_AD_QA $message');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(
    const Directionality(
      textDirection: TextDirection.ltr,
      child: ColoredBox(
        color: Color(0xFF211E20),
        child: Center(
          child: Text('Kahani · Test ads only', style: TextStyle(color: Color(0xFFFFFFFF), fontSize: 19)),
        ),
      ),
    ),
  );
  await WidgetsBinding.instance.endOfFrame;
  try {
    await probe().timeout(const Duration(seconds: 110));
    logProbe('FINISHED');
  } catch (e, stack) {
    logProbe('ERROR ${e.runtimeType} ${stack.toString().split('\n').first}');
  }
}

Future<void> traffic(String phase) async {
  if (!Platform.isAndroid) return;
  try {
    final counters = await const MethodChannel('kahani/qa').invokeListMethod<int>('counters');
    logProbe('$phase uidTxRx=$counters');
  } on MissingPluginException {
    logProbe('$phase no counters');
  }
}

Future<void> probe() async {
  final units = [
    AppConfig.bannerUnitId,
    AppConfig.interstitialUnitId,
    AppConfig.rewardedUnitId,
    AppConfig.nativeUnitId,
  ];
  if (!kDebugMode ||
      AppConfig.hasBackend ||
      AppConfig.hasMediaCdn ||
      AppConfig.revenueCatKey.isNotEmpty ||
      AppConfig.askIosTracking ||
      !AppConfig.adsEnabled ||
      !units.every((id) => id.startsWith('ca-app-pub-3940256099942544/'))) {
    throw StateError('Requires isolated Google sample configuration');
  }
  var premium = false;
  final service = AdService(isPremium: () => premium);
  final consent = ConsentInformation.instance;
  logProbe(
    'START ${Platform.operatingSystem} testOnly=true initialEnabled=${service.enabled} npa=${AdService.adRequest.nonPersonalizedAds}',
  );
  await traffic('start');
  await Future<void>.delayed(const Duration(seconds: 3));
  await traffic('beforeInit');
  await service.init().timeout(const Duration(seconds: 50));
  final allowed = await consent.canRequestAds();
  final status = await consent.getConsentStatus();
  logProbe(
    'status=$status allowed=$allowed enabled=${service.enabled} testLab=${service.onTestLab} choices=${await service.privacyOptionsRequired()}',
  );
  await traffic('postInit');
  if (!service.enabled) {
    logProbe(
      'STOP noAdRequest=${!service.rewardedReady && !service.interstitialReady && service.createNativeAd(onLoaded: (_) {}) == null}',
    );
    service.dispose();
    return;
  }
  if (!allowed || AdService.adRequest.nonPersonalizedAds != true) throw StateError('Fail closed');
  await readback();
  String bannerState = 'pending';
  String nativeState = 'pending';
  final banner = BannerAd(
    adUnitId: AppConfig.bannerUnitId,
    size: AdSize.banner,
    request: AdService.adRequest,
    listener: BannerAdListener(
      onAdLoaded: (ad) {
        bannerState = 'loaded';
      },
      onAdFailedToLoad: (ad, error) {
        bannerState = 'failed${error.code}';
      },
    ),
  );
  final native = service.createNativeAd(
    onLoaded: (ad) {
      nativeState = 'loaded';
    },
    onFailed: () {
      nativeState = 'failed';
    },
  );
  await banner.load();
  for (int i = 0; i < 25; i++) {
    if (bannerState != 'pending' && nativeState != 'pending' && service.rewardedReady && service.interstitialReady) {
      break;
    }
    await Future<void>.delayed(const Duration(seconds: 1));
  }
  logProbe(
    'banner=$bannerState native=$nativeState interstitial=${service.interstitialReady} rewarded=${service.rewardedReady}',
  );
  await traffic('postLoad');
  await banner.dispose();
  if (nativeState != 'failed') await native?.dispose();
  final generation = service.adGeneration;
  premium = true;
  service.userChanged();
  logProbe(
    'premium enabled=${service.enabled} nativeBlocked=${service.createNativeAd(onLoaded: (_) {}) == null} interstitial=${service.interstitialReady} rewarded=${service.rewardedReady} invalidated=${service.adGeneration > generation}',
  );
  service.dispose();
}

Future<void> readback() async {
  try {
    final actual = await MobileAds.instance.getRequestConfiguration();
    logProbe(
      'nativeReadback age=${actual.ageRestrictedTreatment} rating=${actual.maxAdContentRating} sdk=${await MobileAds.instance.getVersionString()}',
    );
  } catch (e) {
    logProbe('readback error ${e.runtimeType}');
  }
}
