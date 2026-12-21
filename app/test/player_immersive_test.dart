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
import 'package:video_player/video_player.dart' show VideoPlayerValue;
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

  /// Every seek, per player (previews and releases).
  final seeks = <int, List<Duration>>{};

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
  Future<void> seekTo(int playerId, Duration position) async {
    (seeks[playerId] ??= []).add(position);
    positions[playerId] = position;
  }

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

/// [_open] for 2 s, calling [watch] after every frame.
Future<void> _openWatching(WidgetTester tester, void Function() watch) async {
  tester.view.physicalSize = const Size(390, 844) * 3;
  tester.view.devicePixelRatio = 3;
  tester.view.padding = const FakeViewPadding(top: 47 * 3, bottom: 34 * 3);
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({...returningViewer, 'video_hint_seen_v1': true});
  final prefs = UserPrefs(await SharedPreferences.getInstance());
  await tester.pumpWidget(KahaniApp(prefs: prefs, repository: FileRepo(), platformServices: false));
  await passSplash(tester);
  unawaited(AppNav.openPlayer(tester.element(find.byType(AppShell)), _ep));
  for (var i = 0; i < 80; i++) {
    await tester.pump(const Duration(milliseconds: 25));
    watch();
  }
  expect(find.byType(PlayerScreen), findsOneWidget);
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

  testWidgets('focus loss ("Viewing full screen", the shade) never pauses or flips the bars; 30 s set them once', (
    tester,
  ) async {
    await _open(tester);
    await tester.pump();
    expect(PlayerSystemUi.isImmersive, isTrue);
    final before = List.of(_uiModes);
    expect(before.where((m) => m == 'SystemUiMode.immersiveSticky'), hasLength(1));

    // Android's full-screen confirmation takes the window focus: the app
    // goes `inactive` while the story stays on screen.
    final binding = tester.binding;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await advance(tester, const Duration(milliseconds: 600));
    expect(fake.playing, {0}, reason: 'still playing under the confirmation');
    expect(PlayerSystemUi.isImmersive, isTrue);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);

    // 30 s of playback: progress ticks, a buffering hiccup, the reveal
    // ending, a peek of the controls from a tap while loading — none of it
    // touches the system bars.
    for (var i = 0; i < 60; i++) {
      fake.positions[0] = Duration(milliseconds: 500 * (i + 1));
      if (i == 10) fake.streams[0]!.add(VideoEvent(eventType: VideoEventType.bufferingStart));
      if (i == 12) fake.streams[0]!.add(VideoEvent(eventType: VideoEventType.bufferingEnd));
      await advance(tester, const Duration(milliseconds: 500));
    }
    expect(_uiModes, before, reason: 'no system UI call at all while playing');
    expect(fake.created, 1, reason: 'playing fine: no retry');
    expect(fake.playing, {0});

    // A real trip to the background pauses and brings the bars back.
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await advance(tester, const Duration(milliseconds: 200));
    expect(fake.playing, isEmpty);
    expect(PlayerSystemUi.isImmersive, isFalse);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await advance(tester, const Duration(milliseconds: 200));
    expect(fake.playing, {0}, reason: 'plays again when the app is back');
    expect(PlayerSystemUi.isImmersive, isTrue);
    await shutDown(tester);
  });

  testWidgets('loading: a centred ring (Loading) after 280 ms, never in the caption zone; gone with the picture', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    fake.holdInit = true;
    await _open(tester);
    final ring = find.byType(CircularProgressIndicator);
    expect(ring, findsOneWidget, reason: 'still initialising after 2 s');
    expect(find.bySemanticsLabel(s.videoLoading), findsOneWidget, reason: 'screen readers hear "Loading"');
    expect(tester.widget<CircularProgressIndicator>(ring).value, isNull, reason: 'spinning');
    final zone = captionZone(videoFrameRect(const Size(390, 844)));
    final r = tester.getRect(ring);
    expect(r.top, greaterThan(zone.bottom));
    expect(r.center.dx, closeTo(195, 1));
    expect(r.center.dy, closeTo(422, 1));
    expect(r.width, inInclusiveRange(36, 40));
    expect(
      find.byWidgetPredicate((w) => w is EmberProgress && w.buffering),
      findsOneWidget,
      reason: 'the hairline sweeps too',
    );
    // A tap while loading never pauses; the ring takes no touch.
    expect(find.byType(VideoLoadingRing).hitTestable(), findsNothing);

    fake.releaseInit();
    await advance(tester, const Duration(milliseconds: 100));
    expect(ring, findsOneWidget, reason: 'ready, picture not drawn yet');
    fake.positions[0] = const Duration(milliseconds: 400);
    await advance(tester, const Duration(milliseconds: 600));
    expect(ring, findsNothing);
    expect(find.bySemanticsLabel(s.videoLoading), findsNothing);
    expect(find.byWidgetPredicate((w) => w is EmberProgress && w.buffering), findsNothing);

    // A stall mid-story: nothing for a hiccup, the ring past 400 ms.
    fake.streams[0]!.add(VideoEvent(eventType: VideoEventType.bufferingStart));
    await advance(tester, const Duration(milliseconds: 300));
    expect(ring, findsNothing);
    await advance(tester, const Duration(milliseconds: 200));
    expect(ring, findsOneWidget);
    fake.streams[0]!.add(VideoEvent(eventType: VideoEventType.bufferingEnd));
    await advance(tester, const Duration(milliseconds: 100));
    expect(ring, findsNothing);
    semantics.dispose();
    await shutDown(tester);
  });

  testWidgets('loading: a shorter wait cuts the running delay (no picture yet → buffering)', (tester) async {
    Widget ring(Duration delay) => MaterialApp(
      home: Center(child: VideoLoadingRing(loading: true, delay: delay)),
    );
    final spinner = find.byType(CircularProgressIndicator);
    await tester.pumpWidget(ring(videoFrameWaitDelay));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpWidget(ring(videoLoaderDelay));
    await tester.pump(const Duration(milliseconds: 250));
    expect(spinner, findsNothing, reason: 'not before the new delay');
    await tester.pump(const Duration(milliseconds: 50));
    expect(spinner, findsOneWidget, reason: 'by 280 ms, not after the old 1.2 s');
    await tester.pumpWidget(const MaterialApp(home: Center(child: VideoLoadingRing(loading: false))));
    expect(spinner, findsNothing);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('loading: a fast start shows no ring at all', (tester) async {
    fake.positions[0] = const Duration(milliseconds: 300);
    var seen = false;
    await _openWatching(tester, () => seen = seen || find.byType(CircularProgressIndicator).evaluate().isNotEmpty);
    expect(fake.playing, {0});
    expect(seen, isFalse);
    await shutDown(tester);
  });

  testWidgets('loading: reduce motion shows a still ring', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(reduceMotion: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    fake.holdInit = true;
    await _open(tester);
    final ring = tester.widget<CircularProgressIndicator>(find.byType(CircularProgressIndicator));
    expect(ring.value, isNotNull, reason: 'no spinning with reduce motion');
    await shutDown(tester);
  });

  testWidgets('ready but no progress in 12 s: one fresh retry, then "Couldn\'t play" + Retry; a tap retries', (
    tester,
  ) async {
    // Ready and "playing", but the position never moves (a decoder that
    // never starts, a token the CDN refuses without an error).
    await _open(tester);
    expect(fake.created, 1);
    expect(fake.playing, {0});
    await advance(tester, const Duration(seconds: 9));
    expect(fake.created, 1, reason: 'a slow start gets its 12 s');
    await advance(tester, const Duration(seconds: 1, milliseconds: 200));
    expect(fake.created, 2, reason: 'retried once with a fresh start');
    expect(find.text(s.videoError), findsNothing);
    await advance(tester, const Duration(seconds: 2));
    expect(fake.playing, {1}, reason: 'the stuck player is gone');
    expect(find.byType(CircularProgressIndicator), findsOneWidget, reason: 'still no picture');
    await advance(tester, const Duration(seconds: 10));
    expect(find.text(s.videoError), findsOneWidget);
    expect(find.text(s.retry), findsOneWidget);
    expect(find.text(s.videoErrorTapRetry), findsNothing, reason: 'the card has its own Retry button');
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(PlayerSystemUi.isImmersive, isFalse, reason: 'the close button is back with the bars');
    expect(fake.created, 2, reason: 'no endless retries');

    // A tap anywhere on the video retries too.
    fake.positions[2] = const Duration(milliseconds: 300);
    await tester.tapAt(const Offset(195, 720));
    await advance(tester, const Duration(seconds: 1));
    expect(fake.created, 3);
    expect(find.text(s.videoError), findsNothing);
    expect(fake.playing, {2});
    await shutDown(tester);
  });

  testWidgets('a player ready late gets its own 12 s (no retry right after it starts)', (tester) async {
    // Slow phone network: ready 21 s in, first frame 2.5 s later. The watch
    // used to count from the page's start and threw it away ~1.5 s after
    // it became ready.
    fake.holdInit = true;
    await _open(tester);
    await advance(tester, const Duration(seconds: 21));
    expect(fake.created, 1);
    fake.releaseInit();
    await advance(tester, const Duration(milliseconds: 2500));
    fake.positions[0] = const Duration(milliseconds: 300);
    await advance(tester, const Duration(seconds: 1));
    expect(fake.created, 1, reason: 'no new player');
    await advance(tester, const Duration(seconds: 15));
    expect(fake.created, 1);
    expect(fake.playing, {0});
    expect(find.text(s.videoError), findsNothing);
    await shutDown(tester);
  });

  testWidgets('a slow load or a growing download is never thrown away', (tester) async {
    // Still loading after 30 s (weak network): left to the pool's own
    // load timeout, no retry from the page.
    fake.holdInit = true;
    await _open(tester);
    await advance(tester, const Duration(seconds: 30));
    expect(fake.created, 1, reason: 'the load keeps what it fetched');
    expect(find.text(s.videoError), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    fake.releaseInit();
    await advance(tester, const Duration(milliseconds: 100));

    // Ready, then buffering while the download keeps growing: still waits.
    fake.streams[0]!.add(VideoEvent(eventType: VideoEventType.bufferingStart));
    for (var i = 1; i <= 30; i++) {
      fake.streams[0]!.add(
        VideoEvent(
          eventType: VideoEventType.bufferingUpdate,
          buffered: [DurationRange(Duration.zero, Duration(milliseconds: 200 * i))],
        ),
      );
      await advance(tester, const Duration(seconds: 1));
    }
    expect(fake.created, 1, reason: 'slow but moving');
    // The download stops growing: stuck, so the retry comes.
    await advance(tester, const Duration(seconds: 24));
    expect(fake.created, 2);
    await shutDown(tester);
  });

  testWidgets('a player error retries on its own with a fresh start before the error shows', (tester) async {
    await _open(tester);
    fake.streams[0]!.addError(PlatformException(code: 'VideoError', message: 'Source error'));
    await advance(tester, const Duration(milliseconds: 1500));
    expect(fake.created, 2, reason: 'retried after 1 s');
    expect(find.text(s.videoError), findsNothing);
    expect(fake.playing, contains(1), reason: 'the new player plays');
    await shutDown(tester);
  });

  // ---------------------------------------------------------------- scrub line

  group('scrub line (playing)', () {
    Finder strip() => find.byType(VideoScrubLine);
    Finder thumb() => find.descendant(of: strip(), matching: find.byKey(const ValueKey('scrub-thumb')));
    Finder bubble() => find.descendant(of: strip(), matching: find.byKey(const ValueKey('scrub-bubble')));

    /// x on screen for [f] of the line (16 dp gutters).
    double xAt(WidgetTester tester, double f) {
      final r = tester.getRect(strip());
      return r.left + 16 + (r.width - 32) * f;
    }

    testWidgets('a drag while playing seeks and keeps playing; the screen stays clear', (tester) async {
      await _open(tester);
      final r = tester.getRect(strip());
      expect(r.height, videoScrubStripHeight);
      expect(tester.getRect(_hairline).height, 2);
      expect(tester.getSize(thumb()), Size.zero, reason: 'no thumb while playing');

      final g = await tester.startGesture(Offset(xAt(tester, 0.1), r.center.dy));
      await g.moveBy(const Offset(24, 0));
      await tester.pump();
      for (var i = 0; i < 6; i++) {
        await g.moveTo(Offset(xAt(tester, 0.1 + 0.4 * (i + 1) / 6), r.center.dy));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await tester.pump(const Duration(milliseconds: 300));
      // Dragging: 4 dp line, 14 dp thumb, "0:45 / 1:30" above it, nothing else.
      expect(tester.getSize(thumb()), const Size(14, 14));
      expect(tester.getRect(_hairline).height, 4);
      expect(find.text('0:45 / 1:30'), findsOneWidget);
      final zone = captionZone(videoFrameRect(const Size(390, 844)));
      expect(tester.getRect(bubble()).top, greaterThan(zone.bottom), reason: 'never in the caption zone');
      expect(tester.getRect(bubble()).bottom, lessThanOrEqualTo(tester.getRect(thumb()).top));
      expect(_actions, findsNothing, reason: 'the controls stay hidden');
      expect(_seek, findsNothing);
      expect(fake.playing, isEmpty, reason: 'paused while the finger moves');
      expect(PlayerSystemUi.isImmersive, isTrue);

      await g.up();
      await advance(tester, const Duration(milliseconds: 300));
      expect(fake.positions[0], const Duration(seconds: 45));
      expect(fake.playing, {0}, reason: 'plays on from there');
      expect(_actions, findsNothing);
      expect(bubble(), findsNothing);
      expect(tester.getSize(thumb()), Size.zero);
      await shutDown(tester);
    });

    testWidgets('a tap on the line seeks there; a vertical swipe from it still turns the page', (tester) async {
      await _open(tester);
      final r = tester.getRect(strip());
      await tester.tapAt(Offset(xAt(tester, 0.25), r.center.dy));
      await advance(tester, const Duration(milliseconds: 300));
      expect(fake.positions[0], const Duration(milliseconds: 22500));
      expect(fake.playing, {0}, reason: 'a tap on the line never pauses');
      expect(_actions, findsNothing);

      await tester.timedDragFrom(
        Offset(xAt(tester, 0.5), r.center.dy),
        const Offset(0, -420),
        const Duration(milliseconds: 200),
      );
      await advance(tester, const Duration(seconds: 2));
      expect(fake.positions[0], const Duration(milliseconds: 22500), reason: 'no seek from a page swipe');
      expect(fake.playing, isNot(contains(0)));
      expect(fake.playing, hasLength(1), reason: 'the next part plays');
      expect(find.textContaining('Part 2 of '), findsOneWidget);
      await shutDown(tester);
    });

    testWidgets('a tap within the buffer seeks once (no preview seek before it)', (tester) async {
      await _open(tester);
      fake.streams[0]!.add(
        VideoEvent(
          eventType: VideoEventType.bufferingUpdate,
          buffered: [DurationRange(Duration.zero, const Duration(seconds: 90))],
        ),
      );
      await tester.pump();
      fake.seeks.clear();
      final r = tester.getRect(strip());
      await tester.tapAt(Offset(xAt(tester, 0.5), r.center.dy));
      await advance(tester, const Duration(milliseconds: 400));
      expect(fake.seeks[0], [const Duration(seconds: 45)]);
      await shutDown(tester);
    });

    testWidgets('kept clear of the system gesture area (a home swipe never seeks)', (tester) async {
      tester.view.systemGestureInsets = const FakeViewPadding(bottom: 48 * 3);
      await _open(tester, padding: const EdgeInsets.only(top: 24, bottom: 20));
      final r = tester.getRect(strip());
      expect(r.bottom, 844 - 48, reason: 'above the gesture area, not just the 20 dp safe area');
      // A horizontal swipe along the gesture area: no seek, still playing.
      await tester.timedDragFrom(const Offset(60, 844 - 12), const Offset(240, 0), const Duration(milliseconds: 200));
      await advance(tester, const Duration(milliseconds: 300));
      expect(fake.positions[0] ?? Duration.zero, lessThan(const Duration(seconds: 1)));
      expect(fake.playing, {0});
      await shutDown(tester);
    });

    testWidgets('a scrub to the very end never ends the part; preview frames while the drag is within the buffer', (
      tester,
    ) async {
      final prefs = await _open(tester);
      fake.streams[0]!.add(
        VideoEvent(
          eventType: VideoEventType.bufferingUpdate,
          buffered: [DurationRange(Duration.zero, const Duration(seconds: 90))],
        ),
      );
      await tester.pump();
      final r = tester.getRect(strip());
      final g = await tester.startGesture(Offset(xAt(tester, 0.2), r.center.dy));
      await g.moveTo(Offset(xAt(tester, 0.2) + 30, r.center.dy));
      await tester.pump();
      await g.moveTo(Offset(xAt(tester, 0.5), r.center.dy));
      await tester.pump(const Duration(milliseconds: 250));
      expect(fake.positions[0], const Duration(seconds: 45), reason: 'a live frame within the buffer');
      await g.moveTo(Offset(r.right - 2, r.center.dy));
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('1:30 / 1:30'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.byType(NextUpOverlay), findsNothing, reason: 'held at the end: no end card');
      await g.up();
      await advance(tester, const Duration(milliseconds: 400));
      expect(fake.positions[0], const Duration(milliseconds: 89500), reason: 'never the last half second');
      expect(fake.playing, {0});
      expect(find.byType(NextUpOverlay), findsNothing);
      expect(prefs.isCompleted(_ep), isFalse, reason: 'no completion from a scrub');
      await shutDown(tester);
    });

    testWidgets('the next pill follows a scrub back; it never sits on the line', (tester) async {
      await _open(tester);
      fake.positions[0] = const Duration(seconds: 79);
      await advance(tester, const Duration(seconds: 1));
      final pill = find.text(s.nextPartShort(2));
      expect(pill, findsOneWidget);
      final r = tester.getRect(strip());
      final pillTap = tester.getRect(find.byType(VideoNextPill));
      expect(pillTap.bottom, lessThanOrEqualTo(r.top), reason: 'the pill never takes a scrub');
      await tester.tapAt(Offset(xAt(tester, 0.2), r.center.dy));
      await advance(tester, const Duration(milliseconds: 600));
      expect(fake.positions[0], const Duration(seconds: 18));
      expect(pill, findsNothing, reason: 'back before max(85 %, last 12 s)');
      await shutDown(tester);
    });

    testWidgets('paused: the seek bar scrubs the same way and the story stays paused', (tester) async {
      await _open(tester);
      await tester.tapAt(_center(tester));
      await advance(tester, const Duration(milliseconds: 300));
      expect(fake.playing, isEmpty);
      expect(strip(), findsNothing, reason: 'the seek bar takes over');
      final bar = find.descendant(of: _seek, matching: find.byType(GestureDetector)).first;
      final b = tester.getRect(bar);
      final g = await tester.startGesture(b.centerLeft + const Offset(10, 0));
      await g.moveBy(const Offset(30, 0));
      await tester.pump();
      await g.moveTo(b.center);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('0:45 / 1:30'), findsOneWidget);
      expect(
        tester.getSize(find.descendant(of: _seek, matching: find.byKey(const ValueKey('scrub-thumb')))),
        const Size(14, 14),
      );
      await g.up();
      await advance(tester, const Duration(milliseconds: 400));
      expect(fake.positions[0], const Duration(seconds: 45));
      expect(fake.playing, isEmpty, reason: 'it was paused: it stays paused');
      expect(_actions.hitTestable(), findsNWidgets(4), reason: 'the paused controls stay');

      // To the very end: the bar shows where the seek landed (1:29.5), not
      // the finger's 1:30.
      final g2 = await tester.startGesture(b.center);
      await g2.moveBy(const Offset(30, 0));
      await tester.pump();
      await g2.moveTo(b.centerRight + const Offset(20, 0));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('1:30 / 1:30'), findsOneWidget);
      await g2.up();
      await advance(tester, const Duration(milliseconds: 400));
      expect(fake.positions[0], const Duration(milliseconds: 89500));
      final progress = tester.widget<VideoSeekBar>(find.byType(VideoSeekBar)).progress;
      expect(progress.fraction.value, closeTo(89.5 / 90, 0.0001));
      expect(progress.second.value, 89);
      await shutDown(tester);
    });

    testWidgets('reduce motion: the thumb is there at once (no grow)', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(reduceMotion: true);
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      await _open(tester);
      final r = tester.getRect(strip());
      final g = await tester.startGesture(Offset(xAt(tester, 0.3), r.center.dy));
      await g.moveBy(const Offset(30, 0));
      await tester.pump();
      await tester.pump();
      expect(tester.getSize(thumb()), const Size(14, 14));
      expect(tester.getRect(_hairline).height, 4);
      await g.up();
      await advance(tester, const Duration(milliseconds: 400));
      await shutDown(tester);
    });

    testWidgets('screen reader: no line to scrub, the pinned slider instead', (tester) async {
      final semantics = tester.ensureSemantics();
      tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
        accessibleNavigation: true,
      );
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      await _open(tester);
      expect(strip(), findsNothing);
      expect(_seek.hitTestable(), findsOneWidget);
      semantics.dispose();
      await shutDown(tester);
    });
  });

  test('watch clock: a seek or a resume jump is not watching', () {
    final w = VideoWatchClock();
    VideoPlayerValue at(int ms, {bool playing = true}) => VideoPlayerValue(
      duration: const Duration(seconds: 90),
      position: Duration(milliseconds: ms),
      isInitialized: true,
      isPlaying: playing,
    );
    w.update(at(30000)); // resumed at 0:30
    w.update(at(30500));
    w.update(at(31000));
    expect(w.watched, const Duration(seconds: 1));
    w.update(at(60000)); // scrubbed forward
    w.update(at(60400));
    expect(w.watched, const Duration(milliseconds: 1400));
    w.update(at(70000, playing: false)); // paused preview
    w.update(at(70300));
    expect(w.watched, const Duration(milliseconds: 1700));
    expect(videoScrubTarget(const Duration(seconds: 90), 1), const Duration(milliseconds: 89500));
    expect(videoScrubTarget(const Duration(seconds: 90), 0.5), const Duration(seconds: 45));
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
