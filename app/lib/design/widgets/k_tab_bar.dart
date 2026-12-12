import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../haptics.dart';
import '../motion.dart';
import '../tokens.dart';
import 'ember.dart';
import 'pressable.dart';

class KTabItem {
  const KTabItem({
    required this.icon,
    required this.activeIcon,
    required this.label,
    this.iconBuilder,
    this.dot = false,
  });
  final IconData icon;
  final IconData activeIcon;
  final String label;

  /// Draws the icon instead of [icon]/[activeIcon] (e.g. [ShortsTabIcon]).
  final Widget Function(Color color, bool selected)? iconBuilder;

  /// An [EmberDot] at the icon's top-right: "a new part is out today".
  final bool dot;
}

/// The design's Shorts tab icon: a portrait phone (rounded rect) with a play
/// triangle; outlined when idle, filled when selected.
class ShortsTabIcon extends StatelessWidget {
  const ShortsTabIcon({super.key, required this.color, this.selected = false, this.size = 24});
  final Color color;
  final bool selected;
  final double size;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size.square(size), painter: _ShortsIconPainter(color, selected));
}

class _ShortsIconPainter extends CustomPainter {
  _ShortsIconPainter(this.color, this.selected);
  final Color color;
  final bool selected;

  @override
  void paint(Canvas canvas, Size size) {
    final k = size.width / 24;
    // SVG: rect x4.5 y2.5 w15 h19 rx3.5 (stroke 1.8); play M10 8.6 … (filled).
    final rect = RRect.fromLTRBR(4.5 * k, 2.5 * k, 19.5 * k, 21.5 * k, Radius.circular(3.5 * k));
    final play = Path()
      ..moveTo(10 * k, 8.6 * k)
      ..lineTo(16.1 * k, 12 * k)
      ..lineTo(10 * k, 15.4 * k)
      ..close();
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8 * k
      ..strokeJoin = StrokeJoin.round;
    if (selected) {
      canvas.drawRRect(rect.inflate(0.9 * k), Paint()..color = color);
      canvas.drawPath(play, Paint()..color = Colors.white);
    } else {
      canvas.drawRRect(rect, stroke);
      canvas.drawPath(play, Paint()..color = color);
    }
  }

  @override
  bool shouldRepaint(_ShortsIconPainter old) => old.color != color || old.selected != selected;
}

/// Bottom tab bar: 64 dp (grows with large text) + the bottom safe area.
/// Four equal tabs (≥ 48 dp each). ONE active pill (56×32, `primarySoft`)
/// slides between tabs (280 ms, [KMotion.expandCurve]) behind the active
/// icon, which turns filled saffron and pops (0.85 → 1, 220 ms). Tapping the
/// active tab bounces its icon (the shell scrolls to top). [dark] = the
/// black bar for Shorts (colours crossfade 250 ms). Reduce motion: the pill
/// jumps, nothing scales. No blur.
class KTabBar extends StatefulWidget {
  const KTabBar({super.key, required this.items, required this.index, required this.onTap, this.dark = false});

  final List<KTabItem> items;
  final int index;
  final ValueChanged<int> onTap;
  final bool dark;

  @override
  State<KTabBar> createState() => _KTabBarState();
}

class _KTabBarState extends State<KTabBar> {
  /// Bumps on a re-tap of the active tab (bounce).
  int _bounce = 0;

  void _tap(int i) {
    if (i == widget.index) {
      setState(() => _bounce++);
    } else {
      KHaptics.selection();
    }
    widget.onTap(i);
  }

