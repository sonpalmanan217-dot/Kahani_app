import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart' show kPressTimeout;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kahani/app/routes.dart';
import 'package:kahani/app/shell.dart';
import 'package:kahani/data/content_repository.dart';
import 'package:kahani/design/widgets/k_image.dart';
import 'package:kahani/l10n/strings.dart';
import 'package:kahani/main.dart';
import 'package:kahani/models/models.dart';
import 'package:kahani/screens/player/next_up_overlay.dart' show nextPosterCacheWidth;
import 'package:kahani/screens/player/player_screen.dart';
import 'package:kahani/screens/player/video_chrome.dart';
import 'package:kahani/screens/shorts/shorts_screen.dart';
import 'package:kahani/services/net_warmup.dart';
import 'package:kahani/services/video_pool.dart';
import 'package:kahani/state/catalog.dart';
import 'package:kahani/state/user_prefs.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';
// ignore: depend_on_referenced_packages
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'test_app.dart';

const s = S.en;

/// video_player with no native side: players initialise at once as 9:16,
/// 90 s videos; the test moves their position and sends errors.
class _FakeVideo extends VideoPlayerPlatform {
  int _next = 0;
  final streams = <int, StreamController<VideoEvent>>{};
  final positions = <int, Duration>{};
  final playing = <int>{};

  int get created => _next;

  /// Downloaded up to [seconds] (what ExoPlayer reports every second).
  void buffered(int id, int seconds) => streams[id]!.add(
    VideoEvent(
      eventType: VideoEventType.bufferingUpdate,
      buffered: [DurationRange(Duration.zero, Duration(seconds: seconds))],
    ),
  );

