// Regressions for a free release landing over an older QA installation.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kahani/data/content_repository.dart';
import 'package:kahani/design/widgets/widgets.dart';
import 'package:kahani/l10n/strings.dart';
import 'package:kahani/models/models.dart';
import 'package:kahani/screens/player/next_up_overlay.dart';
import 'package:kahani/services/download_service.dart';
import 'package:kahani/state/access.dart';
import 'package:kahani/state/catalog.dart';
import 'package:material_ui/material_ui.dart' hide Thumb;
import 'package:shared_preferences/shared_preferences.dart';

import 'test_app.dart';

final _today = DateTime.utc(2026, 12, 15);
Episode _part(String id, {String series = 'story', EpisodeAccess access = EpisodeAccess.free, DateTime? at, int? n}) =>
    Episode(
      id: id,
      seriesId: series,
      episodeNumber: n ?? int.parse(id),
      title: 'Part $id',
      appCode: 'K10$id',
      videoUrl: 'https://video.example/$id.mp4',
      durationSec: 60,
      publishAt: at ?? _today,
      access: access,
    );

Short _short(String part, {String series = 'story'}) => Short(
  id: 'clip$part',
  seriesId: series,
  title: 'Short',
  videoUrl: 'https://video.example/clip$part.mp4',
  episodeId: part,
);

CatalogData _mixed() => CatalogData(
  genres: const [],
  series: const [
    Series(id: 'story', genre: 'drama', title: 'Story'),
    Series(id: 'exclusive', genre: 'drama', title: 'Only subscribers', exclusive: true),
    Series(id: 'empty', genre: 'drama', title: 'No current episodes'),
    Series(id: 'later', genre: 'drama', title: 'Upcoming'),
  ],
  episodes: [
    _part('1'),
    _part('2', access: EpisodeAccess.ad),
    _part('3', access: EpisodeAccess.premium),
    _part('4', series: 'exclusive'),
    _part('5', series: 'missing'),
    _part('6', series: 'later', at: _today.add(const Duration(days: 1))),
    _part('7', series: 'empty', access: EpisodeAccess.ad),
  ],
  shorts: [
    _short('1'),
    _short('2'),
    _short('3'),
    _short('4', series: 'exclusive'),
    _short('5', series: 'missing'),
    _short('6', series: 'later'),
    _short('7', series: 'empty'),
    _short('9'),
    _short(''),
  ],
);

class _Repo implements ContentRepository {
  _Repo(this.data);
  final CatalogData data;
  @override
  Future<CatalogData> fetch() async => data;
}

/// Saves [ids] as downloaded mp4 files (index + files) under [dir].
Future<void> _savedDownloads(Directory dir, Map<String, String> accessById) async {
  final downloads = Directory('${dir.path}/downloads');
  await downloads.create(recursive: true);
  for (final id in accessById.keys) {
    await File('${downloads.path}/$id.mp4').writeAsBytes([1, 2, 3]);
  }
  SharedPreferences.setMockInitialValues({
    'downloads_v3': jsonEncode({
      for (final e in accessById.entries) e.key: {'file': '${e.key}.mp4', 'bytes': 3, 'access': e.value},
    }),
  });
}

