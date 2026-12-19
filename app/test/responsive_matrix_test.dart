// Responsive matrix: every main screen at phone, foldable and tablet sizes,
// text scales 1.0 / 1.3 / 2.0, with realistic safe areas (notch, punch-hole,
// home indicator, Android gesture / 3-button bar), plus Hindi copy.
//
// Layout errors (RenderFlex overflow, unbounded constraints, …) and partly
// overlapping tap targets (e.g. a Positioned rail growing into the top bar)
// are COLLECTED per screen instead of failing on the first one, printed as
// `LAYOUT|device|screen|error|widget @ file:line` lines, and the test for that
// device/scale fails if any were found. So this file is a permanent guard: it
// passes only when no screen breaks anywhere. The bundled Poppins / Noto Sans
// Devanagari fonts are loaded so text widths match real phones (the default
// test font is much wider). Video comes from a fake video_player platform.
//
//   flutter test test/responsive_matrix_test.dart
//   flutter test test/responsive_matrix_test.dart --plain-name "412x915"
//   LAYOUT_VERBOSE=1 …   full error + stack the first time each one occurs
//   LAYOUT_SHOTS=/dir …  a PNG per screen (eyeball tablet / landscape)
//
// Note: KahaniApp clamps the text scale to 1.6 (main.dart builder), so the
// 2.0 runs check the largest real layout (1.6) and that the clamp holds.
//
// ignore_for_file: depend_on_referenced_packages
library;

import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kahani/app/routes.dart';
import 'package:kahani/app/shell.dart';
import 'package:kahani/config.dart';
import 'package:kahani/design/widgets/widgets.dart';
import 'package:kahani/l10n/strings.dart';
import 'package:kahani/screens/insta/from_insta_screen.dart';
import 'package:kahani/screens/home/home_screen.dart';
import 'package:kahani/screens/home/story_wheel.dart';
import 'package:kahani/services/auth_service.dart';
import 'package:kahani/screens/insta/reel_code.dart';
import 'package:kahani/screens/library/my_list_screen.dart';
import 'package:kahani/screens/onboarding/interests_screen.dart';
import 'package:kahani/screens/onboarding/login_screen.dart';
import 'package:kahani/screens/onboarding/legal_notice.dart';
import 'package:kahani/screens/player/next_up_overlay.dart';
import 'package:kahani/screens/player/player_screen.dart';
import 'package:kahani/screens/player/video_chrome.dart';
import 'package:kahani/screens/profile/profile_screen.dart';
import 'package:kahani/screens/search/search_screen.dart';
import 'package:kahani/screens/series/series_screen.dart';
import 'package:kahani/screens/share/share_sheet.dart';
import 'package:kahani/screens/shorts/shorts_screen.dart';
import 'package:kahani/state/catalog.dart';
import 'package:kahani/state/user_prefs.dart';
import 'package:material_ui/material_ui.dart' hide Thumb;
import 'package:provider/provider.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'test_app.dart';

// ------------------------------------------------------------------ devices

class _Device {
  const _Device(this.name, this.size, this.dpr, {this.top = 0, this.bottom = 0, this.left = 0, this.right = 0});
  final String name;
  final Size size; // logical
  final double dpr;
  // Safe-area insets in logical pixels (status bar / notch / home indicator).
  final double top, bottom, left, right;
}

const _devices = <_Device>[
  // Android "Display size: Large/Largest" shrinks a 360 dp phone to ~300 dp.
  _Device('300x620 Android display size Large', Size(300, 620), 3, top: 24, bottom: 48),
  _Device('320x568 SE1/small Android', Size(320, 568), 2, top: 20),
  _Device('360x640 Android 3-button', Size(360, 640), 3, top: 24, bottom: 48),
  _Device('375x667 iPhone SE2/3', Size(375, 667), 2, top: 20),
  _Device('390x844 iPhone 14', Size(390, 844), 3, top: 47, bottom: 34),
  _Device('412x915 Android punch-hole gesture', Size(412, 915), 2.625, top: 32, bottom: 24),
  _Device('430x932 iPhone Pro Max', Size(430, 932), 3, top: 59, bottom: 34),
  _Device('600x960 small tablet/foldable', Size(600, 960), 2, top: 24, bottom: 48),
  _Device('800x1280 tablet', Size(800, 1280), 2, top: 24, bottom: 48),
  // Phones are portrait-locked, but Android 16 ignores the lock on large
  // screens (targetSdk 36), iPad declares all orientations, and split-screen
  // gives short wide windows: landscape layouts are reachable.
  _Device('844x390 landscape', Size(844, 390), 3, left: 47, right: 47, bottom: 21),
  _Device('1194x834 tablet landscape', Size(1194, 834), 2, top: 24, bottom: 20),
];

const _scales = <double>[1.0, 1.3, 2.0];

// ------------------------------------------------------------- fake video

