// Store-compliance guards: platform store wording, stale ads, SSV user id,
// release demo-feed guard, hidden reminder, no placeholder trial, no invite
// reward, first-run Terms & Privacy notice, usage-data opt-out, configured
// legal links only.
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kahani/app/deep_links.dart';
import 'package:kahani/app/routes.dart';
import 'package:kahani/app/shell.dart';
import 'package:kahani/config.dart';
import 'package:kahani/data/content_repository.dart';
import 'package:kahani/l10n/strings.dart';
import 'package:kahani/screens/insta/from_insta_screen.dart';
import 'package:kahani/screens/money/premium_screen.dart';
import 'package:kahani/screens/onboarding/interests_screen.dart';
import 'package:kahani/screens/onboarding/splash_screen.dart';
import 'package:kahani/screens/profile/profile_screen.dart';
import 'package:kahani/screens/series/series_screen.dart';
import 'package:kahani/services/ad_service.dart';
import 'package:kahani/services/analytics.dart';
import 'package:kahani/services/crash_reporting.dart';
import 'package:kahani/state/catalog.dart';
import 'package:kahani/state/user_prefs.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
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

    // Play News policy / IT Rules: the 'news' genre id is for explainers, never
    // current affairs, so nothing labels it "News" (schema.sql relabels the live row).
    test("the 'news' genre is labelled Explained, never News", () {
      expect(S.en.genreName('news'), 'Explained');
      expect(S.en.genreName('news'), isNot('News'));
      expect(S.hi.genreName('news'), 'जानिए');
      final feed = File('assets/demo_feed.json').readAsStringSync();
      expect(feed.contains('"title_en": "News"'), isFalse, reason: 'demo_feed.json genre label');
      expect(feed.contains('"title": "ख़बरें"'), isFalse, reason: 'demo_feed.json genre label');
      final seed = File('../backend/supabase/seed.sql').readAsStringSync();
      expect(seed.contains("'News'"), isFalse, reason: 'seed.sql genre label');
      final admin = File('../admin/src/api/demoData.ts').readAsStringSync();
      expect(admin.contains("'News'"), isFalse, reason: 'admin demo genre label');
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

  // ---------------------------------------------------------------- invite

  group('invite: plain sharing, no reward (App Store 2.3.1)', () {
    for (final s in [S.en, S.hi]) {
      test('${s.lang}: no Premium / days / reward promise', () {
        for (final t in [s.inviteFriends, s.inviteNote, s.inviteMessage('https://x.workers.dev')]) {
          expect(
            t,
            isNot(contains(RegExp('premium|प्रीमियम|free|फ्री|days|दिन|reward|earn|get ', caseSensitive: false))),
          );
        }
      });
    }

    test('the English note is plain sharing', () => expect(S.en.inviteNote, 'Share Kahani with friends'));
  });

  // ---------------------------------------------------------------- legal links

  group('legal links come from AppConfig only', () {
    tearDown(_clearLegalOverrides);

    test('no value at build time: no link (never a dead kahani.app page)', () {
      expect(AppConfig.termsUrl, isEmpty);
      expect(AppConfig.privacyUrl, isEmpty);
      expect(AppConfig.supportEmail, isEmpty);
      expect(AppConfig.termsUri, isNull);
      expect(AppConfig.privacyUri, isNull);
      expect(AppConfig.supportAddress, isNull);
      expect(AppConfig.supportMailto(subject: 'Hi'), isNull);
      expect(AppConfig.missingLegalConfig, ['TERMS_URL', 'PRIVACY_URL', 'SUPPORT_EMAIL']);
    });

    test('malformed values are treated as missing', () {
      for (final bad in [
        '',
        '  ',
        'kahani',
        'sites.google.com/view/kahani',
        'ftp://x.com/terms',
        'https://',
        'mailto:a@b.co',
      ]) {
        expect(AppConfig.webUri(bad), isNull, reason: bad);
      }
      for (final bad in ['', 'help', 'help@', '@gmail.com', 'a b@gmail.com', 'help@gmail', '[SUPPORT_EMAIL]']) {
        expect(AppConfig.emailAddress(bad), isNull, reason: bad);
      }
    });

    test('configured values become links', () {
      _setLegalOverrides();
      expect(AppConfig.termsUri.toString(), 'https://sites.google.com/view/kahani/terms');
      expect(AppConfig.privacyUri.toString(), 'https://sites.google.com/view/kahani/privacy');
      expect(AppConfig.supportAddress, 'kahani.help@gmail.com');
      final mail = AppConfig.supportMailto(subject: 'Kahani feedback')!;
      expect(mail.scheme, 'mailto');
      expect(mail.path, 'kahani.help@gmail.com');
      expect(mail.query, 'subject=Kahani%20feedback');
      expect(AppConfig.missingLegalConfig, isEmpty);
    });

    test('no hardcoded kahani.app legal pages or support address in lib/', () {
      final hits = <String>[];
      for (final f in Directory('lib').listSync(recursive: true).whereType<File>()) {
        if (!f.path.endsWith('.dart')) continue;
        final src = f.readAsStringSync();
        for (final bad in ['kahani.app/terms', 'kahani.app/privacy', 'help@kahani.app']) {
          if (src.contains(bad)) hits.add('${f.path}: $bad');
        }
      }
      expect(hits, isEmpty);
    });

    testWidgets('Profile hides Terms, Privacy and Help when not configured', (tester) async {
      await bootApp(tester, storage: returningViewer);
      await passSplash(tester);
      await goToTab(tester, AppTab.profile);
      await _scrollProfileToEnd(tester);
      expect(find.text(S.en.termsOfUse), findsNothing);
      expect(find.text(S.en.privacyPolicy), findsNothing);
      expect(find.text(S.en.helpFeedback), findsNothing);
      // Sharing and the usage switch are always there.
      expect(find.text(S.en.inviteNote), findsOneWidget);
      expect(find.text(S.en.shareUsageData), findsOneWidget);
      expectNoErrors(tester);
      await shutDown(tester);
    });

    testWidgets('Profile shows them when configured', (tester) async {
      _setLegalOverrides();
      await bootApp(tester, storage: returningViewer);
      await passSplash(tester);
      await goToTab(tester, AppTab.profile);
      await _scrollProfileToEnd(tester);
      expect(find.text(S.en.termsOfUse), findsOneWidget);
      expect(find.text(S.en.privacyPolicy), findsOneWidget);
      expect(find.text(S.en.helpFeedback), findsOneWidget);
      expectNoErrors(tester);
      await shutDown(tester);
    });

    testWidgets('paywall: no Terms / Privacy links when not configured', (tester) async {
      await bootApp(tester, storage: returningViewer);
      await passSplash(tester);
      unawaited(AppNav.navigatorKey.currentState!.push(MaterialPageRoute<void>(builder: (_) => const PremiumScreen())));
      await advance(tester);
      expect(find.text(S.en.termsShort), findsNothing);
      expect(find.text(S.en.privacyShort), findsNothing);
      expectNoErrors(tester);
      await shutDown(tester);
    });
  });

  // ---------------------------------------------------------------- consent notice

  group('first-run Terms & Privacy notice', () {
    tearDown(_clearLegalOverrides);

    testWidgets('new viewer: Interests shows it with tappable links; Skip records acceptance', (tester) async {
      _setLegalOverrides();
      final prefs = await bootApp(tester);
      await passSplash(tester);
      expect(find.byType(InterestsScreen), findsOneWidget);
      expect(prefs.legalAccepted, isFalse);
      final notice = find.byKey(const ValueKey('legal-notice'));
      expect(notice, findsOneWidget);
      expect(_noticeText(tester), S.en.consentNotice.replaceAll('Privacy Policy', 'Privacy Policy'));
      expect(S.en.consentNotice, contains('18 or older'));
      final links = _linkSpans(tester);
      expect(links.keys, containsAll([S.en.terms, 'Privacy Policy']));

      await tester.tap(find.text(S.en.skip));
      await advance(tester, const Duration(seconds: 2));
      expect(prefs.legalAccepted, isTrue);
      expect(prefs.legalAcceptedAt, isNotNull);
      expect(tester.takeException(), isNull);
      await shutDown(tester);
    });

    testWidgets('links not configured: the notice is plain text (no dead links)', (tester) async {
      await bootApp(tester);
      await passSplash(tester);
      expect(find.byKey(const ValueKey('legal-notice')), findsOneWidget);
      expect(_linkSpans(tester), isEmpty);
      expectNoErrors(tester);
      await shutDown(tester);
    });

    testWidgets('accepted once: never shown again', (tester) async {
      await bootApp(tester, storage: {UserPrefs.kLegalAccepted: '2026-12-13T10:00:00.000Z'});
      await passSplash(tester);
      expect(find.byType(InterestsScreen), findsOneWidget);
      expect(find.byKey(const ValueKey('legal-notice')), findsNothing);
      expectNoErrors(tester);
      await shutDown(tester);
    });

    testWidgets('first open from an Instagram link: FromInsta shows it; leaving accepts', (tester) async {
      final prefs = await bootApp(tester);
      tester.element(find.byType(SplashScreen)).read<DeepLinkController>().handle(Uri.parse('kahani://code/K482'));
      await passSplash(tester);
      expect(find.byType(FromInstaScreen), findsOneWidget);
      expect(find.byKey(const ValueKey('legal-notice')), findsOneWidget);
      expect(prefs.legalAccepted, isFalse);

      AppNav.navigatorKey.currentState!.pop();
      await advance(tester);
      expect(find.byType(FromInstaScreen), findsNothing);
      expect(prefs.legalAccepted, isTrue);
      expectNoErrors(tester);
      await shutDown(tester);
    });

    testWidgets('first open from a link: a page pushed on top (a part) also accepts', (tester) async {
      final prefs = await bootApp(tester);
      tester.element(find.byType(SplashScreen)).read<DeepLinkController>().handle(Uri.parse('kahani://code/K482'));
      await passSplash(tester);
      expect(find.byType(FromInstaScreen), findsOneWidget);
      expect(prefs.legalAccepted, isFalse);

      unawaited(AppNav.navigatorKey.currentState!.push(MaterialPageRoute<void>(builder: (_) => const SizedBox())));
      await advance(tester);
      expect(prefs.legalAccepted, isTrue);
      expectNoErrors(tester);
      await shutDown(tester);
    });

    testWidgets('first open from a series link: Series shows it', (tester) async {
      final prefs = await bootApp(tester);
      final catalog = tester.element(find.byType(SplashScreen)).read<Catalog>();
      await catalog.whenReady();
      tester
          .element(find.byType(SplashScreen))
          .read<DeepLinkController>()
          .handle(Uri.parse('kahani://series/${catalog.series.first.id}'));
      await passSplash(tester);
      expect(find.byType(SeriesScreen), findsOneWidget);
      expect(find.byKey(const ValueKey('legal-notice')), findsOneWidget);
      expect(prefs.legalAccepted, isFalse);
      expectNoErrors(tester);
      await shutDown(tester);
      expect(prefs.legalAccepted, isTrue);
    });

    test('acceptance keeps the first time', () async {
      SharedPreferences.setMockInitialValues({});
      var now = DateTime.utc(2026, 12, 13, 9);
      final prefs = UserPrefs(await SharedPreferences.getInstance(), clock: () => now);
      expect(prefs.legalAccepted, isFalse);
      await prefs.acceptLegal();
      now = now.add(const Duration(days: 3));
      await prefs.acceptLegal();
      expect(prefs.legalAcceptedAt, DateTime.utc(2026, 12, 13, 9));
      final again = UserPrefs(await SharedPreferences.getInstance());
      expect(again.legalAccepted, isTrue);
    });
  });

  // ---------------------------------------------------------------- usage data

  group('usage data opt-out (analytics + crash reports)', () {
    test('Crashlytics is off natively until the Dart side turns it on (after the notice)', () {
      final manifest = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
      expect(
        RegExp(
          r'<meta-data\s+android:name="firebase_crashlytics_collection_enabled"\s+android:value="false"\s*/>',
        ).hasMatch(manifest),
        isTrue,
        reason: 'AndroidManifest.xml must default Crashlytics collection to off',
      );
      final plist = File('ios/Runner/Info.plist').readAsStringSync();
      expect(
        RegExp(r'<key>FirebaseCrashlyticsCollectionEnabled</key>\s*<false/>').hasMatch(plist),
        isTrue,
        reason: 'Info.plist must default Crashlytics collection to off',
      );
    });

    test('on by default, saved', () async {
      SharedPreferences.setMockInitialValues({});
      final sp = await SharedPreferences.getInstance();
      final prefs = UserPrefs(sp);
      expect(prefs.shareUsageData, isTrue);
      await prefs.setShareUsageData(false);
      expect(UserPrefs(sp).shareUsageData, isFalse);
    });

    test('opted out at start-up: nothing queued, stored or sent; an old queue is dropped', () async {
      SharedPreferences.setMockInitialValues({Analytics.queueKey: '{"seq":1,"q":[{"n":"app_open","t":1}]}'});
      final sp = await SharedPreferences.getInstance();
      var posts = 0;
      final a = Analytics(
        sp,
        accessToken: ({bool forceRefresh = false}) async => 'jwt',
        enabled: true,
        allowed: false,
        client: MockClient((_) async {
          posts++;
          return http.Response('{}', 200);
        }),
        endpoint: 'https://x.supabase.co/functions/v1/track',
      );
      a
        ..appOpen(newViewer: true)
        ..installChecked()
        ..adUnlock()
        ..share('whatsappStatus')
        ..searchCodeUsed();
      await a.onPause();
      await a.flush();
      expect(a.queued, isEmpty);
      expect(posts, 0);
      expect(sp.getString(Analytics.queueKey), isNull);
      expect(sp.getBool(Analytics.seenKey), isNull);
      a.dispose();
    });

    test('switching off asks the server to delete the analytics record (rpc/analytics_forget)', () async {
      SharedPreferences.setMockInitialValues({});
      final sp = await SharedPreferences.getInstance();
      final calls = <http.Request>[];
      final a = Analytics(
        sp,
        accessToken: ({bool forceRefresh = false}) async => 'jwt-user',
        enabled: true,
        client: MockClient((req) async {
          calls.add(req);
          return http.Response('true', 200);
        }),
        endpoint: 'https://x.supabase.co/functions/v1/track',
        forgetEndpoint: 'https://x.supabase.co/rest/v1/rpc/analytics_forget',
      );
      a.allowed = false;
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      final forget = calls.where((r) => r.url.path == '/rest/v1/rpc/analytics_forget').toList();
      expect(forget, hasLength(1));
      expect(forget.single.method, 'POST');
      expect(forget.single.headers['Authorization'], 'Bearer jwt-user');
      // Switching back on does not call it again; off again does.
      a.allowed = true;
      a.allowed = false;
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(calls.where((r) => r.url.path.endsWith('analytics_forget')), hasLength(2));
      a.dispose();

      // Best effort: offline or no token never throws.
      final offline = Analytics(
        sp,
        accessToken: ({bool forceRefresh = false}) async => 'jwt',
        enabled: true,
        client: MockClient((_) async => throw const SocketException('offline')),
        forgetEndpoint: 'https://x.supabase.co/rest/v1/rpc/analytics_forget',
      );
      expect(await offline.forget(), isFalse);
      offline.dispose();
      final noToken = Analytics(
        sp,
        accessToken: ({bool forceRefresh = false}) async => null,
        enabled: true,
        client: MockClient((_) async => fail('no token: no call')),
        forgetEndpoint: 'https://x.supabase.co/rest/v1/rpc/analytics_forget',
      );
      expect(await noToken.forget(), isFalse);
      noToken.dispose();
    });

    test('switching off drops the waiting queue; back on starts fresh', () async {
      SharedPreferences.setMockInitialValues({});
      final sp = await SharedPreferences.getInstance();
      var posts = 0;
      final a = Analytics(
        sp,
        accessToken: ({bool forceRefresh = false}) async => 'jwt',
        enabled: true,
        client: MockClient((_) async {
          posts++;
          return http.Response('{}', 200);
        }),
        endpoint: 'https://x.supabase.co/functions/v1/track',
      );
      a
        ..adUnlock()
        ..paywallView();
      a.dispose(); // saves the queue
      expect(sp.getString(Analytics.queueKey), isNotNull);
      a.allowed = false;
      expect(a.queued, isEmpty);
      await Future<void>.delayed(Duration.zero);
      expect(sp.getString(Analytics.queueKey), isNull);
      a.adUnlock();
      await a.flush();
      expect(posts, 0);
      a.allowed = true;
      a.adUnlock();
      await a.flush();
      expect(posts, 1);
      a.dispose();
    });

    test('switched off while a batch is on its way: nothing is kept; back on, new events survive', () async {
      SharedPreferences.setMockInitialValues({});
      final sp = await SharedPreferences.getInstance();
      final gate = Completer<void>();
      var posts = 0;
      final a = Analytics(
        sp,
        accessToken: ({bool forceRefresh = false}) async => 'jwt',
        enabled: true,
        client: MockClient((_) async {
          posts++;
          if (posts == 1) await gate.future;
          return http.Response('{}', 200);
        }),
        endpoint: 'https://x.supabase.co/functions/v1/track',
      );
      a.adUnlock();
      final sending = a.flush();
      await Future<void>.delayed(Duration.zero);
      a.allowed = false;
      a.allowed = true;
      a.paywallView();
      gate.complete();
      await sending;
      expect(a.queued.map((e) => e['n']), ['paywall_view']);
      a.dispose();
    });

    test('crash reports follow the switch (no Firebase in tests: no crash)', () async {
      await CrashReporting.setCollectionEnabled(false);
      expect(CrashReporting.collecting, isFalse);
      CrashReporting.setUser('u1'); // no-op
      await CrashReporting.setCollectionEnabled(true);
      expect(CrashReporting.collecting, isTrue);
    });

    testWidgets('Profile switch turns analytics and crash reports off and on', (tester) async {
      final prefs = await bootApp(
        tester,
        storage: {...returningViewer, UserPrefs.kLegalAccepted: '2026-12-01T10:00:00.000Z'},
      );
      await passSplash(tester);
      expect(Analytics.I.allowed, isTrue);
      await goToTab(tester, AppTab.profile);
      await _scrollProfileToEnd(tester);
      expect(find.text(S.en.shareUsageNote), findsOneWidget);
      // Ad consent stays with Google's form; this switch is ours.
      await tester.tap(find.text(S.en.shareUsageData));
      await advance(tester);
      expect(prefs.shareUsageData, isFalse);
      expect(Analytics.I.allowed, isFalse);
      expect(CrashReporting.collecting, isFalse);
      await tester.tap(find.text(S.en.shareUsageData));
      await advance(tester);
      expect(prefs.shareUsageData, isTrue);
      expect(Analytics.I.allowed, isTrue);
      expect(CrashReporting.collecting, isTrue);
      expectNoErrors(tester);
      await shutDown(tester);
    });

    testWidgets('crash reports stay off until the first-run notice is accepted', (tester) async {
      final prefs = await bootApp(tester, storage: returningViewer);
      await passSplash(tester);
      expect(prefs.legalAccepted, isFalse);
      expect(Analytics.I.held, isTrue, reason: 'events only in memory');
      await goToTab(tester, AppTab.profile);
      await _scrollProfileToEnd(tester);
      await tester.tap(find.text(S.en.shareUsageData));
      await advance(tester);
      await tester.tap(find.text(S.en.shareUsageData));
      await advance(tester);
      expect(prefs.shareUsageData, isTrue);
      expect(CrashReporting.collecting, isFalse, reason: 'switch on, notice not accepted yet');
      await prefs.acceptLegal();
      await advance(tester);
      expect(CrashReporting.collecting, isTrue);
      expect(Analytics.I.held, isFalse);
      expectNoErrors(tester);
      await shutDown(tester);
    });

    testWidgets('opted out before: the app starts with analytics off', (tester) async {
      await bootApp(tester, storage: {...returningViewer, UserPrefs.kShareUsage: false});
      await passSplash(tester);
      expect(Analytics.I.allowed, isFalse);
      await shutDown(tester);
    });
  });
}

void _setLegalOverrides() {
  AppConfig.debugTermsUrl = 'https://sites.google.com/view/kahani/terms';
  AppConfig.debugPrivacyUrl = 'https://sites.google.com/view/kahani/privacy';
  AppConfig.debugSupportEmail = 'kahani.help@gmail.com';
}

void _clearLegalOverrides() {
  AppConfig.debugTermsUrl = null;
  AppConfig.debugPrivacyUrl = null;
  AppConfig.debugSupportEmail = null;
}

Future<void> _scrollProfileToEnd(WidgetTester tester) async {
  final list = find.descendant(of: find.byType(ProfileScreen), matching: find.byType(Scrollable)).first;
  await tester.drag(list, const Offset(0, -2000));
  await advance(tester);
}

RichText _noticeRichText(WidgetTester tester) => tester.widget<RichText>(
  find.descendant(of: find.byKey(const ValueKey('legal-notice')), matching: find.byType(RichText)).first,
);

String _noticeText(WidgetTester tester) => _noticeRichText(tester).text.toPlainText();

/// Text of every span in the notice that has a tap recognizer.
Map<String, Object> _linkSpans(WidgetTester tester) {
  final out = <String, Object>{};
  _noticeRichText(tester).text.visitChildren((span) {
    if (span is TextSpan && span.recognizer != null && span.text != null) out[span.text!] = span.recognizer!;
    return true;
  });
  return out;
}