Future<void> _until(bool Function() done) async {
  for (var i = 0; i < 200 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

Map<String, dynamic> _savedIndex(SharedPreferences prefs) =>
    jsonDecode(prefs.getString('downloads_v3') ?? '{}') as Map<String, dynamic>;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('upgrading from old terms does not imply new acceptance or reporting consent', (tester) async {
    final prefs = await bootApp(
      tester,
      storage: const {
        'onboarding_done_v3': true,
        'legal_accepted_v3': '2026-10-01T00:00:00Z',
        'share_usage_opt_in_v3': true,
        'my_list_v3': <String>['last-train'],
      },
    );
    await passSplash(tester);
    expect(find.byKey(const ValueKey('accept-terms')), findsOneWidget);
    expect(prefs.legalAccepted, isFalse);
    expect(prefs.shareUsageData, isFalse);
    await agreeToNotice(tester);
    expect(prefs.legalAccepted, isTrue);
    expect(prefs.shareUsageData, isFalse);
    expect(prefs.raw.getStringList('my_list_v3'), ['last-train']);
  });

  test('only declared free access survives a malformed feed and a cache round trip', () async {
    final data = CatalogData.fromJson({
      ..._mixed().toJson(),
      'episodes': [
        _part('1').toJson(),
        _part('2').toJson()..remove('access'),
        {..._part('3').toJson(), 'access': 'rental'},
        {..._part('4').toJson(), 'access': null},
        {..._part('5').toJson(), 'access': false},
      ],
    });
    final catalog = Catalog(
      repository: _Repo(CatalogData.fromJson(data.toJson())),
      freeOnly: true,
      clock: () => _today,
    );
    addTearDown(catalog.dispose);
    await catalog.load();
    expect(catalog.episodes.map((e) => e.id), ['1']);
    expect(catalog.byCode('K103'), isNull);
    expect(catalog.shortById('clip2'), isNull);
  });

  test('a corrupt download does not count as free or hide neighboring valid files', () async {
    SharedPreferences.setMockInitialValues({
      'downloads_v3': jsonEncode({
        '1': {'file': '1.mp4', 'access': 'free'},
        '2': {'file': '2.mp4'},
        '3': {'file': '3', 'kind': 'hls', 'access': 'rental'},
        '4': {'file': '4.mp4', 'access': null},
        '5': {'file': '5.mp4', 'access': 'free'},
        '6': {'file': '1.mp4', 'access': 'free'},
        '7': {'file': '7.mp4', 'access': 'free', 'verified_at': 9999999999999999},
        '8': 'incomplete',
        '9': {'file': '9.mp4', 'access': 'free', 'kind': 'unknown'},
      }),
    });
    final downloads = DownloadService(
      await SharedPreferences.getInstance(),
      freeOnly: true,
      isPremium: () => false,
      baseDir: () async => throw StateError('Invalid access must be refused before opening a file'),
    );
    addTearDown(downloads.dispose);
    expect(downloads.usedSlots, 2);
    expect(downloads.isDownloaded('1') && downloads.isDownloaded('5'), isTrue);
    for (final id in ['2', '3', '4', '6', '7', '8', '9']) {
      expect(downloads.isDownloaded(id), isFalse);
      expect(await downloads.localMedia(id), isNull);
    }
  });

  test('an old catalog opened offline hides restricted rows, links, orphan clips and empty shelves', () async {
    final dir = await Directory.systemTemp.createTemp('kahani-catalog-');
    addTearDown(() => dir.delete(recursive: true));
    final cache = CatalogCache(blobs: BlobStore(dir: () async => dir));
    await cache.write(_mixed());
    final catalog = Catalog(
      repository: const UnconfiguredContentRepository(),
      cache: cache,
      freeOnly: true,
      clock: () => _today,
    );
    addTearDown(catalog.dispose);
    await catalog.load();
    expect(catalog.offline, isTrue);
    expect(catalog.byCode('101')?.id, '1');
    expect(catalog.series.map((x) => x.id), ['story']);
    expect(catalog.episodes.map((x) => x.id), ['1']);
    expect(catalog.shorts.map((x) => x.id), ['clip1', 'clip']);
    for (final id in ['2', '3', '4', '5', '6', '7', '9']) {
      expect(catalog.episodeById(id), isNull);
      expect(catalog.byCode('K10$id'), isNull);
      expect(catalog.shortById('clip$id'), isNull);
    }
  });

  test('a newly due free episode and Short appear on an unchanged response, other restrictions stay', () async {
    var clock = _today;
    final feed = _mixed();
    final catalog = Catalog(repository: _Repo(feed), freeOnly: true, clock: () => clock);
    addTearDown(catalog.dispose);
    await catalog.load();
    expect(catalog.seriesById('later'), isNull);
    clock = clock.add(const Duration(days: 1));
    await catalog.refresh();
    expect(catalog.seriesById('later'), isNotNull);
    expect(catalog.byCode('K106')?.id, '6');
    expect(catalog.shortById('clip6'), isNotNull);
    expect(catalog.episodes.map((x) => x.id), ['1', '6']);
    expect(catalog.seriesById('empty'), isNull);
    expect(catalog.seriesById('exclusive'), isNull);
  });

  test('a Short cannot link to a different series even when both targets are free', () async {
    final data = _mixed();
    data.shorts.add(_short('6'));
    final catalog = Catalog(repository: _Repo(data), freeOnly: true, clock: () => _today.add(const Duration(days: 2)));
    addTearDown(catalog.dispose);
    await catalog.load();
    expect(catalog.shorts.where((s) => s.episodeId == '6').map((s) => s.seriesId), ['later']);
  });

  test('stale rewards and Premium flags cannot unlock gated parts or start a reward claim', () async {
    SharedPreferences.setMockInitialValues({
      'ad_unlocked_v3': <String>['2'],
      'ad_watched_for_v1': <String>['2'],
    });
    final store = await SharedPreferences.getInstance();
    final access = AccessController(
      store,
      freeOnly: true,
      isPremium: () => true,
      premiumAvailable: () => true,
      exclusiveOf: (e) => e.seriesId == 'exclusive',
      clock: () => _today,
    );
    addTearDown(access.dispose);
    expect(access.isPremium || access.premiumAvailable || access.adWatchedFor('2'), isFalse);
    expect(access.unlockedByAd, isEmpty);
    expect(await access.unlockWithAd('2'), isEmpty);
    expect(access.canPlay(_part('1')), isTrue);
    for (final e in _mixed().episodes.where((e) => ['2', '3', '4', '6', '7'].contains(e.id))) {
      expect(access.gate(e), Gate.hidden);
      expect(access.adBatch(e), isEmpty);
    }
    await access.clearViewer();
    expect(store.getKeys(), isEmpty);
  });

  test('old paid files cannot be replayed or consume the free quota even with saved grants', () async {
    SharedPreferences.setMockInitialValues({
      'downloads_v3': jsonEncode({
        for (final n in [1, 2, 3, 4, 5, 6, 7])
          '$n': {
            'file': n == 3 ? '$n' : '$n.mp4',
            'kind': n == 3 ? 'hls' : 'mp4',
            'bytes': 5,
            'access': n == 2
                ? 'ad'
                : n == 3
                ? 'premium'
                : 'free',
          },
      }),
    });
    final downloads = DownloadService(
      await SharedPreferences.getInstance(),
      freeOnly: true,
      isPremium: () => true,
      unlockedByAd: (_) => true,
      exclusiveOf: (e) => e.seriesId == 'exclusive',
      clock: () => _today,
      baseDir: () async => throw StateError('Must refuse before opening a file'),
    );
    addTearDown(downloads.dispose);
    expect(downloads.usedSlots, 5);
    expect(downloads.canDownloadMore, isFalse);
    expect(await downloads.download(_part('8')), DownloadResult.limitReached);
    for (final id in ['2', '3']) {
      expect(downloads.isDownloaded(id), isFalse);
      expect(await downloads.localMedia(id), isNull);
      expect(await downloads.localFile(id), isNull);
    }
    for (final part in _mixed().episodes.where((e) => ['2', '3', '4', '6', '7'].contains(e.id))) {
      expect(downloads.canDownload(part), isFalse);
      expect(await downloads.download(part), DownloadResult.locked);
    }
  });

  test('downloads the catalog stopped offering free their slots after a refresh, never offline or empty', () async {
    final dir = await Directory.systemTemp.createTemp('kahani-prune-');
    addTearDown(() => dir.delete(recursive: true));
    await _savedDownloads(dir, {
      for (final id in ['1', '2', '3', '4', '7']) id: 'free',
    });
    final store = await SharedPreferences.getInstance();
    final downloads = DownloadService(store, freeOnly: true, isPremium: () => false, baseDir: () async => dir);
    addTearDown(downloads.dispose);
    expect(downloads.canDownloadMore, isFalse);
    bool saved(String id) => File('${dir.path}/downloads/$id.mp4').existsSync();

    // Offline start (cached copy only) and an empty answer keep everything.
    final cacheDir = await Directory.systemTemp.createTemp('kahani-prune-cache-');
    addTearDown(() => cacheDir.delete(recursive: true));
    final cache = CatalogCache(blobs: BlobStore(dir: () async => cacheDir));
    await cache.write(_mixed());
    final offline = Catalog(
      repository: const UnconfiguredContentRepository(),
      cache: cache,
      freeOnly: true,
      clock: () => _today,
    );
    addTearDown(offline.dispose);
    await offline.load();
    expect(offline.offline, isTrue);
    expect(await downloads.pruneMissing(offline), 0);
    final empty = Catalog(repository: _Repo(CatalogData.empty), freeOnly: true, clock: () => _today);
    addTearDown(empty.dispose);
    await empty.load();
    expect(empty.offline, isFalse);
    expect(await downloads.pruneMissing(empty), 0);
    final failed = Catalog(repository: const UnconfiguredContentRepository(), freeOnly: true, clock: () => _today);
    addTearDown(failed.dispose);
    await failed.load();
    expect(await downloads.pruneMissing(failed), 0);
    expect(downloads.usedSlots, 5);
    expect(['1', '2', '3', '4', '7'].every(saved), isTrue);

    // A live catalog where only part 1 is still Free and public.
    final live = Catalog(repository: _Repo(_mixed()), freeOnly: true, clock: () => _today);
    addTearDown(live.dispose);
    await live.load();
    expect(await downloads.pruneMissing(live), 4);
    expect(downloads.downloadedIds, ['1']);
    expect(downloads.canDownloadMore, isTrue);
    expect(downloads.totalBytes, 3);
    expect(_savedIndex(store).keys, ['1']);
    expect(saved('1'), isTrue);
    for (final id in ['2', '3', '4', '7']) {
      expect(saved(id), isFalse, reason: 'part $id file is deleted');
    }
  });

  test('pruning keeps scheduled parts and ignores the bundled sample feed', () async {
    final dir = await Directory.systemTemp.createTemp('kahani-prune-keep-');
    addTearDown(() => dir.delete(recursive: true));
    // Part 6 is published but scheduled after this device's (wrong) clock;
    // part 9 is not in the catalog at all.
    await _savedDownloads(dir, {for (final id in ['1', '6', '9']) id: 'free'});
    final store = await SharedPreferences.getInstance();
    final downloads = DownloadService(store, freeOnly: true, isPremium: () => false, baseDir: () async => dir);
    addTearDown(downloads.dispose);

    final m = _mixed();
    final demo = Catalog(
      repository: _Repo(CatalogData(genres: m.genres, series: m.series, episodes: m.episodes, shorts: m.shorts, fromDemo: true)),
      freeOnly: true,
      clock: () => _today,
    );
    addTearDown(demo.dispose);
    await demo.load();
    expect(demo.fromDemo, isTrue);
    expect(await downloads.pruneMissing(demo), 0, reason: 'sample feed never deletes real downloads');

    final live = Catalog(repository: _Repo(m), freeOnly: true, clock: () => _today);
    addTearDown(live.dispose);
    await live.load();
    expect(live.isUpcoming('6'), isTrue);
    expect(live.episodeById('6'), isNull);
    expect(await downloads.pruneMissing(live), 1);
    expect(downloads.downloadedIds.toSet(), {'1', '6'});
  });

  test('a free build deletes saved ad and Premium downloads as the index loads', () async {
    final dir = await Directory.systemTemp.createTemp('kahani-restricted-');
    addTearDown(() => dir.delete(recursive: true));
    await _savedDownloads(dir, {'1': 'free', '2': 'ad', '3': 'premium'});
    final store = await SharedPreferences.getInstance();
    bool saved(String id) => File('${dir.path}/downloads/$id.mp4').existsSync();
    final downloads = DownloadService(store, freeOnly: true, isPremium: () => false, baseDir: () async => dir);
    addTearDown(downloads.dispose);
    expect(downloads.downloadedIds, ['1']);
    expect(downloads.totalBytes, 3, reason: 'hidden files do not count as used space');
    await _until(() => !saved('2') && !saved('3'));
    expect(_savedIndex(store).keys, ['1']);
    expect(saved('1'), isTrue);
    expect(saved('2') || saved('3'), isFalse);
  });

  test('a build that is not free-only keeps restricted downloads as they load', () async {
    final dir = await Directory.systemTemp.createTemp('kahani-restricted-');
    addTearDown(() => dir.delete(recursive: true));
    await _savedDownloads(dir, {'1': 'free', '2': 'ad'});
    final store = await SharedPreferences.getInstance();
    final downloads = DownloadService(store, isPremium: () => false, baseDir: () async => dir);
    addTearDown(downloads.dispose);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(_savedIndex(store).keys, ['1', '2']);
    expect(File('${dir.path}/downloads/2.mp4').existsSync(), isTrue);
  });

  test('genres without a Free series are not offered in onboarding or Search', () async {
    final data = CatalogData(
      genres: const [
        Genre(id: 'drama', title: 'ड्रामा', titleEn: 'Drama', sortOrder: 2),
        Genre(id: 'horror', title: 'हॉरर', titleEn: 'Horror', sortOrder: 1),
        Genre(id: 'comedy', title: 'कॉमेडी', titleEn: 'Comedy', sortOrder: 0),
        Genre(id: 'romance', title: 'रोमांस', titleEn: 'Romance', sortOrder: 3),
      ],
      series: const [
        Series(id: 'story', genre: 'drama', title: 'Story'),
        Series(id: 'exclusive', genre: 'horror', title: 'Only subscribers', exclusive: true),
        Series(id: 'paid', genre: 'romance', title: 'Paid parts only'),
      ],
      episodes: [
        _part('1'),
        _part('4', series: 'exclusive'),
        _part('2', series: 'paid', access: EpisodeAccess.ad),
      ],
      shorts: const [],
    );
    final free = Catalog(repository: _Repo(data), freeOnly: true, clock: () => _today);
    addTearDown(free.dispose);
    await free.load();
    expect(free.genres.map((g) => g.id), ['drama']);
    expect(free.genreById('horror'), isNotNull, reason: 'lookups stay complete');
    final full = Catalog(repository: _Repo(data), clock: () => _today);
    addTearDown(full.dispose);
    await full.load();
    expect(full.genres.map((g) => g.id), ['comedy', 'horror', 'drama', 'romance']);
  });

  test('after the last visible part, NextUp knows more parts are planned (never for a finale)', () async {
    final data = CatalogData(
      genres: const [],
      series: const [
        Series(id: 'story', genre: 'drama', title: 'Story', totalEpisodes: 40),
        Series(id: 'done', genre: 'drama', title: 'Finished', totalEpisodes: 3),
        Series(id: 'open', genre: 'drama', title: 'No total'),
      ],
      episodes: [
        _part('1'),
        _part('2', access: EpisodeAccess.ad),
        _part('3'),
        _part('11', series: 'done', n: 1),
        _part('12', series: 'done', access: EpisodeAccess.premium, n: 2),
        _part('13', series: 'done', n: 3),
        _part('21', series: 'open', n: 1),
      ],
      shorts: const [],
    );
    final catalog = Catalog(repository: _Repo(data), freeOnly: true, clock: () => _today);
    addTearDown(catalog.dispose);
    await catalog.load();
    Episode ep(String id) => catalog.episodeById(id)!;
    expect(catalog.episodesOf('story').map((e) => e.id), ['1', '3']);
    expect(catalog.morePartsComing(ep('1')), isFalse, reason: 'part 3 is next');
    expect(catalog.morePartsComing(ep('3')), isTrue);
    expect(catalog.morePartsComing(ep('13')), isFalse, reason: 'the finale was watched');
    expect(catalog.morePartsComing(ep('21')), isFalse);
  });

  test('FromInsta never names a hidden part in its "already here" header', () {
    for (final s in [S.en, S.hi]) {
      expect(s.partsAlreadyHere([3]), s.isHindi ? 'भाग 3 यहाँ पहले से है' : 'Part 3 is already here');
      expect(s.partsAlreadyHere([3, 4, 5]), s.isHindi ? 'भाग 3–5 यहाँ पहले से हैं' : 'Parts 3–5 are already here');
      expect(s.partsAlreadyHere([3, 5]), s.isHindi ? 'आगे के 2 भाग यहाँ पहले से हैं' : '2 more parts are already here');
    }
  });

  for (final more in [true, false]) {
    testWidgets('caught-up NextUp says more parts are coming only when more are planned ($more)', (tester) async {
      final last = _part('5');
      await tester.pumpWidget(
        MaterialApp(
          theme: KahaniTheme.lightCached,
          home: Material(
            color: Colors.black,
            child: NextUpOverlay(
              finished: last,
              next: null,
              autoplay: false,
              morePartsComing: more,
              onPlayNext: () {},
              onClose: () {},
            ),
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 2));
      expect(find.text(S.en.allCaughtUp), findsOneWidget);
      expect(find.text(S.en.morePartsComing), more ? findsOneWidget : findsNothing);
      expect(find.text(last.titleFor('en')), more ? findsNothing : findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  test('all bundled demo parts, including the third and fourth, can play without payment', () async {
    final feed = await FileRepo().fetch();
    expect(feed.episodes.where((e) => e.episodeNumber > 2), isNotEmpty);
    expect(feed.episodes.every((e) => e.access == EpisodeAccess.free), isTrue);
    expect(feed.series.any((e) => e.exclusive), isFalse);
  });
}
