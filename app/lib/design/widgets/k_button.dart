import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../motion.dart';
import '../tokens.dart';
import 'badges.dart';
import 'pressable.dart';

enum KButtonVariant {
  /// Saffron fill (Play, Continue, Send code).
  primary,

  /// Surface fill, ink text (My List, Cancel).
  secondary,

  /// Gold fill (Premium only).
  gold,

  /// White fill, black text (on black screens: "Play now").
  light,

  /// Translucent white on video ("Cancel" on NextUp).
  glass,

  /// Text only.
  text,
}

/// 52-high button, 14 radius, 15/22 semibold label. [height] is a minimum,
/// so the label can grow with text scaling. With `expand: false` the button
/// hugs its label (at least [minWidth], 120 by default) instead of
/// stretching; pass a smaller [minWidth] for compact inline pills.
class KButton extends StatelessWidget {
  const KButton({
    super.key,
    required this.label,
    this.onTap,
    this.variant = KButtonVariant.primary,
    this.icon,
    this.leading,
    this.expand = true,
    this.busy = false,
    this.height = KSize.buttonHeight,
    this.minWidth = 120,
  });

  final String label;
  final VoidCallback? onTap;
  final KButtonVariant variant;
  final IconData? icon;

  /// Custom leading widget (e.g. Google "G"); overrides [icon].
  final Widget? leading;
  final bool expand;

  /// Shows a pulsing label and ignores taps (no spinners).
  final bool busy;
  final double height;

  /// Minimum width when `expand: false`.
  final double minWidth;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final (Color bg, Color fg) = switch (variant) {
      KButtonVariant.primary => (c.primary, c.onPrimary),
      KButtonVariant.secondary => (c.surface, c.ink),
      KButtonVariant.gold => (c.gold, c.onGold),
      KButtonVariant.light => (Colors.white, const Color(0xFF111113)),
      KButtonVariant.glass => (const Color(0x29FFFFFF), Colors.white),
      KButtonVariant.text => (Colors.transparent, c.primary),
    };
    final disabled = onTap == null;
    final content = Row(
      mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (leading != null) ...[
          leading!,
          const SizedBox(width: 10),
        ] else if (variant == KButtonVariant.gold && icon == null) ...[
          CrownIcon(size: 18, color: fg),
          const SizedBox(width: 8),
        ] else if (icon != null) ...[
          Icon(icon, size: 20, color: fg),
          const SizedBox(width: 8),
        ],
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: KText.bodyStrong.copyWith(color: fg),
          ),
        ),
      ],
    );
    return Pressable(
      onTap: (disabled || busy) ? null : onTap,
      semanticLabel: label,
      scale: expand ? 0.97 : 0.95,
      strongHaptic: variant == KButtonVariant.primary || variant == KButtonVariant.gold,
      child: AnimatedOpacity(
        duration: KMotion.base,
        opacity: disabled ? 0.45 : 1,
        child: Container(
          constraints: BoxConstraints(minWidth: expand ? 0 : minWidth, minHeight: height),
          padding: const EdgeInsets.symmetric(horizontal: 20),
          decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(KRadius.md)),
          child: busy ? _Pulse(child: content) : content,
        ),
      ),
    );
  }
}

class _Pulse extends StatefulWidget {
  const _Pulse({required this.child});
  final Widget child;

  @override
  State<_Pulse> createState() => _PulseState();
}

class _PulseState extends State<_Pulse> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 700))
    ..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      FadeTransition(opacity: Tween(begin: 0.45, end: 1.0).animate(_c), child: widget.child);
}

/// Round icon button (close, back, search): a [size] circle (44 by default)
/// inside a hit area of at least [KSize.tapTarget] (48). Pass [onVideo] on
/// black screens.
class KIconButton extends StatelessWidget {
  const KIconButton({
    super.key,
    required this.icon,
    required this.onTap,
    required this.semanticLabel,
    this.onVideo = false,
    this.filled = false,
    this.size = 44,
    this.iconSize = 22,
    this.leading = false,
  });

  final IconData icon;
  final VoidCallback? onTap;
  final String semanticLabel;

  /// White icon with a translucent dark circle (over video).
  final bool onVideo;

  /// Surface-filled circle (light screens).
  final bool filled;
  final double size;
  final double iconSize;

  /// Leading (back / close at the start of a row): the visible circle sits
  /// at the start of the hit box so it lines up with the content gutter.
  final bool leading;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final bg = onVideo ? const Color(0x59000000) : (filled ? c.surface : Colors.transparent);
    final fg = onVideo ? Colors.white : c.ink;
    return Pressable(
      onTap: onTap,
      semanticLabel: semanticLabel,
      child: ConstrainedBox(
        constraints: BoxConstraints.tightFor(
          width: math.max(size, KSize.tapTarget),
          height: math.max(size, KSize.tapTarget),
        ),
        child: Align(
          alignment: leading ? AlignmentDirectional.centerStart : Alignment.center,
          child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
            alignment: Alignment.center,
            child: Icon(icon, size: iconSize, color: fg),
          ),
        ),
      ),
    );
  }
}
