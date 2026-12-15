import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../haptics.dart';
import '../motion.dart';
import '../tokens.dart';

/// Segmented control (My List tabs, Share media toggle): a pill track
/// (`c.surface`) with a sliding thumb (`c.surfaceRaised`; white with a soft
/// shadow on paper). Labels bodyStrong: active ink, inactive inkMuted.
/// Selection haptic on change. Each segment is ≥ 48 dp tall.
class KSegmented extends StatelessWidget {
  const KSegmented({
    super.key,
    required this.labels,
    required this.index,
    required this.onChanged,
    this.height = 48,
    this.onDark = false,
  });

  final List<String> labels;
  final int index;
  final ValueChanged<int> onChanged;
  final double height;

  /// Over a dark stage regardless of theme (translucent white track).
  final bool onDark;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final reduce = context.reduceMotion;
    final track = onDark ? const Color(0x1FFFFFFF) : c.surface;
    final thumb = onDark ? const Color(0x33FFFFFF) : c.surfaceRaised;
    final active = onDark ? Colors.white : c.ink;
    final idle = onDark ? const Color(0xB3FFFFFF) : c.inkMuted;
    final n = labels.length;
    if (n == 0) return const SizedBox.shrink();
    final scaler = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3);
    final h = height < scaler.scale(22) + 16 ? scaler.scale(22) + 16 : height;
    return Container(
      height: h,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      decoration: BoxDecoration(color: track, borderRadius: BorderRadius.circular(KRadius.full)),
      child: LayoutBuilder(
        builder: (context, box) {
          // Keep the same type size across the tabs. First give a longer
          // word (Downloads) more room, then scale the whole set if needed.
          final style = KText.bodyStrong;
          final widths = <double>[];
          for (final label in labels) {
            final painter = TextPainter(
              text: TextSpan(text: label, style: style),
              textDirection: Directionality.of(context),
              textScaler: scaler,
              maxLines: 1,
            )..layout();
            widths.add(painter.width.ceilToDouble());
            painter.dispose();
          }
          final room = box.maxWidth;
          final equal = widths.reduce(math.max) + 12 <= room / n;
          final total = widths.fold<double>(0, (sum, w) => sum + w);
          final fit = ((room - 12 * n) / math.max(total, 1)).clamp(0.0, 1.0);
          final gap = (room - total * fit) / n;
          final starts = [0.0];
          for (final w in widths) {
            starts.add(starts.last + (equal ? room / n : w * fit + gap));
          }
          final fontSize = style.fontSize!;
          final labelScaler = TextScaler.linear(scaler.scale(fontSize) * fit / fontSize);
          return Stack(
            children: [
              AnimatedPositionedDirectional(
                duration: reduce ? Duration.zero : const Duration(milliseconds: 240),
                curve: Curves.easeOut,
                start: starts[index],
                width: starts[index + 1] - starts[index],
                top: 4,
                bottom: 4,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: thumb,
                    borderRadius: BorderRadius.circular(KRadius.full),
                    boxShadow: onDark ? null : c.cardShadow,
                  ),
                ),
              ),
              for (var i = 0; i < n; i++)
                PositionedDirectional(
                  start: starts[i],
                  width: starts[i + 1] - starts[i],
                  top: 0,
                  bottom: 0,
                  child: Semantics(
                    button: true,
                    selected: i == index,
                    label: labels[i],
                    excludeSemantics: true,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () {
                        if (i == index) return;
                        KHaptics.selection();
                        onChanged(i);
                      },
                      child: Center(
                        child: AnimatedDefaultTextStyle(
                          duration: KMotion.micro,
                          style: style.copyWith(color: i == index ? active : idle),
                          child: Text(labels[i], maxLines: 1, textScaler: labelScaler),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
