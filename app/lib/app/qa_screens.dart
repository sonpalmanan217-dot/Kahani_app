/// Design-QA launcher (web): `?screen=<name>` opens one screen directly so
/// every screen can be screenshotted and compared with the designs.
///
/// Compiled in only with `--dart-define=KAHANI_QA=true`; in every other build
/// [QaScreens.enabled] is a const `false` and this code is tree-shaken away.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../design/widgets/widgets.dart';
import '../screens/player/ad_break_screen.dart';
import '../screens/player/next_up_overlay.dart';
import '../state/catalog.dart';
import '../state/user_prefs.dart';
import 'routes.dart';
import 'shell.dart';

class QaScreens {
  QaScreens._();

  /// Off unless the build passes `--dart-define=KAHANI_QA=true`.
  static const enabled = bool.fromEnvironment('KAHANI_QA');

  /// The requested screen (`?screen=home`), or null.
  static String? get requested {
    if (!enabled) return null;
    final q = Uri.base.queryParameters['screen'];
    return q == null || q.isEmpty ? null : q;
  }

  /// Player / Shorts show the poster instead of loading the demo video (the
  /// sample clips are landscape and would not look like the 9:16 designs);
  /// `?video=1` loads the real video.
  static bool get posterOnly => enabled && Uri.base.queryParameters['video'] != '1';

  /// The designs are 390x844 iPhone frames with a 44 pt status bar; the
  /// browser has no safe area, so QA builds simulate it (`?inset=0` turns
  /// it off, `?bottom=34` adds a home-indicator inset).
  static MediaQueryData simulateDevice(MediaQueryData mq) {
    if (!enabled) return mq;
    final q = Uri.base.queryParameters;
    final top = double.tryParse(q['inset'] ?? '') ?? 44;
    final bottom = double.tryParse(q['bottom'] ?? '') ?? 0;
    final pad = EdgeInsets.only(top: top, bottom: bottom);
    return mq.copyWith(padding: pad, viewPadding: pad);
  }

  static bool _launched = false;

  /// True once, for the app's first route, when a screen was requested (later
  /// pushes of the splash route open the real splash).
  static bool claimLaunch() {
    if (requested == null || _launched) return false;
    return _launched = true;
  }

  static Route<dynamic> route(RouteSettings s) =>
      PageRouteBuilder<void>(settings: s, pageBuilder: (_, _, _) => const _QaLauncher());
}

class _QaLauncher extends StatefulWidget {
  const _QaLauncher();

  @override
  State<_QaLauncher> createState() => _QaLauncherState();
}

