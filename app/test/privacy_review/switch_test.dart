import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kahani/services/auth_service.dart';
import 'package:kahani/services/social_sign_in.dart';
import 'package:kahani/services/user_sync.dart';
import 'package:kahani/state/user_prefs.dart';
import 'package:shared_preferences/shared_preferences.dart';

String _jwt(Map<String, Object> claims) {
  String part(Object o) => base64Url.encode(utf8.encode(jsonEncode(o))).replaceAll('=', '');
  return '${part({'alg': 'HS256'})}.${part(claims)}.sig';
}

/// Native sheets replaced by canned answers.
class _FakeSocial implements SocialSignIn {
  _FakeSocial({this.cred});

  SocialCredential? cred;
  final bool ready = true;
  bool unavailable = false;
  int sheets = 0;
  int signOuts = 0;

  /// What the Apple re-check for account deletion returns (null = cancelled).
  String? appleCode = 'apple-code';

  Future<SocialCredential?> _sheet() async {
    sheets++;
    if (unavailable) throw const SocialSignInUnavailable('test');
    return cred;
  }

  @override
  Future<void> prepare() async {}
  @override
  Future<String?> appleAuthorizationCode() async {
    sheets++;
    return appleCode;
  }

  @override
  bool get googleReady => ready;
  @override
  bool get appleReady => ready;
  @override
  Future<SocialCredential?> google() => _sheet();
  @override
  Future<SocialCredential?> apple() => _sheet();
  @override
  Future<void> signOut() async => signOuts++;
}

/// Lets the unawaited session-file write finish.
Future<void> _settle() => Future<void>.delayed(const Duration(milliseconds: 150));

