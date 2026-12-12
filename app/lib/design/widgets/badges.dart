import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../motion.dart';
import '../tokens.dart';
import 'motion_widgets.dart';
import 'odometer.dart';
import 'pressable.dart';
import 'streak.dart';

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

/// Small label: badges and duration chips. 13/18 semibold (+0.6), 8 dp
/// corners ([compact]: 11/14 for tight spots over video).
class KBadge extends StatelessWidget {
  const KBadge(
    this.text, {
    super.key,
    this.tone = KBadgeTone.dark,
    this.icon,
    this.leading,
    this.uppercase = false,
    this.compact = false,
  });

  final String text;
  final KBadgeTone tone;
  final IconData? icon;

  /// Drawn glyph in place of [icon] (e.g. the crown).
  final Widget? leading;

  /// Upper-cases the text.
  final bool uppercase;

  /// The old 11/14 size (tight spots over video).
  final bool compact;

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
    final style = compact ? KText.label : KText.badge;
    return Container(
      padding: EdgeInsets.symmetric(horizontal: compact ? 6 : 8, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(compact ? KRadius.xs : 8),
        border: border,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (leading != null) ...[
            leading!,
            const SizedBox(width: 3),
          ] else if (icon != null) ...[
            Icon(icon, size: compact ? 12 : 14, color: fg),
            const SizedBox(width: 3),
          ],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: KText.forText(style.copyWith(color: fg), label, minHeight: 1.45),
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
    leading: CrownIcon(size: 14, color: context.colors.onGold),
  );
}

/// Filter pill (Home genre row, suggested searches). Draws 36 high inside a
/// 48 dp hit area (shrinks back to 36 when its parent is only 36 high, e.g.
/// a 36-high horizontal list; give such a row 48 to get the full target).
/// Selected = ink fill with paper text (180 ms crossfade); otherwise
/// surface fill. 14/20 labels, 16 dp side padding.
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
      child: _HitArea(
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: KMotion.easeOut,
          height: KSize.chipHeight,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(
            color: selected ? c.ink : c.surface,
            borderRadius: BorderRadius.circular(KRadius.full),
          ),
          alignment: Alignment.center,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[Icon(icon, size: 16, color: fg), const SizedBox(width: 6)],
              Flexible(
                child: AnimatedDefaultTextStyle(
                  duration: const Duration(milliseconds: 180),
                  style: KText.forText(
                    KText.caption.copyWith(
                      fontSize: 14,
                      height: 20 / 14,
                      color: fg,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    ),
                    label,
                    minHeight: 1.45,
                  ),
                  child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Section heading on paper: a Rozha One title (26/32, 22/28 on narrow
/// phones; text scale clamped to 1.15), an optional soft italic [caption]
/// beside it ("where you paused") and an optional "See all" link (saffron,
/// 48x48 dp minimum hit area that runs down through [gap]).
class SectionHeader extends StatelessWidget {
  const SectionHeader({
    super.key,
    required this.title,
    this.actionLabel,
    this.onAction,
    this.padding,
    this.gap = 8,
    this.caption,
  });

  final String title;
  final String? actionLabel;
  final VoidCallback? onAction;
  final EdgeInsetsGeometry? padding;

  /// Space below the title (part of the header), the same with or without an
  /// action, so every row sits the same distance under its heading.
  final double gap;

  /// Soft italic aside after the title (`KText.captionSoft`, inkMuted).
  final String? caption;

  /// Height of the title line.
  static const double titleLine = 32;

  /// With an action the header is 48 high (the action's hit area). The extra
  /// height goes *above* the 32-high title line, so callers can shorten the
  /// space before the header by this much and keep the section rhythm.
  static double slopAbove(double gap) => math.max(0, KSize.tapTarget - titleLine - gap);

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final scaler = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.15);
    return Padding(
      padding: padding ?? const EdgeInsets.symmetric(horizontal: KSpace.gutter),
      // Re-measure once bundled fonts finish loading (async on web).
      child: ListenableBuilder(
        listenable: PaintingBinding.instance.systemFonts,
        builder: (context, _) => LayoutBuilder(
          builder: (context, box) {
            final narrow = box.maxWidth < 340;
            final titleStyle = KText.forText(
              KText.section.copyWith(color: c.ink, fontSize: narrow ? 22 : 26, height: narrow ? 28 / 22 : 32 / 26),
              title,
            );
            Widget heading = Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textScaler: scaler,
              style: titleStyle,
            );
            if (caption != null && caption!.isNotEmpty) {
              // The aside is decoration: shown only when the whole title AND
              // the aside fit on the line (never squeezes the title).
              final captionStyle = KText.captionSoft.copyWith(color: c.inkMuted, fontSize: 13);
              final mq = MediaQuery.of(context);
              double widthOf(String t, TextStyle st, TextScaler sc) {
                final tp = TextPainter(
                  text: TextSpan(text: t, style: DefaultTextStyle.of(context).style.merge(st)),
                  textDirection: Directionality.of(context),
                  textScaler: sc,
                  maxLines: 1,
                )..layout();
                final w = tp.width;
                tp.dispose();
                return w;
              }

              final room = box.maxWidth - (actionLabel != null ? 72 : 0);
              final fits =
                  widthOf(title, titleStyle, scaler) + 10 + widthOf(caption!, captionStyle, mq.textScaler) <= room;
              if (fits) {
                heading = Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Flexible(child: heading),
                    const SizedBox(width: 10),
                    Text(caption!, maxLines: 1, style: captionStyle),
                  ],
                );
              }
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: Padding(
                    padding: EdgeInsets.only(bottom: gap),
                    child: heading,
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
                          // Baseline-aligned with the Rozha title line.
                          padding: EdgeInsets.only(left: KSpace.s3, bottom: gap + 3),
                          child: Text(
                            actionLabel!,
                            maxLines: 1,
                            style: KText.caption.copyWith(
                              fontSize: 14,
                              height: 20 / 14,
                              color: c.primary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Home header streak pill: ember flame + "3 days" (saffron). White with a
/// soft shadow on paper, surface + hairline on dark. With [count] the number
/// rolls ([OdometerText]) and the flame flickers once a day on first build.
class StreakBadge extends StatefulWidget {
  const StreakBadge({super.key, required this.label, this.onTap, this.count});

  /// Already localised, e.g. `S.of(context).streakDays(7)`.
  final String label;
  final VoidCallback? onTap;

  /// The streak number inside [label]; enables the rolling number + flicker.
  final int? count;

  @override
  State<StreakBadge> createState() => _StreakBadgeState();
}

class _StreakBadgeState extends State<StreakBadge> {
  static DateTime? _flickeredOn;
  int _flicker = 0;

  @override
  void initState() {
    super.initState();
    if (widget.count == null || widget.count == 0) return;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    if (_flickeredOn != today) {
      _flickeredOn = today;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _flicker++);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final light = c.isLight;
    final style = KText.caption.copyWith(fontSize: 14, height: 20 / 14, fontWeight: FontWeight.w600, color: c.primary);
    final count = widget.count;
    final label = widget.label;
    Widget text;
    final i = count == null ? -1 : label.indexOf('$count');
    if (count != null && i >= 0) {
      final before = label.substring(0, i);
      final after = label.substring(i + '$count'.length);
      text = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (before.isNotEmpty) Text(before, style: style),
          OdometerText('$count', style: style),
          if (after.isNotEmpty) Text(after, style: style),
        ],
      );
    } else {
      text = Text(label, maxLines: 1, style: style);
    }
    return Pressable(
      onTap: widget.onTap,
      scale: 0.95,
      semanticLabel: label,
      child: _HitArea(
        child: Container(
          height: KSize.chipHeight,
          padding: const EdgeInsets.fromLTRB(11, 0, 13, 0),
          decoration: BoxDecoration(
            color: light ? c.surfaceRaised : c.surface,
            borderRadius: BorderRadius.circular(KRadius.full),
            border: light ? null : Border.all(color: c.border),
            boxShadow: light ? KShadows.soft : null,
          ),
          child: ExcludeSemantics(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                StreakFlame(size: 18, flickerTrigger: _flicker),
                const SizedBox(width: 6),
                text,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Gold "Premium" pill with crown (Home header). Gold = Premium only. A
/// single sheen runs across it once (ambient devices only).
class PremiumPill extends StatelessWidget {
  const PremiumPill({super.key, required this.label, this.onTap, this.compact = false});

  final String label;
  final VoidCallback? onTap;

  /// Crown only.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    const radius = BorderRadius.all(Radius.circular(KRadius.full));
    return Pressable(
      onTap: onTap,
      semanticLabel: label,
      scale: 0.95,
      child: _HitArea(
        child: Sheen(
          borderRadius: radius,
          maxRuns: 1,
          child: Container(
            height: KSize.chipHeight,
            padding: EdgeInsets.fromLTRB(compact ? 10 : 12, 0, compact ? 10 : 14, 0),
            decoration: BoxDecoration(color: c.gold, borderRadius: radius, boxShadow: c.isLight ? KShadows.gold : null),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                CrownIcon(size: 17, color: c.onGold),
                if (!compact) ...[
                  const SizedBox(width: 6),
                  Text(
                    label,
                    maxLines: 1,
                    style: KText.caption.copyWith(
                      fontSize: 14,
                      height: 20 / 14,
                      fontWeight: FontWeight.w600,
                      color: c.onGold,
                    ),
                  ),
                ],
              ],
            ),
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
    // The Jump Cut crown (24-unit grid): five points over a separate base bar.
    final k = s.width / 24;
    final p = Path()
      ..moveTo(3.2 * k, 7.6 * k)
      ..lineTo(7.8 * k, 11.2 * k)
      ..lineTo(11.3 * k, 5 * k)
      ..quadraticBezierTo(12 * k, 3.9 * k, 12.7 * k, 5 * k)
      ..lineTo(16.2 * k, 11.2 * k)
      ..lineTo(20.8 * k, 7.6 * k)
      ..quadraticBezierTo(21.9 * k, 7.2 * k, 21.75 * k, 8.2 * k)
      ..lineTo(20 * k, 17 * k)
      ..lineTo(4 * k, 17 * k)
      ..lineTo(2.25 * k, 8.2 * k)
      ..quadraticBezierTo(2.1 * k, 7.2 * k, 3.2 * k, 7.6 * k)
      ..close()
      ..addRRect(RRect.fromLTRBR(4.5 * k, 18.5 * k, 19.5 * k, 20.5 * k, Radius.circular(1 * k)));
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

/// The diya mark filling up from the bottom (splash): the mark at 22 %
/// opacity with the full-colour mark clipped bottom-up to [fill] (0..1).
/// The art is the approved mark; only its reveal is animated.
class KahaniLogoFill extends StatelessWidget {
  const KahaniLogoFill({super.key, required this.height, required this.fill});

  final double height;
  final Animation<double> fill;

  @override
  Widget build(BuildContext context) {
    final logo = KahaniLogo(height: height);
    return SizedBox(
      height: height,
      width: height * 562 / 600,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Faint full mark underneath (alpha through a colour filter).
          ColorFiltered(colorFilter: const ColorFilter.mode(Color(0x38FFFFFF), BlendMode.dstIn), child: logo),
          AnimatedBuilder(
            animation: fill,
            builder: (context, child) => ClipRect(
              child: Align(alignment: Alignment.bottomCenter, heightFactor: fill.value.clamp(0.0, 1.0), child: child),
            ),
            child: logo,
          ),
        ],
      ),
    );
  }
}
