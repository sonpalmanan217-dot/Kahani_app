// Episode playback tokens off the tap path: fetched in batches before the
// viewer taps (Home, a series page), renewed in the background before they
// run out, and kept on disk for the same viewer across launches.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kahani/main.dart' show homeImageUrls, homeTokenTargets;
import 'package:kahani/models/models.dart';
import 'package:kahani/services/auth_service.dart';
import 'package:kahani/services/video_token_service.dart';
import 'package:kahani/state/catalog.dart';
import 'package:kahani/state/user_prefs.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_app.dart' show FileRepo;

Episode _ep(int i) => Episode(
  id: 'ep-$i',
  seriesId: 'last-train',
  episodeNumber: i,
  title: 'E$i',
  videoUrl: '',
  durationSec: 120,
  publishAt: DateTime.utc(2026),
);

/// A video-token that knows episode batches: signs every id except [denied]
/// (403 locks, listed under `denied`) and [missing].
class _Server {
  _Server({this.denied = const {}, this.missing = const {}});

  final Set<String> denied;
  final Set<String> missing;
  final List<Map<String, dynamic>> bodies = [];
  int status = 200;

  /// Body of a non-200 answer.
  String errorBody = '{"error":"x"}';
  Completer<void>? gate;
  DateTime now = DateTime.utc(2026, 12, 13, 12);
  Duration ttl = const Duration(hours: 4);

  int get calls => bodies.length;
  List<List<String>> get batches => [
    for (final b in bodies)
      if (b['ids'] != null) (b['ids'] as List).cast<String>(),
  ];
  List<String> get singles => [
    for (final b in bodies)
      if (b['id'] != null) b['id'] as String,
  ];

  Map<String, Object?> item(String id, String kind) => {
    'kind': kind,
    'id': id,
    'url': 'https://media.example/v/$id/1/master.m3u8?t=tok-$id-${bodies.length}',
    'expires_at': now.add(ttl).toIso8601String(),
    'expires_in': ttl.inSeconds,
    'watermark': false,
    'protected': true,
    'offline': false,
  };

  http.Client get client => MockClient((req) async {
    final body = jsonDecode(req.body) as Map<String, dynamic>;
    bodies.add(body);
    final g = gate;
    if (g != null) await g.future;
    if (status != 200) return http.Response(errorBody, status);
    final ids = body['ids'];
    final kind = body['kind'] as String;
    if (ids is List) {
      final want = ids.cast<String>();
      return http.Response(
        jsonEncode({
          'kind': kind,
          'items': [for (final id in want.where((id) => !denied.contains(id) && !missing.contains(id))) item(id, kind)],
          'missing': [for (final id in want.where(missing.contains)) id],
          'denied': [
            for (final id in want.where(denied.contains)) {'id': id, 'reason': 'needs_ad'},
          ],
        }),
        200,
      );
    }
    final id = body['id'] as String;
    if (missing.contains(id)) return http.Response('{"error":"not_found"}', 404);
    if (denied.contains(id) && body['ad_unlocked'] != true) {
      return http.Response('{"error":"locked","reason":"needs_ad"}', 403);
    }
    return http.Response(jsonEncode(item(id, kind)), 200);
  });
}

VideoTokenService _service(
  _Server server, {
  Directory? dir,
  String? Function()? viewerId,
  bool Function(String)? adUnlocked,
}) => VideoTokenService(
  accessToken: ({bool forceRefresh = false}) async => 'jwt',
  client: server.client,
  functionsUrl: 'https://fn.example',
  enabled: true,
  clock: () => server.now,
  adUnlocked: adUnlocked,
  adRetryDelay: Duration.zero,
  busyRetryCap: Duration.zero,
  storageDir: dir == null ? null : () async => dir,
  viewerId: viewerId,
  saveDelay: Duration.zero,
);

