// The Stories tab, "immersive by default": playing = only the video, the
// 2 dp progress line (drag or tap to scrub) and the slim story bar (series name + "Continue ·
// Part 2 ▶", in with the first frame); a tap pauses at once and shows the
// compact actions, title / caption and a seek bar above the story bar;
// play clears after 1 s; screen readers keep the controls; reduce motion
// cuts; nothing sits in the caption zone (top 22 % of the frame); Clean
// view hides the bar until 85 %, when the Continue pill alone comes back.
import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:kahani/app/shell.dart';
import 'package:kahani/design/widgets/widgets.dart';
import 'package:kahani/l10n/strings.dart';
import 'package:kahani/main.dart';
import 'package:kahani/screens/player/video_chrome.dart';
import 'package:kahani/screens/shorts/shorts_screen.dart';
import 'package:kahani/services/playback_diagnostics.dart';
import 'package:kahani/state/catalog.dart';
import 'package:kahani/state/user_prefs.dart';
import 'package:material_ui/material_ui.dart' hide Thumb;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart' show VideoPlayer;
// ignore: depend_on_referenced_packages
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'test_app.dart';

const s = S.en;

/// The newest story's Part 1 (the first reel of the demo feed).
const _reel = 'top-5-today-01';

/// video_player with no native side: 9:16, 90 s videos.
class _FakeVideo extends VideoPlayerPlatform {
  int _next = 0;
  final streams = <int, StreamController<VideoEvent>>{};
  final positions = <int, Duration>{};
  final playing = <int>{};
  final speeds = <int, double>{};

  int get created => _next;

  /// Slow network: players stay loading until [holdInit] is cleared (held
  /// ones initialise only when the test calls [ready]).
  bool holdInit = false;

  /// The size the players report when ready (9:16 by default).
  Size videoSize = const Size(1080, 1920);

  /// The next [failNext] players fail before they are ready, with
  /// [failMessage] (ExoPlayer's text, as the Android plugin sends it).
  int failNext = 0;
  String failMessage =
      'Video player had error androidx.media3.exoplayer.ExoPlaybackException: Source error '
      '(ERROR_CODE_IO_NETWORK_CONNECTION_FAILED)';

  /// A held player gets ready now.
  void ready(int id) => streams[id]!.add(
    VideoEvent(eventType: VideoEventType.initialized, duration: const Duration(seconds: 90), size: videoSize),
  );

  /// A player error (before or after it was ready).
  void fail(int id, String message) => streams[id]!.addError(PlatformException(code: 'VideoError', message: message));

  /// The platform stopped / started playing on its own (audio focus,
  /// buffering): Android's isPlaying update.
  void platformPlaying(int id, bool on) =>
      streams[id]!.add(VideoEvent(eventType: VideoEventType.isPlayingStateUpdate, isPlaying: on));

  @override
  Future<void> init() async {}
  @override
  Future<int?> create(DataSource dataSource) async => _open();
  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async => _open();

