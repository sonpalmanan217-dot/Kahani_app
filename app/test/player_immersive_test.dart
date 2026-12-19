// Episode player, "immersive by default": playing = only the video and a
// 2 dp progress line; a tap pauses at once and shows everything; play
// clears the screen after 1 s; screen readers keep the controls; reduce
// motion cuts; nothing sits in the caption zone (top 22 % of the frame)
// while playing; the end card waits for the last frame and Cancel stops
// autoplay.
import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kahani/app/routes.dart';
import 'package:kahani/app/shell.dart';
import 'package:kahani/design/widgets/widgets.dart';
import 'package:kahani/l10n/strings.dart';
import 'package:kahani/main.dart';
import 'package:kahani/models/models.dart';
import 'package:kahani/screens/player/next_up_overlay.dart';
import 'package:kahani/screens/player/player_screen.dart';
import 'package:kahani/screens/player/video_chrome.dart';
import 'package:kahani/state/user_prefs.dart';
import 'package:material_ui/material_ui.dart' hide Thumb;
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'test_app.dart';

const s = S.en;
const _ep = 'mahabharat-untold-01';

/// video_player with no native side: 9:16, 90 s videos.
class _FakeVideo extends VideoPlayerPlatform {
  int _next = 0;
  final streams = <int, StreamController<VideoEvent>>{};
  final positions = <int, Duration>{};
  final playing = <int>{};
  final speeds = <int, double>{};

  int get created => _next;

  /// Slow network: players stay loading (no initialized event) until
  /// [releaseInit].
  bool holdInit = false;
  final _heldInit = <VoidCallback>[];

  void releaseInit() {
    holdInit = false;
    for (final f in _heldInit) {
      f();
    }
    _heldInit.clear();
  }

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
      onListen: () {
        void init() => c.add(
          VideoEvent(
            eventType: VideoEventType.initialized,
            duration: const Duration(seconds: 90),
            size: const Size(1080, 1920),
          ),
        );
        if (holdInit) {
          _heldInit.add(init);
        } else {
          init();
        }
      },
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
  Future<void> setPlaybackSpeed(int playerId, double speed) async => speeds[playerId] = speed;
  @override
  Future<void> setMixWithOthers(bool mixWithOthers) async {}
  @override
  Widget buildView(int playerId) => const ColoredBox(color: Color(0xFF202020));
  @override
  Widget buildViewWithOptions(VideoViewOptions options) => buildView(options.playerId);
}

/// System UI mode calls (immersive while playing).
final _uiModes = <String>[];

Future<UserPrefs> _open(
  WidgetTester tester, {
  Size screen = const Size(390, 844),
  bool hintSeen = true,
  EdgeInsets? padding,
}) async {
  tester.view.physicalSize = screen * 3;
  tester.view.devicePixelRatio = 3;
  final p = padding ?? const EdgeInsets.only(top: 47, bottom: 34);
  tester.view.padding = FakeViewPadding(left: p.left * 3, top: p.top * 3, right: p.right * 3, bottom: p.bottom * 3);
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({...returningViewer, if (hintSeen) 'video_hint_seen_v1': true});
  final prefs = UserPrefs(await SharedPreferences.getInstance());
  await tester.pumpWidget(KahaniApp(prefs: prefs, repository: FileRepo(), platformServices: false));
  await passSplash(tester);
  unawaited(AppNav.openPlayer(tester.element(find.byType(AppShell)), _ep));
  await advance(tester, const Duration(seconds: 2));
  expect(find.byType(PlayerScreen), findsOneWidget);
  return prefs;
}

Finder get _actions => find.byType(VideoActionButton);
Finder get _seek => find.byType(VideoSeekBar);
Finder get _hairline => find.byType(VideoHairline);

/// [e]'s rect on screen, clipped to the paused block's scroll box (a block
/// taller than its room scrolls; what is scrolled out of it is not drawn).
Rect _drawnRect(Element e) {
  final box = e.renderObject! as RenderBox;
  var r = MatrixUtils.transformRect(box.getTransformTo(null), Offset.zero & box.size);
  e.visitAncestorElements((a) {
    if (a.widget is SingleChildScrollView) {
      final clip = a.renderObject! as RenderBox;
      r = r.intersect(MatrixUtils.transformRect(clip.getTransformTo(null), Offset.zero & clip.size));
      return false;
    }
    return true;
  });
  return r;
}

Offset _center(WidgetTester tester) => tester.view.physicalSize.center(Offset.zero) / tester.view.devicePixelRatio;