class _QaLauncherState extends State<_QaLauncher> {
  static const _series = 'mahabharat-untold';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_go()));
  }

  Future<void> _go() async {
    final q = Uri.base.queryParameters;
    final screen = QaScreens.requested ?? 'home';
    final prefs = context.read<UserPrefs>();
    final catalog = context.read<Catalog>();
    final shell = context.read<ShellController>();
    final nav = Navigator.of(context);
    await prefs.setThemeMode(q['theme'] == 'dark' ? ThemeMode.dark : ThemeMode.light);
    await prefs.setLanguage(q['lang'] == 'hi' ? 'hi' : 'en');
    await catalog.whenReady();
    final onboarding = {'splash', 'language', 'interests', 'login'}.contains(screen);
    // The Interests design shows three picks.
    if (screen == 'interests') await prefs.setInterests(['mythology', 'suspense', 'facts']);
    if (!onboarding) {
      await prefs.completeOnboarding();
      if (prefs.interests.isEmpty) await prefs.setInterests(['mythology', 'suspense', 'facts']);
      // A little history so Continue watching / My List / streak have content.
      // FromInsta is a first open from a link: no history (shows "New here?").
      if (prefs.inProgressIds.isEmpty && screen != 'frominsta') {
        for (var i = 1; i <= 8; i++) {
          await prefs.markCompleted('$_series-0$i');
        }
        prefs.saveProgress('$_series-09', const Duration(seconds: 68));
        prefs.saveProgress('last-train-02', const Duration(seconds: 40));
        prefs.saveProgress('monsoon-letters-01', const Duration(seconds: 25));
      }
      if (prefs.myList.isEmpty) {
        for (final id in [_series, 'last-train', 'hill-road-house', 'monsoon-letters']) {
          await prefs.toggleMyList(id);
        }
      }
    }
    if (!mounted) return;
    final ctx = nav.context;
    // The navigator's own context outlives this launcher route.
    // ignore_for_file: use_build_context_synchronously
    void shellTab(AppTab t) {
      shell.tab = t;
      unawaited(nav.pushReplacementNamed(Routes.shell));
    }

    switch (screen) {
      case 'splash':
        unawaited(nav.pushReplacementNamed(Routes.splash));
      case 'language':
        unawaited(nav.pushReplacementNamed(Routes.language));
      case 'interests':
        unawaited(nav.pushReplacementNamed(Routes.interests));
      case 'login':
        unawaited(nav.pushReplacementNamed(Routes.login, arguments: const LoginArgs(onboarding: true)));
      case 'shorts':
        shellTab(AppTab.shorts);
      case 'mylist':
        shellTab(AppTab.myList);
      case 'profile':
        shellTab(AppTab.profile);
      case 'series':
        shellTab(AppTab.home);
        unawaited(AppNav.openSeries(ctx, q['id'] ?? _series));
      case 'player':
        shellTab(AppTab.home);
        unawaited(AppNav.openPlayer(ctx, q['id'] ?? '$_series-09'));
      case 'nextup':
        unawaited(nav.pushReplacement(MaterialPageRoute<void>(builder: (_) => const _QaNextUp())));
      case 'adbreak':
        // No ads on web: show the fallback layout the app uses while the
        // native ad slot loads.
        shellTab(AppTab.home);
        unawaited(
          nav.push(
            MaterialPageRoute<void>(
              builder: (_) => AdBreakScreen(nextEpisodeId: q['id'] ?? '$_series-10', previewFallback: true),
            ),
          ),
        );
      case 'unlock':
        shellTab(AppTab.home);
        unawaited(AppNav.showUnlockSheet(ctx, q['id'] ?? '$_series-11'));
      case 'premium':
        shellTab(AppTab.home);
        unawaited(AppNav.openPremium(ctx));
      case 'search':
        shellTab(AppTab.home);
        unawaited(AppNav.openSearch(ctx, query: q['q'] ?? 'K482'));
      case 'frominsta':
        shellTab(AppTab.home);
        unawaited(AppNav.openFromInsta(ctx, q['id'] ?? '$_series-02'));
      case 'share':
        shellTab(AppTab.home);
        unawaited(AppNav.openPlayer(ctx, q['id'] ?? '$_series-09'));
        await Future<void>.delayed(const Duration(milliseconds: 900));
        if (ctx.mounted) unawaited(AppNav.showShareSheet(ctx, q['id'] ?? '$_series-09'));
      default:
        shellTab(AppTab.home);
    }
  }

  @override
  Widget build(BuildContext context) => ColoredBox(color: context.colors.bg);
}

/// The player's end state: the last frame (poster) with Next Up on top.
/// Animations run for a moment (card rise, image fade-in) and then freeze,
/// so the 3-second countdown stays near its start for the screenshot.
class _QaNextUp extends StatefulWidget {
  const _QaNextUp();

  @override
  State<_QaNextUp> createState() => _QaNextUpState();
}

class _QaNextUpState extends State<_QaNextUp> {
  bool _ready = false;
  bool _ticking = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_ready) return;
    // Decode the posters first so they are on screen before the freeze.
    final catalog = context.read<Catalog>();
    final ep = catalog.episodeById('mahabharat-untold-09')!;
    final next = catalog.nextAfter(ep);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final providers = [
      KImage.provider(ep.poster, cacheWidth: 360),
      if (next != null) KImage.provider(next.poster, cacheWidth: (96 * dpr).round()),
    ].nonNulls;
    unawaited(
      Future.wait([for (final p in providers) precacheImage(p, context)]).whenComplete(() {
        if (!mounted) return;
        setState(() => _ready = true);
        Future<void>.delayed(const Duration(milliseconds: 900), () {
          if (mounted) setState(() => _ticking = false);
        });
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final catalog = context.watch<Catalog>();
    final ep = catalog.episodeById('mahabharat-untold-09')!;
    if (!_ready) return const ColoredBox(color: Colors.black);
    return Material(
      color: Colors.black,
      child: TickerMode(
        enabled: _ticking,
        child: NextUpOverlay(
          finished: ep,
          next: catalog.nextAfter(ep),
          autoplay: true,
          onPlayNext: () {},
          onClose: () {},
          onShare: () {},
        ),
      ),
    );
  }
}
