import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../motion.dart';
import '../tokens.dart';

/// The streak flame: ember when [lit], border colour when not. Each change
/// of [flickerTrigger] flickers it (scale 1 → 1.18 → .96 → 1, three times
/// over 900 ms, from the bottom centre). Reduce motion: no flicker.
class StreakFlame extends StatefulWidget {
  const StreakFlame({super.key, this.size = 20, this.lit = true, this.flickerTrigger = 0});

  final double size;
  final bool lit;
  final int flickerTrigger;

  @override
  State<StreakFlame> createState() => _StreakFlameState();
}

class _StreakFlameState extends State<StreakFlame> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: KMotion.celebrate);

  @override
  void didUpdateWidget(StreakFlame old) {
    super.didUpdateWidget(old);
    if (old.flickerTrigger != widget.flickerTrigger) flicker();
  }

  /// Flickers once (also used on first build by [StreakBadge]).
  void flicker() {
    if (!mounted || context.reduceMotion) return;
    _c.forward(from: 0);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final icon = Icon(Icons.local_fire_department_rounded, size: widget.size, color: widget.lit ? c.ember : c.border);
    return ExcludeSemantics(
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, child) {
          final v = _c.value;
          if (v == 0 || v == 1) return child!;
          // Three cycles of 1 → 1.18 → .96 → 1.
          final p = (v * 3) % 1.0;
          final k = p < 0.4
              ? 1 + 0.18 * math.sin(p / 0.4 * math.pi / 2)
              : p < 0.75
              ? 1.18 - 0.22 * ((p - 0.4) / 0.35)
              : 0.96 + 0.04 * ((p - 0.75) / 0.25);
          return Transform.scale(scale: k, alignment: Alignment.bottomCenter, child: child);
        },
        child: icon,
      ),
    );
  }
}