/// video_player with no native side: every controller initialises at once as
/// a 9:16, 90 s video so the real player / shorts chrome lays out.
class _FakeVideoPlatform extends VideoPlayerPlatform {
  int _next = 0;
  final _streams = <int, StreamController<VideoEvent>>{};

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
    _streams[id] = c;
    return id;
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) => _streams[playerId]!.stream;

  @override
  Future<void> dispose(int playerId) async => _streams.remove(playerId)?.close();

  @override
  Future<void> setLooping(int playerId, bool looping) async {}
  @override
  Future<void> play(int playerId) async {}
  @override
  Future<void> pause(int playerId) async {}
  @override
  Future<void> setVolume(int playerId, double volume) async {}
  @override
  Future<void> seekTo(int playerId, Duration position) async {}
  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}
  @override
  Future<Duration> getPosition(int playerId) async => Duration.zero;
  @override
  Future<void> setMixWithOthers(bool mixWithOthers) async {}
  @override
  Widget buildView(int playerId) => const ColoredBox(color: Color(0xFF202020));
  @override
  Widget buildViewWithOptions(VideoViewOptions options) => buildView(options.playerId);
}

// -------------------------------------------------------------- collection

class _Finding {
  _Finding(this.screen, this.message, this.where);
  final String screen, message, where;
  String get key => '$screen|$message|$where';
}

final _srcRef = RegExp(r'(lib/[A-Za-z0-9_/]+\.dart:\d+(?::\d+)?)');

_Finding _describe(String screen, FlutterErrorDetails d) {
  final message = d.exceptionAsString().split('\n').first.trim();
  final text = d.toString();
  // "The relevant error-causing widget was: Row Row:file:///…/lib/x.dart:12:5"
  final idx = text.indexOf('relevant error-causing widget');
  final tail = idx >= 0 ? text.substring(idx) : text;
  final widgetLine = idx >= 0 ? tail.split('\n').skip(1).firstWhere((l) => l.trim().isNotEmpty, orElse: () => '') : '';
  final widget = widgetLine.trim().split(' ').first;
  final m = _srcRef.firstMatch(tail) ?? _srcRef.firstMatch(text);
  return _Finding(screen, message, '${widget.isEmpty ? '?' : widget} @ ${m?.group(1) ?? 'no app frame'}');
}

// ------------------------------------------------------------------ driver

class _Run {
  _Run(this.tester, this.device, this.scale, {this.hindi = false});
  final WidgetTester tester;
  final _Device device;
  final double scale;
  final bool hindi;
  String screen = 'boot/splash';
  final findings = <String, _Finding>{};

  String get label => '${device.name} @${scale}x${hindi ? ' hi' : ''}';

  NavigatorState get nav => AppNav.navigatorKey.currentState!;
  BuildContext get ctx => nav.context;

  void record(FlutterErrorDetails d) {
    final f = _describe(screen, d);
    final isNew = !findings.containsKey(f.key);
    findings.putIfAbsent(f.key, () => f);
    // LAYOUT_VERBOSE=1 flutter test … prints the full error the first time.
    if (isNew && Platform.environment['LAYOUT_VERBOSE'] != null) {
      // ignore: avoid_print
      print('--- $label | $screen\n$d\n${d.stack ?? ''}');
    }
  }

  /// Wraps a widget in Hindi strings when this is a Hindi run.
  Widget lang(Widget child) => hindi ? StringsScope(strings: S.hi, child: child) : child;

  Future<void> push(Widget page, {bool opaque = true}) async {
    unawaited(
      nav.push(
        opaque
            ? MaterialPageRoute<void>(builder: (_) => lang(page))
            : PageRouteBuilder<void>(opaque: false, pageBuilder: (_, _, _) => lang(page)),
      ),
    );
    await advance(tester, const Duration(milliseconds: 1200));
  }

  FakeViewPadding get safeArea => FakeViewPadding(
    top: device.top * device.dpr,
    bottom: device.bottom * device.dpr,
    left: device.left * device.dpr,
    right: device.right * device.dpr,
  );

  Future<void> reset() async {
    tester.view.viewInsets = FakeViewPadding.zero;
    tester.view.padding = safeArea;
    nav.popUntil((r) => r.isFirst);
    ctx.read<ShellController>().tab = AppTab.home;
    await advance(tester, const Duration(milliseconds: 700));
  }

  /// Scrolls every on-screen list (not page views) to its end and back, so
  /// lazily built rows are laid out too.
  Future<void> scrollAll() async {
    for (var pass = 0; pass < 2; pass++) {
      final states = tester
          .stateList<ScrollableState>(find.byType(Scrollable))
          .where((s) => s.mounted && s.position.hasContentDimensions && s.position is! PageMetrics)
          .toList();
      for (final s in states) {
        var guard = 0;
        while (s.mounted && s.position.pixels < s.position.maxScrollExtent && guard++ < 25) {
          final p = s.position;
          p.jumpTo((p.pixels + p.viewportDimension * 0.8).clamp(p.minScrollExtent, p.maxScrollExtent));
          await tester.pump(const Duration(milliseconds: 60));
        }
        if (s.mounted) s.position.jumpTo(s.position.minScrollExtent);
        await tester.pump(const Duration(milliseconds: 60));
      }
    }
    await advance(tester, const Duration(milliseconds: 300));
  }

