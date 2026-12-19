import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../app/qa_screens.dart';
import '../../app/routes.dart';
import '../../design/widgets/widgets.dart';
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../state/catalog.dart';
import '../../state/user_prefs.dart';

/// 01 Splash (Jump Cut, follows the theme: paper by default). The diya mark
/// fills up from the bottom over a soft ember glow, the wordmark and a light
/// italic tagline rise in, and a thin ember line loads. Everything fits
/// inside the existing time: [KMotion.splash] (1.3 s, first open) or ~0.9 s
/// (returning viewers), then `AppNav.afterSplash` exactly once.
///
/// The first 200 ms fade from the native launch colour (white / black by the
/// phone's setting) to the page colour, so there is no flash.
class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> with TickerProviderStateMixin {
  /// 0 → 1 over the splash: drives the fill (0-500 ms), the glow and the
  /// wordmark (450-750 ms). One controller, one ticker.
  late final AnimationController _intro = AnimationController(vsync: this, duration: const Duration(milliseconds: 750));

  /// Native launch colour → page colour (first 200 ms).
  late final AnimationController _bg = AnimationController(vsync: this, duration: const Duration(milliseconds: 200));

  /// The thin ember loading line.
  late final AnimationController _load = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));

  bool _returning = false;
  bool _routed = false;
  bool _started = false;

  // First open: fill 0-500 ms, glow 0-500 ms, words 450-750 ms.
  late final Animation<double> _fill = CurvedAnimation(
    parent: _intro,
    curve: const Interval(0, 500 / 750, curve: KMotion.emphasized),
  );
  late final Animation<double> _glow = CurvedAnimation(
    parent: _intro,
    curve: const Interval(0, 500 / 750, curve: Curves.easeOut),
  );
  late final Animation<double> _words = CurvedAnimation(
    parent: _intro,
    curve: const Interval(450 / 750, 1, curve: KMotion.emphasized),
  );
  late final Animation<double> _loadT = CurvedAnimation(parent: _load, curve: Curves.easeInOut);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    // Returning viewers only want their story: a short brand beat is enough.
    _returning = context.read<UserPrefs>().onboardingDone;
    final reduce = context.reduceMotion;
    if (reduce) {
      _bg.value = 1;
      _intro.value = 1;
      _load.value = 1;
    } else {
      _bg.forward();
      if (_returning) {
        // Mark already full and the words already set: only the glow warms
        // up (300 ms).
        _intro.duration = const Duration(milliseconds: 300);
        _load.duration = const Duration(milliseconds: 700);
      }
      _intro.forward();
      Future<void>.delayed(Duration(milliseconds: _returning ? 100 : 400), () {
        if (mounted) _load.forward();
      });
    }
    Future<void>.delayed(const Duration(milliseconds: 300), _precache);
    Future<void>.delayed(_returning ? const Duration(milliseconds: 900) : KMotion.splash, _goNext);
  }

  /// Fire-and-forget warm-up of the next screen's art (never awaited, never
  /// delays routing): Home's first posters for returning viewers, the genre
  /// tiles for a first open. Decode widths match what those screens draw
  /// ([KImage.cacheWidthFor]; KImage rounds to the same steps). Runs with
  /// whatever the catalog has by now (the genre tiles are bundled, so a
  /// first open without a catalog still warms them); the full warm-up runs
  /// again when the catalog arrives.
  void _precache() {
    if (!mounted) return;
    final catalog = context.read<Catalog>();
    final prefs = context.read<UserPrefs>();
    final screenW = MediaQuery.sizeOf(context).width;
    final jobs = <(String, double)>[];
    if (_returning) {
      final pick = catalog.todaysPick(prefs.interests);
      if (pick != null) jobs.add((_art(catalog, pick), screenW - 32));
      for (final e in catalog.fromInstagram.take(3)) {
        jobs.add((e.poster, 132));
      }
      final resume = catalog.continueWatching(prefs).firstOrNull;
      if (resume != null) jobs.add((_art(catalog, resume), 60));
    } else {
      final tileW = (math.min(screenW, 600) - 40 - 24) / 3;
      final tiles = catalog.genres.isNotEmpty
          ? [for (final g in catalog.genres.take(9)) g.artOrAsset]
          : [for (final id in Genre.bundledArtIds) Genre.bundledArt(id)];
      for (final src in tiles) {
        jobs.add((src, tileW));
      }
    }
    for (final (src, w) in jobs) {
      final p = KImage.provider(src, cacheWidth: KImage.cacheWidthFor(context, w));
      // A failure is dropped from the cache so the screen's own load retries.
      if (p != null) precacheImage(p, context, onError: (_, _) => p.evict().ignore());
    }
  }

  static String _art(Catalog catalog, Episode e) =>
      e.poster.isNotEmpty ? e.poster : (catalog.seriesById(e.seriesId)?.poster ?? '');

  void _goNext() {
    // Design QA (`?screen=splash`): stay on the splash for the screenshot.
    if (QaScreens.requested == 'splash') return;
    if (!mounted || _routed) return;
    _routed = true;
    AppNav.afterSplash(context);
  }

  @override
  void dispose() {
    _intro.dispose();
    _bg.dispose();
    _load.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final s = S.of(context);
    final bottom = MediaQuery.paddingOf(context).bottom;
    final size = MediaQuery.sizeOf(context);
    final native = MediaQuery.platformBrightnessOf(context) == Brightness.light ? Colors.white : Colors.black;
    // Smaller mark on short (landscape) windows.
    final logoH = size.height < 480 ? 72.0 : 96.0;
    final fill = _returning ? const AlwaysStoppedAnimation(1.0) : _fill;

    final logo = SizedBox(
      width: 200,
      height: logoH + 40,
      child: Stack(
        alignment: Alignment.center,
        clipBehavior: Clip.none,
        children: [
          // Ember glow behind the mark (opacity 0 → .5).
          Positioned(
            left: -20,
            right: -20,
            top: -40,
            bottom: -40,
            child: Center(
              child: AnimatedBuilder(
                animation: _glow,
                builder: (_, _) => KEmberGlow(size: 200 + (logoH - 96), opacity: 0.5 * _glow.value),
              ),
            ),
          ),
          KahaniLogoFill(height: logoH, fill: fill),
        ],
      ),
    );

    final words = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          s.appName,
          maxLines: 1,
          textAlign: TextAlign.center,
          textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3),
          style: KText.forText(
            KText.display.copyWith(fontSize: 34, height: 42 / 34, letterSpacing: -0.4, color: c.ink),
            s.appName,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          s.tagline,
          maxLines: 2,
          textAlign: TextAlign.center,
          overflow: TextOverflow.ellipsis,
          style: KText.forText(KText.captionSoft.copyWith(fontSize: 15, height: 22 / 15, color: c.inkMuted), s.tagline),
        ),
      ],
    );

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: (c.isLight ? SystemUiOverlayStyle.dark : SystemUiOverlayStyle.light).copyWith(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: c.bg,
      ),
      child: AnimatedBuilder(
        animation: _bg,
        builder: (context, child) =>
            ColoredBox(color: Color.lerp(native, c.bg, Curves.easeOut.transform(_bg.value))!, child: child),
        child: Material(
          type: MaterialType.transparency,
          child: Semantics(
            label: '${s.appName}. ${s.tagline}',
            child: ExcludeSemantics(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  const Positioned.fill(child: KGrain()),
                  Center(
                    child: SingleChildScrollView(
                      physics: const NeverScrollableScrollPhysics(),
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      // Optical centre: the mark sits 40 dp above the middle.
                      child: Padding(
                        padding: EdgeInsets.only(bottom: size.height < 480 ? 0 : 80),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            RepaintBoundary(child: logo),
                            const SizedBox(height: 4),
                            if (_returning)
                              words
                            else
                              AnimatedBuilder(
                                animation: _words,
                                child: words,
                                builder: (_, child) => Opacity(
                                  opacity: _words.value,
                                  child: Transform.translate(offset: Offset(0, 8 * (1 - _words.value)), child: child),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    left: 24,
                    right: 24,
                    bottom: 56 + bottom * 0.5,
                    child: Center(
                      child: SizedBox(width: 72, child: EmberProgress(listenable: _loadT, height: 3, radius: 2)),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
