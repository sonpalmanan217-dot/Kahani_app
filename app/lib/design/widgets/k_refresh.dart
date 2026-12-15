import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoSliverRefreshControl, RefreshIndicatorMode;
import 'package:flutter/foundation.dart' show clampDouble;
import 'package:material_ui/material_ui.dart';

import '../tokens.dart';

/// Pull-to-refresh for a plain scroll view: saffron arrow on a raised disc,
/// floating over the content. A bouncing [CustomScrollView] (Home) uses
/// [KRefreshSliver] instead, so the disc never sits on the header.
class KRefresh extends StatelessWidget {
  const KRefresh({super.key, required this.onRefresh, required this.child});

  final Future<void> Function() onRefresh;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return RefreshIndicator(
      onRefresh: onRefresh,
      color: c.primary,
      backgroundColor: c.surfaceRaised,
      strokeWidth: 2.5,
      displacement: 56,
      child: child,
    );
  }
}

/// Pull-to-refresh as the first sliver of a bouncing [CustomScrollView].
///
/// The pull opens a gap above the content and the indicator (the same
/// saffron arrow on a raised disc as [KRefresh]) rides in it, just above
/// the content: never over the header, the hero or the status bar. The gap
/// holds while [onRefresh] runs, then closes with the scroll's own bounce,
/// so the page never jumps. One indicator, nothing else shows a loader for
/// a pull.
class KRefreshSliver extends StatelessWidget {
  const KRefreshSliver({super.key, required this.onRefresh});

  final Future<void> Function() onRefresh;

  /// Height of the gap while refreshing.
  static const extent = 64.0;

  /// Pull distance that starts a refresh.
  static const trigger = 100.0;

  /// Space between the disc and the content under it.
  static const _gap = 10.0;

  @override
  Widget build(BuildContext context) => CupertinoSliverRefreshControl(
    refreshTriggerPullDistance: trigger,
    refreshIndicatorExtent: extent,
    onRefresh: onRefresh,
    builder: _indicator,
  );

  static Widget _indicator(
    BuildContext context,
    RefreshIndicatorMode mode,
    double pulled,
    double trigger,
    double extent,
  ) {
    if (mode == RefreshIndicatorMode.inactive) return const SizedBox.shrink();
    final c = context.colors;
    final busy = mode != RefreshIndicatorMode.drag;
    // Grows in with the pull; shrinks away as the gap closes after a refresh.
    final reveal = clampDouble(pulled / (mode == RefreshIndicatorMode.done ? extent : trigger), 0, 1);
    final t = mode == RefreshIndicatorMode.armed || mode == RefreshIndicatorMode.refresh
        ? 1.0
        : Curves.easeOut.transform(reveal);
    Widget disc = RefreshProgressIndicator(
      key: const ValueKey('k-refresh'),
      value: busy ? null : 0.75 * reveal,
      color: c.primary,
      backgroundColor: c.surfaceRaised,
      strokeWidth: 2.5,
      semanticsLabel: Localizations.of<MaterialLocalizations>(
        context,
        MaterialLocalizations,
      )?.refreshIndicatorSemanticLabel,
    );
    if (!context.reduceMotion) disc = Transform.scale(scale: 0.6 + 0.4 * t, child: disc);
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned(
          left: 0,
          right: 0,
          bottom: _gap,
          child: Center(
            child: Opacity(opacity: t, child: disc),
          ),
        ),
      ],
    );
  }
}
