// Store-compliance fixes (app lane): guest data deletion and support ID,
// report-an-ad and complaint routes, Test Lab ad guard, ad content rating,
// first-run consent before analytics, paywall purchase states, the Home
// banner's reserved space and the Instagram logo kept out of Kahani's own UI.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kahani/app/shell.dart';
import 'package:kahani/config.dart';
import 'package:kahani/design/widgets/widgets.dart';
import 'package:kahani/l10n/strings.dart';
import 'package:kahani/screens/home/home_screen.dart';
import 'package:kahani/screens/profile/profile_screen.dart';
import 'package:kahani/services/analytics.dart';
import 'package:kahani/services/auth_service.dart';
import 'package:kahani/services/social_sign_in.dart';
import 'package:kahani/state/user_prefs.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_app.dart';

const s = S.en;

String _jwt(Map<String, Object> claims) {
  String part(Object o) => base64Url.encode(utf8.encode(jsonEncode(o))).replaceAll('=', '');
  return '${part({'alg': 'HS256'})}.${part(claims)}.sig';
}

class _NoSocial implements SocialSignIn {
  @override
  Future<void> prepare() async {}
  @override
  Future<String?> appleAuthorizationCode() async => null;
  @override
  bool get googleReady => false;
  @override
  bool get appleReady => false;
  @override
  Future<SocialCredential?> google() async => null;
  @override
  Future<SocialCredential?> apple() async => null;
  @override
  Future<void> signOut() async {}
}

final _exp = DateTime.now().toUtc().add(const Duration(hours: 1)).millisecondsSinceEpoch ~/ 1000;

http.Response _session(String id) => http.Response(
  jsonEncode({
    'access_token': _jwt({'sub': id, 'exp': _exp, 'is_anonymous': true}),
    'refresh_token': 'r',
    'expires_in': 3600,
    'user': {'id': id, 'is_anonymous': true},
  }),
  200,
);

/// A backend-mode guest: anonymous sign-in gives guest-1, then guest-2.
Future<(AuthService, List<String>)> _guest(Directory dir, {int deleteStatus = 200}) async {
  var signups = 0;
  final log = <String>[];
  final auth = AuthService(
    await SharedPreferences.getInstance(),
    client: MockClient((req) async {
      log.add('${req.method} ${req.url.path} ${req.headers['Authorization'] ?? ''}');
      if (req.url.path == '/auth/v1/signup') return _session('guest-${++signups}');
      if (req.url.path == '/functions/v1/delete-account') return http.Response('{"deleted":true}', deleteStatus);
      return http.Response('', 404);
    }),
    baseDir: () async => dir,
    backend: true,
    functionsUrl: 'https://proj.supabase.co/functions/v1',
    social: _NoSocial(),
  );
  await auth.ensureSession();
  return (auth, log);
}

