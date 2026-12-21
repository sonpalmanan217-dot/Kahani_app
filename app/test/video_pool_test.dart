import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kahani/models/models.dart';
import 'package:kahani/services/download_service.dart';
import 'package:kahani/services/platform_extras.dart';
import 'package:kahani/services/video_pool.dart';
import 'package:kahani/services/video_token_service.dart';
import 'package:video_player/video_player.dart';
// ignore: depend_on_referenced_packages
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

/// video_player with no native side. Players initialise only when the test
/// says so ([ready]) unless [autoInit] is on.
class _FakePlatform extends VideoPlayerPlatform {
  bool autoInit = false;
  int _next = 0;
  final streams = <int, StreamController<VideoEvent>>{};
  final disposed = <int>[];
  final seeks = <Duration>[];
  final sources = <String?>[];

  void ready(int id) => streams[id]!.add(
    VideoEvent(eventType: VideoEventType.initialized, duration: const Duration(seconds: 90), size: const Size(9, 16)),
  );

  void buffered(int id, int seconds) => streams[id]!.add(
    VideoEvent(
      eventType: VideoEventType.bufferingUpdate,
      buffered: [DurationRange(Duration.zero, Duration(seconds: seconds))],
    ),
  );

  void complete(int id) => streams[id]!.add(VideoEvent(eventType: VideoEventType.completed));

  void fail(int id, String message) => streams[id]!.addError(PlatformException(code: 'VideoError', message: message));

  @override
  Future<void> init() async {}

  @override
  Future<int?> create(DataSource dataSource) async => _open(dataSource.uri);

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async => _open(options.dataSource.uri);

  int _open(String? uri) {
    final id = _next++;
    sources.add(uri);
    late final StreamController<VideoEvent> c;
    c = StreamController<VideoEvent>(
      onListen: () {
        if (autoInit) ready(id);
      },
    );
    streams[id] = c;
    return id;
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) => streams[playerId]!.stream;

  @override
  Future<void> dispose(int playerId) async {
    disposed.add(playerId);
    await streams[playerId]?.close();
  }

  @override
  Future<void> setLooping(int playerId, bool looping) async {}
  final plays = <int>[];
  @override
  Future<void> play(int playerId) async => plays.add(playerId);
  Completer<void>? pauseGate;
  @override
  Future<void> pause(int playerId) async => pauseGate?.future;
  @override
  Future<void> setVolume(int playerId, double volume) async {}
  @override
  Future<void> seekTo(int playerId, Duration position) async => seeks.add(position);
  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}
  @override
  Future<Duration> getPosition(int playerId) async => Duration.zero;
  @override
  Future<void> setMixWithOthers(bool mixWithOthers) async {}
  @override
  Widget buildView(int playerId) => const SizedBox();
}

/// Only [hls] ids are downloaded (offline HLS copy).
class _OfflineOnly extends Fake implements DownloadService {
  _OfflineOnly(this.hls);
  final Map<String, Uri> hls;
  @override
  Future<LocalMedia?> localMedia(String episodeId) async {
    final u = hls[episodeId];
    return u == null ? null : LocalMedia.hls(u);
  }
}

Episode _ep(String id, {String url = 'https://cdn.example/a.mp4'}) => Episode(
  id: id,
  seriesId: 's',
  episodeNumber: 1,
  title: id,
  videoUrl: url,
  durationSec: 90,
  publishAt: DateTime.utc(2024),
);

