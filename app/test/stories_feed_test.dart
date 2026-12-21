// The Stories tab (formerly Shorts): every story's Part 1 as a reel feed,
// played and counted like the episode player, with "Continue story".
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kahani/app/routes.dart';
import 'package:kahani/app/shell.dart';
import 'package:kahani/data/content_repository.dart';
import 'package:kahani/design/widgets/widgets.dart';
import 'package:kahani/l10n/strings.dart';
import 'package:kahani/main.dart';
import 'package:kahani/models/models.dart';
import 'package:kahani/screens/player/player_screen.dart';
import 'package:kahani/screens/player/video_chrome.dart';
import 'package:kahani/screens/series/series_screen.dart';
import 'package:kahani/screens/shorts/shorts_screen.dart';
import 'package:kahani/services/video_pool.dart';
import 'package:kahani/state/access.dart';
import 'package:kahani/state/catalog.dart';
import 'package:kahani/state/user_prefs.dart';
import 'package:material_ui/material_ui.dart' hide Thumb;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'test_app.dart';

const s = S.en;

final _now = DateTime.utc(2026, 12, 15, 12);

Episode _part(String series, int n, {DateTime? at, String? id}) => Episode(
  id: id ?? '$series-0$n',
  seriesId: series,
  episodeNumber: n,
  title: '$series part $n',
  titleEn: '$series part $n',
  videoUrl: 'https://video.example/$series-$n.mp4',
  durationSec: 60,
  publishAt: at ?? _now.subtract(const Duration(days: 1)),
);

class _Repo implements ContentRepository {
  _Repo(this.data);
  final CatalogData data;
  @override
  Future<CatalogData> fetch() async => data;
}

/// Demo feed with [edit] applied to its episodes (dates shifted to now).
class _DemoRepo implements ContentRepository {
  _DemoRepo([this.edit]);
  final List<Episode> Function(List<Episode>)? edit;
  @override
  Future<CatalogData> fetch() async {
    final d = DemoContentRepository.parseDemoFeed(
      File('assets/demo_feed.json').readAsStringSync(),
      DateTime.now().toUtc(),
    );
    return CatalogData(
      genres: d.genres,
      series: d.series,
      episodes: edit?.call(d.episodes) ?? d.episodes,
      shorts: d.shorts,
      fromDemo: true,
    );
  }
}

/// video_player with no native side: players initialise at once as 9:16,
/// 90 s videos; the test moves positions and ends videos.
class _FakeVideo extends VideoPlayerPlatform {
  int _next = 0;
  final streams = <int, StreamController<VideoEvent>>{};
  final positions = <int, Duration>{};
  final playing = <int>{};

  int get created => _next;

  void complete(int id) => streams[id]!.add(VideoEvent(eventType: VideoEventType.completed));

  @override
  Future<void> init() async {}
  @override
  Future<int?> create(DataSource dataSource) async => _open();
  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async => _open();

  int _open() {
    final id = _next++;
    late final StreamController<VideoEvent> c;
    c = StreamController<VideoEvent>(
      onListen: () => c.add(
        VideoEvent(
          eventType: VideoEventType.initialized,
          duration: const Duration(seconds: 90),
          size: const Size(1080, 1920),
        ),
      ),
    );
    streams[id] = c;
    return id;
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) => streams[playerId]!.stream;
  @override
  Future<void> dispose(int playerId) async {
    playing.remove(playerId);
    await streams[playerId]?.close();
  }

  @override
  Future<void> play(int playerId) async => playing.add(playerId);
  @override
  Future<void> pause(int playerId) async => playing.remove(playerId);
  @override
  Future<Duration> getPosition(int playerId) async => positions[playerId] ?? Duration.zero;
  @override
  Future<void> seekTo(int playerId, Duration position) async => positions[playerId] = position;
  @override
  Future<void> setLooping(int playerId, bool looping) async {}
  @override
  Future<void> setVolume(int playerId, double volume) async {}
  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}
  @override
  Future<void> setMixWithOthers(bool mixWithOthers) async {}
  @override
  Widget buildView(int playerId) => const ColoredBox(color: Color(0xFF202020));
  @override
  Widget buildViewWithOptions(VideoViewOptions options) => buildView(options.playerId);
}

Future<UserPrefs> _boot(WidgetTester tester, ContentRepository repo) async {
  tester.view.physicalSize = const Size(390, 844) * 3;
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues(returningViewer);
  final prefs = UserPrefs(await SharedPreferences.getInstance());
  await tester.pumpWidget(KahaniApp(prefs: prefs, repository: repo, platformServices: false));
  await passSplash(tester);
  return prefs;
}

/// The story bar's "Continue · Part 2 ▶" pill of the reel on screen.
Finder get _continue => find.byKey(const ValueKey('story-bar-continue'));