  Future<void> tapText(String text) async {
    final f = find.text(text);
    if (f.evaluate().isEmpty) return;
    await tester.tap(f.first, warnIfMissed: false);
    await advance(tester, const Duration(milliseconds: 700));
  }

  /// A ~300 dp keyboard (Gboard with suggestion strip). Like the engine,
  /// the bottom safe-area padding is consumed by the keyboard inset.
  Future<void> keyboard() async {
    tester.view.viewInsets = FakeViewPadding(bottom: 300 * device.dpr);
    tester.view.padding = FakeViewPadding(
      top: device.top * device.dpr,
      left: device.left * device.dpr,
      right: device.right * device.dpr,
    );
    await advance(tester, const Duration(milliseconds: 500));
  }

  /// Overlapping tap targets are a layout bug overflow checks miss: a
  /// Positioned rail that grows into the top bar, a header icon on top of a
  /// rail button. Checks the top route's enabled [Pressable]s pairwise
  /// (nested ones, a button fully inside a tappable surface, and list rows
  /// scrolled under fixed chrome are skipped).
  void checkTapTargets() {
    final screenRect = Offset.zero & tester.view.physicalSize / device.dpr;
    final items = <(Element, Rect, String, bool)>[];
    for (final e in find.byType(Pressable).evaluate()) {
      final w = e.widget as Pressable;
      if (w.onTap == null && w.onLongPress == null) continue;
      if (!(ModalRoute.of(e)?.isCurrent ?? true)) continue;
      final ro = e.renderObject;
      if (ro is! RenderBox || !ro.hasSize || !ro.attached) continue;
      final r = MatrixUtils.transformRect(ro.getTransformTo(null), Offset.zero & ro.size);
      if (r.isEmpty || !screenRect.contains(r.topLeft) || !screenRect.contains(r.bottomRight - const Offset(1, 1))) {
        continue;
      }
      final scroll = Scrollable.maybeOf(e);
      final inList = scroll != null && scroll.position is! PageMetrics;
      final label = w.semanticLabel ?? _textIn(e) ?? '?';
      items.add((e, r, label, inList));
    }
    bool related(Element a, Element b) {
      var found = false;
      a.visitAncestorElements((x) => !(found = identical(x, b)));
      if (found) return true;
      b.visitAncestorElements((x) => !(found = identical(x, a)));
      return found;
    }

    for (var i = 0; i < items.length; i++) {
      for (var j = i + 1; j < items.length; j++) {
        final (ea, ra, la, lista) = items[i];
        final (eb, rb, lb, listb) = items[j];
        if (lista != listb) continue;
        final o = ra.intersect(rb);
        if (o.width < 2 || o.height < 2 || related(ea, eb)) continue;
        // A button drawn on top of a big tappable surface (close over a
        // tappable poster) is intended: only partial overlaps are bugs.
        if (o == ra || o == rb) continue;
        record(
          FlutterErrorDetails(
            exception:
                'tap targets overlap: "$la" and "$lb" share ${o.width.toStringAsFixed(0)}x${o.height.toStringAsFixed(0)} at (${o.left.toStringAsFixed(0)},${o.top.toStringAsFixed(0)})',
            library: 'responsive_matrix tap targets',
          ),
        );
      }
    }
  }

  /// The episode player (or the Stories feed, [of]) keeps the caption zone
  /// (top 22 % of the video frame, burned-in captions and the creator's
  /// handle) clear: no tappable control or text in it, except the paused
  /// close button.
  void checkCaptionZone({required bool paused, Finder? of}) {
    final player = of ?? find.byType(PlayerScreen);
    if (player.evaluate().isEmpty) return;
    // The player fills the screen; the Stories feed sits above the tab bar.
    final box = of == null ? Offset.zero & tester.view.physicalSize / device.dpr : tester.getRect(player.first);
    final zone = captionZone(videoFrameRect(box.size)).shift(box.topLeft);
    final hits = [
      ...find.descendant(of: player, matching: find.byType(Pressable)).hitTestable().evaluate(),
      ...find.descendant(of: player, matching: find.byType(RichText)).evaluate(),
    ];
    for (final e in hits) {
      if (!(ModalRoute.of(e)?.isCurrent ?? true)) continue;
      final ro = e.renderObject;
      if (ro is! RenderBox || !ro.hasSize || !ro.attached) continue;
      if (paused && e.findAncestorWidgetOfExactType<VideoCloseButton>() != null) continue;
      final w = e.widget;
      var r = MatrixUtils.transformRect(ro.getTransformTo(null), Offset.zero & ro.size);
      // A paused block taller than its room scrolls (never shrinks): what
      // is scrolled out of its box is clipped, not drawn.
      e.visitAncestorElements((a) {
        if (a.widget is! SingleChildScrollView) return true;
        final clip = a.renderObject;
        if (clip is RenderBox && clip.hasSize) {
          r = r.intersect(MatrixUtils.transformRect(clip.getTransformTo(null), Offset.zero & clip.size));
        }
        return false;
      });
      if (r.width <= 0 || r.height <= 0) continue;
      final o = r.intersect(zone);
      if (r.isEmpty || o.width <= 0.5 || o.height <= 0.5) continue;
      final label = w is Pressable ? (w.semanticLabel ?? _textIn(e) ?? '?') : (w as RichText).text.toPlainText();
      record(
        FlutterErrorDetails(
          exception:
              'caption zone (${paused ? 'paused' : 'playing'}): "$label" at (${r.left.toStringAsFixed(0)},${r.top.toStringAsFixed(0)} ${r.width.toStringAsFixed(0)}x${r.height.toStringAsFixed(0)}) inside the top ${zone.height.toStringAsFixed(0)} dp of the frame',
          library: 'responsive_matrix caption zone',
        ),
      );
    }
  }

