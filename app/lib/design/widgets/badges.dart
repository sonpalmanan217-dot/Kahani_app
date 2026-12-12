import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../motion.dart';
import '../tokens.dart';
import 'pressable.dart';

enum KBadgeTone {
  /// Saffron fill, white text ("TODAY'S PICK", "PART 2").
  primary,

  /// rgba(0,0,0,.7) fill, white text (duration chips, "APP ONLY" on art).
  dark,

  /// Gold fill, near-black text (PREMIUM).
  gold,

  /// Surface fill, ink text (on light backgrounds).
  surface,

  /// Transparent with white hairline (on video).
  outline,

  /// White fill, ink text (app code chip "K482").
  light,

  /// Saffron tint, saffron text ("APP ONLY" on the series page and the
  /// search code-match card). AA: light #B4520C on #FFF1E6 is 4.57:1, dark
  /// #F08A3C on #3A2414 is 5.8:1.
  accent,
}

/// Small upper-case label: badges and duration chips. 11/14 semibold.
class KBadge extends StatelessWidget {
  const KBadge(this.text, {super.key, this.tone = KBadgeTone.dark, this.icon, this.leading, this.uppercase = false});

  final String text;
  final KBadgeTone tone;
  final IconData? icon;

  /// Drawn glyph in place of [icon] (e.g. the crown).
  final Widget? leading;

  /// Upper-cases the text.
  final bool uppercase;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final (Color bg, Color fg, Border? border) = switch (tone) {
      KBadgeTone.primary => (c.primary, c.onPrimary, null),
      KBadgeTone.dark => (const Color(0xB3000000), Colors.white, null),
      KBadgeTone.gold => (c.gold, c.onGold, null),
      KBadgeTone.surface => (c.surface, c.ink, null),
      KBadgeTone.outline => (Colors.transparent, Colors.white, Border.all(color: Colors.white70)),
      KBadgeTone.light => (c.bg, c.ink, Border.all(color: c.border)),
      KBadgeTone.accent => (c.primarySoft, c.primary, null),
    };
    // On saffron the light theme uses white text (AA: #B4520C is 5.06:1);
    // dark theme on-primary is near-black.
    final label = uppercase ? text.toUpperCase() : text;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(KRadius.xs), border: border),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (leading != null) ...[
            leading!,
            const SizedBox(width: 3),
          ] else if (icon != null) ...[
            Icon(icon, size: 12, color: fg),
            const SizedBox(width: 3),
          ],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: KText.label.copyWith(color: fg),
            ),
          ),
        ],
      ),
    );
  }
}

/// Gold badge with a crown for Premium-only (exclusive) series
/// ("PREMIUM" on cards, "PREMIUM EXCLUSIVE" on the series page).
class ExclusiveBadge extends StatelessWidget {
  const ExclusiveBadge(this.text, {super.key});

  /// Already localised, e.g. `S.of(context).premiumBadge`.
  final String text;

  @override
  Widget build(BuildContext context) => KBadge(
    text,
    tone: KBadgeTone.gold,
    leading: CrownIcon(size: 12, color: context.colors.onGold),
  );
}

/// Filter pill (Home genre row, trending searches). Draws 36 high inside a
/// 48 dp hit area (shrinks back to 36 when its parent is only 36 high, e.g.
/// a 36-high horizontal list; give such a row 48 to get the full target).
/// Selected = ink fill with bg text; otherwise surface fill.
class KChip extends StatelessWidget {
  const KChip({super.key, required this.label, this.selected = false, this.onTap, this.icon});

