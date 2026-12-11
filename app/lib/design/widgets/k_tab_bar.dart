import 'package:material_ui/material_ui.dart';

import '../motion.dart';
import '../tokens.dart';
import 'pressable.dart';

class KTabItem {
  const KTabItem({required this.icon, required this.activeIcon, required this.label, this.iconBuilder});
  final IconData icon;
  final IconData activeIcon;
  final String label;

  /// Draws the icon instead of [icon]/[activeIcon] (e.g. [ShortsTabIcon]).
  final Widget Function(Color color, bool selected)? iconBuilder;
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
    // SVG: rect x5 y2.5 w14 h19 rx3 (stroke 2); play M10 9 l5 3 -5 3z.
    final rect = RRect.fromLTRBR(5 * k, 2.5 * k, 19 * k, 21.5 * k, Radius.circular(3 * k));
    final play = Path()
      ..moveTo(10 * k, 9 * k)
      ..lineTo(15 * k, 12 * k)
      ..lineTo(10 * k, 15 * k)
      ..close();
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2 * k
      ..strokeJoin = StrokeJoin.round;
    if (selected) {
      canvas.drawRRect(rect.inflate(k), Paint()..color = color);
      canvas.drawPath(play, Paint()..color = Colors.white);
    } else {
      canvas.drawRRect(rect, stroke);
      canvas.drawPath(play, stroke);
    }
  }

  @override
  bool shouldRepaint(_ShortsIconPainter old) => old.color != color || old.selected != selected;
}

/// Bottom tab bar (72 high + safe area). Active tab in saffron; on a tab
/// switch a small indicator glides between tabs and fades away (the resting
/// bar has no indicator, as in the designs) and the active icon hops (250 ms).
/// [dark] = black bar for the Shorts tab.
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
  bool _gliding = false;
  int _glide = 0;

  @override
  void didUpdateWidget(KTabBar old) {
    super.didUpdateWidget(old);
    if (old.index == widget.index) return;
    final token = ++_glide;
    _gliding = true;
    Future<void>.delayed(KMotion.base * 2, () {
      if (mounted && token == _glide) setState(() => _gliding = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final items = widget.items;
    final index = widget.index;
    final onTap = widget.onTap;
    final dark = widget.dark;
    final c = context.colors;
    final themeDark = Theme.of(context).brightness == Brightness.dark;
    // Dark theme: a hair lighter than the page plus a hairline, so content
    // scrolling under the bar has an edge (a shadow is invisible on black).
    final bg = dark ? Colors.black : (themeDark ? Color.lerp(c.bg, c.surface, 0.5)! : c.bg);
    final muted = dark ? const Color(0xFFA1A1AA) : c.inkMuted;
    final active = dark ? KahaniColors.video.primary : c.primary;
    final bottom = MediaQuery.paddingOf(context).bottom;
    final reduce = context.reduceMotion;
    return AnimatedContainer(
      duration: KMotion.base,
      decoration: BoxDecoration(
        color: bg,
        boxShadow: (dark || themeDark)
            ? null
            : const [BoxShadow(color: Color(0x0F000000), blurRadius: 16, offset: Offset(0, -4))],
        border: Border(
          top: BorderSide(
            color: dark ? const Color(0xFF18181B) : (themeDark ? c.border : Colors.transparent),
            width: dark ? 1 : 0.5,
          ),
        ),
      ),
      padding: EdgeInsets.only(bottom: bottom > 0 ? bottom - 6 : 6),
      child: SizedBox(
        height: KSize.tabBar - 6,
        child: LayoutBuilder(
          builder: (context, box) {
            final w = box.maxWidth / items.length;
            return Stack(
              children: [
                AnimatedPositioned(
                  duration: reduce ? Duration.zero : KMotion.base,
                  curve: KMotion.easeOut,
                  top: 0,
                  left: w * index + w / 2 - 12,
                  child: AnimatedOpacity(
                    opacity: _gliding && !reduce ? 1 : 0,
                    duration: KMotion.base,
                    child: Container(
                      width: 24,
                      height: 3,
                      decoration: BoxDecoration(color: active, borderRadius: BorderRadius.circular(2)),
                    ),
                  ),
                ),
                Row(
                  children: [
                    for (var i = 0; i < items.length; i++)
                      Expanded(
                        child: Pressable(
                          onTap: () => onTap(i),
                          semanticLabel: items[i].label,
                          scale: 0.9,
                          child: _TabButton(
                            item: items[i],
                            selected: i == index,
                            color: i == index ? active : muted,
                            reduceMotion: reduce,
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
  const _TabButton({required this.item, required this.selected, required this.color, required this.reduceMotion});

  final KTabItem item;
  final bool selected;
  final Color color;
  final bool reduceMotion;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        TweenAnimationBuilder<double>(
          key: ValueKey(selected),
          tween: Tween(begin: 0, end: 1),
          duration: (selected && !reduceMotion) ? KMotion.base : Duration.zero,
          builder: (context, t, child) {
            // Small hop: up 4px and back.
            final dy = selected ? -4 * (t < 0.5 ? t * 2 : (1 - t) * 2) : 0.0;
            return Transform.translate(offset: Offset(0, dy), child: child);
          },
          child:
              item.iconBuilder?.call(color, selected) ??
              Icon(selected ? item.activeIcon : item.icon, size: KSize.icon, color: color),
        ),
        const SizedBox(height: 2),
        Text(
          item.label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: KText.label.copyWith(color: color, letterSpacing: 0),
        ),
      ],
    );
  }
}

/// iOS-style switch from the Profile design: 48x28 track, 22 knob.
/// On = saffron.
class KToggle extends StatelessWidget {
  const KToggle({super.key, required this.value, required this.onChanged, this.semanticLabel});

  final bool value;
  final ValueChanged<bool>? onChanged;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Semantics(
      toggled: value,
      label: semanticLabel,
      child: Pressable(
        onTap: onChanged == null ? null : () => onChanged!(!value),
        scale: 0.96,
        child: AnimatedContainer(
          duration: KMotion.base,
          curve: KMotion.easeOut,
          width: 48,
          height: 28,
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: value ? c.primary : c.toggleOff,
            borderRadius: BorderRadius.circular(KRadius.full),
          ),
          child: AnimatedAlign(
            duration: KMotion.base,
            curve: KMotion.overshoot,
            alignment: value ? Alignment.centerRight : Alignment.centerLeft,
            child: Container(
              width: 22,
              height: 22,
              decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
            ),
          ),
        ),
      ),
    );
  }
}