  int _open() {
    final id = _next++;
    late final StreamController<VideoEvent> c;
    final hold = holdInit;
    final failing = failNext > 0;
    if (failing) failNext--;
    c = StreamController<VideoEvent>(
      onListen: () {
        if (failing) {
          c.addError(PlatformException(code: 'VideoError', message: failMessage));
          return;
        }
        if (hold) return;
        c.add(
          VideoEvent(eventType: VideoEventType.initialized, duration: const Duration(seconds: 90), size: videoSize),
        );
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

/// Boots the app and leaves it on [AppTab.shorts], the first reel playing.
Future<UserPrefs> _open(
  WidgetTester tester, {
  Size screen = const Size(390, 844),
  EdgeInsets padding = const EdgeInsets.only(top: 47, bottom: 34),
  bool hintSeen = true,
}) async {
  tester.view.physicalSize = screen * 3;
  tester.view.devicePixelRatio = 3;
  tester.view.padding = FakeViewPadding(
    left: padding.left * 3,
    top: padding.top * 3,
    right: padding.right * 3,
    bottom: padding.bottom * 3,
  );
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({...returningViewer, if (hintSeen) 'video_hint_seen_v1': true});
  final prefs = UserPrefs(await SharedPreferences.getInstance());
  await tester.pumpWidget(KahaniApp(prefs: prefs, repository: FileRepo(), platformServices: false));
  await passSplash(tester);
  tester.element(find.byType(AppShell)).read<ShellController>().tab = AppTab.shorts;
  await advance(tester, const Duration(seconds: 2));
  return prefs;
}

Finder get _page => find.byType(ShortsScreen);
Finder get _actions => find.descendant(of: _page, matching: find.byType(VideoActionButton));
Finder get _seek => find.descendant(of: _page, matching: find.byType(VideoSeekBar));
Finder get _bar => find.byKey(const ValueKey('story-bar-series'));
Finder get _pill => find.byKey(const ValueKey('story-bar-continue'));
Finder _action(String label) =>
    find.byWidgetPredicate((w) => w is VideoActionButton && w.semanticLabel == label).hitTestable();

/// The playing scrub line of the first reel (the seek bar has its own).
Finder get _line => find.descendant(of: find.byKey(const ValueKey('clip-0')), matching: find.byType(VideoScrubLine));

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

Rect _pageRect(WidgetTester tester) => tester.getRect(_page);

/// Middle of the Stories page: a tap there pauses / plays.
Offset _middle(WidgetTester tester) => _pageRect(tester).center;

/// Opacity [pill] is drawn at (its story bar fade).
double _opacity(WidgetTester tester, Finder pill) =>
    tester.widget<FadeTransition>(find.ancestor(of: pill, matching: find.byType(FadeTransition)).first).opacity.value;

/// The Continue pill on feed page [i].
Finder _pillOn(int i) => find.descendant(of: find.byKey(ValueKey('clip-$i')), matching: _pill);

/// Swipes to the next reel (not loaded ahead: it starts on its poster)
/// and pumps frame by frame until its story bar shows.
Future<void> _swipeUntilBar(WidgetTester tester) async {
  await tester.fling(find.byType(PageView), const Offset(0, -500), 2000);
  var frames = 0;
  while (_pillOn(1).evaluate().isEmpty && frames++ < 300) {
    await tester.pump(const Duration(milliseconds: 16));
  }
  expect(_pillOn(1), findsOneWidget, reason: 'in with the first frame');
}

void main() {
  late _FakeVideo fake;
  setUp(() {
    fake = _FakeVideo();
    VideoPlayerPlatform.instance = fake;
    PlayerSession.debugReset();
  });

  testWidgets('playing = clean: only the video, the story bar and the progress line', (tester) async {
    final semantics = tester.ensureSemantics();
    await _open(tester);
    expect(fake.playing, {0});
    final page = _pageRect(tester);

    // No "Stories" header or search over the video (the tab bar says it).
    expect(find.text(s.storiesTitle), findsOneWidget);
    expect(find.byIcon(Icons.search_rounded), findsNothing);
    // No button column, no uppercase series line, no caption, no seek.
    expect(_actions, findsNothing);
    expect(_seek, findsNothing);
    expect(find.byType(VideoPlayGlyph), findsNothing);
    expect(find.bySemanticsLabel(s.share), findsNothing, reason: 'hidden = out of the semantics tree');
    expect(find.bySemanticsLabel(s.storyVideo), findsOneWidget);
    final catalog = tester.element(_page).read<Catalog>();
    final reel = catalog.episodeById(_reel)!;
    expect(find.text(reel.titleFor('en')), findsNothing);

    // The story bar: series name + Continue, 48 dp, 16 dp from the sides,
    // 8 dp above the tab bar. Only these two are tappable.
    final tappable = find.descendant(of: _page, matching: find.byType(Pressable)).hitTestable();
    expect(tappable, findsNWidgets(2));
    expect(find.descendant(of: _bar, matching: find.text(catalog.seriesById(reel.seriesId)!.titleFor('en'))), findsOne);
    final bar = tester.getRect(_bar);
    final pill = tester.getRect(_pill);
    expect(bar.height, 48);
    expect(pill.height, 48, reason: '48 dp tap area');
    expect(bar.left - page.left, 16);
    expect(page.right - pill.right, 16);
    expect(page.bottom - bar.bottom, 8);
    expect(pill.top, bar.top);
    // The 2 dp progress line: its 32 dp scrub strip sits right on the story
    // bar (never next to the tab bar), the line 16 dp from the sides.
    expect(_line, findsOneWidget);
    final strip = tester.getRect(_line);
    expect(strip.height, videoScrubStripHeight);
    expect(strip.bottom, bar.top);
    final hair = tester.getRect(find.descendant(of: _line, matching: find.byType(VideoHairline)));
    expect(hair.height, 2);
    expect(hair.left - page.left, 16);
    expect(page.right - hair.right, 16);
    expect(hair.center.dy, closeTo(strip.center.dy, 0.5));
    expect(PlayerSystemUi.isImmersive, isFalse, reason: 'the tab bar stays: no immersive mode on Stories');

    semantics.dispose();
    await shutDown(tester);
  });

  testWidgets('the story bar fades in with the first frame (200 ms, no delay, no slide)', (tester) async {
    await _open(tester);
    await _swipeUntilBar(tester);
    expect(fake.playing, {1});
    expect(_opacity(tester, _pillOn(1)), lessThan(1), reason: 'a fade, not a cut');
    final at = tester.getRect(_pillOn(1));
    await tester.pump(const Duration(milliseconds: 220));
    expect(_opacity(tester, _pillOn(1)), 1);
    expect(tester.getRect(_pillOn(1)), at, reason: 'no slide');
    expect(_pillOn(1).hitTestable(), findsOneWidget);
    await shutDown(tester);
  });

  testWidgets('reduce motion: the story bar and the controls cut in and out', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(reduceMotion: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await _open(tester);
    await _swipeUntilBar(tester);
    expect(_opacity(tester, _pillOn(1)), 1, reason: 'appears at once');
    expect(_pillOn(1).hitTestable(), findsOneWidget);
    await advance(tester, const Duration(seconds: 1));

    await tester.tapAt(_middle(tester));
    await tester.pump();
    final fade = tester.widget<FadeTransition>(
      find.ancestor(of: _actions.first, matching: find.byType(FadeTransition)).first,
    );
    expect(fade.opacity.value, 1, reason: 'controls appear at once');
    await tester.tapAt(_middle(tester));
    await tester.pump(const Duration(milliseconds: 1000));
    await tester.pump();
    expect(_actions, findsNothing, reason: 'gone at once after the 1 s wait');
    await shutDown(tester);
  });

  testWidgets('one tap pauses in the same frame and shows everything; play clears after 1 s + fade', (tester) async {
    await _open(tester);
    await tester.tapAt(_middle(tester));
    await tester.pump();
    expect(fake.playing, isEmpty, reason: 'no 300 ms double-tap wait');
    expect(_actions.hitTestable(), findsNWidgets(4), reason: 'Like, Save, Share, ⋯');
    expect(_seek.hitTestable(), findsOneWidget, reason: 'Stories gains seeking');
    expect(find.byType(VideoPlayGlyph), findsOneWidget);
    final reel = tester.element(_page).read<Catalog>().episodeById(_reel)!;
    expect(find.text(reel.titleFor('en')).hitTestable(), findsOneWidget);
    expect(_bar.hitTestable(), findsOneWidget, reason: 'the story bar stays');

    // Compact column (48 dp tap areas, 8 dp apart), above the seek bar,
    // which sits just above the story bar.
    final like = tester.getRect(_actions.first);
    expect(like.size, const Size(48, 48));
    final column = tester.getRect(find.byType(VideoActionColumn));
    expect(column.height, 4 * 48 + 3 * 8);
    final seek = tester.getRect(_seek);
    expect(column.bottom, lessThanOrEqualTo(seek.top + 0.5));
    expect(seek.bottom, lessThanOrEqualTo(tester.getRect(_bar).top));
    expect(tester.getRect(_bar).top - seek.bottom, lessThan(12), reason: 'just above the story bar');

    // Paused never auto-hides.
    await advance(tester, const Duration(seconds: 5));
    expect(_actions.hitTestable(), findsNWidgets(4));

    // Play: controls stay 1.0 s, then fade out over 200 ms.
    await tester.tapAt(_middle(tester));
    await tester.pump();
    expect(fake.playing, {0});
    await advance(tester, const Duration(milliseconds: 900));
    expect(_actions, findsNWidgets(4), reason: 'still showing the resume');
    await advance(tester, const Duration(milliseconds: 400));
    expect(_actions, findsNothing);
    expect(_seek, findsNothing);
    expect(_pill.hitTestable(), findsOneWidget);
    await shutDown(tester);
  });

  testWidgets('double tap likes, keeps playing and keeps the screen clear', (tester) async {
    final prefs = await _open(tester);
    expect(prefs.isLiked(_reel), isFalse);
    final at = _middle(tester);
    await tester.tapAt(at);
    await tester.pump(const Duration(milliseconds: 120));
    await tester.tapAt(at + const Offset(10, 10));
    await tester.pump();
    expect(prefs.isLiked(_reel), isTrue);
    expect(fake.playing, {0}, reason: 'the first tap’s pause is undone');
    await advance(tester, const Duration(milliseconds: 400));
    expect(_actions, findsNothing);
    expect(_pill.hitTestable(), findsOneWidget);
    await shutDown(tester);
  });

  testWidgets('screen reader: controls stay on while playing', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
      accessibleNavigation: true,
    );
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final semantics = tester.ensureSemantics();
    await _open(tester, hintSeen: false);
    expect(fake.playing, {0});
    await advance(tester, const Duration(seconds: 5));
    expect(_actions.hitTestable(), findsNWidgets(4));
    expect(_seek.hitTestable(), findsOneWidget);
    expect(_pill.hitTestable(), findsOneWidget);
    expect(find.text(s.videoFirstHint), findsNothing, reason: 'no timed hint for screen readers');
    expect(find.bySemanticsLabel(s.continueStoryPart(2)), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('^${s.like}, ')), findsOneWidget, reason: '"Like, 1.2K"');
    semantics.dispose();
    await shutDown(tester);
  });

  testWidgets('seek bar: a slider for screen readers, 5 s per step', (tester) async {
    final semantics = tester.ensureSemantics();
    await _open(tester);
    fake.positions[0] = const Duration(seconds: 10);
    await advance(tester, const Duration(seconds: 1));
    await tester.tapAt(_middle(tester));
    await advance(tester, const Duration(milliseconds: 300));
    final node = tester.getSemantics(_seek);
    expect(node.label, s.playbackPosition);
    expect(node.value, s.timeOf('0:10', '1:30'));
    node.owner!.performAction(node.id, SemanticsAction.increase);
    await advance(tester, const Duration(milliseconds: 300));
    expect(fake.positions[0], const Duration(seconds: 15));
    semantics.dispose();
    await shutDown(tester);
  });

  testWidgets('long press = 2× while held, in the band above the story bar', (tester) async {
    await _open(tester);
    final hold = await tester.startGesture(_middle(tester));
    await advance(tester, const Duration(milliseconds: 700));
    expect(fake.speeds[0], 2);
    final pill = tester.getRect(find.text(s.fastForward2x));
    expect(pill.bottom, lessThanOrEqualTo(tester.getRect(_bar).top));
    expect(pill.top, greaterThan(_pageRect(tester).height * 0.7), reason: 'out of the captions');
    expect(_actions, findsNothing);
    await hold.up();
    await advance(tester, const Duration(milliseconds: 300));
    expect(fake.speeds[0], 1);
    expect(fake.playing, {0}, reason: 'a hold is not a tap');
    expect(find.text(s.fastForward2x), findsNothing);
    await shutDown(tester);
  });

  testWidgets('first-time hint once per install, above the story bar', (tester) async {
    final prefs = await _open(tester, hintSeen: false);
    expect(find.text(s.videoFirstHint), findsOneWidget);
    expect(prefs.videoHintSeen, isTrue);
    expect(tester.getRect(find.text(s.videoFirstHint)).bottom, lessThan(tester.getRect(_bar).top));
    await advance(tester, const Duration(seconds: 2));
    expect(find.text(s.videoFirstHint), findsNothing, reason: 'gone after 3 s');
    await shutDown(tester);
  });

  testWidgets('Clean view hides the story bar; at 85 % the Continue pill alone comes back', (tester) async {
    await _open(tester);
    await tester.tapAt(_middle(tester));
    await advance(tester, const Duration(milliseconds: 300));
    await tester.tap(_action(s.moreOptions));
    await advance(tester, const Duration(milliseconds: 600));
    expect(find.text(s.playbackSpeed), findsOneWidget);
    await tester.tap(find.text('1.5×'));
    await advance(tester, const Duration(milliseconds: 200));
    await tester.tap(find.text(s.cleanView));
    await advance(tester, const Duration(milliseconds: 800));
    expect(PlayerSession.cleanView.value, isFalse, reason: 'this reel only, not the player session');
    expect(find.text(s.cleanViewOn), findsOneWidget);
    expect(fake.playing, {0}, reason: 'back to the story');
    expect(fake.speeds[0], 1.5, reason: 'at the chosen speed');
    expect(_actions, findsNothing);
    expect(_bar, findsNothing, reason: 'Clean view hides the story bar');
    expect(_pill, findsNothing);
    expect(_line, findsNothing, reason: 'only the video');

    fake.positions[0] = const Duration(seconds: 70); // 78 %
    await advance(tester, const Duration(seconds: 1));
    expect(_pill, findsNothing);
    fake.positions[0] = const Duration(seconds: 77); // 85.5 %
    await advance(tester, const Duration(seconds: 1));
    expect(_pill.hitTestable(), findsOneWidget, reason: 'the Continue pill alone fades back');
    expect(_bar, findsNothing, reason: 'the rest of the bar stays hidden');

    // Clean view never traps anyone: a tap shows everything.
    await tester.tapAt(_middle(tester));
    await advance(tester, const Duration(milliseconds: 300));
    expect(_actions.hitTestable(), findsNWidgets(4));
    expect(_bar.hitTestable(), findsOneWidget);
    await advance(tester, const Duration(seconds: 3)); // toast gone
    await shutDown(tester);
  });

  testWidgets('Clean view is per reel: the next reel brings its story bar and Continue back', (tester) async {
    await _open(tester);
    await tester.tapAt(_middle(tester));
    await advance(tester, const Duration(milliseconds: 300));
    await tester.tap(_action(s.moreOptions));
    await advance(tester, const Duration(milliseconds: 600));
    await tester.tap(find.text(s.cleanView));
    await advance(tester, const Duration(milliseconds: 800));
    expect(_bar, findsNothing, reason: 'hidden on this reel');
    await advance(tester, const Duration(seconds: 3)); // toast gone
    await _swipeUntilBar(tester);
    await advance(tester, const Duration(milliseconds: 400));
    expect(
      find.descendant(of: find.byKey(const ValueKey('clip-1')), matching: _bar).hitTestable(),
      findsOneWidget,
      reason: 'the next reel shows its series name again',
    );
    expect(_pillOn(1).hitTestable(), findsOneWidget, reason: 'and its Continue pill');
    await shutDown(tester);
  });

  testWidgets('Clean view in the player does not hide the Stories bar', (tester) async {
    PlayerSession.cleanView.value = true;
    await _open(tester);
    expect(_bar.hitTestable(), findsOneWidget);
    expect(_pill.hitTestable(), findsOneWidget);
    await shutDown(tester);
  });

  testWidgets('a sheet from the paused controls closes back onto the pause', (tester) async {
    await _open(tester);
    await tester.tapAt(_middle(tester));
    await advance(tester, const Duration(milliseconds: 300));
    await tester.tap(_action(s.moreOptions));
    await advance(tester, const Duration(milliseconds: 600));
    expect(find.text(s.playbackSpeed), findsOneWidget);
    await tester.tapAt(const Offset(20, 60)); // the barrier
    await advance(tester, const Duration(milliseconds: 800));
    expect(find.text(s.playbackSpeed), findsNothing);
    expect(fake.playing, isEmpty, reason: 'still paused');
    expect(_actions.hitTestable(), findsNWidgets(4));
    await shutDown(tester);
  });

  testWidgets('whole frame on a 390-wide iPhone (crop above 2 %): the handle is never cut', (tester) async {
    await _open(tester);
    final page = _pageRect(tester);
    expect(coverCropFraction(page.size), greaterThan(wholeVideoCropTolerance));
    expect(find.descendant(of: _page, matching: find.byType(VideoBackdrop)), findsWidgets);
    await shutDown(tester);
  });

  testWidgets('caption zone: nothing in the top 22 % of the frame (playing, 2×, paused, expanded)', (tester) async {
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
        final page = _pageRect(tester);
        final zone = captionZone(videoFrameRect(page.size)).shift(page.topLeft);
        final label = '$screen @${scale}x';

        void check(String state) {
          final things = [
            ...find.descendant(of: _page, matching: find.byType(Pressable)).hitTestable().evaluate(),
            ...find.descendant(of: _page, matching: find.byType(RichText)).evaluate(),
          ];
          for (final e in things) {
            final r = _drawnRect(e);
            if (r.isEmpty || r.width <= 0 || r.height <= 0) continue;
            final o = r.intersect(zone);
            final w = e.widget;
            expect(
              o.width > 0.5 && o.height > 0.5,
              isFalse,
              reason: '$label $state: ${w is RichText ? w.text.toPlainText() : w.runtimeType} at $r in $zone',
            );
            expect(page.inflate(0.5).contains(r.topLeft) && page.inflate(0.5).contains(r.bottomRight), isTrue);
          }
        }

        // Large text never shrinks the paused controls: every tap area stays
        // at least 48 x 48 dp as drawn (the block scrolls instead).
        void checkTargets(String state) {
          final targets = [
            ...find.descendant(of: _page, matching: find.byType(VideoActionButton)).evaluate(),
            ...find.descendant(of: _page, matching: find.byType(VideoSeekBar)).evaluate(),
          ];
          expect(targets, isNotEmpty);
          for (final e in targets) {
            final box = e.renderObject! as RenderBox;
            final r = MatrixUtils.transformRect(box.getTransformTo(null), Offset.zero & box.size);
            expect(r.height, greaterThanOrEqualTo(47.5), reason: '$label $state: ${e.widget.runtimeType} drawn at $r');
            if (e.widget is VideoActionButton) {
              expect(r.width, greaterThanOrEqualTo(47.5), reason: '$label $state: action drawn at $r');
            }
          }
        }

        check('playing');
        final hold = await tester.startGesture(_middle(tester));
        await advance(tester, const Duration(milliseconds: 700));
        check('2x');
        await hold.up();
        await advance(tester, const Duration(milliseconds: 300));
        await tester.tapAt(_middle(tester));
        await advance(tester, const Duration(milliseconds: 300));
        expect(_seek.hitTestable(), findsOneWidget, reason: label);
        check('paused');
        checkTargets('paused');
        expect(tester.getRect(_seek).bottom, lessThanOrEqualTo(tester.getRect(_bar).top + 0.5), reason: label);
        final more = find.descendant(of: _page, matching: find.text(s.more)).hitTestable();
        if (more.evaluate().isNotEmpty) {
          await tester.tap(more.first);
          await advance(tester, const Duration(milliseconds: 400));
          expect(
            find.descendant(of: _page, matching: find.text(s.less)),
            findsOneWidget,
            reason: label,
          );
          check('paused, expanded');
          checkTargets('paused, expanded');
        }
        expect(tester.takeException(), isNull, reason: label);
        await shutDown(tester);
      }
    }
    tester.platformDispatcher.clearTextScaleFactorTestValue();
  });
  testWidgets('loading: a centred ring (Loading) after 280 ms on a slow reel, the line sweeps; gone with the picture', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    fake.holdInit = true;
    await _open(tester);
    final ring = find.descendant(of: _page, matching: find.byType(CircularProgressIndicator));
    expect(ring, findsOneWidget);
    expect(find.bySemanticsLabel(s.videoLoading), findsOneWidget);
    final page = _pageRect(tester);
    final zone = captionZone(videoFrameRect(page.size));
    final r = tester.getRect(ring);
    expect(r.top - page.top, greaterThan(zone.bottom), reason: 'never in the caption zone');
    expect(r.center.dx, closeTo(page.center.dx, 1));
    expect(r.center.dy, closeTo(page.center.dy, 1));
    expect(
      find.descendant(of: _page, matching: find.byWidgetPredicate((w) => w is EmberProgress && w.buffering)),
      findsOneWidget,
      reason: 'the progress line sweeps while loading',
    );
    expect(find.descendant(of: _page, matching: find.byType(VideoLoadingRing)).hitTestable(), findsNothing);
    semantics.dispose();
    await shutDown(tester);
  });

  testWidgets('loading: a playing reel shows no ring; a stall shows it after 400 ms', (tester) async {
    fake.positions[0] = const Duration(milliseconds: 300);
    await _open(tester);
    final ring = find.descendant(of: _page, matching: find.byType(CircularProgressIndicator));
    expect(fake.playing, {0});
    expect(ring, findsNothing);
    fake.streams[0]!.add(VideoEvent(eventType: VideoEventType.bufferingStart));
    await advance(tester, const Duration(milliseconds: 300));
    expect(ring, findsNothing, reason: 'a hiccup shows nothing');
    await advance(tester, const Duration(milliseconds: 200));
    expect(ring, findsOneWidget);
    fake.streams[0]!.add(VideoEvent(eventType: VideoEventType.bufferingEnd));
    await advance(tester, const Duration(milliseconds: 100));
    expect(ring, findsNothing);
    await shutDown(tester);
  });

  testWidgets('ready but no progress in 12 s: a new player with a fresh start, then "Couldn\'t play. Tap to retry"', (
    tester,
  ) async {
    // Ready and "playing", but the position never moves: the pool would
    // keep this healthy-looking slot, so the page must give it back.
    await _open(tester);
    final first = fake.created;
    expect(fake.playing, {first - 1});
    await advance(tester, const Duration(seconds: 10, milliseconds: 200));
    expect(fake.created, first + 1, reason: 'a new player, not the stuck one again');
    expect(fake.playing, {first});
    expect(find.text(s.videoErrorTapRetry), findsNothing);
    await advance(tester, const Duration(seconds: 12));
    expect(find.text(s.videoErrorTapRetry), findsOneWidget);
    expect(find.descendant(of: _page, matching: find.byType(CircularProgressIndicator)), findsNothing);
    expect(fake.created, first + 1, reason: 'no endless retries');
    expect(fake.playing, isEmpty);
    fake.positions[first + 1] = const Duration(milliseconds: 300);
    await tester.tapAt(_middle(tester) + const Offset(0, 120));
    await advance(tester, const Duration(seconds: 1));
    expect(fake.created, first + 2, reason: 'a tap retries with a new player too');
    expect(find.text(s.videoErrorTapRetry), findsNothing);
    expect(fake.playing, contains(first + 1));
    await shutDown(tester);
  });

  testWidgets('a slow reel that is still loading is never thrown away', (tester) async {
    fake.holdInit = true;
    await _open(tester);
    final first = fake.created;
    await advance(tester, const Duration(seconds: 30));
    expect(fake.created, first, reason: 'left to the pool\'s own load timeout');
    expect(find.text(s.videoErrorTapRetry), findsNothing);
    expect(find.descendant(of: _page, matching: find.byType(CircularProgressIndicator)), findsOneWidget);
    await shutDown(tester);
  });

  // ---------------------------------------------------------------- poster = video rect

  group('poster and video: one rect', () {
    Finder clip() => find.byKey(const ValueKey('clip-0'));
    Rect posterRect(WidgetTester tester) =>
        tester.getRect(find.descendant(of: clip(), matching: find.byKey(const ValueKey('poster'))));
    Finder video() => find.descendant(of: clip(), matching: find.byType(VideoPlayer));

    /// Where the 9:16 frame must be on screen for the clip page.
    Rect expected(WidgetTester tester) {
      final page = tester.getRect(clip());
      return videoFrameRect(page.size).shift(page.topLeft);
    }

    void expectRect(Rect actual, Rect want, String reason) {
      for (final (a, b, side) in [
        (actual.left, want.left, 'left'),
        (actual.top, want.top, 'top'),
        (actual.right, want.right, 'right'),
        (actual.bottom, want.bottom, 'bottom'),
      ]) {
        expect(a, closeTo(b, 0.01), reason: '$reason ($side)');
      }
    }

    for (final (label, screen, pad) in [
      ('390x844', const Size(390, 844), const EdgeInsets.only(top: 47, bottom: 34)),
      // Pixel 1080x2400 px at 2.625 = 411.4x914.3 dp, gesture navigation.
      ('1080x2400 px', const Size(1080 / 2.625, 2400 / 2.625), const EdgeInsets.only(top: 24, bottom: 16)),
    ]) {
      for (final (kind, size) in [
        ('9:16', const Size(1080, 1920)),
        // A first, lower quality (854 is not exactly 16/9 of 480).
        ('480x854', const Size(480, 854)),
        // Size not known yet: still the frame, never a zoom.
        ('unknown size', Size.zero),
      ]) {
        testWidgets('$label, $kind: the first frame lands exactly on the poster', (tester) async {
          fake.holdInit = true;
          fake.videoSize = size;
          await _open(tester, screen: screen, padding: pad);
          final want = expected(tester);
          expect(showWholeVideo(tester.getRect(clip()).size), isTrue, reason: 'tall phones show the whole frame');
          expectRect(posterRect(tester), want, 'poster before the first frame');
          expect(video(), findsNothing);

          fake.ready(fake.created - 1);
          fake.positions[fake.created - 1] = const Duration(milliseconds: 300);
          await advance(tester, const Duration(seconds: 1));
          expect(video(), findsOneWidget);
          expectRect(tester.getRect(video()), want, 'video after the first frame');
          expectRect(posterRect(tester), want, 'poster unchanged');
          await shutDown(tester);
        });
      }
    }

    testWidgets('a wide video shows whole inside the frame, never zoomed', (tester) async {
      fake.videoSize = const Size(1920, 1080);
      await _open(tester);
      final frame = expected(tester);
      final r = tester.getRect(video());
      expect(r.width, closeTo(frame.width, 0.01));
      expect(r.height, closeTo(frame.width * 9 / 16, 0.01));
      expect(frame.contains(r.topLeft) && frame.contains(r.bottomRight - const Offset(0.01, 0.01)), isTrue);
      await shutDown(tester);
    });
  });

  // ---------------------------------------------------------------- playback failures

  group('playback failures', () {
    Finder errorCode(String code) => find.descendant(of: _page, matching: find.text(code));
    setUp(PlaybackDiagnostics.reported.clear);

    testWidgets('a player ready late gets its own 12 s (no retry right after it starts)', (tester) async {
      // Slow phone network: the player is ready 23 s after the reel came on
      // screen and plays its first frame 1.5 s later. The watch used to
      // count from the reel's start and threw it away at 24 s.
      fake.holdInit = true;
      await _open(tester);
      final id = fake.created - 1;
      await advance(tester, const Duration(seconds: 21));
      expect(fake.created, id + 1, reason: 'still loading: left alone');
      fake.ready(id);
      await advance(tester, const Duration(milliseconds: 1500));
      fake.positions[id] = const Duration(milliseconds: 300);
      await advance(tester, const Duration(seconds: 1));
      expect(fake.created, id + 1, reason: 'no new player');
      await advance(tester, const Duration(seconds: 15));
      expect(fake.created, id + 1);
      expect(fake.playing, {id});
      expect(find.text(s.videoErrorTapRetry), findsNothing);
      await shutDown(tester);
    });

    testWidgets('a load error retries on its own after 1 s and 3 s, then shows the error with its code', (
      tester,
    ) async {
      // Mobile data dropping while the reel loads (the player cannot
      // connect): the reel used to show "Couldn't play" at once.
      fake.failNext = 3;
      await _open(tester);
      // _open waited 2 s: the first try failed at once, the retry at 1 s too.
      expect(fake.created, 2);
      expect(find.text(s.videoErrorTapRetry), findsNothing, reason: 'still retrying');
      await advance(tester, const Duration(seconds: 1));
      expect(fake.created, 2, reason: 'the second retry waits 3 s');
      await advance(tester, const Duration(milliseconds: 1500));
      expect(fake.created, 3, reason: 'the second retry after 3 s');
      expect(find.text(s.videoErrorTapRetry), findsOneWidget);
      expect(errorCode('E-PLAYER: IO_NETWORK_CONNECTION_FAILED'), findsOneWidget);
      expect(PlaybackDiagnostics.reported, ['E-PLAYER: IO_NETWORK_CONNECTION_FAILED']);
      await advance(tester, const Duration(seconds: 10));
      expect(fake.created, 3, reason: 'no endless retries');

      // The network is back: a tap retries and plays.
      await tester.tapAt(_middle(tester) + const Offset(0, 120));
      await advance(tester, const Duration(seconds: 1));
      expect(fake.created, 4);
      expect(fake.playing, contains(3));
      expect(find.text(s.videoErrorTapRetry), findsNothing);
      expect(errorCode('E-PLAYER: IO_NETWORK_CONNECTION_FAILED'), findsNothing);
      await shutDown(tester);
    });

    testWidgets('a player error while playing retries after 1 s (not at once), then 3 s, then shows its code', (
      tester,
    ) async {
      fake.positions[0] = const Duration(milliseconds: 300);
      await _open(tester);
      expect(fake.playing, {0});
      const refused =
          'Video player had error androidx.media3.exoplayer.ExoPlaybackException: Source error '
          '(ERROR_CODE_IO_BAD_HTTP_STATUS, Response code: 403)';
      fake.fail(0, refused);
      fake.failMessage = refused;
      fake.failNext = 2;
      await advance(tester, const Duration(milliseconds: 500));
      final after = fake.created;
      expect(find.text(s.videoErrorTapRetry), findsNothing);
      await advance(tester, const Duration(milliseconds: 700));
      expect(fake.created, after + 1, reason: 'retried after 1 s');
      await advance(tester, const Duration(seconds: 3));
      expect(fake.created, after + 2, reason: 'then after 3 s');
      await advance(tester, const Duration(milliseconds: 500));
      expect(find.text(s.videoErrorTapRetry), findsOneWidget);
      expect(errorCode('E-PLAYER: IO_BAD_HTTP_STATUS 403'), findsOneWidget);
      await shutDown(tester);
    });

    testWidgets('after a recovery, a later error gets its 1 s / 3 s retries again', (tester) async {
      fake.positions[0] = const Duration(milliseconds: 300);
      await _open(tester);
      expect(fake.playing, {0});
      const drop =
          'Video player had error androidx.media3.exoplayer.ExoPlaybackException: Source error '
          '(ERROR_CODE_IO_NETWORK_CONNECTION_FAILED)';
      // First drop: one retry fails, the second plays forward.
      fake.fail(0, drop);
      fake.failNext = 1;
      await advance(tester, const Duration(milliseconds: 1200));
      expect(fake.created, 2, reason: 'retry 1 after 1 s');
      await advance(tester, const Duration(seconds: 3));
      expect(fake.created, 3, reason: 'retry 2 after 3 s');
      final id = fake.created - 1;
      expect(fake.playing, contains(id));
      fake.positions[id] = const Duration(seconds: 2);
      await advance(tester, const Duration(milliseconds: 500));
      fake.positions[id] = const Duration(seconds: 3);
      await advance(tester, const Duration(seconds: 1));
      expect(find.text(s.videoErrorTapRetry), findsNothing);

      // A second drop on the same visit: retried again, not the error at once.
      fake.fail(id, drop);
      await advance(tester, const Duration(milliseconds: 300));
      expect(find.text(s.videoErrorTapRetry), findsNothing, reason: 'its retries are back');
      expect(PlaybackDiagnostics.reported, isEmpty);
      await advance(tester, const Duration(seconds: 1));
      expect(fake.created, id + 2, reason: 'retry 1 after 1 s');
      expect(fake.playing, contains(id + 1));
      await shutDown(tester);
    });

    testWidgets('a start-up timeout shows the error at once (the pool already waited)', (tester) async {
      fake.holdInit = true;
      await _open(tester);
      final first = fake.created;
      await advance(tester, const Duration(seconds: 46));
      expect(find.text(s.videoErrorTapRetry), findsOneWidget);
      expect(errorCode('E-INIT-TIMEOUT'), findsOneWidget);
      expect(PlaybackDiagnostics.reported, ['E-INIT-TIMEOUT']);
      await advance(tester, const Duration(seconds: 10));
      expect(fake.created, first, reason: 'no automatic retry after a timeout');
      await shutDown(tester);
    });

    testWidgets('a failed reel tries again when the Stories tab shows again', (tester) async {
      fake.failNext = 3;
      await _open(tester);
      await advance(tester, const Duration(seconds: 3));
      expect(find.text(s.videoErrorTapRetry), findsOneWidget);
      final shell = tester.element(find.byType(AppShell)).read<ShellController>();
      shell.tab = AppTab.home;
      await advance(tester, const Duration(seconds: 1));
      final before = fake.created;
      shell.tab = AppTab.shorts;
      await advance(tester, const Duration(seconds: 1));
      expect(fake.created, before + 1, reason: 'a new player, not the old error');
      expect(fake.playing, {before});
      expect(find.text(s.videoErrorTapRetry), findsNothing);
      await shutDown(tester);
    });

    testWidgets('ready but the platform does not play it (audio focus): asked once more, then shown paused', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await _open(tester);
      final id = fake.created - 1;
      // Android paused it on its own (a call, another app's audio).
      fake.platformPlaying(id, false);
      await advance(tester, const Duration(seconds: 9));
      expect(fake.created, id + 1);
      fake.playing.clear();
      await advance(tester, const Duration(milliseconds: 1500));
      expect(fake.playing, {id}, reason: 'play asked again');
      expect(fake.created, id + 1, reason: 'not a broken player: kept');
      fake.platformPlaying(id, false);
      await advance(tester, const Duration(seconds: 13));
      expect(fake.created, id + 1);
      expect(find.text(s.videoErrorTapRetry), findsNothing, reason: 'never an error');
      expect(PlaybackDiagnostics.reported, isEmpty);
      expect(find.bySemanticsLabel(RegExp(s.play, caseSensitive: false)), findsWidgets, reason: 'shown paused');
      semantics.dispose();
      await shutDown(tester);
    });

    testWidgets('a scrub before the first frame never counts as a stall', (tester) async {
      await _open(tester);
      final id = fake.created - 1;
      final r = tester.getRect(_line);
      final g = await tester.startGesture(Offset(r.left + 60, r.center.dy));
      await g.moveBy(const Offset(40, 0));
      await g.moveBy(const Offset(40, 0));
      await advance(tester, const Duration(seconds: 13));
      expect(fake.created, id + 1, reason: 'held on the line for 13 s: no new player');
      await g.up();
      fake.positions[id] = const Duration(seconds: 20);
      await advance(tester, const Duration(milliseconds: 500));
      fake.positions[id] = const Duration(seconds: 20, milliseconds: 300);
      await advance(tester, const Duration(seconds: 13));
      expect(fake.created, id + 1);
      expect(find.text(s.videoErrorTapRetry), findsNothing);
      await shutDown(tester);
    });
  });

  // ---------------------------------------------------------------- scrub line

  group('scrub line (playing)', () {
    Finder thumb() => find.descendant(of: _line, matching: find.byKey(const ValueKey('scrub-thumb')));
    double xAt(WidgetTester tester, double f) {
      final r = tester.getRect(_line);
      return r.left + 16 + (r.width - 32) * f;
    }

    testWidgets('a drag while playing seeks and keeps playing; the controls stay hidden', (tester) async {
      await _open(tester);
      final r = tester.getRect(_line);
      final g = await tester.startGesture(Offset(xAt(tester, 0.1), r.center.dy));
      await g.moveBy(const Offset(24, 0));
      await tester.pump();
      await g.moveTo(Offset(xAt(tester, 0.5), r.center.dy));
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.getSize(thumb()), const Size(14, 14));
      expect(find.descendant(of: _page, matching: find.text('0:45 / 1:30')), findsOneWidget);
      expect(_actions, findsNothing, reason: 'no controls while scrubbing');
      expect(_seek, findsNothing);
      expect(fake.playing, isEmpty, reason: 'paused while the finger moves');
      expect(_bar.hitTestable(), findsOneWidget, reason: 'the story bar stays');
      await g.up();
      await advance(tester, const Duration(milliseconds: 300));
      expect(fake.positions[0], const Duration(seconds: 45));
      expect(fake.playing, {0});
      expect(_actions, findsNothing);
      await shutDown(tester);
    });

    testWidgets('a tap on the line seeks; a vertical swipe from it turns to the next reel', (tester) async {
      await _open(tester);
      final r = tester.getRect(_line);
      await tester.tapAt(Offset(xAt(tester, 0.75), r.center.dy));
      await advance(tester, const Duration(milliseconds: 300));
      expect(fake.positions[0], const Duration(milliseconds: 67500));
      expect(fake.playing, {0}, reason: 'a tap on the line never pauses');
      expect(_actions, findsNothing);

      await tester.timedDragFrom(
        Offset(xAt(tester, 0.5), r.center.dy),
        const Offset(0, -420),
        const Duration(milliseconds: 200),
      );
      var frames = 0;
      while (_pillOn(1).evaluate().isEmpty && frames++ < 300) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(_pillOn(1), findsOneWidget, reason: 'on the next reel');
      expect(fake.playing, isNot(contains(0)));
      expect(fake.positions[0], const Duration(milliseconds: 67500), reason: 'no seek from a page swipe');
      await shutDown(tester);
    });

    testWidgets('a drag on the story bar never scrubs; nothing next to the tab bar does', (tester) async {
      await _open(tester);
      final page = _pageRect(tester);
      final bar = tester.getRect(_bar);
      await tester.timedDragFrom(bar.center, const Offset(120, 0), const Duration(milliseconds: 200));
      await tester.timedDragFrom(Offset(60, page.bottom - 3), const Offset(200, 0), const Duration(milliseconds: 200));
      await advance(tester, const Duration(milliseconds: 300));
      expect(fake.positions[0] ?? Duration.zero, lessThan(const Duration(seconds: 1)));
      expect(fake.playing, {0});
      await shutDown(tester);
    });
  });
}