  /// Stories: the story bar is in (with the first frame), the series name
  /// keeps real room beside "Continue", the Continue label is never cut,
  /// and no paused control shows while the reel plays.
  void checkStoryBar(Finder feed) {
    final name = find.descendant(of: feed, matching: find.byKey(const ValueKey('story-bar-series')));
    final go = find.descendant(of: feed, matching: find.byKey(const ValueKey('story-bar-continue')));
    if (name.evaluate().isEmpty || go.evaluate().isEmpty) {
      record(const FlutterErrorDetails(exception: 'stories: no story bar', library: 'responsive_matrix stories'));
      return;
    }
    final width = tester.getSize(name.first).width;
    if (width < 60) {
      record(
        FlutterErrorDetails(
          exception: 'stories: series name squeezed to ${width.toStringAsFixed(0)} dp',
          library: 'responsive_matrix stories',
        ),
      );
    }
    final paragraph = tester.renderObject<RenderParagraph>(
      find.descendant(of: go.first, matching: find.byType(RichText)).first,
    );
    if (paragraph.didExceedMaxLines) {
      record(
        FlutterErrorDetails(
          exception: 'truncated action: "${paragraph.text.toPlainText()}"',
          library: 'responsive_matrix labels',
        ),
      );
    }
    if (find.descendant(of: feed, matching: find.byType(VideoSeekBar)).evaluate().isNotEmpty &&
        !(MediaQuery.maybeAccessibleNavigationOf(ctx) ?? false)) {
      record(
        const FlutterErrorDetails(
          exception: 'stories: controls showing while playing',
          library: 'responsive_matrix stories',
        ),
      );
    }
  }

  static String? _textIn(Element e) {
    String? found;
    void visit(Element x) {
      if (found != null) return;
      final w = x.widget;
      if (w is Text) {
        found = w.data ?? w.textSpan?.toPlainText();
        return;
      }
      if (w is RichText) {
        found = w.text.toPlainText();
        return;
      }
      if (w is Icon) found = 'icon ${w.icon?.codePoint.toRadixString(16)}';
      x.visitChildren(visit);
    }

    e.visitChildren(visit);
    return found;
  }

  // Overflow checks alone miss an ellipsis on an actionable label. A
  // story synopsis may be shortened, a button must say what it does.
  void checkLabels() {
    final controls = find.byWidgetPredicate((w) => w is KButton || w.key == const ValueKey('home-search-hint'));
    final labels = find.descendant(of: controls, matching: find.byType(RichText));
    for (final element in labels.evaluate()) {
      if (!(ModalRoute.of(element)?.isCurrent ?? true)) continue;
      final paragraph = element.renderObject;
      if (paragraph is! RenderParagraph || !paragraph.hasSize || !paragraph.didExceedMaxLines) continue;
      record(
        FlutterErrorDetails(
          exception: 'truncated action: "${paragraph.text.toPlainText()}"',
          library: 'responsive_matrix labels',
        ),
      );
    }
  }

  /// LAYOUT_SHOTS=/some/dir flutter test … saves a PNG of every screen
  /// (for eyeballing tablet / landscape layouts; images may still be
  /// placeholders because decoding is async in widget tests).
  Future<void> shot() async {
    final dir = Platform.environment['LAYOUT_SHOTS'];
    if (dir == null) return;
    final view = tester.binding.renderViews.first;
    final layer = view.debugLayer;
    if (layer is! OffsetLayer) return;
    final name = '$label $screen'.replaceAll(RegExp(r'[^A-Za-z0-9.@]+'), '_');
    await tester.runAsync(() async {
      final image = await layer.toImage(Offset.zero & tester.view.physicalSize, pixelRatio: 1 / device.dpr);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      if (png != null) File('$dir/$name.png').writeAsBytesSync(png.buffer.asUint8List());
    });
  }

  /// Runs [body] as screen [name]. [shows] guards the driver itself: if the
  /// screen never appeared, that is reported too (no silent green runs).
  Future<void> visit(String name, Future<void> Function() body, {Finder? shows}) async {
    screen = name;
    try {
      await body();
      checkTapTargets();
      checkLabels();
      await shot();
      if (shows != null && shows.evaluate().isEmpty) {
        record(FlutterErrorDetails(exception: 'driver: $name was not on screen', library: 'responsive_matrix driver'));
      }
    } catch (e, st) {
      record(FlutterErrorDetails(exception: e, stack: st, library: 'responsive_matrix driver'));
    }
    screen = '$name (closing)';
    try {
      await reset();
    } catch (e, st) {
      record(FlutterErrorDetails(exception: e, stack: st, library: 'responsive_matrix driver'));
    }
  }
}

