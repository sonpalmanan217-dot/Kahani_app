/// Motion tokens (Motion.dc.html).
///
/// Fast 120 ms (press) · Base 250 ms (tabs, fades) · Slow 350 ms (screen,
/// shared element) · Sheet 320 ms with a small overshoot · Like pop 300 ms.
/// Spring: damping 18, stiffness 220. Ease-out cubic(.2,.8,.2,1).
/// Reduce motion (`context.reduceMotion`) → fades only.
library;

import 'package:material_ui/material_ui.dart';

class KMotion {
  KMotion._();

  static const fast = Duration(milliseconds: 120);
  static const base = Duration(milliseconds: 250);
  static const slow = Duration(milliseconds: 350);
  static const sheet = Duration(milliseconds: 320);
  static const like = Duration(milliseconds: 300);
  static const imageFade = Duration(milliseconds: 200);

  /// NextUp autoplay countdown.
  static const autoplay = Duration(seconds: 3);

  /// Splash minimum time on first open (kept short: fewer steps to a story).
  static const splash = Duration(milliseconds: 1300);

  /// cubic-bezier(.2,.8,.2,1)
  static const easeOut = Cubic(0.2, 0.8, 0.2, 1);

  /// Small overshoot for sheets and pops: cubic-bezier(.3,1.4,.5,1).
  static const overshoot = Cubic(0.3, 1.4, 0.5, 1);

  /// Spring damping 18, stiffness 220, mass 1.
  static const spring = SpringDescription(mass: 1, stiffness: 220, damping: 18);

  /// Press scale for [Pressable].
  static const pressScale = 0.97;

  /// Like heart peak scale.
  static const likeScale = 1.35;

  // ------------------------------------------------------------- Jump Cut

  /// Toggles, chip fills, icon swaps, and every reduce-motion fade.
  static const micro = Duration(milliseconds: 160);

  /// Poster → first video frame ([PosterVideoStack]).
  static const videoFade = Duration(milliseconds: 180);

  /// Cards rising, numeral rolls, hero landings.
  static const reveal = Duration(milliseconds: 360);

  /// Card → full screen ("Turn the Page").
  static const expand = Duration(milliseconds: 380);

  /// One digit roll in [OdometerText].
  static const odometer = Duration(milliseconds: 300);

  /// Seal Break, streak, crowning (one-shot celebrations).
  static const celebrate = Duration(milliseconds: 900);

  /// Delay between staggered items ([StaggerIn]); at most [staggerMaxItems]
  /// items are staggered and the whole run stays under 600 ms.
  static const staggerStep = Duration(milliseconds: 40);
  static const staggerMaxItems = 8;

  /// One Ken Burns cycle (then it holds).
  static const kenBurns = Duration(seconds: 12);

  /// Entrances: cubic-bezier(.05,.7,.1,1).
  static const emphasized = Cubic(0.05, 0.7, 0.1, 1);

  /// Card → full screen: cubic-bezier(.2,.8,.2,1).
  static const expandCurve = Cubic(0.2, 0.8, 0.2, 1);

  /// Drag-release spring (Shorts first-visit nudge).
  static const dragSpring = SpringDescription(mass: 1, stiffness: 380, damping: 26);

  /// Press scale for cards ≥ 120 dp (small controls keep [pressScale]).
  static const cardPressScale = 0.985;
}

/// Hero tags shared by thumbnails and the player (thumbnail → player zoom).
class HeroTags {
  HeroTags._();
  static String episode(String episodeId) => 'ep-art-$episodeId';
  static String series(String seriesId) => 'series-art-$seriesId';
  static String short(String shortId) => 'short-art-$shortId';
}

/// Use matching Android transitions on both pages. iOS keeps its native
/// interactive edge swipe in KahaniTheme.
class KPageTransitionsBuilder extends PageTransitionsBuilder {
  const KPageTransitionsBuilder();

  static const _android = FadeForwardsPageTransitionsBuilder();

  @override
  Duration get transitionDuration => KMotion.base;

  @override
  Duration get reverseTransitionDuration => KMotion.base;

  // Home uses KFadeRoute. It needs the incoming page's outgoing transition
  // so its text clears before the next screen comes into focus.
  @override
  DelegatedTransitionBuilder get delegatedTransition => _outgoing;

  static Widget? _outgoing(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    bool allowSnapshotting,
    Widget? child,
  ) {
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) return null;
    return _android.delegatedTransition?.call(context, animation, secondaryAnimation, allowSnapshotting, child);
  }

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      return FadeTransition(opacity: animation, child: child);
    }
    return _android.buildTransitions(route, context, animation, secondaryAnimation, child);
  }
}

/// Route used for full-screen video (player, FromInsta, ad break): black
/// background and a pure fade so the Hero zoom carries the motion.
class KFadeRoute<T> extends PageRouteBuilder<T> {
  KFadeRoute({required WidgetBuilder builder, super.settings, super.opaque, super.fullscreenDialog})
    : super(
        transitionDuration: KMotion.slow,
        reverseTransitionDuration: KMotion.base,
        pageBuilder: (context, _, _) => builder(context),
        transitionsBuilder: (context, animation, _, child) => FadeTransition(
          opacity: CurvedAnimation(parent: animation, curve: KMotion.easeOut),
          child: child,
        ),
      );
}
