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
import 'package:kahani/screens/insta/reel_code.dart';
import 'package:kahani/screens/library/my_list_screen.dart';
import 'package:kahani/screens/money/premium_screen.dart';
import 'package:kahani/screens/money/unlock_sheet.dart';
import 'package:kahani/screens/onboarding/interests_screen.dart';
import 'package:kahani/screens/onboarding/login_screen.dart';
import 'package:kahani/screens/player/ad_break_screen.dart';
import 'package:kahani/screens/player/next_up_overlay.dart';
import 'package:kahani/screens/player/player_screen.dart';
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

Future<void> _runMatrix(WidgetTester tester, _Device d, double scale, {bool hindi = false}) async {
  final run = _Run(tester, d, scale, hindi: hindi);
  final previousOnError = FlutterError.onError;
  FlutterError.onError = run.record;
  final s = hindi ? S.hi : S.en;
  try {
    // Phones: dark posters + notch. bootApp sets a 390x844 view; override it.
    await bootApp(
      tester,
      storage: returningViewer,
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
          if (tab == AppTab.myList) {
            await run.scrollAll();
            await run.tapText(s.tabDownloads);
            await run.scrollAll();
            await run.tapText(s.tabHistory);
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

    // First-run Terms notice on Series / FromInsta / Interests (accepted on
    // leave, so shown again for each).
    Future<void> forgetLegal() => run.ctx.read<UserPrefs>().debugForgetLegal();

    await run.visit('series', () async {
      await forgetLegal();
      if (hindi) {
        await run.push(const SeriesScreen(seriesId: 'mahabharat-untold'));
      } else {
        unawaited(AppNav.openSeries(run.ctx, 'mahabharat-untold'));
        await advance(tester, const Duration(milliseconds: 1200));
      }
      await run.scrollAll();
    }, shows: find.byType(SeriesScreen));

    Future<void> openPlayer() async {
      if (hindi) {
        await run.push(const PlayerScreen(episodeId: 'mahabharat-untold-09'));
      } else {
        unawaited(AppNav.openPlayer(run.ctx, 'mahabharat-untold-09'));
      }
      await advance(tester, const Duration(seconds: 2));
    }

    await run.visit('player', () async {
      await openPlayer();
      // Expand the summary ("more").
      await run.tapText(s.more);
    }, shows: find.byType(PlayerScreen));

    await run.visit('player episodes sheet', () async {
      await openPlayer();
      await run.tapText(s.episodes);
      await advance(tester, const Duration(milliseconds: 800));
      await run.scrollAll();
    }, shows: find.byType(PlayerScreen));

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
      await run.scrollAll();
    }, shows: find.byType(NextUpOverlay));

    await run.visit('ad-break (fallback)', () async {
      await run.push(const AdBreakScreen(nextEpisodeId: 'mahabharat-untold-10', previewFallback: true));
      await advance(tester, const Duration(seconds: 1));
    }, shows: find.byType(AdBreakScreen));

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

    await run.visit('premium', () async {
      await run.push(const PremiumScreen());
      await run.scrollAll();
    }, shows: find.byType(PremiumScreen));

    for (final id in ['mahabharat-untold-11', 'monsoon-letters-04']) {
      await run.visit('unlock sheet $id', () async {
        if (hindi) {
          unawaited(
            showKSheet<bool>(
              run.ctx,
              builder: (_) => StringsScope(
                strings: S.hi,
                child: UnlockSheet(episodeId: id),
              ),
            ),
          );
        } else {
          unawaited(AppNav.showUnlockSheet(run.ctx, id));
        }
        await advance(tester, const Duration(milliseconds: 1200));
        await run.scrollAll();
      }, shows: find.byType(UnlockSheet));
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
      await forgetLegal();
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
      await forgetLegal();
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