void main() {
  late _FakeVideo fake;
  setUp(() {
    fake = _FakeVideo();
    VideoPlayerPlatform.instance = fake;
    PlayerSession.debugReset();
    debugResetStableVideoPadding();
    NextUpOverlay.debugResetSession();
    _uiModes.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'SystemChrome.setEnabledSystemUIMode') _uiModes.add(call.arguments as String);
        return null;
      },
    );
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    );
  });

  testWidgets('playing = clean: only the video and the progress line, bars hidden', (tester) async {
    final semantics = tester.ensureSemantics();
    await _open(tester);
    expect(fake.playing, {0});
    expect(_hairline, findsOneWidget);
    expect(_actions, findsNothing, reason: 'like / save / share / ⋯ hidden');
    expect(_seek, findsNothing);
    expect(find.text(s.episodes), findsNothing);
    expect(find.bySemanticsLabel(s.share), findsNothing, reason: 'hidden = out of the semantics tree');
    expect(find.bySemanticsLabel(s.closePlayer), findsNothing);
    expect(find.byType(Pressable).hitTestable(), findsNothing, reason: 'nothing to tap but the video');
    expect(find.bySemanticsLabel(s.storyVideo), findsOneWidget);
    expect(PlayerSystemUi.isImmersive, isTrue);
    expect(_uiModes.last, 'SystemUiMode.immersiveSticky');

    semantics.dispose();
    await shutDown(tester);
    expect(PlayerSystemUi.isImmersive, isFalse);
  });

  testWidgets('part reveal: "Series · Part 1 of N" for 2.5 s, then gone', (tester) async {
    await _open(tester);
    // _open waited 2 s: the reveal is still on, in the bottom band.
    final line = find.textContaining('Part 1 of ');
    expect(line, findsOneWidget);
    expect(tester.getRect(line).top, greaterThan(844 * 0.8));
    await advance(tester, const Duration(milliseconds: 900));
    expect(line, findsNothing);
    await shutDown(tester);
  });

  testWidgets('one tap pauses in the same frame and shows everything; play clears after 1 s + fade', (tester) async {
    await _open(tester);
    await tester.tapAt(_center(tester));
    await tester.pump();
    expect(fake.playing, isEmpty, reason: 'no 300 ms double-tap wait');
    expect(_actions.hitTestable(), findsNWidgets(4));
    expect(_seek.hitTestable(), findsOneWidget);
    expect(find.text(s.episodes).hitTestable(), findsOneWidget);
    expect(
      find.byWidgetPredicate((w) => w is Pressable && w.semanticLabel == s.closePlayer).hitTestable(),
      findsOneWidget,
    );
    expect(_hairline, findsNothing, reason: 'the seek bar replaces the line');
    expect(find.byType(VideoPlayGlyph), findsOneWidget);

    // Paused never auto-hides.
    await advance(tester, const Duration(seconds: 5));
    expect(_actions.hitTestable(), findsNWidgets(4));
    await tester.pump(); // flush the system UI microtask
    expect(PlayerSystemUi.isImmersive, isFalse, reason: 'the status bar comes back on pause');
    expect(_uiModes.last, 'SystemUiMode.edgeToEdge');

    // Play: controls stay 1.0 s, then fade out over 200 ms.
    await tester.tapAt(_center(tester));
    await tester.pump();
    expect(fake.playing, {0});
    await advance(tester, const Duration(milliseconds: 900));
    expect(_actions, findsNWidgets(4), reason: 'still showing the resume');
    await advance(tester, const Duration(milliseconds: 400));
    expect(_actions, findsNothing);
    expect(_seek, findsNothing);
    expect(_hairline, findsOneWidget);
    expect(PlayerSystemUi.isImmersive, isTrue);
    await shutDown(tester);
  });

  testWidgets('play after a pause: the controls fade out (not cut), no stray Next pill', (tester) async {
    await _open(tester);
    await tester.tapAt(_center(tester));
    await advance(tester, const Duration(milliseconds: 300));
    expect(_actions.hitTestable(), findsNWidgets(4));
    await tester.tapAt(_center(tester));
    await tester.pump();
    expect(fake.playing, {0});
    await tester.pump(const Duration(milliseconds: 1000)); // the 1 s linger ends
    await tester.pump(const Duration(milliseconds: 100)); // halfway into the 200 ms fade
    expect(_actions, findsNWidgets(4), reason: 'still fading out');
    final fade = tester.widget<FadeTransition>(
      find.ancestor(of: _actions.first, matching: find.byType(FadeTransition)).first,
    );
    expect(fade.opacity.value, inExclusiveRange(0, 1), reason: 'a 200 ms fade, not a cut');
    expect(find.byType(VideoNextPill), findsNothing, reason: 'nowhere near the end');
    expect(find.text(s.nextPartShort(2)), findsNothing);
    expect(find.text(s.videoFirstHint), findsNothing);
    await advance(tester, const Duration(milliseconds: 300));
    expect(_actions, findsNothing);
    expect(find.byType(VideoNextPill), findsNothing);

    // Near the end: pausing fades the controls in (no cut) and play leaves
    // the Next pill showing.
    fake.positions[0] = const Duration(seconds: 79);
    await advance(tester, const Duration(seconds: 1));
    expect(find.text(s.nextPartShort(2)), findsOneWidget);
    await tester.tapAt(_center(tester));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    final fadeIn = tester.widget<FadeTransition>(
      find.ancestor(of: _actions.first, matching: find.byType(FadeTransition)).first,
    );
    expect(fadeIn.opacity.value, inExclusiveRange(0, 1), reason: 'a 120 ms fade in');
    await advance(tester, const Duration(milliseconds: 300));
    await tester.tapAt(_center(tester));
    await advance(tester, const Duration(milliseconds: 1500));
    expect(_actions, findsNothing);
    expect(find.text(s.nextPartShort(2)).hitTestable(), findsOneWidget);
    await shutDown(tester);
  });

  testWidgets('closing: the system bars come back as the close starts, not after it', (tester) async {
    await _open(tester);
    await tester.pump();
    expect(PlayerSystemUi.isImmersive, isTrue);
    unawaited(Navigator.of(tester.element(find.byType(PlayerScreen))).maybePop());
    await tester.pump();
    await tester.pump();
    expect(find.byType(PlayerScreen), findsOneWidget, reason: 'still closing');
    expect(PlayerSystemUi.isImmersive, isFalse);
    expect(_uiModes.last, 'SystemUiMode.edgeToEdge');
    await advance(tester, const Duration(seconds: 1));
    expect(find.byType(PlayerScreen), findsNothing);
    await shutDown(tester);
  });

  testWidgets('first-time hint waits for the story to play (not marked seen while loading)', (tester) async {
    fake.holdInit = true;
    final prefs = await _open(tester, hintSeen: false);
    expect(find.text(s.videoFirstHint), findsNothing, reason: 'still loading: no hint over the poster');
    await advance(tester, const Duration(seconds: 4));
    expect(prefs.videoHintSeen, isFalse, reason: 'a slow load does not use up the hint');
    fake.releaseInit();
    await advance(tester, const Duration(milliseconds: 500));
    expect(fake.playing, {0});
    expect(find.text(s.videoFirstHint), findsOneWidget);
    expect(prefs.videoHintSeen, isTrue);
    await advance(tester, const Duration(seconds: 3));
    expect(find.text(s.videoFirstHint), findsNothing, reason: 'gone after 3 s');
    await shutDown(tester);
  });

  testWidgets('double tap likes, keeps playing and keeps the screen clear', (tester) async {
    final prefs = await _open(tester);
    expect(prefs.isLiked(_ep), isFalse);
    final at = _center(tester);
    await tester.tapAt(at);
    await tester.pump(const Duration(milliseconds: 120));
    await tester.tapAt(at + const Offset(10, 10));
    await tester.pump();
    expect(prefs.isLiked(_ep), isTrue);
    expect(fake.playing, {0}, reason: 'the first tap’s pause is undone');
    await advance(tester, const Duration(milliseconds: 400));
    expect(_actions, findsNothing);
    expect(_hairline, findsOneWidget);

    // Two taps far apart are two taps (pause, then play).
    await tester.tapAt(at);
    await tester.pump(const Duration(milliseconds: 120));
    await tester.tapAt(at + const Offset(0, 120));
    await tester.pump();
    expect(fake.playing, {0});
    await shutDown(tester);
  });

  testWidgets('screen reader: controls stay on while playing, bars stay', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
      accessibleNavigation: true,
    );
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await _open(tester);
    expect(fake.playing, {0});
    await advance(tester, const Duration(seconds: 5));
    expect(_actions.hitTestable(), findsNWidgets(4));
    expect(_seek.hitTestable(), findsOneWidget);
    expect(PlayerSystemUi.isImmersive, isFalse);
    await shutDown(tester);
  });

  testWidgets('reduce motion: controls cut in and out (no fades)', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(reduceMotion: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await _open(tester);
    await tester.tapAt(_center(tester));
    await tester.pump();
    final fade = tester.widget<FadeTransition>(
      find.ancestor(of: _actions.first, matching: find.byType(FadeTransition)).first,
    );
    expect(fade.opacity.value, 1, reason: 'appears at once');
    await tester.tapAt(_center(tester));
    await tester.pump(const Duration(milliseconds: 1000));
    await tester.pump();
    expect(_actions, findsNothing, reason: 'gone at once after the 1 s wait');
    await shutDown(tester);
  });

  testWidgets('seek bar: a slider for screen readers, 5 s per step', (tester) async {
    final semantics = tester.ensureSemantics();
    await _open(tester);
    fake.positions[0] = const Duration(seconds: 10);
    await advance(tester, const Duration(seconds: 1));
    await tester.tapAt(_center(tester));
    await advance(tester, const Duration(milliseconds: 300));
    final node = tester.getSemantics(_seek);
    expect(node.label, s.playbackPosition);
    expect(node.value, s.timeOf('0:10', '1:30'));
    expect(node.increasedValue, s.timeOf('0:15', '1:30'));
    node.owner!.performAction(node.id, SemanticsAction.increase);
    await advance(tester, const Duration(milliseconds: 300));
    expect(fake.positions[0], const Duration(seconds: 15));
    semantics.dispose();
    await shutDown(tester);
  });

  testWidgets('caption zone: nothing in the top 22 % of the frame (paused: only close)', (tester) async {
    for (final (screen, pad) in [
      (const Size(390, 844), const EdgeInsets.only(top: 47, bottom: 34)),
      (const Size(375, 667), const EdgeInsets.only(top: 20)),
      (const Size(320, 568), const EdgeInsets.only(top: 20)),
      (const Size(412, 915), const EdgeInsets.only(top: 32, bottom: 24)),
      (const Size(844, 390), const EdgeInsets.only(left: 47, right: 47, bottom: 21)),
    ]) {
      for (final scale in [1.0, 2.0]) {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        await _open(tester, screen: screen, padding: pad, hintSeen: false);
        final zone = captionZone(videoFrameRect(screen));
        final label = '$screen @${scale}x';

        void check(String state, {required bool paused}) {
          final player = find.byType(PlayerScreen);
          final things = [
            ...find.descendant(of: player, matching: find.byType(Pressable)).hitTestable().evaluate(),
            ...find.descendant(of: player, matching: find.byType(RichText)).evaluate(),
          ];
          for (final e in things) {
            final r = _drawnRect(e);
            if (r.isEmpty || r.width <= 0 || r.height <= 0) continue;
            final w = e.widget;
            final isClose = w is Pressable && w.semanticLabel == s.closePlayer;
            if (paused && isClose) continue;
            final inside = e.findAncestorWidgetOfExactType<VideoCloseButton>() != null;
            if (paused && inside) continue;
            final o = r.intersect(zone);
            expect(
              o.width > 0.5 && o.height > 0.5,
              isFalse,
              reason: '$label $state: ${w.runtimeType} ${w is Pressable ? w.semanticLabel : ''} at $r in $zone',
            );
          }
        }

        // Large text never shrinks the paused controls: every tap area stays
        // at least 48 x 48 dp as drawn (the block scrolls instead).
        void checkTargets(String state) {
          final player = find.byType(PlayerScreen);
          final targets = [
            ...find.descendant(of: player, matching: find.byType(Pressable)).evaluate(),
            ...find.descendant(of: player, matching: find.byType(VideoSeekBar)).evaluate(),
          ];
          expect(targets, isNotEmpty);
          for (final e in targets) {
            final box = e.renderObject! as RenderBox;
            final r = MatrixUtils.transformRect(box.getTransformTo(null), Offset.zero & box.size);
            final w = e.widget;
            expect(
              r.height,
              greaterThanOrEqualTo(47.5),
              reason: '$label $state: ${w is Pressable ? w.semanticLabel : w.runtimeType} drawn at $r',
            );
            if (w is! VideoSeekBar) {
              expect(r.width, greaterThanOrEqualTo(47.5), reason: '$label $state: ${w.runtimeType} drawn at $r');
            }
          }
        }

        check('playing', paused: false);
        expect(find.byType(Pressable).hitTestable(), findsNothing, reason: '$label: no controls while playing');
        // 2x pill (hold) sits in the bottom band too.
        final hold = await tester.startGesture(_center(tester));
        await advance(tester, const Duration(milliseconds: 700));
        check('2x', paused: false);
        await hold.up();
        await advance(tester, const Duration(milliseconds: 300));
        await tester.tapAt(_center(tester));
        await advance(tester, const Duration(milliseconds: 300));
        expect(_seek, findsOneWidget, reason: label);
        check('paused', paused: true);
        checkTargets('paused');
        // Summary expanded (up to 5 lines): still below the zone.
        final more = find.byWidgetPredicate((w) => w is RichText && w.text.toPlainText().endsWith(s.more));
        if (more.evaluate().isNotEmpty) {
          await tester.tap(more.first, warnIfMissed: false);
          await advance(tester, const Duration(milliseconds: 400));
          check('paused, summary expanded', paused: true);
          checkTargets('paused, summary expanded');
        }
        expect(tester.takeException(), isNull, reason: label);
        await shutDown(tester);
      }
    }
    tester.platformDispatcher.clearTextScaleFactorTestValue();
  });

  testWidgets('first-time hint once per install; long press = 2x in the bottom band', (tester) async {
    final prefs = await _open(tester, hintSeen: false);
    expect(find.text(s.videoFirstHint), findsOneWidget);
    expect(prefs.videoHintSeen, isTrue);
    await advance(tester, const Duration(seconds: 2));
    expect(find.text(s.videoFirstHint), findsNothing, reason: 'gone after 3 s');

    final hold = await tester.startGesture(_center(tester));
    await advance(tester, const Duration(milliseconds: 700));
    expect(fake.speeds[0], 2);
    final pill = tester.getRect(find.text(s.fastForward2x));
    expect(pill.top, greaterThan(844 * 0.8), reason: 'bottom band, out of the captions');
    await hold.up();
    await advance(tester, const Duration(milliseconds: 300));
    expect(fake.speeds[0], 1);
    expect(fake.playing, {0}, reason: 'a hold is not a tap');
    await shutDown(tester);
  });

  testWidgets('Clean view hides the line and the reveal; a tap still shows everything', (tester) async {
    await _open(tester);
    await tester.tapAt(_center(tester));
    await advance(tester, const Duration(milliseconds: 300));
    await tester.tap(find.bySemanticsLabel(s.moreOptions));
    await advance(tester, const Duration(milliseconds: 600));
    expect(find.text(s.playbackSpeed), findsOneWidget);
    await tester.tap(find.text('1.5×'));
    await advance(tester, const Duration(milliseconds: 200));
    expect(PlayerSession.speed, 1.5);
    await tester.tap(find.text(s.cleanView));
    await advance(tester, const Duration(milliseconds: 800));
    expect(PlayerSession.cleanView.value, isTrue);
    expect(find.text(s.cleanViewOn), findsOneWidget);
    expect(fake.playing, {0}, reason: 'back to the story');
    expect(fake.speeds[0], 1.5, reason: 'at the chosen speed');
    expect(_hairline, findsNothing);
    expect(_actions, findsNothing);
    await tester.tapAt(_center(tester));
    await advance(tester, const Duration(milliseconds: 300));
    expect(_actions.hitTestable(), findsNWidgets(4), reason: 'Clean view never traps anyone');
    await shutDown(tester);
  });

  testWidgets('end: the pill near the end, the card only after the last frame, Cancel stops autoplay', (tester) async {
    await _open(tester);
    fake.positions[0] = const Duration(seconds: 70);
    await advance(tester, const Duration(seconds: 1));
    expect(find.text(s.nextPartShort(2)), findsNothing, reason: 'before max(85 %, last 12 s)');
    fake.positions[0] = const Duration(seconds: 79);
    await advance(tester, const Duration(seconds: 1));
    expect(find.text(s.nextPartShort(2)), findsOneWidget);
    expect(find.byType(NextUpOverlay), findsNothing, reason: 'nothing covers the ending');

    fake.positions[0] = const Duration(seconds: 90);
    fake.complete(0);
    await advance(tester, const Duration(milliseconds: 600));
    expect(find.byType(NextUpOverlay), findsOneWidget);
    expect(find.text(s.playNow), findsOneWidget);
    expect(find.text(s.lovedItStatus), findsNothing, reason: 'never in the autoplay path');
    await tester.tap(find.text(s.cancel));
    await advance(tester, const Duration(seconds: 6));
    expect(find.byType(NextUpOverlay), findsOneWidget, reason: 'Cancel stopped the countdown');
    expect(find.text(s.lovedItStatus), findsOneWidget);
    expect(find.text(s.backToSeries), findsOneWidget);
    await shutDown(tester);
  });

  testWidgets('end: autoplay plays the next part after 5 s', (tester) async {
    await _open(tester);
    fake.positions[0] = const Duration(seconds: 90);
    fake.complete(0);
    await advance(tester, const Duration(seconds: 3));
    expect(find.byType(NextUpOverlay), findsOneWidget, reason: 'still counting at 3 s');
    await advance(tester, const Duration(seconds: 4));
    expect(find.byType(NextUpOverlay), findsNothing);
    await shutDown(tester);
  });

  group('NextUp countdown', () {
    late Episode finished, next;
    setUpAll(() async {
      final feed = await FileRepo().fetch();
      final parts = feed.episodes.where((e) => e.seriesId == 'mahabharat-untold').toList()
        ..sort((a, b) => a.episodeNumber.compareTo(b.episodeNumber));
      finished = parts[0];
      next = parts[1];
    });

    Future<int Function()> pumpOverlay(WidgetTester tester) async {
      var played = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: KahaniTheme.lightCached,
          home: Material(
            color: Colors.black,
            child: NextUpOverlay(
              finished: finished,
              next: next,
              autoplay: true,
              onPlayNext: () => played++,
              onClose: () {},
              onShare: () {},
            ),
          ),
        ),
      );
      return () => played;
    }

    testWidgets('screen reader: no countdown, a plain Play now', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
        accessibleNavigation: true,
      );
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      final played = await pumpOverlay(tester);
      await tester.pump(const Duration(seconds: 7));
      expect(played(), 0);
      expect(find.text(s.playNow), findsOneWidget);
      expect(find.textContaining('Playing in'), findsNothing);
      expect(find.text(s.lovedItStatus), findsOneWidget, reason: 'no autoplay path');
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('reduce motion: static "Playing in 5 sec … 4 sec" text, then plays', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(reduceMotion: true);
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      final played = await pumpOverlay(tester);
      await tester.pump();
      expect(find.text(s.playingIn(5)), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 1100));
      expect(find.text(s.playingIn(4)), findsOneWidget);
      expect(find.byType(FractionallySizedBox), findsNothing, reason: 'no sweep');
      await tester.pump(const Duration(seconds: 4));
      expect(played(), 1);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('default: a fill sweeps across Play now for 5 s', (tester) async {
      final played = await pumpOverlay(tester);
      await tester.pump(const Duration(milliseconds: 2500));
      final fill = tester.widget<FractionallySizedBox>(find.byType(FractionallySizedBox));
      expect(fill.widthFactor, closeTo(0.5, 0.05));
      expect(played(), 0);
      await tester.pump(const Duration(seconds: 3));
      await tester.pump(KMotion.expand);
      await tester.pump(KMotion.expand);
      expect(played(), 1);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  group('ChromeController', () {
    testWidgets('peek lingers (× the accessibility timeout), pause never hides, sheets restore', (tester) async {
      {
        final c = ChromeController();
        expect(c.showsControls, isFalse);
        c.play();
        expect(c.value, ChromeState.peek);
        await tester.pump(const Duration(milliseconds: 999));
        expect(c.showsControls, isTrue);
        await tester.pump(const Duration(milliseconds: 2));
        expect(c.value, ChromeState.playing);

        A11yTimeouts.debugScale = 3;
        addTearDown(() => A11yTimeouts.debugScale = 1);
        c.play();
        await tester.pump(const Duration(milliseconds: 2500));
        expect(c.value, ChromeState.peek, reason: '3 s with a 3x accessibility timeout');
        c.touch();
        await tester.pump(const Duration(milliseconds: 2500));
        expect(c.value, ChromeState.peek, reason: 'a touch restarts the timer');
        await tester.pump(const Duration(seconds: 1));
        expect(c.value, ChromeState.playing);

        c.pause();
        await tester.pump(const Duration(minutes: 1));
        expect(c.value, ChromeState.paused);
        c.sheetOpened();
        expect(c.value, ChromeState.sheetOpen);
        c.sheetClosed();
        expect(c.value, ChromeState.paused);
        c.scrubStart();
        c.scrubEnd();
        expect(c.value, ChromeState.paused);
        c.hide();
        expect(c.showsControls, isFalse);
        c.dispose();
      }
    });
  });
}
