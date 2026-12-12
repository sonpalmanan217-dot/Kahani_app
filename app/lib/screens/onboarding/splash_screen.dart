import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../app/qa_screens.dart';
import '../../app/routes.dart';
import '../../design/widgets/widgets.dart';
import '../../l10n/strings.dart';
import '../../state/user_prefs.dart';
import 'onboarding_widgets.dart';

/// 01 Splash (design `Splash`): the arch logo pops in (scale .4 → 1.08 → 1,
/// 700 ms), the wordmark + tagline rise in, a thin saffron bar loads, and
/// after [KMotion.splash] (1.3 s, first open) or ~0.9 s (returning viewers) we
/// route on (`AppNav.afterSplash`, exactly once).
class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> with TickerProviderStateMixin {
  late final AnimationController _logo = AnimationController(vsync: this, duration: const Duration(milliseconds: 700));
  late final AnimationController _load = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));

  // Logo keyframes: 0% scale .4 / opacity 0 → 60% scale 1.08 / opacity 1 → 100% scale 1.
  late final Animation<double> _logoScale = TweenSequence<double>([
    TweenSequenceItem(tween: Tween(begin: 0.4, end: 1.08).chain(CurveTween(curve: KMotion.easeOut)), weight: 60),
    TweenSequenceItem(tween: Tween(begin: 1.08, end: 1.0).chain(CurveTween(curve: Curves.easeInOut)), weight: 40),
  ]).animate(_logo);
  late final Animation<double> _logoFade = CurvedAnimation(parent: _logo, curve: const Interval(0, 0.6));
  late final Animation<double> _loadT = CurvedAnimation(parent: _load, curve: Curves.easeInOut);

  bool _routed = false;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    // Returning viewers only want their story: a short brand beat is enough
    // (the logo pop takes 700 ms).
    final returning = context.read<UserPrefs>().onboardingDone;
    if (returning) _load.duration = const Duration(milliseconds: 700);
    if (context.reduceMotion) {
      _logo.value = 1;
      _load.value = 1;
    } else {
      _logo.forward();
      Future<void>.delayed(Duration(milliseconds: returning ? 100 : 400), () {
        if (mounted) _load.forward();
      });
    }
    Future<void>.delayed(returning ? const Duration(milliseconds: 900) : KMotion.splash, _goNext);
  }

  void _goNext() {
    // Design QA (`?screen=splash`): stay on the splash for the screenshot.
    if (QaScreens.requested == 'splash') return;
    if (!mounted || _routed) return;
    _routed = true;
    AppNav.afterSplash(context);
  }

  @override
  void dispose() {
    _logo.dispose();
    _load.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final s = S.of(context);
    final reduce = context.reduceMotion;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final bottom = MediaQuery.paddingOf(context).bottom;

    final logo = reduce
        ? FadeTransition(
            opacity: _logoFade,
            child: KahaniLogo(height: 128, color: c.primary),
          )
        : FadeTransition(
            opacity: _logoFade,
            child: ScaleTransition(
              scale: _logoScale,
              child: KahaniLogo(height: 128, color: c.primary),
            ),
          );

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: (dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark).copyWith(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: c.bg,
      ),
      child: Scaffold(
        backgroundColor: c.bg,
        body: Semantics(
          label: '${s.appName}. ${s.tagline}',
          child: ExcludeSemantics(
            child: Stack(
              fit: StackFit.expand,
              children: [
                Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        RepaintBoundary(child: logo),
                        const SizedBox(height: 20),
                        RiseIn(
                          delay: const Duration(milliseconds: 350),
                          duration: const Duration(milliseconds: 500),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                s.appName,
                                maxLines: 1,
                                textAlign: TextAlign.center,
                                style: KText.display.copyWith(
                                  fontSize: 40,
                                  height: 52 / 40,
                                  letterSpacing: -0.8,
                                  color: c.ink,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                s.tagline,
                                maxLines: 2,
                                textAlign: TextAlign.center,
                                overflow: TextOverflow.ellipsis,
                                style: KText.body.copyWith(color: c.inkMuted),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                Positioned(
                  left: 24,
                  right: 24,
                  bottom: 56 + bottom * 0.5,
                  child: Center(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(KRadius.full),
                      child: SizedBox(
                        width: 64,
                        height: 4,
                        child: ColoredBox(
                          color: c.border,
                          child: AnimatedBuilder(
                            animation: _loadT,
                            builder: (_, _) => FractionallySizedBox(
                              alignment: Alignment.centerLeft,
                              widthFactor: _loadT.value,
                              child: ColoredBox(color: c.primary),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