/// These routes need a long press or a specific library / sign-in state.
/// Use actual taps and verify the destination, including the nested sheet.
Future<void> _visitMenus(_Run run) async {
  const s = S.en;
  final tester = run.tester;
  final sheet = find.byType(KBottomSheet);
  final hold = find.byWidgetPredicate((w) => w is Pressable && w.onLongPress != null);
  final instagram = find.byWidgetPredicate((w) => w is SectionHeader && w.title == s.fromInstagramRow);
  Future<void> settle() => advance(tester, const Duration(milliseconds: 800));

  Future<void> open(Finder finder, {bool long = false}) async {
    // Build lazy Profile and Downloads rows before bringing them into
    // view, including on very short landscape viewports.
    if (finder.evaluate().isEmpty) {
      final list = find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down);
      await tester.scrollUntilVisible(finder, 140, scrollable: list.first);
    }
    final target = finder.first;
    await tester.ensureVisible(target);
    await settle();
    if (long) {
      await tester.longPress(target.hitTestable());
    } else {
      await tester.tap(target.hitTestable());
    }
    await settle();
  }

  Future<void> library(String tab) async {
    run.ctx.read<ShellController>().tab = AppTab.myList;
    await settle();
    await open(find.text(tab));
  }

  await run.visit('surprise me', () async {
    await open(find.byType(SurpriseMe));
    await settle();
  }, shows: find.byType(StoryWheel));

  await run.visit('from instagram grid', () async {
    await open(find.descendant(of: instagram, matching: find.text(s.seeAll)));
    await run.scrollAll();
  }, shows: find.descendant(of: sheet, matching: find.byType(GridView)));

  await run.visit('episode preview menu', () async {
    await open(hold, long: true);
    await run.scrollAll();
  }, shows: find.descendant(of: sheet, matching: find.text(s.share)));

  for (final tab in [s.tabSaved, s.tabDownloads]) {
    await run.visit('$tab menu', () async {
      await library(tab);
      await open(hold, long: true);
      await run.scrollAll();
    }, shows: find.descendant(of: sheet, matching: find.text(s.remove)));
  }

  await run.visit('remove download confirmation', () async {
    await library(s.tabDownloads);
    await open(hold, long: true);
    await open(find.descendant(of: sheet, matching: find.text(s.remove)));
    await run.scrollAll();
  }, shows: find.text(s.removeDownloadConfirm));

  await run.visit('clear history confirmation', () async {
    await library(s.tabHistory);
    await open(find.text(s.clearHistory));
    await run.scrollAll();
  }, shows: find.text(s.clearHistoryConfirm));

  await run.visit('appearance sheet', () async {
    run.ctx.read<ShellController>().tab = AppTab.profile;
    await settle();
    await open(find.text(s.darkMode), long: true);
    await run.scrollAll();
  }, shows: find.text(s.themeSystem));

  await run.visit('delete account confirmation', () async {
    final auth = run.ctx.read<AuthService>();
    if (!auth.isDemo) throw StateError('Matrix sign-in requires the local demo');
    final result = auth.signInWithApple();
    await settle();
    await result;
    run.ctx.read<ShellController>().tab = AppTab.profile;
    await settle();
    await open(find.text(s.deleteAccount));
    await run.scrollAll();
  }, shows: find.text(s.deleteAccountTitle));

  await run.visit('sign out confirmation', () async {
    run.ctx.read<ShellController>().tab = AppTab.profile;
    await settle();
    await open(find.text(s.signOut));
    await run.scrollAll();
  }, shows: find.text(s.signOutTitle));
}

