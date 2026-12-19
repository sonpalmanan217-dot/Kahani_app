// Images that load fast and do not fail for good: poster variant URLs,
// bundled genre art, the download queue (priority, stall timeout, retries,
// 404 fallback) and KImage's retry after an error.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:kahani/design/widgets/widgets.dart';
import 'package:kahani/models/models.dart';
import 'package:kahani/screens/onboarding/interests_screen.dart';
import 'package:material_ui/material_ui.dart' hide Thumb;

import 'test_app.dart';

const _orig = 'https://media.example/p/episode/maihar-01/d4caf3d6e88819c2.jpg';
const _small = 'https://media.example/p/episode/maihar-01/d4caf3d6e88819c2_w240.webp';
const _large = 'https://media.example/p/episode/maihar-01/d4caf3d6e88819c2_w720.webp';

/// A client whose answers the test controls per request.
class _Client extends http.BaseClient {
  _Client(this.handler);
  final Future<http.StreamedResponse> Function(http.BaseRequest req) handler;
  final requests = <String>[];
  final aborted = <String>[];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    requests.add(request.url.toString());
    if (request case http.Abortable(:final abortTrigger?)) {
      abortTrigger.whenComplete(() => aborted.add(request.url.toString()));
    }
    return handler(request);
  }
}

/// A valid 1x1 PNG.
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

/// Loads [p] through the image pipeline (real decode; call inside runAsync).
Future<ImageInfo> _resolve(ImageProvider p) {
  final done = Completer<ImageInfo>();
  p
      .resolve(ImageConfiguration.empty)
      .addListener(
        ImageStreamListener(
          (info, _) {
            if (!done.isCompleted) done.complete(info);
          },
          onError: (e, _) {
            if (!done.isCompleted) done.completeError(e);
          },
        ),
      );
  return done.future.timeout(const Duration(seconds: 10));
}

http.StreamedResponse _ok(List<int> body) => http.StreamedResponse(Stream.value(body), 200);
http.StreamedResponse _status(int code) => http.StreamedResponse(Stream.value(utf8.encode('x')), code);

ImageDiskCache _cache(
  http.Client c, {
  int maxConcurrent = 4,
  Duration stall = const Duration(seconds: 8),
  List<Duration>? retries,
}) => ImageDiskCache(
  client: c,
  dir: () async => throw const FileSystemException('none'),
  maxConcurrent: maxConcurrent,
  stallTimeout: stall,
  retryDelays: retries ?? const [Duration(milliseconds: 1), Duration(milliseconds: 1)],
);