void main() {
  late Directory dir;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    dir = await Directory.systemTemp.createTemp('kahani_compliance_');
  });
  tearDown(() async {
    await Future<void>.delayed(const Duration(milliseconds: 150));
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  group('guests can delete their server data', () {
    test('an anonymous guest is deleted on the server, then continues as a new guest', () async {
      final (auth, log) = await _guest(dir);
      expect(auth.isSignedIn, isFalse);
      expect(auth.isServerGuest, isTrue);
      expect(auth.userId, 'guest-1');
      expect(await auth.deleteAccount(), DeleteAccountResult.deleted);
      final call = log.singleWhere((l) => l.contains('delete-account'));
      expect(call, contains('Bearer ${_jwt({'sub': 'guest-1', 'exp': _exp, 'is_anonymous': true})}'));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(auth.userId, 'guest-2', reason: 'a fresh guest ID');
      expect(auth.isServerGuest, isTrue);
    });

    test('a server error keeps the guest as it was', () async {
      final (auth, _) = await _guest(dir, deleteStatus: 500);
      expect(await auth.deleteAccount(), DeleteAccountResult.failed);
      expect(auth.userId, 'guest-1');
    });

    test('demo mode has no server guest to delete', () async {
      final auth = AuthService(
        await SharedPreferences.getInstance(),
        client: MockClient((req) async => fail('no network in demo')),
        baseDir: () async => dir,
        backend: false,
        social: _NoSocial(),
      );
      expect(auth.isServerGuest, isFalse);
      expect(await auth.deleteAccount(), DeleteAccountResult.failed);
    });
  });

  group('Profile for a guest', () {
    tearDown(() => AppConfig.debugSupportEmail = null);

    Future<AuthService> pumpProfile(WidgetTester tester) async {
      tester.view.physicalSize = const Size(390 * 3, 1400 * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      AppConfig.debugSupportEmail = 'hello@tracksync.dev';
      final raw = await SharedPreferences.getInstance();
      final prefs = UserPrefs(raw);
      final auth = (await tester.runAsync(() => _guest(dir)))!.$1;
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<UserPrefs>.value(value: prefs),
            ChangeNotifierProvider<AuthService>.value(value: auth),
            ChangeNotifierProvider<ShellController>.value(value: ShellController()),
          ],
          child: const MaterialApp(home: Scaffold(body: ProfileScreen())),
        ),
      );
      await advance(tester, const Duration(milliseconds: 600));
      return auth;
    }

    testWidgets('"Delete my data", a short support ID, Complaints and no ad row', (tester) async {
      final auth = await pumpProfile(tester);
      expect(auth.isServerGuest, isTrue);
      expect(find.text(s.deleteMyData), findsOneWidget);
      expect(find.text(s.deleteAccount), findsNothing, reason: 'guests have no account to delete');
      expect(find.text(s.supportId('GUEST1')), findsOneWidget, reason: 'first 8 characters, no dashes');
      expect(find.text(s.reportAd), findsNothing);
      expect(find.text(s.complaints), findsOneWidget);

      // The confirm sheet speaks about guest data.
      await tester.tap(find.text(s.deleteMyData));
      await advance(tester);
      expect(find.text(s.deleteMyDataTitle), findsOneWidget);
      expect(find.text(s.deleteMyDataBody), findsOneWidget);
      await tester.tap(find.text(s.cancel));
      await advance(tester);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    test('support ID: short, upper case, dashes dropped', () {
      expect(shortSupportId('3f2a9c1e-77b0-4d1a-9e4c-1b2c3d4e5f60'), '3F2A9C1E');
      expect(shortSupportId('abc'), 'ABC');
    });
  });

  group('support e-mails', () {
    tearDown(() => AppConfig.debugSupportEmail = null);

    test('carry the full support ID, the version and the platform', () {
      AppConfig.debugSupportEmail = 'hello@tracksync.dev';
      final body = s.supportMailBody(userId: 'u-123', version: '1.0.0', platform: 'iOS');
      final mail = AppConfig.supportMailto(subject: s.reportAdSubject, body: '${s.reportAdBody}$body')!;
      expect(mail.scheme, 'mailto');
      expect(mail.path, 'hello@tracksync.dev');
      final q = Uri.splitQueryString(mail.query);
      expect(q['subject'], 'Report an ad');
      expect(q['body'], contains('Support ID: u-123'));
      expect(q['body'], contains('Kahani 1.0.0 (iOS)'));
      expect(q['body'], contains('Where did you see the ad'));
      expect(s.grievanceSubject, 'Grievance', reason: 'same subject as the /support and Terms pages');
      // Subject only still works.
      expect(AppConfig.supportMailto(subject: 'x')!.query, 'subject=x');
    });
  });

  group('first-run notice comes before usage data', () {
    test('held: events wait in memory only, then are saved and sent once accepted', () async {
      SharedPreferences.setMockInitialValues({});
      final p = await SharedPreferences.getInstance();
      final sent = <Map<String, dynamic>>[];
      final a = Analytics(
        p,
        accessToken: ({bool forceRefresh = false}) async => 'jwt',
        enabled: true,
        held: true,
        client: MockClient((req) async {
          sent.add(jsonDecode(req.body) as Map<String, dynamic>);
          return http.Response('{}', 200);
        }),
        endpoint: 'https://x.supabase.co/functions/v1/track',
      );
      a.appOpen(newViewer: true);
      await a.flush();
      await a.onPause();
      expect(sent, isEmpty, reason: 'nothing leaves the phone before the notice is accepted');
      expect(p.getString(Analytics.queueKey), isNull, reason: 'nor is it saved');
      expect(a.queued.map((e) => e['n']), ['app_open']);

      a.held = false;
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(sent, hasLength(1));
      expect((sent.single['events'] as List).map((e) => (e as Map)['n']), ['app_open']);
      a.dispose();
    });

    test('the notice describes optional usage statistics and where to opt in', () {
      expect(s.consentNotice, contains('13 or older'));
      expect(s.consentNotice, contains('parent or guardian'));
      expect(S.hi.consentNotice, contains('13 साल'));
      for (final copy in [S.en.consentNotice, S.hi.consentNotice]) {
        expect(copy, isNot(contains('18')));
      }
      expect(s.consentNotice, contains('usage stats and crash reports'));
      expect(s.consentNotice, contains('off by default'));
      expect(s.consentNotice, contains('Profile'));
    });
  });

  testWidgets('Kahani never uses the Instagram logo as its own icon (Home, reel code entry)', (tester) async {
    await bootApp(tester, storage: returningViewer);
    await passSplash(tester);
    await advance(tester, const Duration(seconds: 1));
    bool instaLogo(Widget w) => w is BrandLogo && w.brand == ShareBrand.instagram;
    final list = find.descendant(of: find.byType(HomeScreen), matching: find.byType(Scrollable)).first;
    for (var i = 0; i < 6; i++) {
      expect(find.byWidgetPredicate(instaLogo, skipOffstage: false), findsNothing, reason: 'Home, scroll $i');
      await tester.drag(list, const Offset(0, -500), warnIfMissed: false);
      await advance(tester, const Duration(milliseconds: 300));
    }
    expectNoErrors(tester);
    await shutDown(tester);
  });
}
