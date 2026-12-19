// The Stories tab, "immersive by default": playing = only the video, the
// 3 dp progress line and the slim story bar (series name + "Continue ·
// Part 2 ▶", in with the first frame); a tap pauses at once and shows the
// compact actions, title / caption and a seek bar above the story bar;
// play clears after 1 s; screen readers keep the controls; reduce motion
// cuts; nothing sits in the caption zone (top 22 % of the frame); Clean
// view hides the bar until 85 %, when the Continue pill alone comes back.
import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kahani/app/shell.dart';
import 'package:kahani/design/widgets/widgets.dart';
import 'package:kahani/l10n/strings.dart';
import 'package:kahani/main.dart';
import 'package:kahani/screens/player/video_chrome.dart';
import 'package:kahani/screens/shorts/shorts_screen.dart';
import 'package:kahani/state/catalog.dart';
import 'package:kahani/state/user_prefs.dart';
import 'package:material_ui/material_ui.dart' hide Thumb;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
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
  /// ones never initialise).
  bool holdInit = false;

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
    c = StreamController<VideoEvent>(
      onListen: () {
        if (hold) return;
        c.add(
          VideoEvent(
            eventType: VideoEventType.initialized,
            duration: const Duration(seconds: 90),
            size: const Size(1080, 1920),
          ),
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

/// The 3 dp ember line flush with the tab bar (the seek bar has its own).
Finder get _line =>
    find.descendant(of: _page, matching: find.byWidgetPredicate((w) => w is EmberProgress && w.height == 3));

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
    // The 3 dp progress line stays on the tab bar's top edge.
    expect(_line, findsOneWidget);
    expect(tester.getRect(_line).bottom, page.bottom);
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
}
