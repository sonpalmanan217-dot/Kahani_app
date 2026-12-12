import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../tokens.dart';

/// Warm shimmer for loading states (never spinners). Wrap one or more
/// [Skeleton] boxes shaped like the real cards (hero, 132×232 Part-2 cards,
/// 200×112 shelf tiles, text lines); a single animation drives them all.
///
/// Each skeleton paints the sweep itself (one gradient across the whole
/// Shimmer area) inside one repaint boundary: no offscreen layer per frame,
/// which matters on low-end GPUs.
class Shimmer extends StatefulWidget {
  const Shimmer({super.key, required this.child});
  final Widget child;

  /// Skeleton fill: a step off both bg and surface (warm paper #EFE7DC /
  /// warm charcoal #1E1B18).
  static Color baseColor(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? const Color(0xFF1E1B18) : const Color(0xFFEFE7DC);

  /// The sweep: always lighter than [baseColor].
  static Color highlightColor(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? const Color(0xFF2B2723) : const Color(0xFFFBF7F1);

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
  Widget build(BuildContext context) => _ShimmerScope(
    sweep: _c,
    child: _ShimmerArea(child: widget.child),
  );
}

class _ShimmerScope extends InheritedWidget {
  const _ShimmerScope({required this.sweep, required super.child});
  final AnimationController sweep;

  @override
  bool updateShouldNotify(_ShimmerScope old) => old.sweep != sweep;
}

/// The Shimmer's own layer; skeletons measure the sweep against its size.
class _ShimmerArea extends SingleChildRenderObjectWidget {
  const _ShimmerArea({super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderShimmerArea();
}

class _RenderShimmerArea extends RenderProxyBox {
  @override
  bool get isRepaintBoundary => true;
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

  /// Poster / card placeholder with the light edition's 20 dp corners.
  const Skeleton.card({super.key, this.width, this.height, this.radius = KRadius.lg}) : circle = false;

  @override
  Widget build(BuildContext context) => _SkeletonPaint(
    sweep: context.dependOnInheritedWidgetOfExactType<_ShimmerScope>()?.sweep,
    base: Shimmer.baseColor(context),
    highlight: Shimmer.highlightColor(context),
    radius: radius,
    circle: circle,
    // Same sizing as before: a childless Container fills bounded space.
    child: Container(width: width, height: height), // ignore: sized_box_for_whitespace
  );
}

class _SkeletonPaint extends SingleChildRenderObjectWidget {
  const _SkeletonPaint({
    required this.sweep,
    required this.base,
    required this.highlight,
    required this.radius,
    required this.circle,
    super.child,
  });

  final AnimationController? sweep;
  final Color base;
  final Color highlight;
  final double radius;
  final bool circle;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderSkeleton(sweep, base, highlight, radius, circle);

  @override
  void updateRenderObject(BuildContext context, _RenderSkeleton r) {
    r
      ..sweep = sweep
      ..base = base
      ..highlight = highlight
      ..radius = radius
      ..circle = circle;
  }
}

class _RenderSkeleton extends RenderProxyBox {
  _RenderSkeleton(this._sweep, this._base, this._highlight, this._radius, this._circle);

  AnimationController? _sweep;
  set sweep(AnimationController? v) {
    if (v == _sweep) return;
    if (attached) _sweep?.removeListener(markNeedsPaint);
    _sweep = v;
    if (attached) _sweep?.addListener(markNeedsPaint);
    markNeedsPaint();
  }

  Color _base;
  set base(Color v) {
    if (v == _base) return;
    _base = v;
    markNeedsPaint();
  }

  Color _highlight;
  set highlight(Color v) {
    if (v == _highlight) return;
    _highlight = v;
    markNeedsPaint();
  }

  double _radius;
  set radius(double v) {
    if (v == _radius) return;
    _radius = v;
    markNeedsPaint();
  }

  bool _circle;
  set circle(bool v) {
    if (v == _circle) return;
    _circle = v;
    markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _sweep?.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _sweep?.removeListener(markNeedsPaint);
    super.detach();
  }

  _RenderShimmerArea? _area() {
    RenderObject? p = parent;
    while (p != null && p is! _RenderShimmerArea) {
      p = p.parent;
    }
    return p as _RenderShimmerArea?;
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (size.isEmpty) return;
    final paint = Paint()..color = _base;
    final sweep = _sweep;
    final area = sweep == null ? null : _area();
    if (sweep != null && area != null && area.hasSize && sweep.isAnimating) {
      // The gradient spans the whole Shimmer area, so all skeletons share one sweep.
      final origin = localToGlobal(Offset.zero, ancestor: area);
      final t = sweep.value * 3 - 1; // -1 .. 2
      paint.shader = LinearGradient(
        begin: Alignment(-1 + t, -0.3),
        end: Alignment(1 + t, 0.3),
        colors: [_base, _highlight, _base],
        stops: const [0.25, 0.5, 0.75],
      ).createShader((offset - origin) & area.size);
    }
    final rect = offset & size;
    if (_circle) {
      context.canvas.drawCircle(rect.center, rect.shortestSide / 2, paint);
    } else {
      context.canvas.drawRRect(RRect.fromRectAndRadius(rect, Radius.circular(_radius)), paint);
    }
  }
}
