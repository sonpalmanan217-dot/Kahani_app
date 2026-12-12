import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../tokens.dart';

/// A circular countdown: white-18 % track, an ember arc from 12 o'clock
/// clockwise to [progress], and a 6 dp ember head dot at the arc end. The
/// caller owns the controller (0 → 1). Repaints only (no rebuilds). Shows
/// progress under reduce motion too (it is information).
///
/// ```dart
/// CountdownRing(progress: _skip, size: 40,
///   child: OdometerText('$left', style: KText.countdown.copyWith(color: Colors.white)))
/// ```
class CountdownRing extends StatelessWidget {
  const CountdownRing({super.key, required this.progress, this.size = 40, this.stroke = 3, this.child, this.color});

  final Animation<double> progress;
  final double size;
  final double stroke;
  final Widget? child;

  /// Arc colour; defaults to the ember.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final ember = color ?? context.colors.ember;
    return SizedBox.square(
      dimension: size,
      child: RepaintBoundary(
        child: CustomPaint(
          painter: _RingPainter(progress, ember, stroke),
          child: child == null ? null : Center(child: child),
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter(this.t, this.color, this.stroke) : super(repaint: t);
  final Animation<double> t;
  final Color color;
  final double stroke;

  @override
  void paint(Canvas canvas, Size size) {
    final r = (math.min(size.width, size.height) - stroke) / 2;
    final c = size.center(Offset.zero);
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..color = const Color(0x2EFFFFFF)
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke,
    );
    final v = t.value.clamp(0.0, 1.0);
    if (v <= 0) return;
    final sweep = 2 * math.pi * v;
    canvas.drawArc(
      Rect.fromCircle(center: c, radius: r),
      -math.pi / 2,
      sweep,
      false,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.round,
    );
    final a = -math.pi / 2 + sweep;
    canvas.drawCircle(c + Offset(math.cos(a) * r, math.sin(a) * r), 3, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.t != t || old.color != color || old.stroke != stroke;
}

/// A countdown drawn AROUND a rounded-rect button: the outline grows from
/// top-centre clockwise to [progress]. Wrap the button; the stroke is drawn
/// just inside the child's bounds.
///
/// ```dart
/// CountdownBorder(progress: _countdown, radius: 28,
///   child: KButton(label: s.playNow, variant: KButtonVariant.video, onTap: …))
/// ```
class CountdownBorder extends StatelessWidget {
  const CountdownBorder({
    super.key,
    required this.progress,
    required this.radius,
    required this.child,
    this.stroke = 3,
    this.color,
  });

  final Animation<double> progress;
  final double radius;
  final Widget child;
  final double stroke;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final ember = color ?? context.colors.ember;
    return CustomPaint(foregroundPainter: _BorderPainter(progress, ember, stroke, radius), child: child);
  }
}

class _BorderPainter extends CustomPainter {
  _BorderPainter(this.t, this.color, this.stroke, this.radius) : super(repaint: t);
  final Animation<double> t;
  final Color color;
  final double stroke;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final v = t.value.clamp(0.0, 1.0);
    if (v <= 0) return;
    final rect = (Offset.zero & size).deflate(stroke / 2);
    final r = math.min(radius, rect.shortestSide / 2);
    // Start at top-centre, clockwise: build the path in that order.
    final w = rect.width, h = rect.height, l = rect.left, tp = rect.top;
    final path = Path()
      ..moveTo(l + w / 2, tp)
      ..lineTo(l + w - r, tp)
      ..arcToPoint(Offset(l + w, tp + r), radius: Radius.circular(r))
      ..lineTo(l + w, tp + h - r)
      ..arcToPoint(Offset(l + w - r, tp + h), radius: Radius.circular(r))
      ..lineTo(l + r, tp + h)
      ..arcToPoint(Offset(l, tp + h - r), radius: Radius.circular(r))
      ..lineTo(l, tp + r)
      ..arcToPoint(Offset(l + r, tp), radius: Radius.circular(r))
      ..close();
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    final out = Path();
    for (final ui.PathMetric m in path.computeMetrics()) {
      out.addPath(m.extractPath(0, m.length * v), Offset.zero);
    }
    canvas.drawPath(out, paint);
  }

  @override
  bool shouldRepaint(_BorderPainter old) =>
      old.t != t || old.color != color || old.stroke != stroke || old.radius != radius;
}
