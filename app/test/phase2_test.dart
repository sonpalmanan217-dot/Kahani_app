/// Phase 2: backend integration (tokens, CDN catalog, offline HLS, anti-piracy).
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kahani/data/content_repository.dart';
import 'package:kahani/design/widgets/secure_video.dart';
import 'package:kahani/models/models.dart';
import 'package:kahani/services/auth_service.dart';
import 'package:kahani/services/download_service.dart';
import 'package:kahani/services/offline_hls.dart';
import 'package:kahani/services/screen_security.dart';
import 'package:kahani/services/user_sync.dart';
import 'package:kahani/services/video_token_service.dart';
import 'package:kahani/state/catalog.dart';
import 'package:kahani/state/rules.dart';
import 'package:kahani/state/user_prefs.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Episode _ep(String id, {String url = '', EpisodeAccess access = EpisodeAccess.free}) => Episode(
  id: id,
  seriesId: 's1',
  episodeNumber: 1,
  title: id,
  videoUrl: url,
  durationSec: 90,
  publishAt: DateTime.utc(2024),
  access: access,
);

String _jwt(Map<String, Object> claims) {
  String part(Object o) => base64Url.encode(utf8.encode(jsonEncode(o))).replaceAll('=', '');
  return '${part({'alg': 'HS256'})}.${part(claims)}.sig';
}

const _catalogJson =
    '{"version":3,"generated_at":"2026-12-01T00:00:00Z","genres":[],'
    '"series":[{"id":"s1","genre":"mythology","title":"Karna"}],'
    '"episodes":[{"id":"e1","series_id":"s1","episode_number":1,"access":"free","title":"One","publish_at":"2024-01-01T00:00:00Z"}],'
    '"shorts":[]}';

/// Records calls; answers with [data] or throws.
class _FakeRepo implements ContentRepository {
  _FakeRepo(this.name, this.log, {this.data, this.error});
  final String name;
  final List<String> log;
  final CatalogData? data;
  final Object? error;

  @override
  Future<CatalogData> fetch() async {
    log.add(name);
    if (error != null) throw error!;
    return data!;
  }
}

class _CountingCache extends CatalogCache {
  _CountingCache(SharedPreferences sp, Directory dir)
    : super(
        prefs: sp,
        blobs: BlobStore(dir: () async => dir),
      );
  int writes = 0;

  /// Writes still running (Catalog starts them without waiting): a test
  /// awaits them before its temp folder is deleted.
  final pending = <Future<void>>[];

  @override
  Future<void> write(CatalogData c) {
    writes++;
    final f = super.write(c);
    pending.add(f);
    return f;
  }
}

