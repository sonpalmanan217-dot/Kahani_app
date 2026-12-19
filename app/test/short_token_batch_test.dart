// Shorts playback tokens in batches: one `video-token` call covers the next
// ~10 clips, so swiping the Shorts feed costs about one call per 7–10 clips
// instead of one per clip (Supabase counts every function call).
import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kahani/models/models.dart';
import 'package:kahani/services/video_pool.dart';
import 'package:kahani/services/video_token_service.dart';

Short _short(int i) => Short(id: 'sh-$i', seriesId: 'last-train', title: 'S$i', videoUrl: '');

/// A video-token that knows batches: signs every id except [missing].
class _Server {
  _Server({this.missing = const {}});

  final Set<String> missing;
  final List<Map<String, dynamic>> bodies = [];
  int status = 200;

  /// Body of a non-200 answer.
  String errorBody = '{"error":"x"}';
  Completer<void>? gate;
  DateTime now = DateTime.utc(2026, 12, 13, 12);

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
    'url': 'https://media.example/${kind == 'short' ? 's' : 'v'}/$id/1/master.m3u8?t=tok-$id',
    'expires_at': now.add(const Duration(hours: 4)).toIso8601String(),
    'expires_in': 14400,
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
    if (ids is List) {
      final want = ids.cast<String>();
      return http.Response(
        jsonEncode({
          'kind': 'short',
          'items': [for (final id in want.where((id) => !missing.contains(id))) item(id, 'short')],
          'missing': [for (final id in want.where(missing.contains)) id],
        }),
        200,
      );
    }
    final id = body['id'] as String;
    if (missing.contains(id)) return http.Response('{"error":"not_found"}', 404);
    return http.Response(jsonEncode(item(id, body['kind'] as String)), 200);
  });
}

VideoTokenService _service(_Server server, {bool enabled = true, List<bool>? refreshes}) => VideoTokenService(
  accessToken: ({bool forceRefresh = false}) async {
    refreshes?.add(forceRefresh);
    return 'jwt';
  },
  client: server.client,
  functionsUrl: 'https://fn.example',
  enabled: enabled,
  clock: () => server.now,
  adRetryDelay: Duration.zero,
  busyRetryCap: Duration.zero,
);