  @override
  Widget build(BuildContext context) {
    final items = widget.items;
    final index = widget.index;
    final dark = widget.dark;
    final c = context.colors;
    final light = c.isLight;
    final bg = dark ? Colors.black : (light ? const Color(0xFFFFFDFA) : c.surface);
    final muted = dark ? const Color(0xFFA8A098) : c.inkMuted;
    final activeIcon = dark ? KahaniColors.video.primary : c.primary;
    final activeLabel = dark ? Colors.white : c.ink;
    final pill = dark ? const Color(0x33F08A3C) : c.primarySoft;
    final bottom = MediaQuery.paddingOf(context).bottom;
    final reduce = context.reduceMotion;
    // Labels grow with text size up to 1.3x; the bar grows with them.
    final scaler = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3);
    final labelH = scaler.scale(18);
    final contentH = math.max(KSize.tabBar, 8 + 32 + 2 + labelH + 6);
    return AnimatedContainer(
      duration: KMotion.base,
      decoration: BoxDecoration(
        color: bg,
        boxShadow: (dark || !light)
            ? null
            : const [
                BoxShadow(color: Color(0x0D17130F), offset: Offset(0, -1)),
                BoxShadow(color: Color(0x0F17130F), blurRadius: 30, offset: Offset(0, -12)),
              ],
        border: Border(
          top: BorderSide(
            color: dark ? const Color(0x1AFFFFFF) : (light ? Colors.transparent : c.border),
            width: light && !dark ? 0 : 1,
          ),
        ),
      ),
      padding: EdgeInsets.only(bottom: bottom),
      child: SizedBox(
        height: contentH,
        child: LayoutBuilder(
          builder: (context, box) {
            final w = box.maxWidth / items.length;
            return Stack(
              children: [
                // The one sliding pill.
                AnimatedPositioned(
                  duration: reduce ? Duration.zero : const Duration(milliseconds: 280),
                  curve: KMotion.expandCurve,
                  top: 8,
                  left: w * index + (w - 56) / 2,
                  width: 56,
                  height: 32,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 250),
                    decoration: BoxDecoration(color: pill, borderRadius: BorderRadius.circular(KRadius.full)),
                  ),
                ),
                Row(
                  children: [
                    for (var i = 0; i < items.length; i++)
                      Expanded(
                        child: Pressable(
                          onTap: () => _tap(i),
                          semanticLabel: items[i].label,
                          scale: 0.94,
                          haptic: false,
                          child: _TabButton(
                            item: items[i],
                            selected: i == index,
                            iconColor: i == index ? activeIcon : muted,
                            labelColor: i == index ? activeLabel : muted,
                            reduceMotion: reduce,
                            bounce: i == index ? _bounce : 0,
                            scaler: scaler,
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _TabButton extends StatelessWidget {
  const _TabButton({
    required this.item,
    required this.selected,
    required this.iconColor,
    required this.labelColor,
    required this.reduceMotion,
    required this.bounce,
    required this.scaler,
  });

  final KTabItem item;
  final bool selected;
  final Color iconColor;
  final Color labelColor;
  final bool reduceMotion;
  final int bounce;
  final TextScaler scaler;

  @override
  Widget build(BuildContext context) {
    Widget icon =
        item.iconBuilder?.call(iconColor, selected) ??
        Icon(selected ? item.activeIcon : item.icon, size: KSize.icon, color: iconColor);
    if (!reduceMotion) {
      // Becoming active: 0.85 → 1 with overshoot (220 ms).
      icon = TweenAnimationBuilder<double>(
        key: ValueKey(selected),
        tween: Tween(begin: selected ? 0.85 : 1, end: 1),
        duration: const Duration(milliseconds: 220),
        curve: KMotion.overshoot,
        builder: (context, s, child) => Transform.scale(scale: s, child: child),
        child: icon,
      );
      // Re-tap: 1 → 1.15 → 1 (240 ms).
      icon = TweenAnimationBuilder<double>(
        key: ValueKey('b$bounce'),
        tween: Tween(begin: bounce == 0 ? 1 : 0, end: 1),
        duration: const Duration(milliseconds: 240),
        builder: (context, t, child) => Transform.scale(scale: 1 + 0.15 * math.sin(t * math.pi), child: child),
        child: icon,
      );
    }
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.start,
        children: [
          SizedBox(
            width: 56,
            height: 32,
            child: Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.center,
              children: [
                icon,
                if (item.dot)
                  // EmberDot(8) has a 16 dp footprint (glow); its core sits at
                  // the icon's top-right (+2, -2).
                  const Positioned(top: -2, right: 10, child: EmberDot(size: 8)),
              ],
            ),
          ),
          const SizedBox(height: 2),
          Text(
            item.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textScaler: scaler,
            style: KText.tab.copyWith(color: labelColor),
          ),
        ],
      ),
    );
  }
}

/// iOS-style switch: 48x28 track, 22 knob. On = saffron. The knob slides
/// with a small overshoot (200 ms); selection haptic on change.
class KToggle extends StatelessWidget {
  const KToggle({super.key, required this.value, required this.onChanged, this.semanticLabel});

  final bool value;
  final ValueChanged<bool>? onChanged;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    const d = Duration(milliseconds: 200);
    return Semantics(
      toggled: value,
      label: semanticLabel,
      child: Pressable(
        onTap: onChanged == null ? null : () => onChanged!(!value),
        scale: 0.96,
        child: AnimatedContainer(
          duration: d,
          curve: KMotion.easeOut,
          width: 48,
          height: 28,
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: value ? c.primary : c.toggleOff,
            borderRadius: BorderRadius.circular(KRadius.full),
          ),
          child: AnimatedAlign(
            duration: d,
            curve: KMotion.overshoot,
            alignment: value ? Alignment.centerRight : Alignment.centerLeft,
            child: Container(
              width: 22,
              height: 22,
              decoration: const BoxDecoration(
                color: Colors.white,
                shape: BoxShape.circle,
                boxShadow: [BoxShadow(color: Color(0x2917130F), blurRadius: 3, offset: Offset(0, 1))],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