/// One of the paused compact actions (Like, Save, Share, "⋯").
Finder _action(String label) =>
    find.byWidgetPredicate((w) => w is VideoActionButton && w.semanticLabel == label).hitTestable();

/// The middle of the Stories page (above the story bar): a tap there
/// pauses or plays the reel.
Offset _middle(WidgetTester tester) => tester.getRect(find.byType(ShortsScreen)).center;

void main() {
  group('storyReels', () {
    Future<Catalog> load(CatalogData data) async {
      final catalog = Catalog(repository: _Repo(data), freeOnly: true, clock: () => _now);
      addTearDown(catalog.dispose);
      await catalog.load();
      return catalog;
    }

    test('one Part 1 per story, newest first (ties in series order); uploaded shorts ignored', () async {
      final day = _now.subtract(const Duration(days: 3));
      final catalog = await load(
        CatalogData(
          genres: const [],
          series: const [
            Series(id: 'old', genre: 'g', title: 'Old', sortOrder: 1),
            Series(id: 'tie-b', genre: 'g', title: 'Tie B', sortOrder: 5),
            Series(id: 'tie-a', genre: 'g', title: 'Tie A', sortOrder: 2),
            Series(id: 'new', genre: 'g', title: 'New', sortOrder: 9),
            Series(id: 'soon', genre: 'g', title: 'Not out yet', sortOrder: 3),
            Series(id: 'none', genre: 'g', title: 'No parts', sortOrder: 4),
          ],
          episodes: [
            _part('old', 1, at: day.subtract(const Duration(days: 5))),
            // A newer Part 2 does not make an old story newer.
            _part('old', 2, at: _now.subtract(const Duration(hours: 1))),
            _part('tie-b', 1, at: day),
            _part('tie-a', 1, at: day),
            _part('tie-a', 2, at: day.add(const Duration(days: 1))),
            _part('new', 1, at: _now.subtract(const Duration(hours: 2))),
            _part('soon', 1, at: _now.add(const Duration(days: 1))),
          ],
          shorts: const [
            Short(id: 'clip-old', seriesId: 'old', episodeId: 'old-02', title: 'Uploaded clip', videoUrl: 'x'),
            Short(id: 'clip-new', seriesId: 'new', title: 'Another uploaded clip', videoUrl: 'y'),
          ],
        ),
      );
      expect(catalog.shorts, isNotEmpty, reason: 'the uploaded rows still load');
      final reels = storyReels(catalog);
      expect(reels.map((e) => e.id), ['new-01', 'tie-a-01', 'tie-b-01', 'old-01']);
      expect(reels.every((e) => e.episodeNumber == 1), isTrue);
      expect(reels.map((e) => e.id), isNot(contains(anyOf('clip-old', 'clip-new'))));
    });

    test('a story whose first visible part is not Part 1 shows that part', () async {
      final catalog = await load(
        CatalogData(
          genres: const [],
          series: const [Series(id: 'later', genre: 'g', title: 'Later')],
          episodes: [
            _part('later', 1, at: _now.add(const Duration(days: 2))),
            _part('later', 2),
          ],
          shorts: const [],
        ),
      );
      expect(storyReels(catalog).map((e) => e.id), [catalog.firstEpisode('later')!.id]);
    });

    test('demo feed: newest Part 1 first, never a short', () async {
      final catalog = Catalog(repository: _DemoRepo(), freeOnly: true);
      addTearDown(catalog.dispose);
      await catalog.load();
      final reels = storyReels(catalog);
      expect(reels.length, catalog.series.length);
      expect(reels.first.id, 'top-5-today-01');
      for (var i = 1; i < reels.length; i++) {
        expect(reels[i - 1].publishAt.isBefore(reels[i].publishAt), isFalse, reason: reels[i].id);
      }
      final shortIds = catalog.shorts.map((c) => c.id).toSet();
      expect(reels.where((e) => shortIds.contains(e.id)), isEmpty);
    });
  });

  test('the tab and header say Stories in both languages', () {
    expect(S.en.tabStories, 'Stories');
    expect(S.en.storiesTitle, 'Stories');
    expect(S.hi.tabStories, 'कहानियाँ');
    expect(S.hi.storiesTitle, 'कहानियाँ');
    expect(S.en.continueStory, 'Continue story');
    expect(S.hi.continueStory, 'आगे की कहानी');
    expect(S.en.continueStoryPart(2), 'Continue story · Part 2');
    expect(S.en.continuePart(2), 'Continue · Part 2');
    expect(S.hi.continuePart(2), 'आगे देखें · भाग 2');
    expect(S.hi.continueShort, isNot(S.en.continueShort));
    expect(S.en.noStoriesYet, isNot(contains('Short')));
  });

  group('Stories tab', () {
    late _FakeVideo fake;
    setUp(() {
      fake = _FakeVideo();
      VideoPlayerPlatform.instance = fake;
    });

    testWidgets('tab label reads Stories; the feed plays Part 1 via the episode path', (tester) async {
      await _boot(tester, _DemoRepo());
      expect(find.text(s.tabStories), findsOneWidget);
      expect(find.text('Shorts'), findsNothing);
      await goToTab(tester, AppTab.shorts);
      await advance(tester, const Duration(seconds: 1));
      expect(find.text(s.storiesTitle), findsOneWidget, reason: 'the tab label; no header over the video');
      expect(find.byIcon(Icons.search_rounded), findsNothing, reason: 'search lives on Home');
      expect(find.text('Shorts'), findsNothing);

      final catalog = tester.element(find.byType(AppShell)).read<Catalog>();
      final reel = storyReels(catalog).first;
      // Playing: the story bar names the series; title and caption wait
      // for a tap.
      expect(find.text(catalog.seriesById(reel.seriesId)!.titleFor('en')), findsOneWidget);
      expect(find.text(reel.titleFor('en')), findsNothing);
      for (final clip in catalog.shorts) {
        expect(find.text(clip.titleFor('en')), findsNothing, reason: 'uploaded short ${clip.id}');
      }
      // Pooled under the episode id (shared with the episode player).
      final pool = tester.element(find.byType(AppShell)).read<VideoPool>();
      expect(pool.isInitialized(reel.id), isTrue);
      expect(pool.isInitialized(VideoPool.shortKey(reel.id)), isFalse);
      expect(fake.playing, {0});
      await tester.tapAt(_middle(tester));
      await advance(tester, const Duration(milliseconds: 300));
      expect(find.text(reel.titleFor('en')), findsOneWidget, reason: 'paused: title and caption');
      expect(tester.takeException(), isNull);
      await shutDown(tester);
    });

    testWidgets('watching counts as Part 1: progress from 5 s watched, completed at the end, then it loops', (
      tester,
    ) async {
      final prefs = await _boot(tester, _DemoRepo());
      await goToTab(tester, AppTab.shorts);
      await advance(tester, const Duration(seconds: 1));
      const id = 'top-5-today-01';

      fake.positions[0] = const Duration(seconds: 3);
      await advance(tester, const Duration(seconds: 1));
      expect(prefs.positionOf(id), Duration.zero, reason: 'a reel only glanced at is not saved');
      expect(prefs.inProgressIds, isNot(contains(id)));

      // A jump (a scrub) is not watching: still nothing saved.
      fake.positions[0] = const Duration(seconds: 30);
      await advance(tester, const Duration(seconds: 1));
      expect(prefs.positionOf(id), Duration.zero, reason: 'a scrub past 0:05 is not 5 s watched');

      // It plays on (the plugin reports the position every 100 ms): from
      // 5 s watched the position is saved.
      fake.positions[0] = const Duration(seconds: 3);
      await advance(tester, const Duration(milliseconds: 300));
      for (var t = 4; t <= 12; t++) {
        fake.positions[0] = Duration(seconds: t);
        await advance(tester, const Duration(milliseconds: 200));
      }
      await advance(tester, const Duration(milliseconds: 300));
      expect(prefs.positionOf(id), const Duration(seconds: 12));
      expect(prefs.inProgressIds, contains(id), reason: 'Continue Watching');

      fake.positions[0] = const Duration(seconds: 90);
      fake.complete(0);
      await advance(tester, const Duration(seconds: 1));
      expect(prefs.isCompleted(id), isTrue);
      expect(prefs.inProgressIds, isNot(contains(id)));
      expect(fake.positions[0], lessThan(const Duration(seconds: 2)), reason: 'restarted');
      expect(fake.playing, contains(0), reason: 'loops like a reel');
      expect(tester.takeException(), isNull);
      await shutDown(tester);
    });

    testWidgets('paused actions: like is the episode\'s, Save is the series\' My List', (tester) async {
      final prefs = await _boot(tester, _DemoRepo());
      await goToTab(tester, AppTab.shorts);
      await advance(tester, const Duration(seconds: 1));
      expect(_action(s.save), findsNothing, reason: 'hidden while playing');
      await tester.tapAt(_middle(tester));
      await advance(tester, const Duration(milliseconds: 300));
      await tester.tap(_action(s.save));
      await advance(tester, const Duration(milliseconds: 600));
      expect(prefs.inMyList('top-5-today'), isTrue);
      expect(_action(s.saved), findsOneWidget);
      await tester.tap(find.byIcon(Icons.favorite_border_rounded).hitTestable().first);
      await advance(tester, const Duration(milliseconds: 600));
      expect(prefs.isLiked('top-5-today-01'), isTrue);
      await advance(tester, const Duration(seconds: 3)); // toast gone
      await shutDown(tester);
    });

    testWidgets('Continue story opens Part 2 in the episode player', (tester) async {
      await _boot(tester, _DemoRepo());
      await goToTab(tester, AppTab.shorts);
      await advance(tester, const Duration(seconds: 2));
      // "Continue · Part 2 ▶" (or "Continue ▶" when the label would squeeze
      // the series name); screen readers hear the full action.
      expect(find.descendant(of: _continue, matching: find.textContaining(s.continueShort)), findsOneWidget);
      expect(tester.widget<Pressable>(_continue).semanticLabel, s.continueStoryPart(2));
      await tester.tap(_continue.first);
      await advance(tester, const Duration(seconds: 1));
      expect(find.byType(PlayerScreen), findsOneWidget);
      expect(tester.widget<PlayerScreen>(find.byType(PlayerScreen)).episodeId, 'top-5-today-02');
      expect(find.byType(SeriesScreen), findsNothing);
      expect(tester.takeException(), isNull);
      await shutDown(tester);
    });

    testWidgets('back from Continue story: the reel plays again and Part 1 counts as watched', (tester) async {
      await _boot(tester, _DemoRepo());
      await goToTab(tester, AppTab.shorts);
      await advance(tester, const Duration(seconds: 2));
      await tester.tap(_continue.first);
      await advance(tester, const Duration(seconds: 2));
      expect(find.byType(PlayerScreen), findsOneWidget);
      final prefs = tester.element(find.byType(AppShell, skipOffstage: false)).read<UserPrefs>();
      expect(prefs.isCompleted('top-5-today-01'), isTrue);
      tester.state<NavigatorState>(find.byType(Navigator).first).pop();
      await advance(tester, const Duration(seconds: 3));
      expect(find.byType(PlayerScreen), findsNothing);
      final pool = tester.element(find.byType(AppShell)).read<VideoPool>();
      final c = pool.peek('top-5-today-01');
      expect(c, isNotNull, reason: 'the reel reloads its released controller');
      expect(fake.playing, contains(c!.playerId));
      expect(tester.takeException(), isNull);
      await shutDown(tester);
    });

    testWidgets('Continue story opens the series page when only Part 1 is out', (tester) async {
      await _boot(
        tester,
        _DemoRepo(
          (eps) => [
            for (final e in eps)
              if (e.seriesId != 'top-5-today' || e.episodeNumber == 1) e,
          ],
        ),
      );
      await goToTab(tester, AppTab.shorts);
      await advance(tester, const Duration(seconds: 2));
      expect(tester.widget<Pressable>(_continue).semanticLabel, s.continueStory);
      await tester.tap(_continue.first);
      await advance(tester, const Duration(seconds: 1));
      expect(find.byType(PlayerScreen), findsNothing);
      expect(tester.widget<SeriesScreen>(find.byType(SeriesScreen)).seriesId, 'top-5-today');
      expect(tester.takeException(), isNull);
      await shutDown(tester);
    });

    testWidgets('no stories: a clean Stories empty state', (tester) async {
      await _boot(tester, _Repo(const CatalogData(genres: [], series: [], episodes: [], shorts: [])));
      await goToTab(tester, AppTab.shorts);
      await advance(tester, const Duration(seconds: 1));
      expect(find.text(s.noStoriesYet), findsOneWidget);
      expect(find.text(s.retry), findsOneWidget);
      expect(find.byType(PageView), findsNothing);
      expect(tester.takeException(), isNull);
      await shutDown(tester);
    });
  });

  test('AppNav.continueStory target: next playable part, else none', () async {
    final catalog = Catalog(
      repository: _Repo(
        CatalogData(
          genres: const [],
          series: const [
            Series(id: 'two', genre: 'g', title: 'Two'),
            Series(id: 'one', genre: 'g', title: 'One'),
          ],
          episodes: [_part('two', 1), _part('two', 2), _part('one', 1)],
          shorts: const [],
        ),
      ),
      freeOnly: true,
      clock: () => _now,
    );
    addTearDown(catalog.dispose);
    await catalog.load();
    SharedPreferences.setMockInitialValues({});
    final access = AccessController(
      await SharedPreferences.getInstance(),
      isPremium: () => false,
      premiumAvailable: () => false,
      freeOnly: true,
    );
    addTearDown(access.dispose);
    expect(AppNav.storyContinuation(catalog, access, 'two-01')?.id, 'two-02');
    expect(AppNav.storyContinuation(catalog, access, 'one-01'), isNull);
    expect(AppNav.storyContinuation(catalog, access, 'missing'), isNull);
  });
}
