// Store-compliance guards: platform store wording, stale ads, SSV user id,
// release demo-feed guard, hidden reminder, no placeholder trial.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kahani/app/routes.dart';
import 'package:kahani/config.dart';
import 'package:kahani/data/content_repository.dart';
import 'package:kahani/l10n/strings.dart';
import 'package:kahani/screens/money/premium_screen.dart';
import 'package:kahani/services/ad_service.dart';
import 'package:kahani/state/user_prefs.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_app.dart';

void main() {
  group('store names follow the platform', () {
    tearDown(() => debugDefaultTargetPlatformOverride = null);

    for (final s in [S.en, S.hi]) {
      test('iPhone (${s.lang}): Apple wording, never Play Store', () {
        debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        final texts = [s.autoRenewNote, s.thenPrice('₹999/yr'), s.deleteAccountBody];
        for (final t in texts) {
          expect(t, isNot(contains('Play')));
          expect(t, contains('App Store'));
        }
        expect(s.autoRenewNote, contains('Apple ID'));
        if (s == S.en) expect(s.autoRenewNote, startsWith('Payment will be charged to your Apple ID account'));
      });

      test('Android (${s.lang}): Google Play, never App Store', () {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        for (final t in [s.autoRenewNote, s.thenPrice('₹999/yr'), s.deleteAccountBody]) {
          expect(t, isNot(contains('App Store')));
          expect(t, isNot(contains('Apple')));
          expect(t, contains('Google Play'));
        }
      });
    }
  });

  group('ads', () {
    test('cached ads expire after 55 minutes', () {
      final t0 = DateTime(2026, 1, 1, 12);
      expect(AdService.maxAdAge, const Duration(minutes: 55));
      expect(AdService.isStale(t0, t0.add(const Duration(minutes: 54, seconds: 59))), isFalse);
      expect(AdService.isStale(t0, t0.add(const Duration(minutes: 55))), isTrue);
      expect(AdService.isStale(t0, t0.add(const Duration(hours: 3))), isTrue);
    });

    test('the release test-unit guard covers the banner too', () {
      expect(AppConfig.bannerUnitId, startsWith(AppConfig.testAdPublisher));
      expect(AppConfig.usesTestAdUnits, isTrue);
    });

    test('no NextUp ad or rewarded ad before the SDK is ready', () {
      final ads = AdService(isPremium: () => false, userId: () => null);
      ads.preloadNextUpAd(); // ads off: no-op, no crash
      expect(ads.takeNextUpAd(), isNull);
      expect(ads.rewardedReady, isFalse);
      // No server-checked playback in tests (no backend): no user id needed.
      expect(AppConfig.securePlayback, isFalse);
      expect(ads.ssvUserReady, isTrue);
      var notified = 0;
      ads.addListener(() => notified++);
      ads.userChanged();
      expect(notified, 1);
      ads.dispose();
    });
  });

  group('content', () {
    test('release builds refuse the demo feed unless allowed', () {
      expect(demoFeedAllowed(release: false, allowDemoFeed: false), isTrue);
      expect(demoFeedAllowed(release: true, allowDemoFeed: false), isFalse);
      expect(demoFeedAllowed(release: true, allowDemoFeed: true), isTrue);
    });

    test('an unconfigured release repository never returns content', () {
      expect(const UnconfiguredContentRepository().fetch(), throwsStateError);
    });
  });

  test('daily reminder is off by default and its row is hidden', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = UserPrefs(await SharedPreferences.getInstance());
    expect(prefs.reminder, isFalse);
    expect(UserPrefs.remindersAvailable, isFalse);
  });

  testWidgets('paywall without a store package never promises a free trial', (tester) async {
    await bootApp(tester, storage: returningViewer);
    await passSplash(tester);
    unawaited(AppNav.navigatorKey.currentState!.push(MaterialPageRoute<void>(builder: (_) => const PremiumScreen())));
    await advance(tester);
    expect(find.byType(PremiumScreen), findsOneWidget);
    expect(find.textContaining('free trial'), findsNothing);
    expect(find.text(S.en.subscribe), findsOneWidget);
    expectNoErrors(tester);
    await shutDown(tester);
  });
}