void main() {
  final feed = List.generate(60, _short);
  List<Short> upcoming(int index, [int count = 20]) => feed.skip(index).take(count).toList();

  test('one call fetches the next 10 clips; playing them costs nothing more', () async {
    final server = _Server();
    final t = _service(server);
    await t.prefetchShorts(upcoming(0));
    expect(server.calls, 1);
    expect(server.bodies.single['kind'], 'short');
    expect(server.batches.single, [for (var i = 0; i < 10; i++) 'sh-$i']);
    for (var i = 0; i < 10; i++) {
      final src = await t.short(feed[i]);
      expect(src.uri.path, '/s/sh-$i/1/master.m3u8');
      expect(src.expiresAt, server.now.add(const Duration(hours: 4)));
    }
    expect(server.calls, 1, reason: 'all 10 came from the batch');
  });

  test('swiping 50 Shorts: about one call per 8 clips instead of 50', () async {
    final server = _Server();
    final t = _service(server);
    for (var i = 0; i < 50; i++) {
      await t.prefetchShorts(upcoming(i));
      await t.short(feed[i]);
    }
    expect(server.singles, isEmpty);
    expect(server.calls, lessThanOrEqualTo(7));
    expect(server.batches.every((b) => b.length <= VideoTokenService.shortBatchMax), isTrue);
    // never asks twice for a clip it has
    final asked = server.batches.expand((b) => b).toList();
    expect(asked.toSet(), hasLength(asked.length));
  });

  test('no call while the next 3 clips are covered', () async {
    final server = _Server();
    final t = _service(server);
    await t.prefetchShorts(upcoming(0));
    for (var i = 1; i <= 7; i++) {
      await t.prefetchShorts(upcoming(i)); // sh-i .. sh-(i+2) all have tokens
    }
    expect(server.calls, 1);
    await t.prefetchShorts(upcoming(8)); // sh-10 is not covered
    expect(server.calls, 2);
    expect(server.batches.last, [for (var i = 10; i < 20; i++) 'sh-$i']);
  });

  test('a clip that plays while its batch is on the way waits for it (no second call)', () async {
    final server = _Server()..gate = Completer<void>();
    final t = _service(server);
    final batch = t.prefetchShorts(upcoming(0));
    final play = t.short(feed[0]);
    final again = t.prefetchShorts(upcoming(0)); // already covered: no new call
    await Future<void>.delayed(Duration.zero);
    expect(server.calls, 1);
    server.gate!.complete();
    await Future.wait([batch, again]);
    expect((await play).uri.path, '/s/sh-0/1/master.m3u8');
    expect(server.calls, 1);
  });

  test('a clip the batch did not return (not out yet, removed) is asked alone when it plays', () async {
    final server = _Server(missing: {'sh-2'});
    final t = _service(server);
    await t.prefetchShorts(upcoming(0));
    await t.short(feed[1]);
    expect(server.calls, 1);
    await expectLater(t.short(feed[2]), throwsA(anything));
    expect(server.singles, ['sh-2']);
  });

  test('a failed batch makes no calls by itself; clips then fall back to the single request', () async {
    final server = _Server()..status = 503;
    final t = _service(server);
    await t.prefetchShorts(upcoming(0));
    expect(server.calls, 1);
    expect(t.batchUnsupported, isFalse);
    server.status = 200;
    expect((await t.short(feed[0])).uri.path, '/s/sh-0/1/master.m3u8');
    expect(server.singles, ['sh-0'], reason: 'only the clip that actually plays');
    // the failed batch left nothing behind: the next prefetch batches again
    await t.prefetchShorts(upcoming(1));
    expect(server.batches, hasLength(2));
    expect(server.batches.last.first, 'sh-1');
  });

  test('network error: same, the clip plays with a single request', () async {
    var fail = true;
    final bodies = <Map<String, dynamic>>[];
    final t = VideoTokenService(
      accessToken: ({bool forceRefresh = false}) async => 'jwt',
      client: MockClient((req) async {
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        bodies.add(body);
        if (fail) throw http.ClientException('offline');
        return http.Response(jsonEncode({'url': 'https://media.example/s/${body['id']}/1/master.m3u8?t=x'}), 200);
      }),
      functionsUrl: 'https://fn.example',
      enabled: true,
    );
    await t.prefetchShorts(upcoming(0));
    fail = false;
    expect((await t.short(feed[0])).uri.path, '/s/sh-0/1/master.m3u8');
    expect(bodies.map((b) => b['id'] ?? 'batch'), ['batch', 'sh-0']);
  });

  test('an older video-token without batches (400): back to one token per clip, as before', () async {
    // A pre-batch video-token ignores `ids` and wants an id.
    final server = _Server()
      ..status = 400
      ..errorBody = '{"error":"bad_request","detail":"kind and id required"}';
    final t = _service(server);
    await t.prefetchShorts(upcoming(0));
    expect(t.batchUnsupported, isTrue);
    server.status = 200;
    await t.prefetchShorts(upcoming(0));
    expect(server.singles, ['sh-0']);
    await t.prefetchShorts(upcoming(0)); // sh-1 next
    expect(server.singles, ['sh-0', 'sh-1']);
    expect(server.batches, hasLength(1), reason: 'never tries a batch again this session');
  });

  test('401: the session is refreshed and the batch retried once', () async {
    final server = _Server()..status = 401;
    final refreshes = <bool>[];
    final t = _service(server, refreshes: refreshes);
    await t.prefetchShorts(upcoming(0));
    expect(refreshes, [false, true]);
    expect(server.calls, 2);
    expect(t.batchUnsupported, isFalse);
  });

  test('sign-in / Premium change while a batch is on its way: its tokens are not kept', () async {
    final server = _Server()..gate = Completer<void>();
    final t = _service(server);
    final batch = t.prefetchShorts(upcoming(0));
    await Future<void>.delayed(Duration.zero);
    t.invalidateAll();
    server.gate!.complete();
    await batch;
    expect(t.cache.length, 0);
    server.gate = null;
    await t.short(feed[0]);
    expect(server.singles, ['sh-0']);
  });

  test('demo mode (no backend): no calls at all', () async {
    final server = _Server();
    await _service(server, enabled: false).prefetchShorts(upcoming(0));
    expect(server.calls, 0);
  });

  test('a small library repeats: each clip is asked once', () async {
    final server = _Server();
    final t = _service(server);
    final three = feed.take(3).toList();
    await t.prefetchShorts([...three, ...three, ...three]);
    expect(server.batches.single, ['sh-0', 'sh-1', 'sh-2']);
  });

  test('episodes keep their single request (no batch, ad claim flow unchanged)', () async {
    final server = _Server();
    final t = _service(server);
    final ep = Episode(
      id: 'ep-1',
      seriesId: 'last-train',
      episodeNumber: 1,
      title: 't',
      videoUrl: '',
      durationSec: 90,
      publishAt: DateTime(2026),
    );
    await t.episode(ep);
    expect(server.bodies.single, {'kind': 'episode', 'id': 'ep-1'});
  });

  test('parseBatchResponse keeps good items and skips broken ones', () {
    final now = DateTime.utc(2026, 12, 13);
    final m = VideoTokenService.parseBatchResponse(
      jsonEncode({
        'kind': 'short',
        'items': [
          {'id': 'a', 'url': 'https://m/s/a/1/master.m3u8?t=1', 'expires_at': '2026-12-13T04:00:00.000Z'},
          {'id': 'b', 'url': ''},
          {'url': 'https://m/s/c/1/master.m3u8?t=1'},
          'junk',
          {'id': 'd', 'url': 'https://x/d.mp4', 'expires_at': null, 'protected': false},
        ],
        'missing': ['e'],
      }),
      now: now,
    );
    expect(m.keys, ['a', 'd']);
    expect(m['a']!.expiresAt, DateTime.utc(2026, 12, 13, 4));
    expect(m['d']!.expiresAt, now.add(const Duration(hours: 4)));
    expect(() => VideoTokenService.parseBatchResponse('{"url":"x"}', now: now), throwsFormatException);
  });

  test('VideoPool.prefetchShorts hands the coming clips to the token service', () async {
    final server = _Server();
    final pool = VideoPool(tokens: _service(server));
    pool.prefetchShorts(upcoming(0));
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(server.batches.single, hasLength(10));
    pool.prefetchShorts(const []);
    expect(server.calls, 1);
  });
}
