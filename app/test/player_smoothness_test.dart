import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kahani/app/routes.dart';
import 'package:kahani/app/shell.dart';
import 'package:kahani/data/content_repository.dart';
import 'package:kahani/l10n/strings.dart';
import 'package:kahani/main.dart';
import 'package:kahani/models/models.dart';
import 'package:kahani/screens/player/player_screen.dart';
import 'package:kahani/screens/player/video_chrome.dart';
import 'package:kahani/services/video_pool.dart';
import 'package:kahani/state/catalog.dart';
import 'package:kahani/state/user_prefs.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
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

/// Demo feed; from the second fetch on the shorts come in reverse order
/// (a catalog refresh with new clips).
class _SwapRepo implements ContentRepository {
  int fetches = 0;
  @override
  Future<CatalogData> fetch() async {
    final d = DemoContentRepository.parseDemoFeed(
      File('assets/demo_feed.json').readAsStringSync(),
      DateTime.now().toUtc(),
    );
    if (fetches++ == 0) return d;
    return CatalogData(genres: d.genres, series: d.series, episodes: d.episodes, shorts: d.shorts.reversed.toList());
  }
}

Future<void> _boot(WidgetTester tester, {ContentRepository? repo}) async {
  tester.view.physicalSize = const Size(390 * 3, 844 * 3);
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

    // 6 s in but little downloaded ahead (weak 4G): the next part waits.
    fake.positions[0] = const Duration(seconds: 6);
    fake.buffered(0, 12);
    await advance(tester, const Duration(seconds: 1));
    expect(fake.created, 1, reason: 'never splits a slow connection');

    // 20 s+ downloaded ahead: now the next part may load.
    fake.buffered(0, 30);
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

  testWidgets('shorts: an error after start retries once, then shows Retry', (tester) async {
    await _boot(tester);
    await goToTab(tester, AppTab.shorts);
    await advance(tester, const Duration(seconds: 1));
    expect(fake.created, 1, reason: 'only the current clip loads at first');
    final first = fake.created - 1;
    expect(fake.playing, {first});

    fake.fail(first);
    await advance(tester, const Duration(seconds: 1));
    expect(fake.created, 2, reason: 'retried on its own');
    expect(fake.playing, contains(1));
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

  testWidgets('shorts: hidden tab keeps only the current clip; a catalog refresh never swaps it', (tester) async {
    final repo = _SwapRepo();
    await _boot(tester, repo: repo);
    await goToTab(tester, AppTab.shorts);
    await advance(tester, const Duration(seconds: 1));
    final catalog = tester.element(find.byType(AppShell)).read<Catalog>();
    final firstTitle = catalog.shorts.first.titleFor('en');
    expect(find.text(firstTitle), findsOneWidget);

    // Plays 3 s with 10 s+ downloaded ahead → the next clip loads.
    fake.positions[0] = const Duration(seconds: 3);
    fake.buffered(0, 5);
    await advance(tester, const Duration(seconds: 1));
    expect(fake.created, 1, reason: 'too little downloaded ahead');
    fake.buffered(0, 20);
    await advance(tester, const Duration(seconds: 1));
    expect(fake.created, 2);

    // New shorts published: the clip on screen stays, nothing else plays.
    await catalog.refresh();
    await advance(tester, const Duration(seconds: 1));
    expect(catalog.shorts.first.titleFor('en'), isNot(firstTitle));
    expect(find.text(firstTitle), findsOneWidget);
    expect(fake.playing, {0});

    // Another tab: the preloaded clip is freed, the current one pauses.
    final pool = tester.element(find.byType(AppShell)).read<VideoPool>();
    expect(pool.aliveCount, 2);
    await goToTab(tester, AppTab.home);
    expect(pool.aliveCount, 1);
    expect(pool.isInitialized(VideoPool.shortKey(catalog.shorts.last.id)), isTrue, reason: 'current clip kept');
    expect(fake.playing, isEmpty);
    expect(PlaybackWakelock.isOn, isFalse);

    expect(tester.takeException(), isNull);
    await shutDown(tester);
  });
}
