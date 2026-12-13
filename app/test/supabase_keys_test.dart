/// Supabase's new API keys: the app's publishable key (`sb_publishable_…`)
/// goes in the `apikey` header only; `Authorization: Bearer` carries only a
/// user access token (a JWT from Supabase Auth) or is absent.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kahani/config.dart';
import 'package:kahani/data/content_repository.dart';
import 'package:kahani/models/models.dart';
import 'package:kahani/services/analytics.dart';
import 'package:kahani/services/auth_service.dart';
import 'package:kahani/services/supabase_headers.dart';
import 'package:kahani/services/video_token_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _publishable = 'sb_publishable_ZaOYwVOBpGW5QOaV3K-9Lw_vbFx3Ehq';

String _jwt(Map<String, Object> claims) {
  String part(Object o) => base64Url.encode(utf8.encode(jsonEncode(o))).replaceAll('=', '');
  return '${part({'alg': 'ES256'})}.${part(claims)}.sig';
}

bool _isJwt(String t) => RegExp(r'^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]*$').hasMatch(t);

void main() {
  group('supabaseHeaders', () {
    test('publishable key in apikey only; no Authorization without a user token', () {
      expect(supabaseHeaders(apiKey: _publishable), {'apikey': _publishable});
      expect(supabaseHeaders(apiKey: _publishable, accessToken: ''), {'apikey': _publishable});
      expect(supabaseHeaders(apiKey: _publishable, json: true), {
        'apikey': _publishable,
        'Content-Type': 'application/json',
      });
    });

    test('a user access token is the Bearer', () {
      final jwt = _jwt({'sub': 'u1'});
      expect(supabaseHeaders(apiKey: _publishable, accessToken: jwt), {
        'apikey': _publishable,
        'Authorization': 'Bearer $jwt',
      });
    });

    test('an API key is never sent as a Bearer', () {
      for (final key in [_publishable, 'sb_secret_abc', 'sb_temp_x', 'with space']) {
        expect(
          supabaseHeaders(apiKey: _publishable, accessToken: key).containsKey('Authorization'),
          isFalse,
          reason: key,
        );
      }
      // The legacy anon JWT is also only ever the apikey.
      final anonKey = _jwt({'role': 'anon'});
      expect(supabaseHeaders(apiKey: anonKey, accessToken: anonKey), {'apikey': anonKey});
    });

    // Plain `flutter test`: no defines, both empty. CI / manual check of the
    // fallback (a define that is present but EMPTY must not hide the old name):
    //   flutter test test/supabase_keys_test.dart --dart-define=SUPABASE_PUBLISHABLE_KEY= \
    //     --dart-define=SUPABASE_ANON_KEY=sb_publishable_x --dart-define=EXPECT_SUPABASE_KEY=sb_publishable_x
    test('SUPABASE_PUBLISHABLE_KEY, with SUPABASE_ANON_KEY as the old name', () {
      expect(AppConfig.supabaseAnonKey, AppConfig.supabasePublishableKey);
      const expected = String.fromEnvironment('EXPECT_SUPABASE_KEY');
      expect(AppConfig.supabasePublishableKey, expected);
    });
  });

  test('no other file sets apikey or puts a key in Authorization', () {
    final offenders = <String>[];
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>()) {
      if (!f.path.endsWith('.dart') || f.path.endsWith('supabase_headers.dart') || f.path.endsWith('config.dart')) {
        continue;
      }
      final src = f.readAsStringSync();
      if (RegExp(r'''['"]apikey['"]''', caseSensitive: false).hasMatch(src) ||
          src.contains('supabaseAnonKey') ||
          src.contains('supabasePublishableKey')) {
        offenders.add(f.path);
      }
    }
    expect(
      offenders,
      isEmpty,
      reason: 'build Supabase headers with supabaseHeaders() (services/supabase_headers.dart)',
    );
  });

  group('every request the app makes to Supabase', () {
    late Directory dir;
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      dir = await Directory.systemTemp.createTemp('kahani_keys_');
    });
    tearDown(() async {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      if (await dir.exists()) await dir.delete(recursive: true);
    });

    test('carries apikey, and a Bearer only when it is the user\'s JWT', () async {
      final exp = DateTime.now().toUtc().add(const Duration(hours: 1)).millisecondsSinceEpoch ~/ 1000;
      final anonJwt = _jwt({'sub': 'user-1', 'exp': exp, 'is_anonymous': true});
      final requests = <http.BaseRequest>[];
      http.Response session() => http.Response(
        jsonEncode({
          'access_token': anonJwt,
          'refresh_token': 'r',
          'expires_in': 3600,
          'user': {'id': 'user-1', 'is_anonymous': true},
        }),
        200,
      );
      final client = MockClient((req) async {
        requests.add(req);
        final p = req.url.path;
        if (p == '/auth/v1/signup' || p == '/auth/v1/token') return session();
        if (p.endsWith('/video-token')) {
          return http.Response(
            jsonEncode({
              'url': 'https://media.example/v/e1/1/master.m3u8?t=tok',
              'expires_at': exp,
              'watermark': false,
            }),
            200,
          );
        }
        if (p.endsWith('/track')) return http.Response('{"ok":true}', 200);
        if (p.startsWith('/rest/v1/')) return http.Response('[]', 200);
        return http.Response('', 404);
      });
      final prefs = await SharedPreferences.getInstance();
      final auth = AuthService(
        prefs,
        client: client,
        baseDir: () async => dir,
        backend: true,
        functionsUrl: 'https://fn.example',
      );

      // Anonymous sign-up and a token refresh: Auth endpoints with the key alone.
      await auth.ensureSession();
      expect(await auth.validAccessToken(forceRefresh: true), anonJwt);

      // Playback token (Edge Function, user JWT).
      final tokens = VideoTokenService(
        accessToken: auth.validAccessToken,
        client: client,
        functionsUrl: 'https://fn.example',
        enabled: true,
      );
      await tokens.episode(
        Episode(
          id: 'e1',
          seriesId: 's1',
          episodeNumber: 1,
          title: 'e1',
          videoUrl: '',
          durationSec: 90,
          publishAt: DateTime.utc(2024),
          access: EpisodeAccess.free,
        ),
      );

      // Analytics batch (Edge Function, user JWT).
      final analytics = Analytics(
        prefs,
        accessToken: auth.validAccessToken,
        enabled: true,
        client: client,
        endpoint: 'https://fn.example/track',
      )..appOpen();
      await analytics.flush();

      // Catalog fallback over REST (no user at all).
      try {
        await SupabaseContentRepository(client: client).fetch();
      } catch (_) {
        // An empty library may not parse; only the headers matter here.
      }

      final paths = requests.map((r) => r.url.path).toList();
      expect(paths, containsAll(['/auth/v1/signup', '/auth/v1/token', '/video-token', '/track', '/rest/v1/genres']));
      for (final r in requests) {
        final where = '${r.method} ${r.url.path}';
        expect(r.headers.containsKey('apikey'), isTrue, reason: where);
        final authz = r.headers['Authorization'];
        if (authz == null) continue;
        expect(authz.startsWith('Bearer '), isTrue, reason: where);
        final token = authz.substring(7);
        expect(_isJwt(token), isTrue, reason: '$where sends a non-JWT Bearer: $token');
        expect(token.startsWith('sb_'), isFalse, reason: where);
      }
      for (final r in requests.where((r) => r.url.path.startsWith('/auth/v1/') || r.url.path.startsWith('/rest/v1/'))) {
        expect(r.headers.containsKey('Authorization'), isFalse, reason: '${r.url.path}: key alone, no Bearer');
      }
      for (final r in requests.where((r) => r.url.path == '/video-token' || r.url.path == '/track')) {
        expect(r.headers['Authorization'], 'Bearer $anonJwt', reason: r.url.path);
      }
    });
  });
}
