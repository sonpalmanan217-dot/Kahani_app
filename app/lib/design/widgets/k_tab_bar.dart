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

/// The destination changes immediately. The selection tint fades
/// within its own hit area without crossing unrelated tabs.
class KTabBar extends StatelessWidget {
  const KTabBar({super.key, required this.items, required this.index, required this.onTap, this.dark = false});

  final List<KTabItem> items;
  final int index;
  final ValueChanged<int> onTap;
  final bool dark;

  void _tap(int i) {
    if (i != index) KHaptics.selection();
    onTap(i);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final light = c.isLight;
    final bg = dark ? Colors.black : (light ? const Color(0xFFFFFDFA) : c.surface);
    final muted = dark ? const Color(0xFFA8A098) : c.inkMuted;
    final activeIcon = dark ? KahaniColors.video.primary : c.primary;
    final activeLabel = dark ? Colors.white : c.ink;
    final pill = dark ? const Color(0x33F08A3C) : c.primarySoft;
    final bottom = MediaQuery.paddingOf(context).bottom;
    // Labels grow with text size up to 1.3x; the bar grows with them.
    final scaler = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3);
    final labelH = scaler.scale(18);
    final contentH = math.max(KSize.tabBar, 8 + 32 + 2 + labelH + 6);
    return AnimatedContainer(
      duration: KMotion.micro,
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
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < items.length; i++)
              Expanded(
                child: Semantics(
                  selected: i == index,
                  child: Pressable(
                    onTap: () => _tap(i),
                    haptic: false,
                    child: _TabButton(
                      item: items[i],
                      selected: i == index,
                      iconColor: i == index ? activeIcon : muted,
                      labelColor: i == index ? activeLabel : muted,
                      tint: i == index ? pill : pill.withAlpha(0),
                      scaler: scaler,
                    ),
                  ),
                ),
              ),
          ],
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
    required this.tint,
    required this.scaler,
  });

  final KTabItem item;
  final bool selected;
  final Color iconColor;
  final Color labelColor;
  final Color tint;
  final TextScaler scaler;

  @override
  Widget build(BuildContext context) {
    final icon =
        item.iconBuilder?.call(iconColor, selected) ??
        Icon(selected ? item.activeIcon : item.icon, size: KSize.icon, color: iconColor);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.start,
        children: [
          AnimatedContainer(
            width: 56,
            height: 32,
            duration: context.reduceMotion ? Duration.zero : KMotion.fast,
            decoration: BoxDecoration(color: tint, borderRadius: BorderRadius.circular(KRadius.full)),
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
