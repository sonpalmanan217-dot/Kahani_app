/// Google / Apple sign-in: the Supabase id_token exchange (anonymous linking,
/// existing-account fallback) and the offline demo.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kahani/services/auth_service.dart';
import 'package:kahani/services/social_sign_in.dart';
import 'package:shared_preferences/shared_preferences.dart';

String _jwt(Map<String, Object> claims) {
  String part(Object o) => base64Url.encode(utf8.encode(jsonEncode(o))).replaceAll('=', '');
  return '${part({'alg': 'HS256'})}.${part(claims)}.sig';
}

/// Native sheets replaced by canned answers.
class _FakeSocial implements SocialSignIn {
  _FakeSocial({this.cred, this.ready = true});

  SocialCredential? cred;
  bool ready;
  bool unavailable = false;
  int sheets = 0;
  int signOuts = 0;

  Future<SocialCredential?> _sheet() async {
    sheets++;
    if (unavailable) throw const SocialSignInUnavailable('test');
    return cred;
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
  final anonJwt = _jwt({'sub': 'user-1', 'exp': exp, 'is_anonymous': true});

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

  http.Response anonSignup() => session(anonJwt, {'id': 'user-1', 'is_anonymous': true});

  test('nonce helpers: hex SHA-256 of the raw nonce (what GoTrue compares)', () {
    expect(sha256Hex('abc'), 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad');
    final a = generateRawNonce();
    expect(a.length, greaterThanOrEqualTo(43));
    expect(a, isNot(generateRawNonce()));
  });

  test('Google links the anonymous user in place (same id, id_token grant with link_identity)', () async {
    final googleJwt = _jwt({'sub': 'user-1', 'exp': exp, 'is_anonymous': false});
    final requests = <http.Request>[];
    final client = MockClient((req) async {
      requests.add(req);
      if (req.url.path == '/auth/v1/signup') return anonSignup();
      if (req.url.path == '/auth/v1/token') {
        return session(googleJwt, {
          'id': 'user-1',
          'is_anonymous': false,
          'email': 'asha@gmail.com',
          'user_metadata': {'full_name': 'Asha Rao'},
        });
      }
      return http.Response('', 404);
    });
    final social = _FakeSocial(
      cred: const SocialCredential(
        provider: SocialProvider.google,
        idToken: 'google-id-token',
        rawNonce: 'raw-nonce',
        name: 'Asha',
        email: 'asha@gmail.com',
      ),
    );
    final auth = AuthService(
      await SharedPreferences.getInstance(),
      client: client,
      baseDir: () async => dir,
      backend: true,
      social: social,
    );
    await auth.ensureSession();
    expect(auth.isAnonymous, isTrue);

    expect(await auth.signInWith(SocialProvider.google), SocialSignInResult.ok);
    final grant = requests.singleWhere((r) => r.url.path == '/auth/v1/token');
    expect(grant.method, 'POST');
    expect(grant.url.queryParameters, {'grant_type': 'id_token'});
    expect(grant.headers['Authorization'], 'Bearer $anonJwt', reason: 'links to the signed-in anonymous user');
    expect(jsonDecode(grant.body), {
      'provider': 'google',
      'id_token': 'google-id-token',
      'nonce': 'raw-nonce',
      'link_identity': true,
    });
    expect(auth.userId, 'user-1', reason: 'same user, upgraded');
    expect(auth.isAnonymous, isFalse);
    expect(auth.isSignedIn, isTrue);
    expect(auth.provider, SocialProvider.google);
    expect(auth.displayName, 'Asha Rao', reason: "the account's name wins");
    expect(auth.email, 'asha@gmail.com');
    expect(auth.accessToken, googleJwt);
    expect(requests.where((r) => r.method == 'PUT'), isEmpty, reason: 'name already on the account');

    // Session survives a restart.
    await _settle();
    final again = AuthService(
      await SharedPreferences.getInstance(),
      client: client,
      baseDir: () async => dir,
      backend: true,
      social: social,
    );
    await again.load();
    expect(again.isSignedIn, isTrue);
    expect(again.provider, SocialProvider.google);
    expect(again.email, 'asha@gmail.com');

    // Sign out → Google forgets the account, a fresh anonymous user starts.
    await again.signOut();
    expect(again.isSignedIn, isFalse);
    expect(again.provider, isNull);
    expect(social.signOuts, 1);
  });

  test('Apple account that already exists: link refused (422) → signs in to that account', () async {
    final appleJwt = _jwt({'sub': 'user-2', 'exp': exp, 'is_anonymous': false});
    final log = <String>[];
    Object? savedName;
    final client = MockClient((req) async {
      final body = req.body.isEmpty ? null : jsonDecode(req.body) as Map<String, dynamic>;
      log.add('${req.method} ${req.url.path}${body?['link_identity'] == true ? ' link' : ''}');
      if (req.url.path == '/auth/v1/signup') return anonSignup();
      if (req.url.path == '/auth/v1/token') {
        expect(body!['provider'], 'apple');
        expect(body['nonce'], 'apple-raw');
        if (body['link_identity'] == true) {
          return http.Response('{"code":422,"error_code":"identity_already_exists"}', 422);
        }
        expect(req.headers['Authorization'], isNot('Bearer $anonJwt'), reason: 'plain sign-in uses the anon key');
        return session(appleJwt, {'id': 'user-2', 'is_anonymous': false, 'email': 'x1y2@privaterelay.appleid.com'});
      }
      if (req.url.path == '/auth/v1/user' && req.method == 'PUT') {
        expect(req.headers['Authorization'], 'Bearer $appleJwt');
        savedName = body!['data'];
        return http.Response('{}', 200);
      }
      return http.Response('', 404);
    });
    final auth = AuthService(
      await SharedPreferences.getInstance(),
      client: client,
      baseDir: () async => dir,
      backend: true,
      social: _FakeSocial(
        cred: const SocialCredential(
          provider: SocialProvider.apple,
          idToken: 'apple-id-token',
          rawNonce: 'apple-raw',
          name: 'Ravi Kumar',
        ),
      ),
    );
    await auth.ensureSession();
    expect(await auth.signInWith(SocialProvider.apple), SocialSignInResult.ok);
    await Future<void>.delayed(Duration.zero);
    expect(log, ['POST /auth/v1/signup', 'POST /auth/v1/token link', 'POST /auth/v1/token', 'PUT /auth/v1/user']);
    expect(auth.userId, 'user-2', reason: 'switched to the existing account (UserSync merges local data)');
    expect(auth.isSignedIn, isTrue);
    expect(auth.displayName, 'Ravi Kumar', reason: 'Apple shares the name once: kept and saved');
    expect(savedName, {'full_name': 'Ravi Kumar'});
    expect(auth.email, isNull, reason: 'private relay addresses are not shown');
  });

  test('cancelled, unavailable and server errors leave the anonymous session alone', () async {
    var tokenCalls = 0;
    final client = MockClient((req) async {
      if (req.url.path == '/auth/v1/signup') return anonSignup();
      if (req.url.path == '/auth/v1/token') {
        tokenCalls++;
        return http.Response('{}', 503);
      }
      return http.Response('', 404);
    });
    final social = _FakeSocial();
    final auth = AuthService(
      await SharedPreferences.getInstance(),
      client: client,
      baseDir: () async => dir,
      backend: true,
      social: social,
    );
    await auth.ensureSession();

    expect(await auth.signInWith(SocialProvider.google), SocialSignInResult.cancelled);
    social.unavailable = true;
    expect(await auth.signInWith(SocialProvider.google), SocialSignInResult.unavailable);
    expect(tokenCalls, 0);

    social
      ..unavailable = false
      ..cred = const SocialCredential(provider: SocialProvider.google, idToken: 't');
    expect(await auth.signInWith(SocialProvider.google), SocialSignInResult.failed);
    expect(tokenCalls, 1, reason: 'a 5xx on the link is not retried as a sign-in');
    expect(auth.isAnonymous, isTrue);
    expect(auth.isSignedIn, isFalse);
    expect(auth.userId, 'user-1');
  });

  test('demo mode simulates a signed-in "Demo viewer" without network or native sheet', () async {
    final social = _FakeSocial(ready: false);
    final auth = AuthService(
      await SharedPreferences.getInstance(),
      client: MockClient((req) async => fail('no network in demo')),
      baseDir: () async => dir,
      backend: false,
      social: social,
    );
    expect(auth.googleAvailable, isTrue);
    expect(auth.appleAvailable, isTrue);
    expect(await auth.signInWith(SocialProvider.apple), SocialSignInResult.ok);
    expect(social.sheets, 0);
    expect(auth.isSignedIn, isTrue);
    expect(auth.displayName, AuthService.demoName);
    expect(auth.email, AuthService.demoEmail);
    expect(auth.userId, isNull);
    await auth.signOut();
    expect(auth.isSignedIn, isFalse);
    expect(auth.displayName, isNull);
  });

  test('demo mode with Google client ids opens the real sheet but never calls Supabase', () async {
    final social = _FakeSocial(
      cred: const SocialCredential(
        provider: SocialProvider.google,
        idToken: 't',
        name: 'Meera',
        email: 'meera@gmail.com',
      ),
    );
    final auth = AuthService(
      await SharedPreferences.getInstance(),
      client: MockClient((req) async => fail('no network in demo')),
      baseDir: () async => dir,
      backend: false,
      social: social,
    );
    expect(await auth.signInWith(SocialProvider.google), SocialSignInResult.ok);
    expect(social.sheets, 1);
    expect(auth.displayName, 'Meera');
    expect(auth.email, 'meera@gmail.com');
  });
}
