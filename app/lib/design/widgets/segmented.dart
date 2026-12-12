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
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(color: track, borderRadius: BorderRadius.circular(KRadius.full)),
      child: Stack(
        children: [
          AnimatedAlign(
            duration: reduce ? Duration.zero : const Duration(milliseconds: 240),
            curve: Curves.easeOut,
            alignment: Alignment(n == 1 ? 0 : -1 + 2 * index / (n - 1), 0),
            child: FractionallySizedBox(
              widthFactor: 1 / n,
              heightFactor: 1,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: thumb,
                  borderRadius: BorderRadius.circular(KRadius.full),
                  boxShadow: onDark ? null : c.cardShadow,
                ),
              ),
            ),
          ),
          Row(
            children: [
              for (var i = 0; i < n; i++)
                Expanded(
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
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          child: AnimatedDefaultTextStyle(
                            duration: KMotion.micro,
                            style: KText.bodyStrong.copyWith(color: i == index ? active : idle),
                            child: Text(labels[i], maxLines: 1, overflow: TextOverflow.ellipsis, textScaler: scaler),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