/// Genres with no admin art (as the live catalog has today).
class _NoArtRepo extends FileRepo {
  @override
  Future<CatalogData> fetch() async {
    final d = await super.fetch();
    return CatalogData(
      genres: [for (final g in d.genres) Genre(id: g.id, title: g.title, titleEn: g.titleEn, sortOrder: g.sortOrder)],
      series: d.series,
      episodes: d.episodes,
      shorts: d.shorts,
      fromDemo: true,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('poster variant URLs', () {
    test('small decodes use _w240, the rest _w720; never the original', () {
      expect(KImage.posterVariant(_orig, 48), _small);
      expect(KImage.posterVariant(_orig, 240), _small);
      expect(KImage.posterVariant(_orig, 264), _small, reason: '132 dp card at 2x: 1.1x upscale of 240');
      expect(KImage.posterVariant(_orig, 288), _small);
      expect(KImage.posterVariant(_orig, 289), _large);
      expect(KImage.posterVariant(_orig, 720), _large);
      expect(KImage.posterVariant(_orig, 2160), _large);
      expect(KImage.posterVariant(_orig, null), _large);
    });

    test('png / webp / JPEG originals and series and short posters map too', () {
      expect(
        KImage.posterVariant('https://m.example/p/series/s1/ab12.png', 100),
        'https://m.example/p/series/s1/ab12_w240.webp',
      );
      expect(
        KImage.posterVariant('https://m.example/p/short/x/ab12.webp', 500),
        'https://m.example/p/short/x/ab12_w720.webp',
      );
      expect(
        KImage.posterVariant('https://m.example/p/episode/e/AB12.JPEG', 100),
        'https://m.example/p/episode/e/AB12_w240.webp',
      );
    });

    test('anything else is left alone', () {
      expect(KImage.posterVariant('asset:assets/art/genre_horror.webp', 100), isNull);
      expect(KImage.posterVariant('assets/art/x.webp', 100), isNull);
      expect(KImage.posterVariant('https://cdn.example/p.webp', 100), isNull, reason: 'not under /p/<kind>/<id>/');
      expect(KImage.posterVariant('https://cdn.example/img/a/b.jpg', 100), isNull);
      expect(KImage.posterVariant('$_orig?v=2', 100), isNull, reason: 'signed or versioned URL');
      expect(KImage.posterVariant(_small, 100), isNull, reason: 'already a variant');
      expect(KImage.posterVariant('https://m.example/p/episode/e/a.gif', 100), isNull);
    });

    test('provider: variant with the original as fallback; decode capped at the variant width', () {
      CachedNetImage inner(ImageProvider p) => (p as ResizeImage).imageProvider as CachedNetImage;

      final card = KImage.provider(_orig, cacheWidth: 264)! as ResizeImage;
      expect(inner(card).url, _small);
      expect(inner(card).fallbackUrl, _orig);
      expect(card.width, 240);
      expect(
        card,
        equals(KImage.provider(_orig, cacheWidth: KImage.previewWidth)),
        reason: 'card and preview layer share one decode',
      );

      final tint = KImage.provider(_orig, cacheWidth: 48)! as ResizeImage;
      expect(inner(tint).url, _small);
      expect(tint.width, 48);

      final full = KImage.provider(_orig, cacheWidth: 1170)! as ResizeImage;
      expect(inner(full).url, _large);
      expect(full.width, 720, reason: 'the 1080 step is not used for network images');
      expect(KImage.provider(_orig, cacheWidth: 1000), equals(full));

      expect(
        KImage.provider('https://cdn.example/other.jpg', cacheWidth: 1170)! as ResizeImage,
        isA<ResizeImage>().having((p) => p.width, 'width', 720),
      );
      expect((KImage.provider('asset:assets/art/x.webp', cacheWidth: 1170)! as ResizeImage).width, 1080);
    });

    test('a precache and the widget share one cache key', () {
      final a = KImage.provider(_orig, cacheWidth: 240, background: true);
      final b = KImage.provider(_orig, cacheWidth: 240);
      expect(a, equals(b));
    });
  });

  group('image downloads', () {
    test('a missing variant falls back to the original once per session', () async {
      final c = _Client((req) async => req.url.toString() == _orig ? _ok([7]) : _status(404));
      final cache = _cache(c);
      expect(await cache.bytesWithFallback(_small, _orig), [7]);
      expect(c.requests, [_small, _orig]);
      expect(await cache.bytesWithFallback(_small, _orig), [7]);
      expect(c.requests, [_small, _orig, _orig], reason: 'the 404 is remembered');
    });

    test('a 404 is not retried; the fallback 404 is final', () async {
      final c = _Client((_) async => _status(404));
      final cache = _cache(c);
      await expectLater(
        cache.bytesWithFallback(_small, _orig),
        throwsA(isA<ImageHttpException>().having((e) => e.permanent, 'permanent', isTrue)),
      );
      expect(c.requests, [_small, _orig]);
    });

    test('server errors are retried twice, then succeed', () async {
      var n = 0;
      final c = _Client((_) async => ++n < 3 ? _status(503) : _ok([1, 2]));
      expect(await _cache(c).bytes(_large), [1, 2]);
      expect(c.requests.length, 3);
    });

    test('server errors give up after two retries', () async {
      final c = _Client((_) async => _status(500));
      await expectLater(_cache(c).bytes(_large), throwsA(isA<ImageHttpException>()));
      expect(c.requests.length, 3);
    });

    test('a stalled body is aborted after the stall timeout and retried', () async {
      var n = 0;
      final c = _Client((req) async {
        if (++n == 1) {
          // Headers, then nothing.
          final never = StreamController<List<int>>();
          return http.StreamedResponse(never.stream, 200);
        }
        return _ok([5]);
      });
      final cache = _cache(c, stall: const Duration(milliseconds: 50));
      final sw = Stopwatch()..start();
      expect(await cache.bytes(_large), [5]);
      expect(sw.elapsed, lessThan(const Duration(seconds: 2)));
      expect(c.aborted, [_large], reason: 'the stalled request is aborted');
      expect(c.requests.length, 2);
    });

    test('no headers at all also counts as a stall', () async {
      final c = _Client((_) => Completer<http.StreamedResponse>().future);
      final cache = _cache(c, stall: const Duration(milliseconds: 30), retries: const []);
      await expectLater(cache.bytes(_large), throwsA(isA<ImageStallException>()));
      await pumpEventQueue();
      expect(c.aborted, [_large]);
    });

    test('a slow body that keeps moving is not cut off', () async {
      final c = _Client((_) async {
        final s = Stream<List<int>>.periodic(const Duration(milliseconds: 20), (i) => [i]).take(8);
        return http.StreamedResponse(s, 200);
      });
      final cache = _cache(c, stall: const Duration(milliseconds: 60), retries: const []);
      expect(await cache.bytes(_large), [0, 1, 2, 3, 4, 5, 6, 7], reason: '160 ms total > 60 ms stall: fine');
    });

    test('at most maxConcurrent downloads; on-screen images go before precaches', () async {
      final gates = <String, Completer<http.StreamedResponse>>{};
      final c = _Client((req) => (gates[req.url.toString()] = Completer()).future);
      final cache = _cache(c, maxConcurrent: 2);
      String u(String n) => 'https://m.example/p/e/x/$n.jpg';

      final futures = [
        cache.bytes(u('a')),
        cache.bytes(u('b')),
        cache.bytes(u('bg1'), background: true),
        cache.bytes(u('bg2'), background: true),
        cache.bytes(u('fg')),
      ];
      await pumpEventQueue();
      expect(c.requests, [u('a'), u('b')]);
      expect(cache.activeDownloads, 2);

      cache.promote(u('bg2')); // a precache that is now on screen
      gates[u('a')]!.complete(_ok([1]));
      await pumpEventQueue();
      expect(c.requests.last, u('bg2'), reason: 'promoted: on-screen, queued before fg');
      gates[u('b')]!.complete(_ok([1]));
      await pumpEventQueue();
      expect(c.requests.last, u('fg'), reason: 'on-screen image before the remaining precache');
      gates[u('bg2')]!.complete(_ok([1]));
      await pumpEventQueue();
      expect(c.requests.last, u('bg1'));
      gates[u('fg')]!.complete(_ok([1]));
      gates[u('bg1')]!.complete(_ok([1]));
      await Future.wait(futures);
      expect(cache.activeDownloads, 0);
    });

    test('a success after network failures signals images to try again', () async {
      var fail = true;
      final c = _Client((_) async => fail ? throw const SocketException('offline') : _ok([1]));
      final cache = _cache(c, retries: const []);
      var ticks = 0;
      cache.networkBack.addListener(() => ticks++);
      await expectLater(cache.bytes('https://m.example/a.jpg'), throwsA(isA<SocketException>()));
      expect(ticks, 0);
      fail = false;
      await cache.bytes('https://m.example/b.jpg');
      expect(ticks, 1);
      await cache.bytes('https://m.example/c.jpg');
      expect(ticks, 1, reason: 'only after a failure');
    });
  });

  group('KImage after an error', () {
    late ImageDiskCache saved;
    setUp(() {
      saved = ImageDiskCache.instance;
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
    });
    tearDown(() => ImageDiskCache.instance = saved);

    Widget host(String src) => Directionality(
      textDirection: TextDirection.ltr,
      child: Center(child: SizedBox(width: 100, height: 160, child: KImage(src, cacheWidth: 200))),
    );

    testWidgets('keeps the placeholder and retries after 3 s, at most 3 times', (tester) async {
      final c = _Client((_) async => _status(503));
      ImageDiskCache.instance = _cache(c, retries: const []);
      await tester.pumpWidget(host('https://m.example/x.jpg'));
      await tester.pump();
      await tester.pump();
      expect(c.requests.length, 1);
      // The placeholder stays (no broken icon, no empty box).
      final box = tester.getSize(find.byType(ColoredBox).first);
      expect(box, const Size(100, 160));
      expect(tester.takeException(), isNull);

      for (var i = 2; i <= 4; i++) {
        await tester.pump(const Duration(seconds: 3));
        await tester.pump();
        await tester.pump();
        expect(c.requests.length, i, reason: 'retry ${i - 1}');
      }
      await tester.pump(const Duration(seconds: 10));
      await tester.pump();
      expect(c.requests.length, 4, reason: 'capped at 3 retries');

      // Network back: one more try even after the cap.
      KImage.retryFailed();
      await tester.pump();
      await tester.pump();
      await tester.pump();
      expect(c.requests.length, 5);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('retryFailed (resume / connection back) gives a fresh set of timed retries', (tester) async {
      final c = _Client((_) async => _status(503));
      ImageDiskCache.instance = _cache(c, retries: const []);
      await tester.pumpWidget(host('https://m.example/y.jpg'));
      await tester.pump();
      await tester.pump();
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(seconds: 3));
        await tester.pump();
        await tester.pump();
      }
      expect(c.requests.length, 4, reason: '1 + 3 timed retries, then it gave up');
      final epoch = KImage.retryEpoch.value;
      KImage.retryFailed();
      expect(KImage.retryEpoch.value, epoch + 1);
      await tester.pump();
      await tester.pump();
      await tester.pump();
      expect(c.requests.length, 5);
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(seconds: 3));
        await tester.pump();
        await tester.pump();
      }
      expect(c.requests.length, 8, reason: 'three timed retries again after the epoch');
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a failed preview layer is evicted and loads again with the main image', (tester) async {
      final c = _Client((_) async => _status(503));
      ImageDiskCache.instance = _cache(c, retries: const []);
      await tester.pumpWidget(
        const Directionality(
          textDirection: TextDirection.ltr,
          child: Center(child: SizedBox(width: 300, height: 480, child: KImage(_orig, cacheWidth: 720))),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(c.requests.toSet(), {_small, _large}, reason: 'the preview (w240) under the main image (w720)');
      await tester.pump();
      // Cards of this poster share the preview's key: it must not stay failed.
      expect(KImage.inMemory(KImage.provider(_orig, cacheWidth: 240)!), isFalse);
      await tester.pump(const Duration(seconds: 3));
      await tester.pump();
      await tester.pump();
      expect(c.requests.where((u) => u == _small).length, 2, reason: 'the preview was retried too');
      expect(c.requests.where((u) => u == _large).length, 2);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a missing asset is not retried like a network failure', (tester) async {
      await tester.pumpWidget(host('asset:assets/art/genre_does_not_exist.webp'));
      await tester.pump();
      await tester.pump();
      expect(tester.takeException(), isNull);
      // ignore: invalid_use_of_protected_member
      expect(KImage.retryEpoch.hasListeners, isFalse);
      // ignore: invalid_use_of_protected_member
      expect(ImageDiskCache.instance.networkBack.hasListeners, isFalse);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a poster missing on the server (404) is not retried', (tester) async {
      final c = _Client((_) async => _status(404));
      ImageDiskCache.instance = _cache(c, retries: const []);
      await tester.pumpWidget(host(_orig));
      await tester.pump();
      await tester.pump();
      expect(c.requests, [_small, _orig], reason: 'variant, then the original once');
      await tester.pump(const Duration(seconds: 10));
      await tester.pump();
      expect(c.requests.length, 2);
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('corrupt bytes on disk', () {
    const url = 'https://m.example/p/x.jpg';

    testWidgets('a saved file that does not decode is deleted and downloaded once more', (tester) async {
      await tester.runAsync(() async {
        final dir = await Directory.systemTemp.createTemp('kimg');
        addTearDown(() => dir.delete(recursive: true));
        final c = _Client((_) async => _ok(_png));
        final cache = ImageDiskCache(client: c, dir: () async => dir, retryDelays: const []);
        final f = (await cache.fileFor(url))!;
        await f.writeAsBytes([1, 2, 3, 4]); // garbage saved by an earlier run
        final info = await _resolve(CachedNetImage(url, cache: cache));
        expect(info.image.width, 1);
        expect(c.requests, [url], reason: 'refetched once');
        await Future<void>.delayed(const Duration(milliseconds: 200));
        expect(await f.readAsBytes(), _png, reason: 'the good copy replaced it');
      });
    });

    testWidgets('a body that never decodes is not kept on disk', (tester) async {
      await tester.runAsync(() async {
        final dir = await Directory.systemTemp.createTemp('kimg');
        addTearDown(() => dir.delete(recursive: true));
        final c = _Client((_) async => _ok(utf8.encode('<html>captive portal</html>')));
        final cache = ImageDiskCache(client: c, dir: () async => dir, retryDelays: const []);
        await expectLater(_resolve(CachedNetImage('https://m.example/p/y.jpg', cache: cache)), throwsA(anything));
        expect(c.requests.length, 2, reason: 'one download plus one refetch, no loop');
        await Future<void>.delayed(const Duration(milliseconds: 200));
        expect(await (await cache.fileFor('https://m.example/p/y.jpg'))!.exists(), isFalse);
      });
    });
  });

  testWidgets('precacheUrls: small variant, background queue, skips empty and repeats', (tester) async {
    final saved = ImageDiskCache.instance;
    addTearDown(() => ImageDiskCache.instance = saved);
    PaintingBinding.instance.imageCache.clear();
    final c = _Client((_) async => _status(503));
    ImageDiskCache.instance = _cache(c, retries: const []);
    await tester.pumpWidget(const SizedBox());
    final ctx = tester.element(find.byType(SizedBox));
    unawaited(KImage.precacheUrls(ctx, ['', _orig, _orig], width: 240));
    await tester.pump();
    await tester.pump();
    expect(c.requests, [_small]);
    await tester.pump();
    // The failure was dropped from the memory cache: a later load tries again.
    expect(KImage.inMemory(KImage.provider(_orig, cacheWidth: 240)!), isFalse);
  });

  group('genre art', () {
    test('artOrAsset: admin art wins, else the bundled tile', () {
      const g = Genre(id: 'horror', title: 'h', titleEn: 'Horror');
      expect(g.artOrAsset, 'asset:assets/art/genre_horror.webp');
      const set = Genre(id: 'horror', title: 'h', titleEn: 'Horror', art: 'https://m.example/p/genre/horror/a.jpg');
      expect(set.artOrAsset, set.art);
      const fresh = Genre(id: 'brand-new', title: 'n', titleEn: 'New');
      expect(fresh.artOrAsset, '', reason: 'no bundled tile: a clean placeholder, not a failing asset');
    });

    test('every live genre id ships a tile image', () {
      // Ids in the live catalog (catalog/v1.json, Dec 2026). A new genre
      // needs art in the admin or a bundled assets/art/genre_<id>.webp.
      const live = [
        'mythology',
        'suspense',
        'romance',
        'facts',
        'news',
        'horror',
        'history',
        'motivation',
        'devotional',
      ];
      for (final id in {...live, ...Genre.bundledArtIds}) {
        expect(File('assets/art/genre_$id.webp').existsSync(), isTrue, reason: 'assets/art/genre_$id.webp');
      }
      final demo = jsonDecode(File('assets/demo_feed.json').readAsStringSync()) as Map<String, dynamic>;
      for (final g in (demo['genres'] as List).cast<Map<String, dynamic>>()) {
        expect(File('assets/art/genre_${g['id']}.webp').existsSync(), isTrue, reason: 'demo genre ${g['id']}');
      }
    });

    testWidgets('Interests tiles with empty art draw the bundled asset', (tester) async {
      await bootApp(tester, repository: _NoArtRepo());
      await passSplash(tester);
      expect(find.byType(InterestsScreen), findsOneWidget);
      final assets = tester
          .widgetList<Image>(find.descendant(of: find.byType(InterestsScreen), matching: find.byType(Image)))
          .map((i) => i.image)
          .map((p) => p is ResizeImage ? p.imageProvider : p)
          .whereType<AssetImage>()
          .map((a) => a.assetName)
          .toSet();
      expect(assets, contains('assets/art/genre_mythology.webp'));
      expect(assets.where((a) => a.startsWith('assets/art/genre_')).length, greaterThanOrEqualTo(3));
    });
  });
}
