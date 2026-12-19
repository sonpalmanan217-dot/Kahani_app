import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../motion.dart';
import '../tokens.dart';
import 'badges.dart';
import 'ember.dart';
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

  /// Transparent with a 1.5 dp ink-30 % outline (NextUp "Cancel" on dark).
  outline,

  /// Saffron fill with a white label on black video surfaces
  /// ([KAccent.ctaOnVideo]): NextUp "Play now", Shorts "Watch full story".
  video,

  /// THE play CTA: the saffron → marigold gradient with a dark label and a
  /// warm shadow. One per screen, in the lower half.
  play,
}

/// Pill button (52 high by default, [KSize.ctaHeight] 56 for big CTAs, where
/// the label becomes [KText.button] 16/22). [height] is a minimum, so the
/// label can grow with text scaling. With `expand: false` the button hugs
/// its label (at least [minWidth], 120 by default) instead of stretching;
/// pass a smaller [minWidth] for compact inline pills. [busy] pulses the
/// label, runs an ember sweep along the bottom and ignores taps (no
/// spinners).
class KButton extends StatelessWidget {
  const KButton({
    super.key,
    required this.label,
    this.onTap,
    this.onTapDown,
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

  /// Finger down on an enabled button (before [onTap]), e.g. warming the
  /// media socket for a Play CTA. Not called while disabled or [busy].
  final VoidCallback? onTapDown;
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
    final disabled = onTap == null;
    final disabledOrBusy = disabled || busy;
    final (Color bg, Color fg) = switch (variant) {
      KButtonVariant.primary => (c.primary, c.onPrimary),
      KButtonVariant.secondary => (c.surface, c.ink),
      KButtonVariant.gold => (c.gold, c.onGold),
      KButtonVariant.light => (Colors.white, const Color(0xFF17130F)),
      KButtonVariant.glass => (const Color(0x29FFFFFF), Colors.white),
      KButtonVariant.text => (Colors.transparent, c.primary),
      KButtonVariant.outline => (Colors.transparent, c.ink),
      KButtonVariant.video => (KAccent.ctaOnVideo, Colors.white),
      KButtonVariant.play => (const Color(0xFFF29A3A), KAccent.onPlay),
    };
    final light = c.isLight;
    final gradient = switch (variant) {
      KButtonVariant.play => KGradients.play,
      KButtonVariant.gold when light => KGradients.gold,
      _ => null,
    };
    final shadow = !light || disabledOrBusy
        ? null
        : switch (variant) {
            KButtonVariant.play => KShadows.play,
            KButtonVariant.gold => KShadows.gold,
            _ => null,
          };
    final big = height >= KSize.ctaHeight;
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
        ] else if (variant == KButtonVariant.play && icon == null) ...[
          Icon(Icons.play_arrow_rounded, size: big ? 24 : 22, color: fg),
          const SizedBox(width: 6),
        ] else if (icon != null) ...[
          Icon(icon, size: 20, color: fg),
          const SizedBox(width: 8),
        ],
        Flexible(
          child: Text(
            label,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: KText.forText((big ? KText.button : KText.bodyStrong).copyWith(color: fg), label),
          ),
        ),
      ],
    );
    const radius = BorderRadius.all(Radius.circular(KRadius.full));
    Widget body = Container(
      constraints: BoxConstraints(minWidth: expand ? 0 : minWidth, minHeight: height),
      padding: EdgeInsets.symmetric(horizontal: height < 48 ? 16 : 18, vertical: height < 48 ? 4 : 8),
      decoration: BoxDecoration(
        color: gradient == null ? bg : null,
        gradient: gradient,
        borderRadius: radius,
        border: variant == KButtonVariant.outline ? Border.all(color: c.ink.withValues(alpha: 0.3), width: 1.5) : null,
        boxShadow: shadow,
      ),
      // Inset top highlight on the gradient fills.
      foregroundDecoration: gradient == null
          ? null
          : const BoxDecoration(
              borderRadius: radius,
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0x40FFFFFF), Color(0x00FFFFFF)],
                stops: [0, 0.1],
              ),
            ),
      child: busy ? _Pulse(child: content) : content,
    );
    if (busy) {
      body = ClipRRect(
        borderRadius: radius,
        child: Stack(
          children: [
            body,
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: EmberSweep(height: 3, color: variant == KButtonVariant.primary ? c.onPrimary : null),
            ),
          ],
        ),
      );
    }
    // The visible Text already supplies the full accessible label. Adding it
    // again on Pressable makes screen readers announce each action twice.
    return Pressable(
      onTap: (disabled || busy) ? null : onTap,
      onTapDown: (disabled || busy) ? null : onTapDown,
      scale: expand ? KMotion.cardPressScale : 0.95,
      strongHaptic:
          variant == KButtonVariant.primary ||
          variant == KButtonVariant.gold ||
          variant == KButtonVariant.play ||
          variant == KButtonVariant.video,
      child: AnimatedOpacity(duration: KMotion.base, opacity: disabled ? 0.45 : 1, child: body),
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