void main() {
  late Directory dir;
  final exp = DateTime.now().toUtc().add(const Duration(hours: 1)).millisecondsSinceEpoch ~/ 1000;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    dir = await Directory.systemTemp.createTemp('kahani_social_');
  });
  tearDown(() async {
    await _settle();
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  http.Response session(String jwt, Map<String, Object?> user) =>
      http.Response(jsonEncode({'access_token': jwt, 'refresh_token': 'r', 'expires_in': 3600, 'user': user}), 200);

  test('an offline launch with an orphaned account clears private activity but keeps the device theme', () async {
    SharedPreferences.setMockInitialValues({
      'local_viewer_owner_v1': 'A',
      'theme_mode_v3': 'dark',
      'my_list_v3': <String>['private'],
      UserPrefs.kShareUsage: true,
    });
    final sp = await SharedPreferences.getInstance();
    final prefs = UserPrefs(sp);
    final client = MockClient((_) async => fail('unexpected network'));
    final auth = AuthService(sp, client: client, backend: true, baseDir: () async => dir, social: _FakeSocial());
    await auth.load();
    final sync = UserSyncService(auth: auth, prefs: prefs, client: client, enabled: true)..start();
    addTearDown(sync.dispose);
    expect(prefs.myList, isEmpty);
    expect(prefs.shareUsageData, isFalse);
    expect(sp.getString('theme_mode_v3'), 'dark');
    expect(sp.containsKey('local_viewer_owner_v1'), isFalse);
    expect(UserPrefs(sp).myList, isEmpty);
  });

  for (final failure in [false, true]) {
    test('late ${failure ? "rejected" : "successful"} refresh cannot change the next viewer', () async {
      var uid = 'A';
      final started = Completer<void>();
      final response = Completer<http.Response>();
      http.Response user(String id, bool anon) =>
          session(_jwt({'sub': id, 'exp': exp, 'is_anonymous': anon}), {'id': id, 'is_anonymous': anon});
      final client = MockClient((req) async {
        if (req.url.queryParameters['grant_type'] == 'refresh_token') {
          started.complete();
          return response.future;
        }
        if (req.url.path.endsWith('logout')) return http.Response('{}', 200);
        return user(uid, req.url.path.endsWith('signup'));
      });
      final auth = AuthService(
        await SharedPreferences.getInstance(),
        backend: true,
        client: client,
        baseDir: () async => dir,
        social: _FakeSocial(
          cred: const SocialCredential(provider: SocialProvider.google, idToken: 'mock', rawNonce: 'fixture'),
        ),
      );
      expect(await auth.signInWithGoogle(), SocialSignInResult.ok);
      final oldToken = auth.validAccessToken(forceRefresh: true);
      await started.future;
      uid = 'B';
      await auth.signOut();
      expect(await auth.signInWithGoogle(), SocialSignInResult.ok);
      response.complete(failure ? http.Response('{}', 401) : user('A', false));
      expect(await oldToken, isNull);
      expect(auth.userId, 'B');
      expect(auth.isSignedIn, isTrue);
    });
  }

  test('a sign-in response arriving after sign-out cannot restore the old account on restart', () async {
    final requested = Completer<void>();
    final pending = Completer<http.Response>();
    var uid = 'A';
    final client = MockClient((r) async {
      if (r.url.path.endsWith('/token')) {
        requested.complete();
        return pending.future;
      }
      if (r.url.path.endsWith('/signup')) {
        return session(_jwt({'sub': uid, 'exp': exp, 'is_anonymous': true}), {'id': uid, 'is_anonymous': true});
      }
      return http.Response('{}', 200);
    });
    final prefs = await SharedPreferences.getInstance();
    AuthService open() => AuthService(
      prefs,
      client: client,
      backend: true,
      baseDir: () async => dir,
      social: _FakeSocial(
        cred: const SocialCredential(provider: SocialProvider.google, idToken: 'mock', rawNonce: 'fixture'),
      ),
    );
    final auth = open();
    final login = auth.signInWithGoogle();
    await requested.future;
    uid = 'B';
    await auth.signOut();
    await auth.ensureSession();
    pending.complete(
      session(_jwt({'sub': 'A', 'exp': exp, 'is_anonymous': false}), {'id': 'A', 'is_anonymous': false}),
    );
    expect(await login, SocialSignInResult.cancelled);
    expect(auth.userId, 'B');
    final restarted = open();
    await restarted.load();
    expect(restarted.userId, 'B');
    expect(restarted.isServerGuest, isTrue);
  });

  test('sign-in waits for a slow write so a cold start loads the signed-in viewer', () async {
    final started = Completer<void>();
    final storage = Completer<Directory>();
    final client = MockClient((req) async {
      final anon = req.url.path.endsWith('/signup');
      return session(_jwt({'sub': 'A', 'exp': exp, 'is_anonymous': anon}), {'id': 'A', 'is_anonymous': anon});
    });
    final prefs = await SharedPreferences.getInstance();
    var block = false;
    AuthService open() => AuthService(
      prefs,
      backend: true,
      client: client,
      baseDir: () async {
        if (!block) return dir;
        started.complete();
        return storage.future;
      },
      social: _FakeSocial(
        cred: const SocialCredential(provider: SocialProvider.google, idToken: 'mock', rawNonce: 'test'),
      ),
    );
    final auth = open();
    await auth.ensureSession();
    block = true;
    var finished = false;
    final login = auth.signInWithGoogle().whenComplete(() => finished = true);
    await started.future;
    await Future<void>.delayed(Duration.zero);
    expect(finished, isFalse);
    block = false;
    storage.complete(dir);
    expect(await login, SocialSignInResult.ok);
    final restarted = open();
    await restarted.load();
    expect(restarted.isSignedIn, isTrue);
    expect(restarted.provider, SocialProvider.google);
    expect(restarted.userId, 'A');
  });

  test('a delayed phone verification cannot revive an account after sign-out', () async {
    final started = Completer<void>();
    final pending = Completer<http.Response>();
    final client = MockClient((req) async {
      if (req.url.path.endsWith('/verify')) {
        started.complete();
        return pending.future;
      }
      if (req.url.path.endsWith('/signup')) {
        return session(_jwt({'sub': 'B', 'exp': exp, 'is_anonymous': true}), {'id': 'B', 'is_anonymous': true});
      }
      return http.Response('{}', 200);
    });
    final auth = AuthService(
      await SharedPreferences.getInstance(),
      backend: true,
      client: client,
      baseDir: () async => dir,
      social: _FakeSocial(),
    );
    final verify = auth.verifyOtp('9876543210', '123456');
    await started.future;
    await auth.signOut();
    await auth.ensureSession();
    pending.complete(
      session(_jwt({'sub': 'A', 'exp': exp, 'is_anonymous': false}), {'id': 'A', 'is_anonymous': false}),
    );
    expect(await verify, OtpVerifyResult.failed);
    expect(auth.userId, 'B');
    expect(auth.isServerGuest, isTrue);
    expect(auth.isSignedIn, isFalse);
  });

  test('a successful HTTP response without a verified phone session is insufficient', () async {
    final auth = AuthService(
      await SharedPreferences.getInstance(),
      backend: true,
      client: MockClient((_) async => http.Response('{}', 200)),
      baseDir: () async => dir,
      social: _FakeSocial(),
    );
    expect(await auth.verifyOtp('9876543210', '123456'), OtpVerifyResult.failed);
    expect(auth.isSignedIn, isFalse);
  });

  test('an outstanding sync pull cannot repopulate the next viewer’s list', () async {
    final started = Completer<void>();
    final pending = Completer<http.Response>();
    var uid = 'A';
    final client = MockClient((r) async {
      if (r.url.path.endsWith('signup') || r.url.path.endsWith('token')) {
        final anon = r.url.path.endsWith('signup');
        return session(_jwt({'sub': uid, 'exp': exp, 'is_anonymous': anon}), {'id': uid, 'is_anonymous': anon});
      }
      if (r.url.path.endsWith('user_list') && uid == 'A' && r.method == 'GET') {
        started.complete();
        return pending.future;
      }
      return http.Response('[]', 200);
    });
    final storage = await SharedPreferences.getInstance();
    final prefs = UserPrefs(storage);
    final auth = AuthService(
      storage,
      client: client,
      backend: true,
      baseDir: () async => dir,
      social: _FakeSocial(
        cred: const SocialCredential(provider: SocialProvider.google, idToken: 'mock', rawNonce: 'fixture'),
      ),
    );
    final sync = UserSyncService(auth: auth, prefs: prefs, client: client, enabled: true)..start();
    addTearDown(sync.dispose);
    expect(await auth.signInWithGoogle(), SocialSignInResult.ok);
    await started.future;
    uid = 'B';
    await auth.signOut();
    expect(await auth.signInWithGoogle(), SocialSignInResult.ok);
    pending.complete(http.Response('[{"series_id":"late-A"}]', 200));
    await sync.flushNow();
    expect(prefs.myList, isEmpty);
    expect(auth.userId, 'B');
  });

  for (final delete in [false, true]) {
    test(
      'after ${delete ? "deletion" : "logout"}, a different person on the same phone never uploads the previous account list or progress',
      () async {
        var uid = 'A';
        final writes = <String>[];
        final client = MockClient((req) async {
          final path = req.url.path;
          if (path == '/auth/v1/signup' || path == '/auth/v1/token') {
            final anon = path.endsWith('signup');
            return session(_jwt({'sub': uid, 'exp': exp, 'is_anonymous': anon}), {
              'id': uid,
              'is_anonymous': anon,
              if (!anon) 'email': '$uid@example.com',
            });
          }
          if (req.method == 'GET' && path.startsWith('/rest/v1/')) {
            if (uid == 'A' && path.endsWith('user_list')) return http.Response('[{"series_id":"only-A"}]', 200);
            if (uid == 'A' && path.endsWith('user_progress')) {
              return http.Response('[{"episode_id":"only-A-ep","position_sec":42,"completed":false}]', 200);
            }
            return http.Response('[]', 200);
          }
          if (uid == 'B' && req.method == 'POST' && path.startsWith('/rest/v1/')) writes.add('$path ${req.body}');
          return http.Response('{}', 200);
        });
        final sp = await SharedPreferences.getInstance();
        final prefs = UserPrefs(sp);
        final auth = AuthService(
          sp,
          client: client,
          baseDir: () async => dir,
          backend: true,
          functionsUrl: 'https://mock.invalid/functions/v1',
          social: _FakeSocial(
            cred: const SocialCredential(provider: SocialProvider.google, idToken: 'mock', rawNonce: 'fixture'),
          ),
        );
        final sync = UserSyncService(auth: auth, prefs: prefs, client: client, enabled: true)..start();
        addTearDown(sync.dispose);
        expect(await auth.signInWithGoogle(), SocialSignInResult.ok);
        await sync.flushNow();
        expect(prefs.myList, contains('only-A'));
        expect(prefs.progressSeconds, contains('only-A-ep'));
        await prefs.toggleLike('only-A-like');
        await prefs.setShareUsageData(true);
        await sp.setStringList('recent_searches_v3', ['only-A-search']);
        await _settle();
        uid = 'B';
        if (delete) {
          expect(await auth.deleteAccount(), DeleteAccountResult.deleted);
        } else {
          await auth.signOut();
        }
        expect(prefs.myList, isEmpty);
        expect(prefs.likedIds, isEmpty);
        expect(prefs.progressSeconds, isEmpty);
        expect(prefs.shareUsageData, isFalse);
        expect(sp.containsKey('recent_searches_v3'), isFalse);
        await _settle();
        expect(await auth.signInWithGoogle(), SocialSignInResult.ok);
        expect(auth.userId, 'B');
        await sync.flushNow();
        expect(auth.isSignedIn, isTrue);
        expect(writes.where((w) => w.contains('only-A')), isEmpty);
      },
    );
  }
}
