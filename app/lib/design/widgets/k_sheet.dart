import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../motion.dart';
import '../tokens.dart';
import 'content_width.dart';
import 'k_stage.dart';

/// Shows a bottom sheet that slides up with a small overshoot (320 ms),
/// 28 px top corners, a drag handle, and safe-area padding.
///
/// [dark] = a dark-stage sheet (over the player / NextUp / Shorts): the
/// content gets the dark theme ([KStage]); otherwise it follows the theme.
/// Returns what the sheet pops with.
Future<T?> showKSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  bool dark = false,
  bool isDismissible = true,
  bool showHandle = true,
  bool useRootNavigator = true,
}) {
  final reduce = context.reduceMotion;
  return Navigator.of(context, rootNavigator: useRootNavigator).push<T>(
    _KSheetRoute<T>(
      builder: builder,
      dark: dark,
      dismissible: isDismissible,
      showHandle: showHandle,
      reduceMotion: reduce,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    ),
  );
}

class _KSheetRoute<T> extends PopupRoute<T> {
  _KSheetRoute({
    required this.builder,
    required this.dark,
    required this.dismissible,
    required this.showHandle,
    required this.reduceMotion,
    required this.barrierLabel,
  });

  final WidgetBuilder builder;
  final bool dark;
  final bool dismissible;
  final bool showHandle;
  final bool reduceMotion;

  @override
  final String? barrierLabel;

  @override
  Color? get barrierColor => const Color(0x8C000000);

  @override
  bool get barrierDismissible => dismissible;

  @override
  Duration get transitionDuration => KMotion.sheet;

  @override
  Duration get reverseTransitionDuration => KMotion.base;

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) {
    return KBottomSheet(
      dark: dark,
      showHandle: showHandle,
      onDismiss: dismissible ? () => Navigator.of(context).maybePop() : null,
      child: Builder(builder: builder),
    );
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondary,
    Widget child,
  ) {
    if (reduceMotion) return FadeTransition(opacity: animation, child: child);
    final curved = CurvedAnimation(parent: animation, curve: KMotion.overshoot, reverseCurve: Curves.easeInCubic);
    return Align(
      alignment: Alignment.bottomCenter,
      child: SlideTransition(
        position: Tween(begin: const Offset(0, 1), end: Offset.zero).animate(curved),
        child: child,
      ),
    );
  }
}

/// Sheet chrome (also usable inline). Drag down to dismiss.
class KBottomSheet extends StatefulWidget {
  const KBottomSheet({super.key, required this.child, this.dark = false, this.showHandle = true, this.onDismiss});

  final Widget child;
  final bool dark;
  final bool showHandle;
  final VoidCallback? onDismiss;

  @override
  State<KBottomSheet> createState() => _KBottomSheetState();
}

class _KBottomSheetState extends State<KBottomSheet> {
  double _drag = 0;

  @override
  Widget build(BuildContext context) {
    if (widget.dark && context.colors.isLight) {
      // Re-enter with the dark palette so `context.colors` below is dark.
      return KStage(child: Builder(builder: _sheet));
    }
    return _sheet(context);
  }

  Widget _sheet(BuildContext context) {
    final c = context.colors;
    // Paper sheets on light; the raised warm-black surface on dark (and on
    // every dark stage).
    final onSurface = !c.isLight;
    final bg = onSurface ? c.surface : c.bg;
    final handle = c.inkMuted.withValues(alpha: 0.42);
    final media = MediaQuery.of(context);
    // Content budget: 92% of the room above the keyboard, never under the
    // status bar. Same as before while the keyboard is down.
    final kb = media.viewInsets.bottom;
    final above = media.size.height - kb;
    final maxHeight = math.max(0.0, math.min(above * 0.92, above - media.padding.top)) + kb;
    return Align(
      alignment: Alignment.bottomCenter,
      child: Transform.translate(
        offset: Offset(0, _drag),
        child: GestureDetector(
          onVerticalDragUpdate: widget.onDismiss == null
              ? null
              : (d) => setState(() => _drag = (_drag + d.delta.dy).clamp(0, 600)),
          onVerticalDragCancel: () => setState(() => _drag = 0),
          onVerticalDragEnd: widget.onDismiss == null
              ? null
              : (d) {
                  if (_drag > 120 || (d.primaryVelocity ?? 0) > 700) {
                    widget.onDismiss!();
                  } else {
                    setState(() => _drag = 0);
                  }
                },
          // Tablets: a centred sheet, not a 1200 px wide one.
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: KContentWidth.sheetMaxWidth),
            child: Material(
              color: bg,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(KRadius.sheet)),
              clipBehavior: Clip.antiAlias,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: maxHeight),
                child: Padding(
                  padding: EdgeInsets.only(bottom: media.viewInsets.bottom + media.padding.bottom),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (widget.showHandle)
                        Center(
                          child: Container(
                            margin: const EdgeInsets.only(top: 10, bottom: 6),
                            width: 36,
                            height: 4,
                            decoration: BoxDecoration(color: handle, borderRadius: BorderRadius.circular(2)),
                          ),
                        ),
                      Flexible(
                        child: DefaultTextStyle.merge(
                          style: TextStyle(color: c.ink),
                          child: onSurface ? _RaisedInputs(child: widget.child) : widget.child,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Inputs on a surface-coloured sheet use the raised fill so they show.
class _RaisedInputs extends StatelessWidget {
  const _RaisedInputs({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.colors;
    return Theme(
      data: theme.copyWith(inputDecorationTheme: theme.inputDecorationTheme.copyWith(fillColor: c.surfaceRaised)),
      child: child,
    );
  }
}