Future<void> _runMatrix(WidgetTester tester, _Device d, double scale, {bool hindi = false, bool dark = false}) async {
  final run = _Run(tester, d, scale, hindi: hindi);
  final previousOnError = FlutterError.onError;
  FlutterError.onError = run.record;
  final s = hindi ? S.hi : S.en;
  try {
    // Phones: dark posters + notch. bootApp sets a 390x844 view; override it.
    await bootApp(
      tester,
      storage: {
        ...returningViewer,
        if (dark) 'theme_mode_v3': 'dark',
        // A completed local entry exercises both Downloads sheets. Its file
        // is never opened and the removal prompt is always cancelled.
        'downloads_v3': '{"mahabharat-untold-01":{"file":"mahabharat-untold-01.mp4","access":"free","bytes":12400000}}',
      },
      seed: (p) async {
        for (var i = 1; i <= 8; i++) {
          await p.markCompleted('mahabharat-untold-0$i');
        }
        p.saveProgress('mahabharat-untold-09', const Duration(seconds: 68));
        p.saveProgress('last-train-02', const Duration(seconds: 40));
        p.saveProgress('monsoon-letters-01', const Duration(seconds: 25));
        for (final id in ['mahabharat-untold', 'last-train', 'hill-road-house', 'monsoon-letters']) {
          await p.toggleMyList(id);
        }
        await p.flush();
      },
    );
    tester.view.physicalSize = d.size * d.dpr;
    tester.view.devicePixelRatio = d.dpr;
    tester.view.padding = run.safeArea;
    tester.view.viewPadding = run.safeArea;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pump(const Duration(milliseconds: 300));
    await run.shot();
    await passSplash(tester);
    await advance(tester, const Duration(milliseconds: 600));

    final catalog = run.ctx.read<Catalog>();

    for (final tab in AppTab.values) {
      await run.visit(
        'tab:${tab.name}',
        () async {
          // The app is English-only today but still ships Hindi copy: mount
          // the tab screen on its own under Hindi strings (a second AppShell
          // would build a second Shorts feed on the same pooled controllers).
          if (hindi) {
            await run.push(
              Scaffold(
                body: const {
                  AppTab.home: HomeScreen(),
                  AppTab.shorts: ShortsScreen(),
                  AppTab.myList: MyListScreen(),
                  AppTab.profile: ProfileScreen(),
                }[tab]!,
              ),
            );
          } else {
            run.ctx.read<ShellController>().tab = tab;
          }
          await advance(tester, const Duration(milliseconds: 1500));
          if (tab == AppTab.shorts && !hindi) {
            // Playing: the story bar only, out of the caption zone.
            final feed = find.byType(ShortsScreen);
            run.checkCaptionZone(paused: false, of: feed);
            run.checkStoryBar(feed);
          }
          if (tab == AppTab.myList) {
            for (final entry in {'saved': s.tabDownloads, 'downloads': s.tabHistory}.entries) {
              run.screen = 'library ${entry.key}';
              await run.scrollAll();
              run.checkTapTargets();
              run.checkLabels();
              await run.shot();
              await run.tapText(entry.value);
            }
            run.screen = 'library history';
          }
          if (tab != AppTab.shorts) await run.scrollAll();
        },
        shows: find.byType(
          const {
            AppTab.home: HomeScreen,
            AppTab.shorts: ShortsScreen,
            AppTab.myList: MyListScreen,
            AppTab.profile: ProfileScreen,
          }[tab]!,
        ),
      );
    }

    await run.visit('terms and privacy confirmation', () async {
      await run.ctx.read<UserPrefs>().debugForgetLegal();
      unawaited(confirmLegal(run.ctx));
      await advance(tester);
      for (final key in ['accept-terms', 'cancel-terms']) {
        final choice = find.byKey(ValueKey(key));
        expect(choice.hitTestable(), findsOneWidget, reason: key);
        final rect = tester.getRect(choice);
        expect(rect.top, greaterThanOrEqualTo(run.device.top), reason: key);
        expect(rect.bottom, lessThanOrEqualTo(run.device.size.height - run.device.bottom + 0.5), reason: key);
      }
      await run.scrollAll();
    }, shows: find.byKey(const ValueKey('accept-terms')));
    await run.ctx.read<UserPrefs>().acceptLegal();

    await run.visit('series', () async {
      if (hindi) {
        await run.push(const SeriesScreen(seriesId: 'mahabharat-untold'));
      } else {
        unawaited(AppNav.openSeries(run.ctx, 'mahabharat-untold'));
        await advance(tester, const Duration(milliseconds: 1200));
      }
      await run.scrollAll();
    }, shows: find.byType(SeriesScreen));

    /// Opens the player; playing it must be clean (only the video and the
    /// progress line). [pause]: one tap shows the paused controls.
    Future<void> openPlayer({bool pause = false}) async {
      if (hindi) {
        await run.push(const PlayerScreen(episodeId: 'mahabharat-untold-09'));
      } else {
        unawaited(AppNav.openPlayer(run.ctx, 'mahabharat-untold-09'));
      }
      await advance(tester, const Duration(seconds: 2));
      run.checkCaptionZone(paused: false);
      final player = find.byType(PlayerScreen);
      if (find.descendant(of: player, matching: find.byType(VideoSeekBar)).evaluate().isNotEmpty &&
          !(MediaQuery.maybeAccessibleNavigationOf(run.ctx) ?? false)) {
        run.record(
          const FlutterErrorDetails(
            exception: 'player: controls showing while playing',
            library: 'responsive_matrix player',
          ),
        );
      }
      if (!pause) return;
      await tester.tapAt(tester.getRect(player).center);
      await advance(tester, const Duration(milliseconds: 400));
      if (find.descendant(of: player, matching: find.byType(VideoSeekBar)).hitTestable().evaluate().isEmpty) {
        run.record(
          const FlutterErrorDetails(
            exception: 'player: a tap did not show the controls',
            library: 'responsive_matrix player',
          ),
        );
      }
      run.checkCaptionZone(paused: true);
    }

    // Stories paused: one tap shows the compact actions, title / caption
    // and the seek bar above the story bar, all below the caption zone.
    await run.visit('stories (paused)', () async {
      if (hindi) {
        await run.push(const Scaffold(body: ShortsScreen()));
      }
      // The Stories tab selected: the feed on top plays (in Hindi the
      // pushed one; the shell's stays covered and idle).
      run.ctx.read<ShellController>().tab = AppTab.shorts;
      await advance(tester, const Duration(milliseconds: 1500));
      final feed = find.byType(ShortsScreen).last;
      run.checkCaptionZone(paused: false, of: feed);
      run.checkStoryBar(feed);
      await tester.tapAt(tester.getRect(feed).center);
      await advance(tester, const Duration(milliseconds: 400));
      run.checkCaptionZone(paused: true, of: feed);
      final more = find.descendant(of: feed, matching: find.text(s.more)).hitTestable();
      if (more.evaluate().isNotEmpty) {
        await tester.tap(more.first, warnIfMissed: false);
        await advance(tester, const Duration(milliseconds: 700));
        run.checkCaptionZone(paused: true, of: feed);
      }
    }, shows: find.descendant(of: find.byType(ShortsScreen), matching: find.byType(VideoSeekBar)));

    await run.visit('player', () async {
      await openPlayer();
    }, shows: find.byType(PlayerScreen));

    await run.visit('player (paused)', () async {
      await openPlayer(pause: true);
      // Expand the summary ("more"): it grows in place, never into the
      // caption zone.
      final more = find.byWidgetPredicate((w) => w is RichText && w.text.toPlainText().endsWith(s.more));
      if (more.evaluate().isNotEmpty) {
        await tester.tap(more.first, warnIfMissed: false);
        await advance(tester, const Duration(milliseconds: 700));
      }
      run.checkCaptionZone(paused: true);
    }, shows: find.byType(VideoSeekBar));

    await run.visit('player episodes sheet', () async {
      await openPlayer(pause: true);
      await run.tapText(s.episodes);
      await advance(tester, const Duration(milliseconds: 800));
      await run.scrollAll();
    }, shows: find.byType(KBottomSheet));

    final ep9 = catalog.episodeById('mahabharat-untold-09')!;
    await run.visit('next-up', () async {
      await run.push(
        Material(
          color: Colors.black,
          child: NextUpOverlay(
            finished: ep9,
            next: catalog.nextAfter(ep9),
            autoplay: false,
            onPlayNext: () {},
            onClose: () {},
            onShare: () {},
          ),
        ),
      );
      await run.scrollAll();
    }, shows: find.byType(NextUpOverlay));

    final last = catalog.episodesOf('mahabharat-untold').last;
    await run.visit('next-up (all caught up)', () async {
      await run.push(
        Material(
          color: Colors.black,
          child: NextUpOverlay(
            finished: last,
            next: null,
            autoplay: true,
            onPlayNext: () {},
            onClose: () {},
            onShare: () {},
          ),
        ),
      );
      expect(find.text(last.titleFor(s.lang)), findsOneWidget);
      expect(find.text('New episode tomorrow'), findsNothing);
      expect(find.text('नया एपिसोड कल'), findsNothing);
      await run.scrollAll();
    }, shows: find.byType(NextUpOverlay));

    await run.visit('search (empty)', () async {
      await run.push(const SearchScreen());
      await run.scrollAll();
    }, shows: find.byType(SearchScreen));
    await run.visit('search (keyboard open)', () async {
      await run.push(const SearchScreen());
      await run.keyboard();
      await run.scrollAll();
    }, shows: find.byType(SearchScreen));
    for (final q in ['K482', 'karna', 'zzzzzz']) {
      await run.visit('search "$q"', () async {
        await run.push(SearchScreen(initialQuery: q));
        await advance(tester, const Duration(milliseconds: 600));
        await run.scrollAll();
      }, shows: find.byType(SearchScreen));
    }

    for (final kb in [false, true]) {
      await run.visit('share sheet${kb ? ' (keyboard open)' : ''}', () async {
        unawaited(
          showKSheet<void>(run.ctx, builder: (_) => run.lang(const ShareSheet(episodeId: 'mahabharat-untold-09'))),
        );
        await advance(tester, const Duration(milliseconds: 1200));
        if (kb) await run.keyboard();
        await run.scrollAll();
      }, shows: find.byType(ShareSheet));
    }

    await run.visit('from-insta', () async {
      await run.push(const FromInstaScreen(episodeId: 'mahabharat-untold-02'));
      await run.scrollAll();
    }, shows: find.byType(FromInstaScreen));

    await run.visit('reel code sheet (keyboard open)', () async {
      // Private sheet widget: English only (cannot be wrapped in Hindi).
      unawaited(showReelCodeSheet(run.ctx));
      await advance(tester, const Duration(milliseconds: 1000));
      await run.keyboard();
      await run.scrollAll();
    }, shows: find.byType(TextField));

    await run.visit('interests', () async {
      await run.push(const InterestsScreen());
      await run.scrollAll();
    }, shows: find.byType(InterestsScreen));

    await run.visit('login (onboarding)', () async {
      await run.push(const LoginScreen(onboarding: true));
      await run.scrollAll();
    }, shows: find.byType(LoginScreen));

    await run.visit('login (profile, iOS: Apple + Google)', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      try {
        await run.push(const LoginScreen());
        await run.scrollAll();
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    }, shows: find.byType(LoginScreen));

    await run.visit('login (PHONE_LOGIN, keyboard open)', () async {
      LoginScreen.debugPhoneLogin = true;
      try {
        await run.push(const LoginScreen(onboarding: true));
        await run.keyboard();
        await run.scrollAll();
      } finally {
        LoginScreen.debugPhoneLogin = null;
      }
    }, shows: find.byType(LoginScreen));

    // The hidden menu labels inherit the root app language (English).
    if (!hindi && (dark || scale == 2 || (scale == 1 && d.size.width == 390))) {
      await _visitMenus(run);
    }

    // A first visit shares the search row with the reel-code ticket.
    await run.visit('home with reel shortcut', () async {
      await run.ctx.read<UserPrefs>().clearHistory();
      if (hindi) await run.push(const Scaffold(body: HomeScreen()));
      await advance(tester);
      if (find.byKey(const ValueKey('home-search-hint')).evaluate().isEmpty) {
        throw StateError('missing search action');
      }
    }, shows: find.byWidgetPredicate((w) => w is ReelCodePrompt && w.compact));

    run.screen = 'shutdown';
    await shutDown(tester);
  } finally {
    FlutterError.onError = previousOnError;
    debugDefaultTargetPlatformOverride = null;
    LoginScreen.debugPhoneLogin = null;
  }

  final list = run.findings.values.toList();
  for (final f in list) {
    // ignore: avoid_print
    print('LAYOUT|${run.label}|${f.screen}|${f.message}|${f.where}');
  }
  expect(
    list.map((f) => '${f.screen}: ${f.message} (${f.where})').toList(),
    isEmpty,
    reason: 'layout errors on ${run.label}',
  );
}