CatalogData _catalog(String episodeId) => CatalogData.fromJson({
  'series': [
    {'id': 's1', 'title': 'S'},
  ],
  'episodes': [
    {'id': episodeId, 'series_id': 's1', 'access': 'free', 'title': 'E', 'publish_at': '2024-01-01T00:00:00Z'},
  ],
});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // ------------------------------------------------------------------ tokens
  group('video tokens', () {
    test('TokenCache reuses a token until 10 minutes before it expires', () {
      var now = DateTime.utc(2026, 1, 1, 12);
      final cache = TokenCache(clock: () => now);
      final src = PlaybackSource(
        uri: Uri.parse('https://m.example/v/e1/1/master.m3u8?t=x'),
        expiresAt: now.add(const Duration(hours: 4)),
      );
      cache.put('episode:e1', src);
      expect(cache.get('episode:e1'), same(src));
      now = now.add(const Duration(hours: 3, minutes: 49));
      expect(cache.get('episode:e1'), same(src));
      now = now.add(const Duration(minutes: 1)); // exactly 10 min left
      expect(cache.get('episode:e1'), isNull);
      expect(cache.length, 0);
    });

    VideoTokenService service(
      MockClient client, {
      DateTime Function()? clock,
      bool Function(String)? adUnlocked,
      bool Function(String)? adWatchedFor,
      bool Function()? isPremium,
      List<bool>? refreshes,
    }) => VideoTokenService(
      accessToken: ({bool forceRefresh = false}) async {
        refreshes?.add(forceRefresh);
        return 'jwt';
      },
      client: client,
      functionsUrl: 'https://fn.example',
      enabled: true,
      clock: clock,
      adUnlocked: adUnlocked,
      adWatchedFor: adWatchedFor,
      isPremium: isPremium,
      adRetryDelay: Duration.zero,
      adWatchedRetryDelays: List.filled(5, Duration.zero),
      premiumRetryDelays: List.filled(4, Duration.zero),
      busyRetryCap: Duration.zero,
    );

    String ok(String id, {int hours = 4, bool watermark = false}) => jsonEncode({
      'url': 'https://media.example/v/$id/1/master.m3u8?t=tok',
      'expires_at': DateTime.utc(2026, 1, 1, 12).add(Duration(hours: hours)).millisecondsSinceEpoch ~/ 1000,
      'watermark': watermark,
    });

    test('one call per episode: cached, concurrent calls joined, refreshed near expiry and after invalidate', () async {
      var calls = 0;
      var now = DateTime.utc(2026, 1, 1, 12);
      final bodies = <Map<String, dynamic>>[];
      final t = service(
        MockClient((req) async {
          calls++;
          expect(req.url.toString(), 'https://fn.example/video-token');
          expect(req.headers['Authorization'], 'Bearer jwt');
          bodies.add(jsonDecode(req.body) as Map<String, dynamic>);
          return http.Response(ok('e1', watermark: true), 200);
        }),
        clock: () => now,
      );
      final e = _ep('e1');
      final both = await Future.wait([t.episode(e), t.episode(e)]);
      expect(calls, 1);
      expect(both[0].watermark, isTrue);
      expect(both[0].isHls, isTrue);
      expect(bodies.single, {'kind': 'episode', 'id': 'e1'});
      await t.episode(e);
      expect(calls, 1, reason: 'cached');

      now = now.add(const Duration(hours: 3, minutes: 55));
      await t.episode(e);
      expect(calls, 2, reason: 'within 10 min of expiry → new token');

      t.invalidate(MediaKind.episode, 'e1');
      await t.episode(e);
      expect(calls, 3);

      await t.episode(e, offline: true);
      await t.episode(e, offline: true);
      expect(calls, 5, reason: 'offline tokens are never cached');
      expect(bodies.last['offline'], isTrue);
    });

    test('401 refreshes the session once; 403 is a denial without fallback', () async {
      var n = 0;
      final refreshes = <bool>[];
      final t = service(
        MockClient((req) async => ++n == 1 ? http.Response('', 401) : http.Response(ok('e2'), 200)),
        refreshes: refreshes,
      );
      await t.episode(_ep('e2'));
      expect(refreshes, [false, true]);

      final denied = service(MockClient((req) async => http.Response('{"error":"locked"}', 403)));
      await expectLater(
        denied.episode(_ep('e3', url: 'https://cdn.example/public.mp4')),
        throwsA(isA<VideoAccessDenied>().having((e) => e.status, 'status', 403)),
      );
    });

    test('an ad-unlocked episode sends the claim and retries while SSV is pending', () async {
      var n = 0;
      Map<String, dynamic>? body;
      final t = service(
        MockClient((req) async {
          body = jsonDecode(req.body) as Map<String, dynamic>;
          return ++n < 3 ? http.Response('', 403) : http.Response(ok('e4'), 200);
        }),
        adUnlocked: (id) => id == 'e4',
      );
      await t.episode(_ep('e4', access: EpisodeAccess.ad));
      expect(n, 3);
      expect(body!['ad_unlocked'], isTrue);
    });

    test('the watched part waits about 15 s for a late SSV callback, showing "confirming"', () async {
      var n = 0;
      final seen = <Map<String, TokenWait>>[];
      late final VideoTokenService t;
      t = service(
        MockClient((req) async {
          seen.add(t.waits.value);
          return ++n < 6 ? http.Response('{"error":"locked","reason":"needs_ad"}', 403) : http.Response(ok('w1'), 200);
        }),
        adUnlocked: (id) => id == 'w1',
        adWatchedFor: (id) => id == 'w1',
      );
      await t.episode(_ep('w1', access: EpisodeAccess.ad));
      expect(n, 6, reason: 'first try + 5 retries (1, 2, 3, 4, 5 s)');
      expect(seen.skip(1).every((w) => w['w1'] == TokenWait.adUnlock), isTrue);
      expect(t.waits.value, isEmpty, reason: 'cleared once answered');
      expect(
        VideoTokenService.defaultAdWatchedRetryDelays.fold(Duration.zero, (a, b) => a + b),
        const Duration(seconds: 15),
      );

      // A part that is only in the batch keeps the short wait (2 retries).
      var m = 0;
      final other = service(
        MockClient((req) async {
          m++;
          return http.Response('{"error":"locked","reason":"needs_ad"}', 403);
        }),
        adUnlocked: (id) => id == 'w2',
        adWatchedFor: (id) => false,
      );
      await expectLater(
        other.episode(_ep('w2', access: EpisodeAccess.ad)),
        throwsA(isA<VideoAccessDenied>().having((e) => e.reason, 'reason', 'needs_ad')),
      );
      expect(m, 3);
      expect(other.waits.value, isEmpty);
    });

    test('just bought Premium: a 403 retries with refresh_premium while showing "activating"', () async {
      final bodies = <Map<String, dynamic>>[];
      final seen = <TokenWait?>[];
      late final VideoTokenService t;
      t = service(
        MockClient((req) async {
          bodies.add(jsonDecode(req.body) as Map<String, dynamic>);
          seen.add(t.waits.value['x1']);
          return bodies.length < 4
              ? http.Response('{"error":"locked","reason":"needs_premium"}', 403)
              : http.Response(ok('x1'), 200);
        }),
        isPremium: () => true,
      );
      final src = await t.episode(_ep('x1', access: EpisodeAccess.premium));
      expect(src.isHls, isTrue);
      expect(bodies, hasLength(4));
      expect(bodies.first.containsKey('refresh_premium'), isFalse, reason: 'a normal first request');
      expect(bodies.skip(1).every((b) => b['refresh_premium'] == true), isTrue);
      expect(seen.skip(1), everyElement(TokenWait.premium));
      expect(t.waits.value, isEmpty);
      expect(VideoTokenService.defaultPremiumRetryDelays, const [
        Duration(seconds: 1),
        Duration(seconds: 2),
        Duration(seconds: 4),
        Duration(seconds: 8),
      ]);

      // The server never catches up: four retries, then a denial with its reason.
      var n = 0;
      final stuck = service(
        MockClient((req) async {
          n++;
          return http.Response('{"error":"locked","reason":"needs_premium"}', 403);
        }),
        isPremium: () => true,
      );
      await expectLater(
        stuck.episode(_ep('x2', access: EpisodeAccess.premium)),
        throwsA(isA<VideoAccessDenied>().having((e) => e.reason, 'reason', 'needs_premium')),
      );
      expect(n, 5);

      // Not Premium in the store: no retry at all.
      var k = 0;
      final free = service(
        MockClient((req) async {
          k++;
          return http.Response('{"error":"locked","reason":"needs_premium"}', 403);
        }),
        isPremium: () => false,
      );
      await expectLater(free.episode(_ep('x3', access: EpisodeAccess.premium)), throwsA(isA<VideoAccessDenied>()));
      expect(k, 1);
    });

    test('just bought Premium on an ad part: retries send refresh_premium too', () async {
      final bodies = <Map<String, dynamic>>[];
      final t = service(
        MockClient((req) async {
          bodies.add(jsonDecode(req.body) as Map<String, dynamic>);
          return bodies.length < 2
              ? http.Response('{"error":"locked","reason":"needs_ad"}', 403)
              : http.Response(ok('a1'), 200);
        }),
        isPremium: () => true,
      );
      await t.episode(_ep('a1', access: EpisodeAccess.ad));
      expect(bodies, hasLength(2));
      expect(bodies.last['refresh_premium'], isTrue);
    });

    test('"Premium is still activating" only for a 403 that Premium opens', () {
      expect(const VideoAccessDenied(403, reason: 'needs_ad').premiumWouldOpen, isTrue);
      expect(const VideoAccessDenied(403, reason: 'needs_premium').premiumWouldOpen, isTrue);
      expect(const VideoAccessDenied(401).premiumWouldOpen, isFalse);
      expect(const VideoAccessDenied(401, reason: 'needs_premium').premiumWouldOpen, isFalse);
      expect(const VideoAccessDenied(403).premiumWouldOpen, isFalse);
      expect(const VideoAccessDenied(403, reason: 'offline_needs_premium').premiumWouldOpen, isFalse);
    });

    test('rest of an ad batch: no claim at first, only on a retry (one ad = one claim)', () async {
      final bodies = <Map<String, dynamic>>[];
      var follower403 = true;
      final t = service(
        MockClient((req) async {
          final b = jsonDecode(req.body) as Map<String, dynamic>;
          bodies.add(b);
          if (b['id'] == 'p5' && follower403) {
            follower403 = false;
            return http.Response('', 403);
          }
          return http.Response(ok(b['id'] as String), 200);
        }),
        adUnlocked: (id) => id == 'p4' || id == 'p5',
        adWatchedFor: (id) => id == 'p4',
      );
      // Part 4 (watched) and the preload of part 5 start together.
      await Future.wait([
        t.episode(_ep('p4', access: EpisodeAccess.ad)),
        t.episode(_ep('p5', access: EpisodeAccess.ad)),
      ]);
      expect(bodies.where((b) => b['id'] == 'p4').single['ad_unlocked'], isTrue);
      final p5 = bodies.where((b) => b['id'] == 'p5').toList();
      expect(p5.length, 2);
      expect(p5[0].containsKey('ad_unlocked'), isFalse, reason: 'no second claim for the same ad');
      expect(p5[1]['ad_unlocked'], isTrue, reason: 'retry may claim (part 4 never played)');
    });

    test('429 / 503 are retried once, then reported as busy (never as locked)', () async {
      var n = 0;
      final t = service(MockClient((req) async => ++n == 1 ? http.Response('', 503) : http.Response(ok('b1'), 200)));
      await t.episode(_ep('b1'));
      expect(n, 2, reason: 'short outage: retried');

      var m = 0;
      final busy = service(
        MockClient((req) async {
          m++;
          return http.Response('{"error":"rate_limited"}', 429, headers: {'retry-after': '1800'});
        }),
      );
      await expectLater(
        busy.episode(_ep('b2')),
        throwsA(isA<VideoServiceBusy>().having((e) => e.retryAfter, 'retryAfter', const Duration(seconds: 1800))),
      );
      expect(m, 1, reason: 'a long rate-limit window is not waited on');
    });

    test('network failure falls back to a legacy public mp4 only', () async {
      final t = service(MockClient((req) async => throw const SocketException('offline')));
      final legacy = await t.episode(_ep('e5', url: 'https://cdn.example/legacy.mp4'));
      expect(legacy.direct, isTrue);
      await expectLater(
        t.episode(_ep('e6', url: 'https://cdn.example/x/master.m3u8')),
        throwsA(isA<SocketException>()),
      );
    });

    test('demo mode plays the catalog URL directly without any request', () async {
      final t = VideoTokenService(
        accessToken: ({bool forceRefresh = false}) async => null,
        client: MockClient((req) async => fail('no request in demo mode')),
        enabled: false,
      );
      final s = await t.episode(_ep('d1', url: 'https://samples.example/a.mp4'));
      expect(s.direct, isTrue);
      expect(s.uri.toString(), 'https://samples.example/a.mp4');
      expect(s.watermark, isFalse);
    });

    test('response parsing: seconds, ISO dates, defaults; toString hides the token', () {
      final now = DateTime.utc(2026, 1, 1);
      final a = VideoTokenService.parseResponse(
        '{"url":"https://m/x.m3u8?t=SECRET","expires_at":1767229200}',
        now: now,
      );
      expect(a.expiresAt, DateTime.utc(2026, 1, 1, 1));
      expect(a.toString(), isNot(contains('SECRET')));
      final b = VideoTokenService.parseResponse(
        '{"url":"https://m/x.m3u8","expires_at":"2026-01-01T02:00:00Z","watermark":1}',
        now: now,
      );
      expect(b.expiresAt, DateTime.utc(2026, 1, 1, 2));
      expect(b.watermark, isTrue);
      final c = VideoTokenService.parseResponse('{"url":"https://m/x.mp4"}', now: now);
      expect(c.expiresAt, now.add(const Duration(hours: 4)));
      expect(() => VideoTokenService.parseResponse('{}', now: now), throwsFormatException);
    });
  });

  // ------------------------------------------------------------------ catalog
  group('catalog sources', () {
    late Directory blobDir;
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      blobDir = await Directory.systemTemp.createTemp('kahani_blobs');
    });
    tearDown(() async {
      // A background catalog write may still be creating files in it: retry
      // instead of failing the test on "directory not empty".
      for (var i = 0; i < 20 && await blobDir.exists(); i++) {
        try {
          await blobDir.delete(recursive: true);
        } on FileSystemException {
          await Future<void>.delayed(const Duration(milliseconds: 25));
        }
      }
    });

    test('order: CDN first, REST only when the CDN fails', () async {
      final log = <String>[];
      final good = FallbackContentRepository([
        _FakeRepo('cdn', log, data: _catalog('from-cdn')),
        _FakeRepo('rest', log, data: _catalog('from-rest')),
      ]);
      expect((await good.fetch()).episodes.single.id, 'from-cdn');
      expect(log, ['cdn']);

      log.clear();
      final cdnDown = FallbackContentRepository([
        _FakeRepo('cdn', log, error: Exception('HTTP 503')),
        _FakeRepo('rest', log, data: _catalog('from-rest')),
      ]);
      expect((await cdnDown.fetch()).episodes.single.id, 'from-rest');
      expect(log, ['cdn', 'rest']);

      log.clear();
      final emptyCdn = FallbackContentRepository([
        _FakeRepo('cdn', log, data: CatalogData.empty),
        _FakeRepo('rest', log, data: _catalog('from-rest')),
      ]);
      expect((await emptyCdn.fetch()).episodes.single.id, 'from-rest');
    });

    test('everything down → the cached catalog on the phone, marked offline', () async {
      final sp = await SharedPreferences.getInstance();
      final cache = CatalogCache(
        prefs: sp,
        blobs: BlobStore(dir: () async => blobDir),
      );
      await cache.write(_catalog('from-cache'));
      final log = <String>[];
      final catalog = Catalog(
        repository: FallbackContentRepository([
          _FakeRepo('cdn', log, error: Exception('down')),
          _FakeRepo('rest', log, error: Exception('down')),
        ]),
        cache: cache,
      );
      await catalog.load();
      expect(log, ['cdn', 'rest']);
      expect(catalog.offline, isTrue);
      expect(catalog.episodeById('from-cache'), isNotNull);
    });

    test('CDN catalog uses ETag / If-None-Match and serves 304 from the saved copy', () async {
      final sp = await SharedPreferences.getInstance();
      final seen = <String?>[];
      final repo = CdnCatalogRepository(
        baseUrl: 'https://media.example/',
        store: CatalogEtagStore(sp, blobs: BlobStore(dir: () async => blobDir)),
        client: MockClient((req) async {
          expect(req.url.toString(), 'https://media.example/catalog/v1.json');
          final inm = req.headers['If-None-Match'];
          seen.add(inm);
          if (inm == '"v3"') return http.Response('', 304);
          return http.Response(_catalogJson, 200, headers: {'etag': '"v3"'});
        }),
      );
      expect((await repo.fetch()).episodes.single.id, 'e1');
      expect((await repo.fetch()).series.single.title, 'Karna');
      expect(seen, [null, '"v3"']);

      // A new app start (new repository) still sends the saved ETag.
      final again = CdnCatalogRepository(
        baseUrl: 'https://media.example',
        store: CatalogEtagStore(sp, blobs: BlobStore(dir: () async => blobDir)),
        client: MockClient((req) async {
          expect(req.headers['If-None-Match'], '"v3"');
          return http.Response('', 304);
        }),
      );
      expect((await again.fetch()).episodes.single.id, 'e1');
    });

    test('a 304 for the same ETag returns the already parsed catalog (no re-decode)', () async {
      final sp = await SharedPreferences.getInstance();
      final repo = CdnCatalogRepository(
        baseUrl: 'https://media.example',
        store: CatalogEtagStore(sp, blobs: BlobStore(dir: () async => blobDir)),
        client: MockClient((req) async {
          if (req.headers['If-None-Match'] == '"v9"') return http.Response('', 304);
          return http.Response(_catalogJson, 200, headers: {'etag': '"v9"'});
        }),
      );
      final first = await repo.fetch();
      expect(identical(await repo.fetch(), first), isTrue);
      expect(identical(await repo.fetch(), first), isTrue);
    });

    test('an unchanged catalog (CDN 304) is not written to the phone again', () async {
      final sp = await SharedPreferences.getInstance();
      final cache = _CountingCache(sp, blobDir);
      final same = _catalog('e1');
      final catalog = Catalog(
        repository: _FakeRepo('cdn', <String>[], data: same),
        cache: cache,
      );
      await catalog.refresh();
      await catalog.refresh();
      await catalog.refresh();
      await Future.wait(cache.pending);
      expect(cache.writes, 1);
      expect(catalog.episodeById('e1'), isNotNull);
    });

    test('slow phone clock + CDN 304: a hidden part shows once the clock passes publish_at', () async {
      var now = DateTime.utc(2026, 1, 1, 19, 58); // 2 min slow
      final same = CatalogData.fromJson({
        'series': [
          {'id': 's1', 'title': 'S'},
        ],
        'episodes': [
          {'id': 'p2', 'series_id': 's1', 'access': 'free', 'title': 'E', 'publish_at': '2026-01-01T20:00:00Z'},
        ],
      });
      final catalog = Catalog(
        repository: _FakeRepo('cdn', <String>[], data: same),
        clock: () => now,
      );
      await catalog.refresh();
      expect(catalog.episodeById('p2'), isNull);
      final v = catalog.version;
      now = now.add(const Duration(minutes: 3));
      await catalog.refresh(); // same object = a 304
      expect(catalog.episodeById('p2'), isNotNull);
      expect(catalog.version, greaterThan(v));
      final v2 = catalog.version;
      await catalog.refresh(); // nothing hidden now: a 304 changes nothing
      expect(catalog.version, v2);
    });

    test('poster paths from R2 become media URLs; full URLs and assets stay', () {
      final out = resolveMediaPaths({
        'series': [
          {'id': 's', 'poster_url': 'p/series/s/ab.webp'},
          {'id': 't', 'poster_url': 'https://img.example/x.webp'},
        ],
        'genres': [
          {'id': 'g', 'art': 'asset:assets/art/x.webp'},
        ],
        'episodes': [
          {'id': 'e', 'access': 'free', 'poster_url': '/p/episode/e/cd.webp', 'video_url': 'v/e/1/master.m3u8'},
        ],
      }, 'https://media.example/');
      final data = CatalogData.fromJson(out);
      expect(data.series[0].poster, 'https://media.example/p/series/s/ab.webp');
      expect(data.series[1].poster, 'https://img.example/x.webp');
      expect(data.genres.single.art, 'asset:assets/art/x.webp');
      expect(data.episodes.single.poster, 'https://media.example/p/episode/e/cd.webp');
      expect(data.episodes.single.videoUrl, 'v/e/1/master.m3u8', reason: 'video paths untouched');
    });

    test('a broken CDN file is never stored and falls through', () async {
      final sp = await SharedPreferences.getInstance();
      final repo = CdnCatalogRepository(
        baseUrl: 'https://media.example',
        store: CatalogEtagStore(sp, blobs: BlobStore(dir: () async => blobDir)),
        client: MockClient((req) async => http.Response('<html>oops</html>', 200, headers: {'etag': '"bad"'})),
      );
      await expectLater(repo.fetch(), throwsA(isA<FormatException>()));
      expect(await CatalogEtagStore(sp, blobs: BlobStore(dir: () async => blobDir)).read(), isNull);
    });
  });

  // ------------------------------------------------------------------ offline HLS
  group('offline HLS', () {
    late Directory dir;
    HttpOverrides? overrides;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('kahani_off_');
      // The test binding answers every real HttpClient request with 400;
      // these tests talk to the real loopback server.
      overrides = HttpOverrides.current;
      HttpOverrides.global = null;
    });
    tearDown(() async {
      HttpOverrides.global = overrides;
      if (await dir.exists()) await dir.delete(recursive: true);
    });

    test('playlist helpers pick 480p and rewrite key + segments to local names', () {
      final base = Uri.parse('https://media.example/v/e1/3/master.m3u8?t=T');
      final variants = Hls.variants(
        '#EXTM3U\n'
        '#EXT-X-STREAM-INF:BANDWIDTH=1900000,RESOLUTION=720x1280\n720/index.m3u8?t=T\n'
        '#EXT-X-STREAM-INF:BANDWIDTH=900000,RESOLUTION=480x854\n480/index.m3u8?t=T\n',
        base,
      );
      expect(variants, hasLength(2));
      final pick = Hls.pickOffline(variants)!;
      expect(pick.height, 854);
      expect(pick.uri.toString(), 'https://media.example/v/e1/3/480/index.m3u8?t=T');

      final pl = Hls.rewriteMedia(
        '#EXTM3U\n#EXT-X-TARGETDURATION:4\n'
        '#EXT-X-KEY:METHOD=AES-128,URI="/k/e1/3/key.bin?t=T",IV=0x01\n'
        '#EXTINF:4.0,\nseg_00001.ts?t=T\n#EXTINF:4.0,\nseg_00002.ts?t=T\n#EXT-X-ENDLIST\n',
        pick.uri,
      );
      expect(pl.keyUri.toString(), 'https://media.example/k/e1/3/key.bin?t=T');
      expect(pl.segments.map((s) => s.$2), ['seg_00001.ts', 'seg_00002.ts']);
      expect(pl.localText, contains('URI="key.bin",IV=0x01'));
      expect(pl.localText, isNot(contains('t=T')));
      expect(pl.localText, isNot(contains('https://')));
    });

    test('key vault: sealed key differs from the key and opens back', () async {
      final vault = OfflineKeyVault(() async => dir);
      final key = List<int>.generate(16, (i) => i * 7);
      final sealed = await vault.seal(key, 'e1');
      expect(sealed, isNot(key));
      expect(await vault.open(sealed, 'e1'), key);
      expect(await vault.open(sealed, 'e2'), isNot(key), reason: 'bound to the episode');
      // Same per-install secret after a restart.
      expect(await OfflineKeyVault(() async => dir).open(sealed, 'e1'), key);
    });

    test('local server: only 127.0.0.1, only with the session path token, only known files', () async {
      final root = Directory('${dir.path}/downloads')..createSync();
      final ep = Directory('${root.path}/e1')..createSync();
      final vault = OfflineKeyVault(() async => dir);
      final key = List<int>.generate(16, (i) => 255 - i);
      File('${ep.path}/key.sealed').writeAsBytesSync(await vault.seal(key, 'e1'));
      File('${ep.path}/index.m3u8')
          .writeAsStringSync('#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI="key.bin"\nseg_00001.ts\n');
      File('${ep.path}/seg_00001.ts').writeAsBytesSync(List<int>.generate(1000, (i) => i % 256));
      File('${ep.path}/secret.txt').writeAsStringSync('nope');

      final server = OfflineHlsServer(root: () async => root, vault: vault);
      final url = await server.urlFor('e1');
      expect(url.host, '127.0.0.1');
      expect(url.pathSegments, [server.token, 'e1', 'index.m3u8']);
      expect(server.token.length, 32);
      expect(OfflineHlsServer(root: () async => root, vault: vault).token, isNot(server.token));

      final client = HttpClient();
      Future<(int, List<int>)> get(String path, {String? range}) async {
        final req = await client.getUrl(Uri.parse('http://127.0.0.1:${server.port}$path'));
        if (range != null) req.headers.set(HttpHeaders.rangeHeader, range);
        final res = await req.close();
        final body = await res.fold<List<int>>([], (a, b) => a..addAll(b));
        return (res.statusCode, body);
      }

      try {
        final t = server.token;
        final playlist = await get('/$t/e1/index.m3u8');
        expect(playlist.$1, 200);
        expect(utf8.decode(playlist.$2), contains('seg_00001.ts'));
        expect((await get('/$t/e1/key.bin')).$2, key, reason: 'key decrypted in memory');
        expect((await get('/$t/e1/seg_00001.ts')).$2.length, 1000);
        final part = await get('/$t/e1/seg_00001.ts', range: 'bytes=10-19');
        expect(part.$1, 206);
        expect(part.$2, List<int>.generate(10, (i) => 10 + i));

        expect((await get('/wrongtoken/e1/index.m3u8')).$1, 403);
        expect((await get('/e1/index.m3u8')).$1, 403);
        expect((await get('/$t/e1/secret.txt')).$1, 404);
        expect((await get('/$t/e1/key.sealed')).$1, 404);
        expect((await get('/$t/..%2Fdownloads/index.m3u8')).$1, 404);
        expect((await get('/$t/missing/index.m3u8')).$1, 404);
      } finally {
        client.close(force: true);
        await server.close();
      }
    });

    test('download saves encrypted 480p HLS, plays via loopback, grace for locked episodes', () async {
      SharedPreferences.setMockInitialValues({});
      final sp = await SharedPreferences.getInstance();
      var now = DateTime.utc(2026, 3, 1);
      var premium = true;
      final requested = <String>[];
      final media = MockClient((req) async {
        final u = req.url;
        requested.add(u.path);
        expect(u.queryParameters['t'], 'OFF', reason: 'every media request carries the token');
        return switch (u.path) {
          '/v/p1/2/master.m3u8' => http.Response(
            '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1800000,RESOLUTION=720x1280\n720/index.m3u8?t=OFF\n'
            '#EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=480x854\n480/index.m3u8?t=OFF\n',
            200,
          ),
          '/v/p1/2/480/index.m3u8' => http.Response(
            '#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI="/k/p1/2/key.bin"\n#EXTINF:4,\nseg_00001.ts\n#EXTINF:4,\nseg_00002.ts\n#EXT-X-ENDLIST\n',
            200,
          ),
          '/k/p1/2/key.bin' => http.Response.bytes(List<int>.filled(16, 9), 200),
          _ when u.path.startsWith('/v/p1/2/480/seg_') => http.Response.bytes(List<int>.filled(500, 1), 200),
          _ => http.Response('', 404),
        };
      });
      final tokens = VideoTokenService(
        accessToken: ({bool forceRefresh = false}) async => 'jwt',
        enabled: true,
        functionsUrl: 'https://fn.example',
        client: MockClient(
          (req) async => http.Response(
            jsonEncode({
              'url': 'https://media.example/v/p1/2/master.m3u8?t=OFF',
              'expires_at': 4102444800,
              'watermark': true,
            }),
            200,
          ),
        ),
      );
      final d = DownloadService(
        sp,
        isPremium: () => premium,
        baseDir: () async => dir,
        client: media,
        tokens: tokens,
        clock: () => now,
      );
      final ep = _ep('p1', access: EpisodeAccess.premium);
      expect(d.canDownload(ep), isTrue, reason: 'backend mode downloads HLS');
      expect(await d.download(ep), DownloadResult.done);
      expect(requested, isNot(contains('/v/p1/2/720/index.m3u8')));
      expect(d.bytesOf('p1'), 1000);
      final saved = Directory('${dir.path}/downloads/p1');
      expect(File('${saved.path}/key.sealed').readAsBytesSync(), isNot(List<int>.filled(16, 9)));
      expect(File('${saved.path}/key.bin').existsSync(), isFalse, reason: 'no plain key on disk');
      expect(File('${saved.path}/index.m3u8').readAsStringSync(), isNot(contains('OFF')));

      final local = await d.localMedia('p1');
      expect(local?.uri?.host, '127.0.0.1');
      expect(local?.watermark, isTrue);

      // Premium lapses; within 7 days of the last confirmation it still plays.
      premium = false;
      now = now.add(const Duration(days: 6));
      expect(await d.localMedia('p1'), isNotNull);
      now = now.add(const Duration(days: 2));
      expect(await d.localMedia('p1'), isNull, reason: 'grace over → stream online (server decides)');

      await d.remove('p1');
      expect(saved.existsSync(), isFalse);
      d.dispose();
    });
  });

  // ------------------------------------------------------------------ rules
  group('anti-piracy rules', () {
    test('watermark shows only with the server flag and a viewer id', () {
      expect(watermarkVisible(watermarkFlag: true, userId: '3f9a2c1b-77aa-4e3e-9f00-1234'), isTrue);
      expect(watermarkVisible(watermarkFlag: false, userId: '3f9a2c1b'), isFalse);
      expect(watermarkVisible(watermarkFlag: true, userId: null), isFalse);
      expect(watermarkVisible(watermarkFlag: true, userId: '  '), isFalse);
      expect(watermarkVisible(watermarkFlag: true, userId: 'abc', locked: true), isFalse);
      expect(watermarkLabel('3f9a2c1b-77aa-4e3e-9f00-1234'), '3F9A2C1B');
      expect(watermarkLabel('ab'), 'AB');
    });

    test('offline grace: free always, premium/ad-unlocked yes, else 7 days', () {
      final t0 = DateTime.utc(2026, 1, 1);
      bool play(EpisodeAccess a, {bool premium = false, bool ad = false, int days = 0}) => offlinePlayable(
        access: a,
        isPremium: premium,
        unlockedByAd: ad,
        verifiedAt: t0,
        now: t0.add(Duration(days: days)),
      );
      expect(play(EpisodeAccess.free, days: 400), isTrue);
      expect(play(EpisodeAccess.premium, premium: true, days: 400), isTrue);
      expect(play(EpisodeAccess.ad, ad: true, days: 400), isTrue);
      expect(play(EpisodeAccess.premium, ad: true, days: 8), isFalse, reason: 'an ad never unlocks premium');
      expect(play(EpisodeAccess.premium, days: 7), isTrue);
      expect(play(EpisodeAccess.premium, days: 8), isFalse);
      expect(play(EpisodeAccess.premium, days: -3), isFalse, reason: 'clock wound back');
    });
  });

  // ------------------------------------------------------------------ screen security
  group('screen security', () {
    const channel = MethodChannel('kahani/secure.test');
    final calls = <MethodCall>[];
    setUp(() {
      calls.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (c) async {
        calls.add(c);
        return c.method == 'isCaptured' ? false : true;
      });
    });
    tearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null),
    );

    test('Android: FLAG_SECURE on while any video surface holds it', () async {
      final s = ScreenSecurity(channel: channel, platform: TargetPlatform.android);
      s.acquire();
      s.acquire();
      s.release();
      await Future<void>.delayed(Duration.zero);
      expect(s.secure, isTrue);
      s.release();
      s.release(); // extra release is harmless
      await Future<void>.delayed(Duration.zero);
      expect(s.secure, isFalse);
      expect(calls.map((c) => '${c.method}:${c.arguments}'), ['setSecure:true', 'setSecure:false']);
    });

    test('Android: a swipe (release + acquire in one frame) does not toggle the flag', () async {
      final s = ScreenSecurity(channel: channel, platform: TargetPlatform.android);
      s.acquire();
      await Future<void>.delayed(Duration.zero);
      calls.clear();
      s.release(); // outgoing page
      s.acquire(); // incoming page
      await Future<void>.delayed(Duration.zero);
      expect(s.secure, isTrue);
      expect(calls, isEmpty);
    });

    testWidgets('guard: holds while active, watermark only when flagged, blur message while captured', (tester) async {
      final security = ScreenSecurity(channel: channel, platform: TargetPlatform.iOS);
      Future<void> pump({required bool active, required bool watermark, String? userId}) => tester.pumpWidget(
        ChangeNotifierProvider<ScreenSecurity>.value(
          value: security,
          child: MaterialApp(
            home: SecureVideoGuard(
              active: active,
              watermark: watermark,
              userId: userId,
              child: const ColoredBox(color: Colors.black),
            ),
          ),
        ),
      );

      await pump(active: true, watermark: false, userId: 'abcdef1234');
      expect(security.holds, 1);
      expect(find.byType(MovingWatermark), findsNothing);
      expect(calls, isEmpty, reason: 'iOS: no FLAG_SECURE call');

      await pump(active: true, watermark: true, userId: 'abcdef1234');
      expect(find.text('ABCDEF12'), findsOneWidget);

      await pump(active: true, watermark: true, userId: null);
      expect(find.byType(MovingWatermark), findsNothing);

      // iOS screen recording starts.
      security.start();
      await tester.pump();
      expect(calls.map((c) => c.method), ['isCaptured']);
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        'kahani/secure.test',
        const StandardMethodCodec().encodeMethodCall(const MethodCall('capturedChanged', true)),
        (_) {},
      );
      await tester.pump();
      expect(security.captured, isTrue);
      expect(find.byType(ImageFiltered), findsOneWidget);
      expect(find.byIcon(Icons.videocam_off_rounded), findsOneWidget);

      await pump(active: false, watermark: true, userId: 'abcdef1234');
      expect(security.holds, 0);
      expect(find.byType(MovingWatermark), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  // ------------------------------------------------------------------ auth
  group('anonymous auth', () {
    late Directory dir;
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      dir = await Directory.systemTemp.createTemp('kahani_auth_');
    });
    tearDown(() async {
      // Session files are written unawaited; let them land before deleting
      // (otherwise "Directory not empty" on a busy machine).
      await Future<void>.delayed(const Duration(milliseconds: 150));
      if (await dir.exists()) await dir.delete(recursive: true);
    });

    test('first launch signs in anonymously; phone OTP upgrades the same user', () async {
      final now = DateTime.utc(2026, 5, 1, 10);
      final exp = now.add(const Duration(hours: 1)).millisecondsSinceEpoch ~/ 1000;
      final anonJwt = _jwt({'sub': 'user-1', 'exp': exp, 'is_anonymous': true});
      final phoneJwt = _jwt({'sub': 'user-1', 'exp': exp, 'is_anonymous': false});
      final log = <String>[];
      final client = MockClient((req) async {
        log.add('${req.method} ${req.url.path}');
        switch (req.url.path) {
          case '/auth/v1/signup':
            return http.Response(
              jsonEncode({
                'access_token': anonJwt,
                'refresh_token': 'r1',
                'expires_in': 3600,
                'user': {'id': 'user-1', 'is_anonymous': true},
              }),
              200,
            );
          case '/auth/v1/user':
            expect(req.method, 'PUT');
            expect(req.headers['Authorization'], 'Bearer $anonJwt');
            expect(jsonDecode(req.body), {'phone': '+919876543210'});
            return http.Response('{}', 200);
          case '/auth/v1/verify':
            expect((jsonDecode(req.body) as Map)['type'], 'phone_change');
            return http.Response(
              jsonEncode({
                'access_token': phoneJwt,
                'refresh_token': 'r2',
                'expires_in': 3600,
                'user': {'id': 'user-1', 'phone': '919876543210', 'is_anonymous': false},
              }),
              200,
            );
        }
        return http.Response('', 404);
      });
      final auth = AuthService(
        await SharedPreferences.getInstance(),
        client: client,
        baseDir: () async => dir,
        clock: () => now,
        backend: true,
      );
      await auth.load();
      await Future.wait([auth.ensureSession(), auth.ensureSession()]);
      expect(log, ['POST /auth/v1/signup'], reason: 'one anonymous sign-up');
      expect(auth.userId, 'user-1');
      expect(auth.isAnonymous, isTrue);
      expect(auth.isSignedIn, isFalse);
      expect(await auth.validAccessToken(), anonJwt);

      expect(await auth.sendOtp('98765 43210'), OtpSendResult.sent);
      expect(await auth.verifyOtp('9876543210', '123456'), OtpVerifyResult.ok);
      expect(auth.userId, 'user-1', reason: 'same user, upgraded');
      expect(auth.isAnonymous, isFalse);
      expect(auth.isSignedIn, isTrue);
      expect(auth.accessToken, phoneJwt);
    });

    test('an expiring access token is refreshed before use', () async {
      var now = DateTime.utc(2026, 5, 1, 10);
      String jwtAt(DateTime exp) => _jwt({'sub': 'u', 'exp': exp.millisecondsSinceEpoch ~/ 1000});
      var refreshes = 0;
      final client = MockClient((req) async {
        if (req.url.path == '/auth/v1/signup') {
          return http.Response(
            jsonEncode({
              'access_token': jwtAt(now.add(const Duration(hours: 1))),
              'refresh_token': 'r',
              'expires_in': 3600,
            }),
            200,
          );
        }
        if (req.url.path == '/auth/v1/token') {
          refreshes++;
          expect(req.url.queryParameters['grant_type'], 'refresh_token');
          return http.Response(
            jsonEncode({
              'access_token': jwtAt(now.add(const Duration(hours: 1))),
              'refresh_token': 'r',
              'expires_in': 3600,
            }),
            200,
          );
        }
        return http.Response('', 404);
      });
      final auth = AuthService(
        await SharedPreferences.getInstance(),
        client: client,
        baseDir: () async => dir,
        clock: () => now,
        backend: true,
      );
      final first = await auth.validAccessToken();
      expect(first, isNotNull);
      expect(refreshes, 0);
      now = now.add(const Duration(minutes: 59, seconds: 30));
      final second = await auth.validAccessToken();
      expect(refreshes, 1);
      expect(second, isNot(first));
    });

    test('demo mode keeps the 1234 code and makes no requests', () async {
      final auth = AuthService(
        await SharedPreferences.getInstance(),
        client: MockClient((req) async => fail('no network in demo')),
        baseDir: () async => dir,
        backend: false,
      );
      await auth.ensureSession();
      expect(auth.userId, isNull);
      expect(await auth.validAccessToken(), isNull);
      expect(auth.codeLength, 4);
      expect(await auth.verifyOtp('9876543210', '0000'), OtpVerifyResult.wrongCode);
      expect(await auth.verifyOtp('9876543210', '1234'), OtpVerifyResult.ok);
      expect(auth.isSignedIn, isTrue);
    });
  });

  // ------------------------------------------------------------------ account sync
  group('account sync', () {
    late Directory dir;
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      dir = await Directory.systemTemp.createTemp('kahani_sync_');
    });
    tearDown(() async {
      if (await dir.exists()) await dir.delete(recursive: true);
    });

    test('pull merges the account into the phone, then changes upload in one batch; views count once', () async {
      final exp = DateTime.now().toUtc().add(const Duration(hours: 1)).millisecondsSinceEpoch ~/ 1000;
      final jwt = _jwt({'sub': 'u1', 'exp': exp});
      final log = <String>[];
      final client = MockClient((req) async {
        final path = req.url.path;
        if (path.startsWith('/auth/v1/')) {
          if (path == '/auth/v1/otp') return http.Response('{}', 200);
          return http.Response(
            jsonEncode({
              'access_token': jwt,
              'refresh_token': 'r',
              'expires_in': 3600,
              'user': {'id': 'u1', 'phone': '919876543210'},
            }),
            200,
          );
        }
        log.add('${req.method} ${path.replaceFirst('/rest/v1/', '')}${req.body.isEmpty ? '' : ' ${req.body}'}');
        expect(req.headers['Authorization'], 'Bearer $jwt');
        return switch ('${req.method} $path') {
          'GET /rest/v1/user_list' => http.Response('[{"series_id":"remote-series"}]', 200),
          'GET /rest/v1/user_likes' => http.Response('[{"episode_id":"liked-elsewhere","kind":"episode"}]', 200),
          'POST /rest/v1/rpc/toggle_like' => http.Response('{"liked":true,"likes":3}', 200),
          'GET /rest/v1/user_progress' => http.Response(
            '[{"episode_id":"e1","position_sec":40,"completed":false},{"episode_id":"done","position_sec":0,"completed":true}]',
            200,
          ),
          _ => http.Response('', 201),
        };
      });
      final sp = await SharedPreferences.getInstance();
      final prefs = UserPrefs(sp);
      await prefs.toggleMyList('local-series');
      prefs.saveProgress('e1', const Duration(seconds: 10));
      final auth = AuthService(sp, client: client, baseDir: () async => dir, backend: true);
      final sync = UserSyncService(
        prefs: prefs,
        auth: auth,
        client: client,
        enabled: true,
        interval: const Duration(milliseconds: 10),
      );
      sync.start();
      expect(await auth.sendOtp('9876543210'), OtpSendResult.sent);
      expect(await auth.verifyOtp('9876543210', '123456'), OtpVerifyResult.ok);
      await sync.flushNow();

      expect(prefs.myList, containsAll(['local-series', 'remote-series']));
      expect(prefs.isLiked('liked-elsewhere'), isTrue);
      expect(prefs.positionOf('e1'), const Duration(seconds: 40), reason: 'furthest position wins');
      expect(prefs.isCompleted('done'), isTrue);
      expect(log, contains('POST user_list [{"user_id":"u1","series_id":"local-series"}]'));
      expect(log.where((l) => l.startsWith('POST rpc/toggle_like')), isEmpty, reason: 'server already has that like');

      log.clear();
      await prefs.toggleLike('e1');
      await prefs.toggleMyList('remote-series');
      prefs.saveProgress('e1', const Duration(seconds: 55));
      await sync.flushNow();
      expect(log, contains('POST rpc/toggle_like {"p_episode_id":"e1","p_kind":"episode"}'));
      expect(log.any((l) => l.startsWith('DELETE user_list')), isTrue);
      expect(log.where((l) => l.startsWith('POST user_progress')).single, contains('"position_sec":55'));

      log.clear();
      await sync.flushNow();
      expect(log, isEmpty, reason: 'nothing new to send');

      sync.reportView('e1');
      sync.reportView('e1');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(log, ['POST rpc/bump_view {"p_episode_id":"e1","p_kind":"episode"}']);
      sync.dispose();
      prefs.dispose();
    });
  });
}
