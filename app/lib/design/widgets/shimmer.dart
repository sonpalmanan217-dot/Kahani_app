import 'package:material_ui/material_ui.dart';

import '../tokens.dart';

/// Grey shimmer for loading states (never spinners). Wrap one or more
/// [Skeleton] boxes; a single animation drives them all.
class Shimmer extends StatefulWidget {
  const Shimmer({super.key, required this.child});
  final Widget child;

  /// Skeleton fill: a step off both bg and surface, so skeletons show on
  /// white, on the grey Profile page and on black.
  static Color baseColor(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? const Color(0xFF1C1C1F) : const Color(0xFFECECEE);

  /// The sweep: always lighter than [baseColor].
  static Color highlightColor(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? const Color(0xFF2A2A2E) : const Color(0xFFF9F9FA);

  @override
  State<Shimmer> createState() => _ShimmerState();
}

class _ShimmerState extends State<Shimmer> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1300));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (context.reduceMotion) {
      _c.stop();
    } else if (!_c.isAnimating) {
      _c.repeat();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final base = Shimmer.baseColor(context);
    final hi = Shimmer.highlightColor(context);
    return AnimatedBuilder(
      animation: _c,
      child: widget.child,
      builder: (context, child) {
        final t = _c.value * 3 - 1; // -1 .. 2
        return ShaderMask(
          blendMode: BlendMode.srcATop,
          shaderCallback: (rect) => LinearGradient(
            begin: Alignment(-1 + t, -0.3),
            end: Alignment(1 + t, 0.3),
            colors: [base, hi, base],
            stops: const [0.25, 0.5, 0.75],
          ).createShader(rect),
          child: child,
        );
      },
    );
  }
}

/// A grey placeholder block. Put inside a [Shimmer].
class Skeleton extends StatelessWidget {
  const Skeleton({super.key, this.width, this.height, this.radius = KRadius.md, this.circle = false});

  final double? width;
  final double? height;
  final double radius;
  final bool circle;

  /// Text line placeholder.
  const Skeleton.line({super.key, this.width = 120, this.height = 12}) : radius = 6, circle = false;

  @override
  Widget build(BuildContext context) => Container(
    width: width,
    height: height,
    decoration: BoxDecoration(
      color: Shimmer.baseColor(context),
      shape: circle ? BoxShape.circle : BoxShape.rectangle,
      borderRadius: circle ? null : BorderRadius.circular(radius),
    ),
  );
}