/// Widget tests default to the "FlutterTest" font (every glyph a 1 em
/// square), which makes text far wider than on a phone. Load the bundled
/// Poppins + Noto Sans Devanagari (and Material icons) so widths are real.
Future<void> _loadRealFonts() async {
  const families = {'Poppins': 'Poppins', 'Noto Sans Devanagari': 'NotoSansDevanagari'};
  for (final e in families.entries) {
    final loader = FontLoader(e.key);
    for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      final bytes = File('assets/fonts/${e.value}-$w.ttf').readAsBytesSync();
      loader.addFont(Future.value(ByteData.sublistView(bytes)));
    }
    await loader.load();
  }
  // Rozha One (display face: one weight).
  await (FontLoader(
    'RozhaOne',
  )..addFont(Future.value(ByteData.sublistView(File('assets/fonts/RozhaOne-Regular.ttf').readAsBytesSync())))).load();
  final flutterRoot = Platform.environment['FLUTTER_ROOT'];
  if (flutterRoot != null) {
    final icons = File('$flutterRoot/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
    if (icons.existsSync()) {
      await (FontLoader('MaterialIcons')..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync())))).load();
    }
  }
}

void main() {
  setUpAll(() async {
    await _loadRealFonts();
    // Legal links configured, so Profile / paywall / first-run notice show them.
    AppConfig.debugTermsUrl = 'https://example.com/terms';
    AppConfig.debugPrivacyUrl = 'https://example.com/privacy';
    AppConfig.debugSupportEmail = 'help@example.com';
    VideoPlayerPlatform.instance = _FakeVideoPlatform();
    // wakelock_plus has no host side in tests; answer its pigeon calls.
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final m in ['toggle', 'isEnabled']) {
      messenger.setMockMessageHandler(
        'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.$m',
        (_) async => const StandardMessageCodec().encodeMessage(<Object?>[m == 'isEnabled' ? false : null]),
      );
    }
  });
  tearDownAll(() {
    AppConfig.debugTermsUrl = null;
    AppConfig.debugPrivacyUrl = null;
    AppConfig.debugSupportEmail = null;
  });

  group('English', () {
    for (final d in _devices) {
      for (final scale in _scales) {
        testWidgets(
          '${d.name} @${scale}x',
          (tester) => _runMatrix(tester, d, scale),
          timeout: const Timeout(Duration(minutes: 3)),
        );
      }
    }
  });

  group('Dark Android', () {
    for (final device in [_devices.first, _devices[5], _devices[9]]) {
      final d = _Device(
        '${device.name} dark free',
        device.size,
        device.dpr,
        top: device.top,
        bottom: device.bottom,
        left: device.left,
        right: device.right,
      );
      testWidgets(
        d.name,
        (tester) => _runMatrix(tester, d, d.size.width == 412 ? 1.0 : 2.0, dark: true),
        timeout: const Timeout(Duration(minutes: 3)),
      );
    }
  });

  group('Hindi', () {
    for (final d in _devices) {
      for (final scale in const [1.3, 2.0]) {
        testWidgets(
          '${d.name} @${scale}x hi',
          (tester) => _runMatrix(tester, d, scale, hindi: true),
          timeout: const Timeout(Duration(minutes: 3)),
        );
      }
    }
  });
}