Future<void> _settle() async {
  for (var i = 0; i < 5; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  final parts = List.generate(40, _ep);

  group('prefetchEpisodes', () {
    test('one call for a series page; tapping any part then costs nothing', () async {
      final server = _Server();
      final t = _service(server);
      await t.prefetchEpisodes(parts.take(12));
      expect(server.calls, 1);
      expect(server.bodies.single['kind'], 'episode');
      expect(server.batches.single, [for (var i = 0; i < 12; i++) 'ep-$i']);
      for (final e in parts.take(12)) {
        expect((await t.episode(e)).uri.path, '/v/${e.id}/1/master.m3u8');
      }
      expect(server.calls, 1);
      // covered parts are not asked again
      await t.prefetchEpisodes(parts.take(12));
      expect(server.calls, 1);
    });

    test('more than 30 parts: 30 per call, duplicates once', () async {
      final server = _Server();
      final t = _service(server);
      await t.prefetchEpisodes([...parts, parts.first]);
      expect(server.batches.map((b) => b.length), [30, 10]);
      expect(server.batches.expand((b) => b).toSet(), hasLength(40));
    });

    test('a denied part is not cached: the tap asks alone, with the ad claim', () async {
      final server = _Server(denied: {'ep-1'}, missing: {'ep-2'});
      final t = _service(server, adUnlocked: (id) => id == 'ep-1');
      await t.prefetchEpisodes(parts.take(3));
      expect((await t.episode(parts[0])).uri.path, '/v/ep-0/1/master.m3u8');
      expect(server.singles, isEmpty);
      final src = await t.episode(parts[1]);
      expect(src.uri.path, '/v/ep-1/1/master.m3u8');
      expect(server.singles, ['ep-1']);
      expect(server.bodies.last['ad_unlocked'], isTrue);
    });

    test('a tap while the batch is on its way waits for it', () async {
      final server = _Server()..gate = Completer<void>();
      final t = _service(server);
      final batch = t.prefetchEpisodes(parts.take(5));
      final tap = t.episode(parts[2]);
      await _settle();
      expect(server.calls, 1);
      server.gate!.complete();
      await batch;
      expect((await tap).uri.path, '/v/ep-2/1/master.m3u8');
      expect(server.calls, 1);
    });

    test('an older server (400) turns episode batches off; taps work as before', () async {
      // The deployed Shorts-only video-token's answer to an episode batch.
      final server = _Server()
        ..status = 400
        ..errorBody = '{"error":"bad_request","detail":"batches are for shorts playback only"}';
      final t = _service(server);
      await t.prefetchEpisodes(parts.take(3));
      expect(t.episodeBatchUnsupported, isTrue);
      expect(t.batchUnsupported, isFalse, reason: 'Shorts batches are separate');
      await t.prefetchEpisodes(parts.take(3));
      expect(server.calls, 1);
      server.status = 200;
      expect((await t.episode(parts[0])).uri.path, '/v/ep-0/1/master.m3u8');
      expect(server.singles, ['ep-0']);
    });

    test('a refused part is asked for again after 10 minutes (published meanwhile)', () async {
      final missing = {'ep-1'};
      final server = _Server(missing: missing);
      final t = _service(server);
      await t.prefetchEpisodes(parts.take(2));
      expect(t.refusedKeys, hasLength(1));
      missing.clear(); // Part 2 goes live; a catalog refresh brings it
      server.now = server.now.add(const Duration(minutes: 9));
      await t.prefetchEpisodes(parts.take(2));
      expect(server.batches, hasLength(1), reason: 'still inside the 10 minutes');
      server.now = server.now.add(const Duration(minutes: 1));
      expect(t.refusedKeys, isEmpty);
      await t.prefetchEpisodes(parts.take(2));
      expect(server.batches.last, ['ep-1']);
      expect((await t.episode(parts[1])).uri.path, '/v/ep-1/1/master.m3u8');
      expect(server.singles, isEmpty, reason: 'the tap uses the prefetched token');
    });

    test('denied and missing parts are not asked for again for 10 minutes', () async {
      final server = _Server(denied: {'ep-1'}, missing: {'ep-2'});
      final t = _service(server);
      await t.prefetchEpisodes(parts.take(4));
      expect(server.batches, [
        ['ep-0', 'ep-1', 'ep-2', 'ep-3'],
      ]);
      expect(t.refusedKeys, hasLength(2));
      // Series reopened, resume, new catalog version: nothing to ask.
      await t.prefetchEpisodes(parts.take(4));
      await t.prefetchEpisodes(parts.take(5));
      expect(server.batches, [
        ['ep-0', 'ep-1', 'ep-2', 'ep-3'],
        ['ep-4'],
      ]);
      // Rights changed for one part (rewarded ad): it may be prefetched again.
      t.invalidate(MediaKind.episode, 'ep-1');
      await t.prefetchEpisodes(parts.take(5));
      expect(server.batches.last, ['ep-1']);
      // Premium / sign-in change clears the whole list.
      t.invalidateAll();
      expect(t.refusedKeys, isEmpty);
    });

    test('an id the server would refuse is left out; batching stays on', () async {
      final server = _Server();
      final t = _service(server);
      final odd = Episode(
        id: 'ep 7 (draft)',
        seriesId: 'last-train',
        episodeNumber: 7,
        title: 'odd',
        videoUrl: '',
        durationSec: 120,
        publishAt: DateTime.utc(2026),
      );
      await t.prefetchEpisodes([parts[0], odd, parts[1]]);
      expect(server.batches, [
        ['ep-0', 'ep-1'],
      ]);
      expect(t.episodeBatchUnsupported, isFalse);
    });

    test('a 400 for the ids (not "unsupported") keeps batches on', () async {
      final server = _Server()
        ..status = 400
        ..errorBody = '{"error":"bad_request","detail":"ids: 1-30 episode ids"}';
      final t = _service(server);
      await t.prefetchEpisodes(parts.take(2));
      expect(t.episodeBatchUnsupported, isFalse);
      server.status = 200;
      await t.prefetchEpisodes(parts.take(4));
      expect(server.batches.last, ['ep-2', 'ep-3'], reason: 'the refused ids are not sent again');
    });

    test('404 / 405 mean no batch endpoint: one by one from then on', () async {
      for (final code in [404, 405]) {
        final server = _Server()..status = code;
        final t = _service(server);
        await t.prefetchEpisodes(parts.take(2));
        expect(t.episodeBatchUnsupported, isTrue, reason: '$code');
      }
    });

    test('which batch answers mean "unsupported"', () {
      bool u(int s, String b) => VideoTokenService.isBatchUnsupported(s, b);
      expect(u(400, '{"error":"bad_request","detail":"batches are for shorts playback only"}'), isTrue);
      expect(u(400, '{"error":"bad_request","detail":"kind and id required"}'), isTrue);
      expect(u(400, '{"error":"unsupported"}'), isTrue);
      expect(u(404, ''), isTrue);
      expect(u(405, ''), isTrue);
      expect(u(400, '{"error":"bad_request","detail":"ids: 1-30 episode ids"}'), isFalse);
      expect(
        u(400, '{"error":"bad_request","detail":"batches are for playback only (no offline, no claims)"}'),
        isFalse,
      );
      expect(u(400, 'not json'), isFalse);
      expect(u(500, '{"error":"unsupported"}'), isFalse);
      expect(
        VideoTokenService.parseBatchRefused('{"items":[],"missing":["a"],"denied":[{"id":"b","reason":"needs_ad"}]}'),
        {'a', 'b'},
      );
      expect(VideoTokenService.parseBatchRefused('junk'), isEmpty);
    });

    test('a failed batch leaves the single request to the tap; nothing throws', () async {
      final server = _Server()..status = 503;
      final t = _service(server);
      await t.prefetchEpisodes(parts.take(3));
      server.status = 200;
      await t.episode(parts[0]);
      expect(server.singles, ['ep-0']);
      expect(t.episodeBatchUnsupported, isFalse);
    });

    test('a viewer change while the batch is on its way caches nothing', () async {
      final server = _Server()..gate = Completer<void>();
      final t = _service(server);
      final batch = t.prefetchEpisodes(parts.take(3));
      await _settle();
      t.clearViewer();
      server.gate!.complete();
      await batch;
      expect(t.cache.length, 0);
    });
  });

  group('renewal', () {
    test('under 30 min left: the cached token plays at once and is renewed behind', () async {
      final server = _Server();
      final t = _service(server);
      await t.prefetchEpisodes(parts.take(1));
      final first = await t.episode(parts[0]);
      server.now = server.now.add(const Duration(hours: 3, minutes: 40)); // 20 min left
      final again = await t.episode(parts[0]);
      expect(again.uri, first.uri, reason: 'no wait: the old token is used');
      await _settle();
      expect(server.batches.length, 2, reason: 'renewed in one background call');
      final renewed = await t.episode(parts[0]);
      expect(renewed.uri, isNot(first.uri));
      expect(renewed.expiresAt, server.now.add(const Duration(hours: 4)));
      // a second play while renewing (or after) does not ask again
      await t.episode(parts[0]);
      await _settle();
      expect(server.calls, 2);
    });

    test('prefetch renews covered tokens that are near their end', () async {
      final server = _Server();
      final t = _service(server);
      await t.prefetchEpisodes(parts.take(4));
      server.now = server.now.add(const Duration(hours: 3, minutes: 45));
      await t.prefetchEpisodes(parts.take(4));
      expect(server.batches, [
        ['ep-0', 'ep-1', 'ep-2', 'ep-3'],
        ['ep-0', 'ep-1', 'ep-2', 'ep-3'],
      ]);
    });

    test('a renewal the server denies is not retried on every play', () async {
      final denied = <String>{};
      final server = _Server(denied: denied);
      final t = _service(server);
      await t.prefetchEpisodes(parts.take(1));
      server.now = server.now.add(const Duration(hours: 3, minutes: 40)); // 20 min left
      denied.add('ep-0'); // e.g. the ad unlock ran out
      await t.episode(parts[0]);
      await _settle();
      expect(server.batches.length, 2, reason: 'one renewal try');
      for (var i = 0; i < 3; i++) {
        await t.episode(parts[0]); // still plays on the old token
        await _settle();
      }
      expect(server.batches.length, 2, reason: 'no renewal per cache hit after a denial');
    });

    test('under 10 min left: the tap waits for a new token (as before)', () async {
      final server = _Server();
      final t = _service(server);
      await t.prefetchEpisodes(parts.take(1));
      server.now = server.now.add(const Duration(hours: 3, minutes: 55));
      await t.episode(parts[0]);
      expect(server.singles, ['ep-0']);
    });
  });

  group('saved tokens', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('kahani_tokens'));
    tearDown(() async {
      await Future<void>.delayed(const Duration(milliseconds: 10)); // let a queued save finish
      dir.deleteSync(recursive: true);
    });

    File file() => File('${dir.path}/secure/video_tokens.json');

    test('round trip for the same viewer: the next launch plays without a call', () async {
      final server = _Server();
      final a = _service(server, dir: dir, viewerId: () => 'user-1');
      await a.prefetchEpisodes(parts.take(3));
      await a.flush();
      expect(file().existsSync(), isTrue);
      final saved = jsonDecode(file().readAsStringSync()) as Map;
      expect(saved['user'], 'user-1');
      expect((saved['items'] as Map).keys, containsAll(['episode:ep-0', 'episode:ep-2']));

      final b = _service(server, dir: dir, viewerId: () => 'user-1');
      await b.restore();
      final calls = server.calls;
      expect((await b.episode(parts[1])).uri.path, '/v/ep-1/1/master.m3u8');
      expect(server.calls, calls);
    });

    test('saved by the debounce after a change, without an explicit flush', () async {
      final server = _Server();
      final a = _service(server, dir: dir, viewerId: () => 'user-1');
      await a.prefetchEpisodes(parts.take(2));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await a.flush(); // waits for the queued write
      expect(file().existsSync(), isTrue);
    });

    test('another viewer never gets them', () async {
      final server = _Server();
      final a = _service(server, dir: dir, viewerId: () => 'user-1');
      await a.prefetchEpisodes(parts.take(2));
      await a.flush();
      final b = _service(server, dir: dir, viewerId: () => 'user-2');
      await b.restore();
      expect(b.cache.length, 0);
      final none = _service(server, dir: dir, viewerId: () => null);
      await none.restore();
      expect(none.cache.length, 0);
    });

    test('sign-out / viewer change deletes the file', () async {
      final server = _Server();
      final a = _service(server, dir: dir, viewerId: () => 'user-1');
      await a.prefetchEpisodes(parts.take(2));
      await a.flush();
      expect(file().existsSync(), isTrue);
      a.clearViewer();
      await a.flush();
      expect(file().existsSync(), isFalse);
      expect(a.cache.length, 0);
    });

    test('expired or nearly expired tokens are not restored; a bad file is ignored', () async {
      final server = _Server();
      final a = _service(server, dir: dir, viewerId: () => 'user-1');
      await a.prefetchEpisodes(parts.take(2));
      await a.flush();
      server.now = server.now.add(const Duration(hours: 3, minutes: 55));
      final b = _service(server, dir: dir, viewerId: () => 'user-1');
      await b.restore();
      expect(b.cache.length, 0);

      file().writeAsStringSync('{not json');
      final c = _service(server, dir: dir, viewerId: () => 'user-1');
      await c.restore();
      expect(c.cache.length, 0);
    });

    test('tokens in memory win over the saved ones', () async {
      final server = _Server();
      final a = _service(server, dir: dir, viewerId: () => 'user-1');
      await a.prefetchEpisodes(parts.take(1));
      await a.flush();
      final b = _service(server, dir: dir, viewerId: () => 'user-1');
      final fresh = await b.episode(parts[0]); // fetched before restore finished
      await b.restore();
      expect((await b.episode(parts[0])).uri, fresh.uri);
    });
  });

  group('TokenCache JSON', () {
    test('only usable, non-offline, non-direct entries; restore skips junk', () {
      var now = DateTime.utc(2026, 12, 13, 12);
      final c = TokenCache(clock: () => now);
      final exp = now.add(const Duration(hours: 4));
      c.put('episode:a', PlaybackSource(uri: Uri.parse('https://m/v/a/m.m3u8?t=1'), expiresAt: exp, watermark: true));
      c.put('episode:b', PlaybackSource(uri: Uri.parse('https://m/v/b/m.m3u8?t=2'), expiresAt: now));
      c.put('episode:c', PlaybackSource(uri: Uri.parse('https://x/c.mp4'), direct: true));
      c.put('episode:d:offline', PlaybackSource(uri: Uri.parse('https://m/v/d/m.m3u8?t=3'), expiresAt: exp));
      final j = c.toJson();
      expect(j.keys, ['episode:a']);
      final d = TokenCache(clock: () => now);
      expect(
        d.restore({
          ...j,
          'x': 1,
          'episode:y': {'u': 7},
          'episode:z': {'u': 'nope', 'e': 1},
        }),
        1,
      );
      final a = d.get('episode:a')!;
      expect([a.watermark, a.expiresAt, a.uri.query], [true, exp, 't=1']);
      now = now.add(const Duration(hours: 3, minutes: 35));
      expect(d.expiresSoon('episode:a'), isTrue);
      expect(d.get('episode:a'), isNotNull);
    });
  });

  group('Home targets', () {
    late Catalog catalog;
    late UserPrefs prefs;
    setUp(() async {
      SharedPreferences.setMockInitialValues({
        'interests_v3': <String>['mythology', 'suspense'],
      });
      prefs = UserPrefs(await SharedPreferences.getInstance());
      catalog = Catalog(repository: FileRepo(), freeOnly: true);
      await catalog.load();
      await catalog.whenReady();
    });

    test('tokens: Continue Watching and its next part first, then pick, Part 1s, Stories; max 30', () {
      final some = catalog.episodes.firstWhere((e) => catalog.nextAfter(e) != null);
      prefs.saveProgress(some.id, const Duration(seconds: 30));
      final targets = homeTokenTargets(catalog, prefs);
      expect(targets.take(2).map((e) => e.id), [some.id, catalog.nextAfter(some)!.id]);
      expect(targets.length, lessThanOrEqualTo(VideoTokenService.episodeBatchMax));
      expect(targets.map((e) => e.id).toSet(), hasLength(targets.length));
      final pick = catalog.todaysPick(prefs.interests);
      if (pick != null) expect(targets.map((e) => e.id), contains(pick.id));
      for (final s in catalog.forYou(prefs.interests).take(6)) {
        final first = catalog.firstEpisode(s.id);
        if (first != null) expect(targets.map((e) => e.id), contains(first.id));
      }
    });

    test('images: non-empty, unique, include the genre art and the first shelves', () {
      final urls = homeImageUrls(catalog, prefs);
      expect(urls, isNotEmpty);
      expect(urls.toSet(), hasLength(urls.length));
      expect(urls.where((u) => u.isEmpty), isEmpty);
      for (final g in catalog.genres.where((g) => g.art.isNotEmpty)) {
        expect(urls, contains(g.art));
      }
      final firstSeries = catalog.forYou(prefs.interests).first;
      if (firstSeries.poster.isNotEmpty) expect(urls, contains(firstSeries.poster));
    });
  });

  group('auth pre-refresh', () {
    late Directory dir;
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      dir = Directory.systemTemp.createTempSync('kahani_auth');
    });
    tearDown(() => dir.deleteSync(recursive: true));

    String jwt(Map<String, Object> claims) =>
        'h.${base64Url.encode(utf8.encode(jsonEncode(claims))).replaceAll('=', '')}.s';

    test('refreshes at launch / resume only when the JWT ends within 15 min; never signs up', () async {
      var now = DateTime.utc(2026, 5, 1, 10);
      final log = <String>[];
      final client = MockClient((req) async {
        log.add(req.url.path);
        return http.Response(
          jsonEncode({
            'access_token': jwt({'sub': 'u', 'exp': now.add(const Duration(hours: 1)).millisecondsSinceEpoch ~/ 1000}),
            'refresh_token': 'r',
            'expires_in': 3600,
          }),
          200,
        );
      });
      final auth = AuthService(
        await SharedPreferences.getInstance(),
        client: client,
        baseDir: () async => dir,
        clock: () => now,
        backend: true,
      );
      await auth.preRefresh();
      expect(log, isEmpty, reason: 'no session: nothing, no anonymous sign-up');
      await auth.ensureSession();
      expect(log, ['/auth/v1/signup']);
      await auth.preRefresh();
      expect(log, hasLength(1), reason: '1 h left');
      now = now.add(const Duration(minutes: 50)); // 10 min left
      await auth.preRefresh();
      expect(log.last, '/auth/v1/token');
      expect(log, hasLength(2));
      // the tap right after uses the renewed token without another call
      await auth.validAccessToken();
      expect(log, hasLength(2));
    });
  });
}
