import 'package:material_ui/material_ui.dart';

import '../haptics.dart';
import '../motion.dart';
import '../tokens.dart';

/// Anything tappable: scales to 97% while pressed (pass
/// `scale: KMotion.cardPressScale` (0.985) for cards ≥ 120 dp), settles back in
/// 120 ms, and gives a selection tick (a light impact with [strongHaptic];
/// a medium one on long press). Haptics go through [KHaptics]. Use instead
/// of InkWell (no ripples).
class Pressable extends StatefulWidget {
  const Pressable({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.onDoubleTap,
    this.onTapDown,
    this.scale = KMotion.pressScale,
    this.haptic = true,
    this.strongHaptic = false,
    this.semanticLabel,
    this.button = true,
    this.behavior = HitTestBehavior.opaque,
    this.onLongPressHaptic = true,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onDoubleTap;

  /// The finger went down (before [onTap]): e.g. warm the media socket
  /// (NetWarmup.warmNow) for a card that starts playback.
  final VoidCallback? onTapDown;
  final double scale;
  final bool haptic;

  /// Light impact instead of the subtle selection click. For primary CTAs
  /// only; chips, tabs, rows and toggles keep the selection click.
  final bool strongHaptic;
  final String? semanticLabel;
  final bool button;
  final HitTestBehavior behavior;

  /// Medium haptic when [onLongPress] fires (peek).
  final bool onLongPressHaptic;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool _down = false;

  bool get _enabled => widget.onTap != null || widget.onLongPress != null || widget.onDoubleTap != null;

  void _set(bool v) {
    if (_down != v && mounted) setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) {
    final reduce = context.reduceMotion;
    Widget child = AnimatedScale(
      scale: _down && !reduce ? widget.scale : 1,
      duration: KMotion.fast,
      curve: Curves.easeOutCubic,
      child: AnimatedOpacity(opacity: _down && reduce ? 0.7 : 1, duration: KMotion.fast, child: widget.child),
    );
    if (!_enabled) return child;
    child = GestureDetector(
      behavior: widget.behavior,
      onTapDown: (_) {
        _set(true);
        widget.onTapDown?.call();
      },
      onTapUp: (_) => _set(false),
      onTapCancel: () => _set(false),
      onTap: widget.onTap == null
          ? null
          : () {
              if (widget.haptic) {
                widget.strongHaptic ? KHaptics.light() : KHaptics.selection();
              }
              widget.onTap!();
            },
      onLongPress: widget.onLongPress == null
          ? null
          : () {
              _set(false);
              if (widget.onLongPressHaptic) KHaptics.medium();
              widget.onLongPress!();
            },
      onDoubleTap: widget.onDoubleTap,
      child: child,
    );
    return Semantics(button: widget.button, label: widget.semanticLabel, child: child);
  }
}
