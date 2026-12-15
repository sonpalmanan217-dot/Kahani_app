// Low-end phone smoothness: image disk cache and decode sizes, catalog
// caches, throttled progress notifies, painter shimmer, tablet widths.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kahani/data/content_repository.dart';
import 'package:kahani/design/widgets/widgets.dart';
import 'package:kahani/models/models.dart';
import 'package:kahani/state/catalog.dart';
import 'package:kahani/state/user_prefs.dart';
import 'package:material_ui/material_ui.dart' hide Thumb;
import 'package:shared_preferences/shared_preferences.dart';

class _Repo implements ContentRepository {
  _Repo(this.data);
  CatalogData data;
  @override
  Future<CatalogData> fetch() async => data;
}

Episode _ep(String id, String series, int n, DateTime at, {bool insta = false, String title = 't'}) => Episode(
  id: id,
  seriesId: series,
  episodeNumber: n,
  title: title,
  videoUrl: '',
  durationSec: 100,
  publishAt: at,
  instagramPart2: insta,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('image disk cache', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('kahani_img'));
    tearDown(() => dir.deleteSync(recursive: true));

    test('downloads once, then serves from disk; overlapping loads share one request', () async {
      var calls = 0;
      final client = MockClient((req) async {
        calls++;
        return http.Response.bytes([1, 2, 3], 200);
      });
      final cache = ImageDiskCache(client: client, dir: () async => dir);
      const url = 'https://cdn.example/p/a.webp';
      final both = await Future.wait([cache.bytes(url), cache.bytes(url)]);
      expect(both.first, [1, 2, 3]);
      expect(calls, 1, reason: 'one request for two overlapping loads');
      // The save runs in the background.
      for (var i = 0; i < 50 && !((await cache.fileFor(url))!.existsSync()); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }

      final again = ImageDiskCache(client: client, dir: () async => dir); // next app start
      expect(await again.bytes(url), [1, 2, 3]);
      expect(calls, 1, reason: 'second start reads the file');
    });

    test('a failed download throws and is not saved', () async {
      final cache = ImageDiskCache(client: MockClient((_) async => http.Response('', 404)), dir: () async => dir);
      await expectLater(cache.bytes('https://cdn.example/missing.webp'), throwsA(isA<HttpException>()));
      expect((await cache.fileFor('https://cdn.example/missing.webp'))!.existsSync(), isFalse);
    });

    test('prune deletes the oldest files once over the limit', () async {
      final cache = ImageDiskCache(
        client: MockClient((_) async => http.Response('', 500)),
        dir: () async => dir,
        maxBytes: 130,
      );
      final folder = (await cache.fileFor('x'))!.parent;
      for (var i = 0; i < 5; i++) {
        File('${folder.path}/f$i')
          ..writeAsBytesSync(List.filled(40, i))
          ..setLastModifiedSync(DateTime(2026, 1, 1 + i));
      }
      await cache.prune();
      final left = folder.listSync().map((e) => e.uri.pathSegments.last).toList()..sort();
      expect(left, ['f3', 'f4'], reason: 'trimmed to 3/4 of the limit, newest kept');
    });

    test('no cache folder (tests, web): still downloads', () async {
      final cache = ImageDiskCache(
        client: MockClient((_) async => http.Response.bytes([9], 200)),
        dir: () async => throw const FileSystemException('none'),
      );
      expect(await cache.bytes('https://cdn.example/b.webp'), [9]);
    });
  });

  group('KImage decode sizes', () {
    test('widths round up to shared steps (max 1080)', () {
      expect(KImage.decodeWidth(40), 48);
      expect(KImage.decodeWidth(336), 360); // 112 dp @3x
      expect(KImage.decodeWidth(294), 360); // 112 dp @2.625x
      expect(KImage.decodeWidth(1170), 1080);
    });

    test('network images go through the disk cache; same step → same cache key', () {
      final a = KImage.provider('https://cdn.example/p.webp', cacheWidth: 336)!;
      final b = KImage.provider('https://cdn.example/p.webp', cacheWidth: 300)!;
      expect(a, isA<ResizeImage>());
      expect((a as ResizeImage).imageProvider, isA<CachedNetImage>());
      expect(a.width, 360);
      expect(a, equals(b), reason: 'thumb and preview layer share one decode');
      expect(KImage.provider('asset:assets/art/x.webp'), isA<AssetImage>());
    });
  });

  group('Catalog caches', () {
    final now = DateTime.utc(2026, 12, 12, 12);
    CatalogData data({String extra = ''}) => CatalogData(
      genres: const [Genre(id: 'myth', title: 'Pauranik', titleEn: 'Mythology')],
      series: const [
        Series(id: 'maha', genre: 'myth', title: 'Mahabharat Untold', tags: ['karna']),
        Series(id: 'train', genre: 'suspense', title: 'Last Train'),
      ],
      episodes: [
        _ep('maha-1', 'maha', 1, now.subtract(const Duration(days: 3)), title: 'Karna ka sach'),
        _ep('maha-2', 'maha', 2, now.subtract(const Duration(days: 1)), insta: true),
        _ep('train-1', 'train', 1, now.subtract(const Duration(days: 2)), title: 'Platform $extra'),
        _ep('later', 'maha', 3, now.add(const Duration(hours: 2))), // not out yet
      ],
      shorts: const [],
    );

    test('derived lists are built once per load and stay in sync', () {
      final c = Catalog(repository: _Repo(data()), clock: () => now)..setData(data());
      expect(c.latest.map((e) => e.id), ['maha-2', 'train-1', 'maha-1']);
      expect(identical(c.latest, c.latest), isTrue, reason: 'no re-sort per build');
      expect(c.fromInstagram.map((e) => e.id), ['maha-2']);
      expect(c.byGenre('myth').map((s) => s.id), ['maha']);
      expect(c.episodesOf('maha').map((e) => e.id), ['maha-1', 'maha-2']);
      expect(() => c.episodes.add(c.episodes.first), throwsUnsupportedError);
      final v = c.version;
      c.setData(data(extra: 'x'));
      expect(c.version, v + 1);
    });

    test('search: same answer as before, memoized per query and version', () {
      final c = Catalog(repository: _Repo(data()), clock: () => now)..setData(data());
      final r = c.search('karn');
      expect(r.series.map((s) => s.id), ['maha']);
      expect(r.episodes.map((e) => e.id), ['maha-1']);
      expect(identical(c.search('karn'), r), isTrue, reason: 'a rebuild does not search again');
      c.setData(data(extra: 'karna'));
      expect(c.search('karn').episodes.map((e) => e.id), ['train-1', 'maha-1'], reason: 'newest first');
      expect(c.search('later').episodes, isEmpty, reason: 'scheduled episodes stay hidden');
    });

    test('a refresh that returns the same data (304) does not rebuild the indexes', () async {
      final same = data();
      final repo = _Repo(same);
      final c = Catalog(repository: repo, clock: () => now);
      await c.refresh();
      final v = c.version;
      await c.refresh();
      expect(c.version, v);
      repo.data = data(extra: 'new');
      await c.refresh();
      expect(c.version, v + 1);
    });

    test('big catalog bodies parse in a background isolate with media paths resolved', () async {
      final body = jsonEncode({
        'series': [
          {'id': 's1', 'genre': 'myth', 'title': 'S', 'poster_url': 'p/series/s1/a.webp'},
        ],
        'episodes': [
          for (var i = 0; i < 600; i++)
            {
              'id': 'e$i',
              'series_id': 's1',
              'episode_number': i + 1,
              'access': 'free',
              'title': 'Episode $i ${'x' * 60}',
              'publish_at': '2026-01-01T00:00:00Z',
            },
        ],
      });
      expect(body.length, greaterThan(48 * 1024));
      final c = await parseCatalogBody(body, mediaBaseUrl: 'https://media.example');
      expect(c.episodes, hasLength(600));
      expect(c.series.single.poster, 'https://media.example/p/series/s1/a.webp');
      final again = await parseCatalogBody(await encodeCatalog(c));
      expect(again.episodes, hasLength(600));
    });
  });

  group('UserPrefs progress notifies', () {
    late UserPrefs prefs;
    var notified = 0;
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = UserPrefs(await SharedPreferences.getInstance(), clock: () => DateTime(2026, 12, 12, 20));
      notified = 0;
      prefs.addListener(() => notified++);
    });
    tearDown(() => prefs.dispose());

    test('every second while playing → a notify only every 5 s; position always saved', () {
      for (var s = 1; s <= 12; s++) {
        prefs.saveProgress('a', Duration(seconds: s));
      }
      // 1 (new episode) + crossings into 5..9 and 10..14.
      expect(notified, 3);
      expect(prefs.positionOf('a'), const Duration(seconds: 12));
    });

    test('in-progress ids: most recent first, cached and refreshed on change', () async {
      prefs.saveProgress('a', const Duration(seconds: 10));
      prefs.saveProgress('b', const Duration(seconds: 10));
      final first = prefs.inProgressIds;
      expect(first, ['b', 'a']);
      prefs.saveProgress('b', const Duration(seconds: 11));
      expect(identical(prefs.inProgressIds, first), isTrue, reason: 'a tick does not rebuild it');
      await prefs.markCompleted('b');
      expect(prefs.inProgressIds, ['a']);
      prefs.saveProgress('a', Duration.zero);
      expect(prefs.inProgressIds, isEmpty);
      expect(prefs.hasHistory, isTrue);
      await prefs.clearHistory();
      expect(prefs.hasHistory, isFalse);
    });

    test('streak is cached but sees a new watched day', () {
      expect(prefs.streak.current, 0);
      prefs.saveProgress('a', const Duration(seconds: 31));
      expect(prefs.streak.current, 1);
    });
  });

  group('widgets', () {
    testWidgets('shimmer paints skeletons without a ShaderMask layer', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Shimmer(
            child: Column(children: [Skeleton(width: 100, height: 20), Skeleton(width: 48, height: 48, circle: true)]),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(ShaderMask), findsNothing);
      expect(tester.getSize(find.byType(Skeleton).first), const Size(100, 20));
      expect(tester.takeException(), isNull);
    });

    testWidgets('sheets and content stay phone-width on tablets', (tester) async {
      tester.view.physicalSize = const Size(1194, 834);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: KContentWidth(
              child: Container(key: const Key('content'), height: 50, color: Colors.red),
            ),
            bottomSheet: const KBottomSheet(child: SizedBox(key: Key('sheet'), height: 80)),
          ),
        ),
      );
      expect(tester.getSize(find.byKey(const Key('content'))).width, KContentWidth.maxWidth);
      expect(tester.getCenter(find.byKey(const Key('content'))).dx, 1194 / 2);
      expect(tester.getSize(find.byKey(const Key('sheet'))).width, KContentWidth.sheetMaxWidth);
    });
  });
}