/// Lets pending futures / platform calls run.
Future<void> _settle() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _FakePlatform fake;

  setUp(() {
    fake = _FakePlatform();
    VideoPlayerPlatform.instance = fake;
  });

  test('a release while the player is still initialising fails the waiter at once (no endless spinner)', () async {
    final pool = VideoPool();
    final f = pool.episode(_ep('a'));
    await _settle();
    expect(pool.aliveCount, 1);
    pool.release('a');
    await expectLater(f.timeout(const Duration(seconds: 1)), throwsA(isA<VideoReleased>()));
    expect(pool.aliveCount, 0);
  });

  test('eviction never takes a pinned (on-screen) video that is still loading', () async {
    final pool = VideoPool(maxAlive: 2);
    pool.pin('a');
    final a = pool.episode(_ep('a'));
    pool.preloadEpisode(_ep('b'));
    pool.preloadEpisode(_ep('c'));
    await _settle();
    expect(pool.peek('a'), isNotNull, reason: 'current page kept');
    expect(pool.aliveCount, 2);
    fake.ready(0);
    expect(await a.timeout(const Duration(seconds: 1)), same(pool.peek('a')));
    pool.dispose();
  });

  test('ready ones are evicted before ones still loading', () async {
    fake.autoInit = false;
    final pool = VideoPool(maxAlive: 2);
    final a = pool.episode(_ep('a'));
    await _settle();
    fake.ready(0);
    await a;
    pool.preloadEpisode(_ep('b')); // loading
    await _settle();
    pool.preloadEpisode(_ep('c')); // loading, over the limit
    await _settle();
    expect(pool.peek('a'), isNull, reason: 'a was ready and least recent');
    expect(pool.peek('b'), isNotNull);
    pool.dispose();
  });

  test('a release during the token fetch stops the creation (no orphan player)', () async {
    final gate = Completer<void>();
    final tokens = VideoTokenService(
      accessToken: ({bool forceRefresh = false}) async => 'jwt',
      enabled: true,
      functionsUrl: 'https://fn.example',
      client: MockClient((req) async {
        await gate.future;
        return http.Response(
          '{"url":"https://media.example/v/a/1/master.m3u8?t=T","expires_at":4102444800,"watermark":false}',
          200,
        );
      }),
    );
    final pool = VideoPool(tokens: tokens);
    final f = pool.episode(_ep('a'));
    await _settle();
    pool.release('a');
    gate.complete();
    await expectLater(f, throwsA(isA<VideoReleased>()));
    expect(pool.aliveCount, 0);
    expect(fake.sources, isEmpty);
  });

  test('init timeout fails (and frees) the slot so a retry can start fresh', () async {
    final pool = VideoPool(initTimeout: const Duration(milliseconds: 50));
    await expectLater(pool.episode(_ep('a')), throwsA(isA<VideoInitTimeout>()));
    expect(pool.aliveCount, 0);
    fake.autoInit = true;
    expect(await pool.episode(_ep('a')), isNotNull);
    pool.dispose();
  });

  test('a slow load that keeps downloading gets more time; a stuck one fails', () async {
    final pool = VideoPool(initTimeout: const Duration(milliseconds: 80));
    final f = pool.episode(_ep('a'));
    await _settle();
    fake.buffered(0, 1);
    await Future<void>.delayed(const Duration(milliseconds: 120)); // past the 1st check: moved
    fake.ready(0);
    expect(await f, isNotNull, reason: 'still downloading: not thrown away');

    final g = pool.episode(_ep('b'));
    await _settle();
    fake.buffered(1, 1);
    await expectLater(g, throwsA(isA<TimeoutException>()), reason: 'one extension at most');
    expect(pool.peek('b'), isNull);
    pool.dispose();
  });

  test('Android Shorts loop: a pause during the restart is not undone by its play()', () async {
    fake.autoInit = true;
    const s = Short(id: 'x', seriesId: 's', title: 'x', videoUrl: 'https://cdn.example/x.mp4');
    final pool = VideoPool(platform: TargetPlatform.android);
    final c = await pool.short(s);
    await c.play();
    fake.plays.clear();
    fake.complete(0);
    await _settle();
    expect(fake.plays, [0], reason: 'loops on its own');

    await c.play();
    fake.plays.clear();
    fake.pauseGate = Completer<void>(); // the restart waits on the platform
    fake.complete(0);
    await _settle();
    pool.holdLoop(VideoPool.shortKey('x')); // page left / paused in that moment
    fake.pauseGate!.complete();
    await _settle();
    expect(fake.plays, isEmpty);
    expect(c.value.isPlaying, isFalse);
    pool.dispose();
  });

  test('a token that cannot be fetched fails as VideoTokenError; a refusal stays VideoAccessDenied', () async {
    var status = 500;
    var offline = false;
    final tokens = VideoTokenService(
      accessToken: ({bool forceRefresh = false}) async => 'jwt',
      enabled: true,
      functionsUrl: 'https://fn.example',
      client: MockClient((req) async {
        if (offline) throw http.ClientException('Connection failed');
        return http.Response('{"error":"x"}', status);
      }),
    );
    final pool = VideoPool(tokens: tokens);
    final hls = _ep('a', url: 'https://media.example/v/a/1/master.m3u8');
    Object? error;
    try {
      await pool.episode(hls);
    } catch (e) {
      error = e;
    }
    expect(error, isA<VideoTokenError>());
    expect((error! as VideoTokenError).cause.toString(), contains('HTTP 500'));
    offline = true;
    await expectLater(
      pool.episode(_ep('b', url: hls.videoUrl)),
      throwsA(isA<VideoTokenError>().having((e) => e.cause, 'cause', isA<http.ClientException>())),
    );
    offline = false;
    status = 403;
    await expectLater(pool.episode(_ep('c', url: hls.videoUrl)), throwsA(isA<VideoAccessDenied>()));
    expect(fake.sources, isEmpty, reason: 'no player without a token');
    pool.dispose();
  });

  test('a network error keeps the cached token; a 403 drops it', () async {
    var calls = 0;
    final tokens = VideoTokenService(
      accessToken: ({bool forceRefresh = false}) async => 'jwt',
      enabled: true,
      functionsUrl: 'https://fn.example',
      client: MockClient((req) async {
        calls++;
        return http.Response(
          '{"url":"https://media.example/v/a/1/master.m3u8?t=T$calls","expires_at":4102444800,"watermark":false}',
          200,
        );
      }),
    );
    final pool = VideoPool(tokens: tokens);
    final f1 = pool.episode(_ep('a'));
    await _settle();
    fake.fail(0, 'Source error: Unable to connect');
    await expectLater(f1, throwsA(anything));
    final f2 = pool.episode(_ep('a'));
    await _settle();
    expect(calls, 1, reason: 'network drop: same token reused');
    fake.fail(1, 'Source error: Response code: 403');
    await expectLater(f2, throwsA(anything));
    fake.autoInit = true;
    await pool.episode(_ep('a'));
    expect(calls, 2, reason: 'refused token fetched again');
    pool.dispose();
  });

  test('resume: HLS asks the stream to start there; MP4 seeks once', () async {
    final u = Uri.parse('https://media.example/v/a/1/master.m3u8?t=T');
    expect(VideoPool.withStartOffset(u, const Duration(seconds: 40)).queryParameters, {'t': 'T', 'start': '40'});
    expect(VideoPool.withStartOffset(u, const Duration(seconds: 1)), u, reason: 'tiny offsets start at 0');
    expect(
      VideoPool.withStartOffset(u, const Duration(seconds: 88), length: const Duration(seconds: 90)),
      u,
      reason: 'almost finished restarts',
    );
    final mp4 = Uri.parse('https://cdn.example/a.mp4');
    expect(VideoPool.withStartOffset(mp4, const Duration(seconds: 40)), mp4);

    fake.autoInit = true;
    final pool = VideoPool();
    await pool.episode(_ep('a'), startAt: const Duration(seconds: 40));
    expect(fake.seeks, [const Duration(seconds: 40)], reason: 'MP4 has no EXT-X-START: seek once');
    pool.dispose();
  });

  test('Android asks for the inline AES key (ik=1) on signed HLS only; iOS and offline never do', () {
    final hls = Uri.parse('https://media.example/v/a/1/master.m3u8?t=T&start=40');
    expect(VideoPool.withInlineKey(hls, android: true).queryParameters, {'t': 'T', 'start': '40', 'ik': '1'});
    expect(VideoPool.withInlineKey(hls, android: false), hls, reason: 'AVPlayer takes no data: keys');
    final unsigned = Uri.parse('https://media.example/v/a/1/master.m3u8');
    expect(VideoPool.withInlineKey(unsigned, android: true), unsigned, reason: 'no token: not our signed stream');
    final mp4 = Uri.parse('https://cdn.example/a.mp4?t=T');
    expect(VideoPool.withInlineKey(mp4, android: true), mp4);
  });

  for (final (platform, wantIk) in [(TargetPlatform.android, true), (TargetPlatform.iOS, false)]) {
    test(
      '${platform.name}: the player gets ${wantIk ? '' : 'no '}ik=1 on the signed stream; a download never',
      () async {
        fake.autoInit = true;
        final tokens = VideoTokenService(
          accessToken: ({bool forceRefresh = false}) async => 'jwt',
          enabled: true,
          functionsUrl: 'https://fn.example',
          client: MockClient(
            (req) async => http.Response(
              '{"url":"https://media.example/v/a/1/master.m3u8?t=T","expires_at":4102444800,"watermark":false}',
              200,
            ),
          ),
        );
        final local = Uri.parse('http://127.0.0.1:9/offline/b/master.m3u8?t=L');
        final pool = VideoPool(tokens: tokens, downloads: _OfflineOnly({'b': local}), platform: platform);
        await pool.episode(_ep('a'));
        await pool.episode(_ep('b'));
        final streamed = Uri.parse(fake.sources[0]!);
        expect(streamed.queryParameters['ik'], wantIk ? '1' : isNull);
        expect(streamed.queryParameters['t'], 'T');
        expect(fake.sources[1], local.toString(), reason: 'offline copy is played as stored');
        pool.dispose();
      },
    );
  }

  test('readyForNext: ready with 6 s downloaded ahead (or the rest), never while loading or stalled', () {
    VideoPlayerValue v({bool init = true, bool buffering = false, int pos = 0, int buf = 0, int dur = 90}) =>
        VideoPlayerValue(
          duration: Duration(seconds: dur),
          isInitialized: init,
          isBuffering: buffering,
          position: Duration(seconds: pos),
          buffered: [DurationRange(Duration.zero, Duration(seconds: buf))],
        );
    expect(VideoPool.readyForNext(v(buf: 6)), isTrue, reason: 'at 0 s played');
    expect(VideoPool.readyForNext(v(buf: 5)), isFalse);
    expect(VideoPool.readyForNext(v(pos: 10, buf: 15)), isFalse, reason: '5 s ahead of the position');
    expect(VideoPool.readyForNext(v(pos: 10, buf: 16)), isTrue);
    expect(VideoPool.readyForNext(v(init: false, buf: 30)), isFalse);
    expect(VideoPool.readyForNext(v(buffering: true, buf: 30)), isFalse);
    expect(VideoPool.readyForNext(v(pos: 86, buf: 90)), isTrue, reason: 'the rest is downloaded');
  });

  test('low-RAM mode trims to 2 and screens see it', () async {
    fake.autoInit = true;
    final pool = VideoPool();
    for (final id in ['a', 'b', 'c']) {
      await pool.episode(_ep(id));
    }
    expect(pool.aliveCount, 3);
    expect(pool.lowMemory, isFalse);
    pool.maxAlive = 2;
    expect(pool.aliveCount, 2);
    expect(pool.lowMemory, isTrue);
    expect(pool.peek('a'), isNull);
    pool.dispose();
  });

  test('a player that died after it was ready is replaced, not handed out again', () async {
    fake.autoInit = true;
    final pool = VideoPool();
    final c1 = await pool.episode(_ep('a'));
    fake.fail(0, 'Source error');
    await _settle();
    expect(c1.value.hasError, isTrue);
    final c2 = await pool.episode(_ep('a'));
    expect(c2, isNot(same(c1)));
    expect(fake.disposed, contains(0));
    pool.dispose();
  });

  test('whenReady attaches to a preload without creating one', () async {
    final pool = VideoPool();
    expect(await pool.whenReady('a'), isNull);
    pool.preloadEpisode(_ep('a'));
    await _settle();
    final w = pool.whenReady('a');
    fake.ready(0);
    expect(await w, same(pool.peek('a')));
    pool.dispose();
  });

  test('isAuthError reads player error texts', () {
    expect(VideoPool.isAuthError('Source error: Response code: 403'), isTrue);
    expect(VideoPool.isAuthError('CoreMediaErrorDomain error -12660 - HTTP 401: Unauthorized'), isTrue);
    expect(VideoPool.isAuthError('Unable to connect to media.example:443'), isFalse);
    expect(VideoPool.isAuthError('error 14030'), isFalse);
  });

  test('low-RAM heuristic', () {
    String mem(int gbTenths) => 'MemTotal:        ${gbTenths * 1024 * 1024 ~/ 10} kB\nMemFree: 1 kB';
    expect(PlatformExtras.lowRamFrom(meminfo: mem(28), cores: 8), isTrue, reason: '"3 GB" phone');
    expect(PlatformExtras.lowRamFrom(meminfo: mem(37), cores: 8), isFalse, reason: '"4 GB" phone');
    expect(PlatformExtras.lowRamFrom(meminfo: mem(37), cores: 4), isTrue, reason: 'quad-core');
    expect(PlatformExtras.lowRamFrom(meminfo: '', cores: 8), isFalse);
    expect(debugDefaultTargetPlatformOverride, isNull);
  });
  test('a fresh retry (error or stalled start) gets a new token and the key file instead of ik=1', () async {
    var calls = 0;
    final tokens = VideoTokenService(
      accessToken: ({bool forceRefresh = false}) async => 'jwt',
      enabled: true,
      functionsUrl: 'https://fn.example',
      client: MockClient((req) async {
        calls++;
        return http.Response(
          '{"url":"https://media.example/v/a/1/master.m3u8?t=T$calls","expires_at":4102444800,"watermark":false}',
          200,
        );
      }),
    );
    final pool = VideoPool(tokens: tokens, platform: TargetPlatform.android);
    // First start: never becomes ready (the page's first-frame watchdog
    // gives up on it).
    unawaited(pool.episode(_ep('a')).then<void>((_) {}, onError: (_) {}));
    await _settle();
    expect(Uri.parse(fake.sources[0]!).queryParameters['ik'], '1');
    fake.autoInit = true;
    await pool.episode(_ep('a'), fresh: true);
    expect(calls, 2, reason: 'a fresh token, not the cached one');
    final retry = Uri.parse(fake.sources[1]!);
    expect(retry.queryParameters['t'], 'T2');
    expect(retry.queryParameters['ik'], isNull, reason: 'plain key file on the retry');
    expect(fake.disposed, contains(0), reason: 'the stalled player is dropped');
    expect(pool.inlineKeyFor('a'), isFalse);
    expect(pool.inlineKeyFor('b'), isTrue, reason: 'one bad video does not switch the inline key off');
    await pool.episode(_ep('b'), fresh: true);
    expect(pool.inlineKeyFor('b'), isFalse);
    expect(
      pool.inlineKeyFor('c'),
      isTrue,
      reason: 'error retries (a flaky network looks the same) never switch it off for every video',
    );
    await pool.episode(_ep('c'), fresh: true, stalled: true);
    expect(pool.inlineKeyFor('d'), isTrue, reason: 'one stalled video is not enough');
    await pool.episode(_ep('d'), fresh: true, stalled: true);
    expect(pool.inlineKeyFor('e'), isFalse, reason: 'two videos stalled with ik=1: off for the session');
    pool.dispose();
  });

  test('a fresh retry keeps a healthy, playing slot', () async {
    fake.autoInit = true;
    final pool = VideoPool();
    final c = await pool.episode(_ep('a'));
    expect(identical(await pool.episode(_ep('a'), fresh: true), c), isTrue);
    pool.dispose();
  });
}