  void fail(int id) => streams[id]!.addError(PlatformException(code: 'VideoError', message: 'Source error'));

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

/// Demo feed; from the second fetch on the oldest story's Part 1 is
/// republished as the newest (a catalog refresh that reorders Stories).
class _SwapRepo implements ContentRepository {
  int fetches = 0;
  @override
  Future<CatalogData> fetch() async {
    final now = DateTime.now().toUtc();
    final d = DemoContentRepository.parseDemoFeed(File('assets/demo_feed.json').readAsStringSync(), now);
    if (fetches++ == 0) return d;
    return CatalogData(
      genres: d.genres,
      series: d.series,
      episodes: [
        for (final e in d.episodes)
          e.id == 'mahabharat-untold-01' ? e.copyWith(publishAt: now.subtract(const Duration(minutes: 1))) : e,
      ],
      shorts: d.shorts,
    );
  }
}

Future<void> _boot(WidgetTester tester, {ContentRepository? repo, Size screen = const Size(390, 844)}) async {
  tester.view.physicalSize = screen * 3;
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues(returningViewer);
  final prefs = UserPrefs(await SharedPreferences.getInstance());
  await tester.pumpWidget(KahaniApp(prefs: prefs, repository: repo ?? FileRepo(), platformServices: false));
  await passSplash(tester);
}

void main() {
  late _FakeVideo fake;
  setUp(() {
    fake = _FakeVideo();
    VideoPlayerPlatform.instance = fake;
  });

  testWidgets('player: the tapped part loads alone; the next one only once it plays; pages switch after the swipe', (
    tester,
  ) async {
    await _boot(tester);
    unawaited(AppNav.openPlayer(tester.element(find.byType(AppShell)), 'mahabharat-untold-01'));
    await advance(tester, const Duration(seconds: 2));
    expect(find.byType(PlayerScreen), findsOneWidget);
    expect(fake.created, 1, reason: 'no next-part player competing with the first frame');
    expect(fake.playing, {0});
    expect(PlaybackWakelock.isOn, isTrue);

    // 3 s in but under 6 s downloaded ahead (weak 4G): the next part waits.
    fake.positions[0] = const Duration(seconds: 3);
    await advance(tester, const Duration(seconds: 1)); // the position is polled
    fake.buffered(0, 8);
    await advance(tester, const Duration(seconds: 1));
    expect(fake.created, 1, reason: 'never splits a slow connection');

    // Ready with 6 s downloaded ahead: now the next part loads.
    fake.buffered(0, 10);
    await advance(tester, const Duration(seconds: 1));
    expect(fake.created, 2);
    expect(fake.playing, {0}, reason: 'preload stays paused');

    // Mid-drag past half way: nothing switches yet.
    final g = await tester.startGesture(const Offset(195, 500));
    await g.moveBy(const Offset(0, -30));
    await g.moveBy(const Offset(0, -470));
    await tester.pump();
    expect(fake.playing, {0}, reason: 'still the old part while the finger is down');
    await g.up();
    await advance(tester, const Duration(seconds: 1));
    expect(fake.playing, {1}, reason: 'the preloaded part plays once the page settles');

    // Pause → screen may sleep.
    await tester.tapAt(const Offset(195, 420));
    await advance(tester, const Duration(milliseconds: 600));
    expect(fake.playing, isEmpty);
    expect(PlaybackWakelock.isOn, isFalse);

    expect(tester.takeException(), isNull);
    await shutDown(tester);
    expect(PlaybackWakelock.isOn, isFalse);
  });

  for (final lowRam in [false, true]) {
    testWidgets(
      'player${lowRam ? ' (low-RAM phone)' : ''}: the next part loads once this one is ready with 6 s ahead, before 2 s played',
      (tester) async {
        await _boot(tester);
        final pool = tester.element(find.byType(AppShell)).read<VideoPool>();
        if (lowRam) pool.maxAlive = 2;
        unawaited(AppNav.openPlayer(tester.element(find.byType(AppShell)), 'mahabharat-untold-01'));
        await advance(tester, const Duration(seconds: 2));
        expect(fake.created, 1);
        fake.buffered(0, 5);
        await advance(tester, const Duration(milliseconds: 500));
        expect(fake.created, 1, reason: '5 s ahead: still waits');
        fake.buffered(0, 6);
        await advance(tester, const Duration(milliseconds: 500));
        expect(fake.created, 2, reason: 'ready + 6 s ahead, at 0 s played');
        expect(pool.maxAlive, lowRam ? 2 : 3);
        expect(pool.aliveCount, lessThanOrEqualTo(pool.maxAlive));
        expect(tester.takeException(), isNull);
        await shutDown(tester);
      },
    );
  }

  testWidgets('player: the next part\'s sharp poster (w720) is decoded only after this part\'s first frame', (
    tester,
  ) async {
    await _boot(tester);
    final catalog = tester.element(find.byType(AppShell)).read<Catalog>();
    final next = catalog.episodeById('mahabharat-untold-02')!;
    final sharp = KImage.provider(next.poster, cacheWidth: nextPosterCacheWidth)!;
    final soft = KImage.provider(next.poster, cacheWidth: videoBackdropCacheWidth)!;
    PaintingBinding.instance.imageCache.clear();
    unawaited(AppNav.openPlayer(tester.element(find.byType(AppShell)), 'mahabharat-untold-01'));
    await advance(tester, const Duration(seconds: 2));
    expect(_tracked(sharp), isFalse, reason: 'no first frame yet: segment 1 has the connection');
    expect(_tracked(soft), isTrue, reason: 'the tiny soft backdrop is warmed at once');
    fake.positions[0] = const Duration(seconds: 1);
    await advance(tester, const Duration(seconds: 1));
    expect(_tracked(sharp), isTrue, reason: 'first frame shown: the next sharp poster decodes');
    expect(tester.takeException(), isNull);
    await shutDown(tester);
  });

  test('poster decode widths map to the server variants: w240 under the video, w720 for the sharp poster', () {
    const p = 'https://media.example/p/episode/e1/0123456789abcdef.jpg';
    expect(KImage.posterVariant(p, videoBackdropCacheWidth), endsWith('_w240.webp'), reason: 'blurred backdrop');
    expect(KImage.posterVariant(p, KImage.previewWidth), endsWith('_w240.webp'), reason: 'preview under the poster');
    expect(KImage.posterVariant(p, nextPosterCacheWidth), endsWith('_w720.webp'), reason: 'player poster');
    expect(KImage.posterVariant(p, storyPosterCacheWidth), endsWith('_w720.webp'), reason: 'Stories poster');
  });

  for (final (name, screen, whole) in [
    ('20:9 phone shows the whole frame', const Size(390, 844), true),
    ('16:9 phone fills the screen', const Size(375, 667), false),
  ]) {
    testWidgets('player fit: $name; poster, Hero and video share one rect', (tester) async {
      await _boot(tester, screen: screen);
      unawaited(AppNav.openPlayer(tester.element(find.byType(AppShell)), 'mahabharat-untold-01'));
      await advance(tester, const Duration(seconds: 2));
      expect(showWholeVideo(screen), whole);
      final expected = whole ? wholeVideoRect(screen) : Offset.zero & screen;
      final player = find.byType(PlayerScreen);
      final hero = find.descendant(of: player, matching: find.byType(Hero));
      expect(hero, findsOneWidget);
      expect(tester.getRect(hero), _rectCloseTo(expected));
      // Before the first frame: the poster shows where the video will be.
      final video = find.descendant(of: player, matching: find.byType(VideoPlayer));
      expect(video, findsOneWidget);
      expect(tester.getRect(video), whole ? _rectCloseTo(expected) : _covers(expected));
      // Playing: still the same rect (nothing jumps on the swap).
      fake.positions[0] = const Duration(seconds: 1);
      await advance(tester, const Duration(seconds: 1));
      expect(tester.getRect(hero), _rectCloseTo(expected));
      expect(tester.getRect(video), whole ? _rectCloseTo(expected) : _covers(expected));
      expect(tester.takeException(), isNull);
      await shutDown(tester);
    });
  }

  testWidgets('media socket: warm while Stories or the player is visible; the Continue pill warms on tap-down', (
    tester,
  ) async {
    const net = MethodChannel('kahani/net');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var warms = 0;
    messenger.setMockMethodCallHandler(net, (c) async {
      warms++;
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(net, null));
    var now = DateTime(2026, 12, 19, 10);
    NetWarmup.debugPlatform = TargetPlatform.android;
    NetWarmup.debugBaseUrl = 'https://media.example.test';
    NetWarmup.debugNow = () => now;

    await _boot(tester);
    final atLaunch = warms;
    now = now.add(const Duration(minutes: 1));
    await goToTab(tester, AppTab.shorts);
    expect(warms, atLaunch + 1, reason: 'Stories visible: warmed at once');
    now = now.add(NetWarmup.interval);
    await tester.pump(NetWarmup.interval);
    expect(warms, atLaunch + 2, reason: 'and every interval while visible');

    // First frame → the story bar; finger down on Continue warms (tap-down
    // skips the interval once the last warm-up is 20 s old).
    fake.positions[0] = const Duration(seconds: 1);
    await advance(tester, const Duration(seconds: 1));
    now = now.add(NetWarmup.tapMinGap);
    final g = await tester.startGesture(tester.getCenter(find.byKey(const ValueKey('story-bar-continue'))));
    await tester.pump(kPressTimeout); // tap-down wins once the swipe can no longer claim it
    expect(warms, atLaunch + 3, reason: 'Continue tap-down');
    await g.cancel();
    await tester.pump();

    // Another tab: no warm-ups at all.
    await goToTab(tester, AppTab.home);
    now = now.add(NetWarmup.interval * 3);
    await tester.pump(NetWarmup.interval * 3);
    expect(warms, atLaunch + 3, reason: 'Stories hidden: timer stopped');

    // The player warms while it is open, then stops when it closes.
    now = now.add(NetWarmup.interval);
    unawaited(AppNav.openPlayer(tester.element(find.byType(AppShell)), 'mahabharat-untold-01'));
    await advance(tester, const Duration(seconds: 2));
    expect(warms, atLaunch + 4, reason: 'player visible');
    now = now.add(NetWarmup.interval);
    await tester.pump(NetWarmup.interval);
    expect(warms, atLaunch + 5);
    expect(tester.takeException(), isNull);
    await shutDown(tester);
    now = now.add(NetWarmup.interval * 3);
    await tester.pump(NetWarmup.interval * 3);
    expect(warms, atLaunch + 5, reason: 'closed: timer cancelled');
  });

  testWidgets('stories: an error after start retries on its own (1 s, then 3 s), then shows Retry', (tester) async {
    await _boot(tester);
    await goToTab(tester, AppTab.shorts);
    await advance(tester, const Duration(seconds: 1));
    expect(fake.created, 1, reason: 'only the current reel loads at first');
    final first = fake.created - 1;
    expect(fake.playing, {first});

    fake.fail(first);
    await advance(tester, const Duration(milliseconds: 500));
    expect(fake.created, 1, reason: 'not at once: a dropped network needs a moment');
    await advance(tester, const Duration(milliseconds: 700));
    expect(fake.created, 2, reason: 'retried on its own after 1 s');
    expect(fake.playing, contains(1));
    expect(find.text(s.retry), findsNothing);

    fake.fail(fake.created - 1);
    await advance(tester, const Duration(seconds: 3, milliseconds: 200));
    expect(fake.created, 3, reason: 'again after 3 s');
    expect(find.text(s.retry), findsNothing);

    fake.fail(fake.created - 1);
    await advance(tester, const Duration(seconds: 1));
    expect(find.text(s.retry), findsOneWidget);

    await tester.tap(find.text(s.retry));
    await advance(tester, const Duration(seconds: 1));
    expect(find.text(s.retry), findsNothing);
    expect(fake.playing, contains(fake.created - 1));

    expect(tester.takeException(), isNull);
    await shutDown(tester);
  });

  testWidgets('stories: hidden tab keeps only the current reel; a catalog refresh never swaps it', (tester) async {
    final repo = _SwapRepo();
    await _boot(tester, repo: repo);
    PaintingBinding.instance.imageCache.clear();
    await goToTab(tester, AppTab.shorts);
    await advance(tester, const Duration(seconds: 1));
    final catalog = tester.element(find.byType(AppShell)).read<Catalog>();
    final first = storyReels(catalog).first;
    // No frame yet: the next reel (built ahead) draws only its small poster.
    final nextReel = storyReels(catalog)[1];
    final nextSharp = KImage.provider(nextReel.poster, cacheWidth: storyPosterCacheWidth)!;
    if (nextReel.poster != first.poster) expect(_tracked(nextSharp), isFalse);
    final firstTitle = first.titleFor('en');
    // Playing is clean: the story bar names the reel's series.
    final firstSeries = catalog.seriesById(first.seriesId)!.titleFor('en');
    expect(find.text(firstSeries), findsOneWidget);

    // Ready with 6 s downloaded ahead → the next reel loads (no need to
    // have played 2 s first).
    fake.positions[0] = const Duration(seconds: 3);
    await advance(tester, const Duration(seconds: 1)); // the position is polled
    fake.buffered(0, 8);
    await advance(tester, const Duration(seconds: 1));
    expect(fake.created, 1, reason: 'too little downloaded ahead');
    fake.buffered(0, 9);
    await advance(tester, const Duration(seconds: 1));
    expect(fake.created, 2);

    // The next reel's sharp poster decodes once this one shows a frame.
    expect(_tracked(nextSharp), isTrue);

    // An older story's Part 1 republished as the newest: the reel on
    // screen stays, nothing else plays.
    await catalog.refresh();
    await advance(tester, const Duration(seconds: 1));
    expect(storyReels(catalog).first.titleFor('en'), isNot(firstTitle));
    expect(find.text(firstSeries), findsOneWidget);
    expect(fake.playing, {0});

    // Another tab: the preloaded reel is freed, the current one pauses.
    final pool = tester.element(find.byType(AppShell)).read<VideoPool>();
    expect(pool.aliveCount, 2);
    await goToTab(tester, AppTab.home);
    expect(pool.aliveCount, 1);
    expect(pool.isInitialized(first.id), isTrue, reason: 'current reel kept');
    expect(fake.playing, isEmpty);
    expect(PlaybackWakelock.isOn, isFalse);

    expect(tester.takeException(), isNull);
    await shutDown(tester);
  });
}

/// [p] is in the image cache (decoding or decoded).
bool _tracked(ImageProvider p) {
  Object? key;
  p.obtainKey(ImageConfiguration.empty).then((k) => key = k);
  expect(key, isNotNull, reason: 'asset manifest cached: the key resolves at once');
  return PaintingBinding.instance.imageCache.statusForKey(key!).tracked;
}

Matcher _rectCloseTo(Rect r) => predicate<Rect>(
  (x) =>
      (x.left - r.left).abs() < 0.5 &&
      (x.top - r.top).abs() < 0.5 &&
      (x.right - r.right).abs() < 0.5 &&
      (x.bottom - r.bottom).abs() < 0.5,
  'rect close to $r',
);

/// Cover: the (clipped) video surface spans at least [r].
Matcher _covers(Rect r) =>
    predicate<Rect>((x) => x.inflate(0.5).contains(r.topLeft) && x.inflate(0.5).contains(r.bottomRight), 'covers $r');