  final String label;
  final bool selected;
  final VoidCallback? onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final fg = selected ? c.bg : c.ink;
    return Pressable(
      onTap: onTap,
      scale: 0.95,
      child: _HitArea(
        child: AnimatedContainer(
          duration: KMotion.base,
          curve: KMotion.easeOut,
          height: KSize.chipHeight,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: selected ? c.ink : c.surface,
            borderRadius: BorderRadius.circular(KRadius.full),
          ),
          alignment: Alignment.center,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[Icon(icon, size: 16, color: fg), const SizedBox(width: 6)],
              Text(
                label,
                maxLines: 1,
                style: KText.caption.copyWith(color: fg, fontWeight: selected ? FontWeight.w600 : FontWeight.w500),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Row heading with an optional "See all" link (saffron). The link has a
/// 48x48 dp minimum hit area that runs down through [gap].
class SectionHeader extends StatelessWidget {
  const SectionHeader({super.key, required this.title, this.actionLabel, this.onAction, this.padding, this.gap = 8});

  final String title;
  final String? actionLabel;
  final VoidCallback? onAction;
  final EdgeInsetsGeometry? padding;

  /// Space below the title (part of the header), the same with or without an
  /// action, so every row sits the same distance under its heading.
  final double gap;

  /// With an action the header is 48 high (the action's hit area). The extra
  /// height goes *above* the 24-high title line, so callers can shorten the
  /// space before the header by this much and keep the section rhythm.
  static double slopAbove(double gap) => math.max(0, KSize.tapTarget - 24 - gap);

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Padding(
      padding: padding ?? const EdgeInsets.symmetric(horizontal: KSpace.gutter),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(bottom: gap),
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: KText.heading.copyWith(color: c.ink),
              ),
            ),
          ),
          if (actionLabel != null)
            Pressable(
              onTap: onAction,
              semanticLabel: actionLabel,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minWidth: KSize.tapTarget, minHeight: KSize.tapTarget),
                child: Align(
                  alignment: Alignment.bottomRight,
                  widthFactor: 1,
                  heightFactor: 1,
                  child: Padding(
                    // Baseline-aligned with the 17 px title line.
                    padding: EdgeInsets.only(left: KSpace.s4, bottom: gap + 3),
                    child: Text(
                      actionLabel!,
                      maxLines: 1,
                      style: KText.caption.copyWith(color: c.primary, fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Home header streak pill: flame + "7 days".
class StreakBadge extends StatelessWidget {
  const StreakBadge({super.key, required this.label, this.onTap});

  /// Already localised, e.g. `S.of(context).streakDays(7)`.
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Pressable(
      onTap: onTap,
      scale: 0.95,
      child: _HitArea(
        child: Container(
          height: KSize.chipHeight,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(KRadius.full)),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.local_fire_department_rounded, size: 16, color: c.primary),
              const SizedBox(width: 4),
              Text(
                label,
                style: KText.caption.copyWith(fontWeight: FontWeight.w600, color: c.primary),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Gold "Premium" pill with crown (Home header). Gold = Premium only.
class PremiumPill extends StatelessWidget {
  const PremiumPill({super.key, required this.label, this.onTap, this.compact = false});

  final String label;
  final VoidCallback? onTap;

  /// Crown only.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Pressable(
      onTap: onTap,
      semanticLabel: label,
      scale: 0.95,
      child: _HitArea(
        child: Container(
          height: KSize.chipHeight,
          padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 12),
          decoration: BoxDecoration(color: c.gold, borderRadius: BorderRadius.circular(KRadius.full)),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CrownIcon(size: 16, color: Color(0xFF111113)),
              if (!compact) ...[
                const SizedBox(width: 6),
                Text(
                  label,
                  style: KText.caption.copyWith(fontWeight: FontWeight.w600, color: c.onGold),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Grows a small pill's hit area to [KSize.tapTarget] without changing what
/// is drawn: the child is centred in at least 48x48 when the parent allows,
/// and keeps its own size when the parent is tighter (no overflow).
class _HitArea extends StatelessWidget {
  const _HitArea({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(minWidth: KSize.tapTarget, minHeight: KSize.tapTarget),
    child: Align(widthFactor: 1, heightFactor: 1, child: child),
  );
}

/// Crown glyph (Premium). Drawn, so it matches the design on every platform.
class CrownIcon extends StatelessWidget {
  const CrownIcon({super.key, this.size = 24, this.color});
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size.square(size), painter: _CrownPainter(color ?? context.colors.onGold));
}

class _CrownPainter extends CustomPainter {
  _CrownPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size s) {
    final w = s.width, h = s.height;
    final p = Path()
      ..moveTo(w * 0.08, h * 0.30)
      ..lineTo(w * 0.32, h * 0.52)
      ..lineTo(w * 0.50, h * 0.22)
      ..lineTo(w * 0.68, h * 0.52)
      ..lineTo(w * 0.92, h * 0.30)
      ..lineTo(w * 0.82, h * 0.78)
      ..lineTo(w * 0.18, h * 0.78)
      ..close();
    canvas.drawPath(p, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_CrownPainter old) => old.color != color;
}

/// The Kahani mark: a diya whose flame holds a play button (same art as
/// the app icon, `assets/brand/diya_mark.png`, 562 x 600).
class KahaniLogo extends StatelessWidget {
  const KahaniLogo({super.key, this.height = 30, this.color});
  final double height;

  /// Unused: the mark keeps its own saffron-to-gold colours. Kept so older
  /// call sites still compile.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return Image.asset(
      'assets/brand/diya_mark.png',
      height: height,
      width: height * 562 / 600,
      fit: BoxFit.contain,
      filterQuality: FilterQuality.medium,
      cacheHeight: (height * dpr).round(),
      excludeFromSemantics: true,
    );
  }
}
