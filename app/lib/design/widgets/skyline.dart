import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../tokens.dart';

/// A small paper theatre, painted at the width of the page. The layers are
/// deliberately translucent near the wordmark. Dark mode gets a moon and
/// lights in the windows instead of simply inverting the artwork.
class KahaniSkyline extends StatelessWidget {
  const KahaniSkyline({super.key, this.sunset = false});

  /// Richer colour on the story wheel, where there is no text
  /// over the buildings.
  final bool sunset;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return IgnorePointer(
      child: RepaintBoundary(
        child: CustomPaint(size: Size.infinite, painter: _CityPainter(c.bg, c.isLight, sunset)),
      ),
    );
  }
}

class _CityPainter extends CustomPainter {
  const _CityPainter(this.paper, this.day, this.sunset);
  final Color paper;
  final bool day;
  final bool sunset;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final scale = size.width / 390;
    final bottom = size.height * (sunset ? 1.0 : 0.72);
    final k = math.min(scale, bottom / 96);
    final base = paper;
    final sky = day ? const Color(0xFFFFCF99) : const Color(0xFF403962);
    final brick = day ? const Color(0xFFB74E26) : const Color(0xFF9787CA);
    final ink = day ? const Color(0xFF83301C) : const Color(0xFF070617);
    final light = day ? const Color(0xFFFFAE43) : const Color(0xFFFFEDD0);
    final sun = Offset(size.width * (sunset ? 0.78 : 0.48), bottom - 39 * k);

    canvas.save();
    canvas.clipRect(rect);
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [base, Color.lerp(base, sky, sunset ? 0.82 : 0.46)!, base],
          stops: const [0, 0.62, 1],
        ).createShader(rect),
    );

    final glow = Rect.fromCircle(center: sun, radius: 55 * k);
    canvas.drawOval(
      glow,
      Paint()
        ..shader = RadialGradient(
          colors: [
            light.withValues(alpha: sunset ? 0.58 : 0.19),
            light.withAlpha(0),
          ],
        ).createShader(glow),
    );
    canvas.drawCircle(sun, 19 * k, Paint()..color = light.withValues(alpha: sunset ? 1 : 0.58));
    for (final r in [23, 27, 35]) {
      canvas.drawCircle(
        sun,
        r * k,
        Paint()
          ..color = light.withValues(alpha: 0.36)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.7,
      );
    }
    if (!day) {
      final random = math.Random(395);
      for (var i = 0; i < 40; i++) {
        canvas.drawCircle(
          Offset(random.nextDouble() * size.width, random.nextDouble() * bottom),
          random.nextDouble() + 0.25,
          Paint()..color = light.withValues(alpha: random.nextDouble() * 0.68),
        );
      }
    }

    // Three layers of ridges. Use the width for the horizon and a capped
    // vertical scale, so a folded tablet doesn't stretch the domes.
    canvas.save();
    canvas.translate(0, bottom);
    canvas.scale(scale, k);
    for (var i = 0; i < 3; i++) {
      final h = 42.0 - i * 9;
      final ridge = Path()..moveTo(-1, 0);
      for (var x = -1.0; x <= 391; x += 2) {
        final y = h + 8 * math.sin(x * 0.033 + i * 3) + 4 * math.cos(x * 0.09 + i);
        ridge.lineTo(x, -y + 12 * math.sin(x * 0.009));
      }
      ridge.lineTo(391, 1);
      canvas.drawPath(ridge, Paint()..color = brick.withValues(alpha: (sunset ? 0.16 : 0.08) + 0.014 * i));
    }
    canvas.restore();
    canvas.translate(0, bottom);
    final houses = math.Random(41);
    final silhouette = Color.lerp(base, ink, sunset ? 0.60 : 0.18)!;
    final wall = Paint()..color = silhouette;
    final lamps = Paint()..color = light.withValues(alpha: sunset ? 0.9 : 0.5);
    for (var x = -1.0; x < size.width;) {
      final w = k * (8 + houses.nextDouble() * 15);
      final h = k * (9 + houses.nextDouble() * 15);
      canvas.drawRect(Rect.fromLTWH(x, -h, w + 0.3, h), wall);
      for (var dx = 3.0; dx < w / k - 1; dx += 5) {
        if (houses.nextBool()) canvas.drawRect(Rect.fromLTWH(x + dx * k, -h + 4 * k, 1.6 * k, 3 * k), lamps);
      }
      x += w;
    }
    void pavilion(double x, double y, double factor) {
      canvas.save();
      canvas.translate(size.width * x, -k * y);
      canvas.scale(k * factor);
      canvas.drawRect(const Rect.fromLTWH(-16, -3, 32, 32), wall);
      canvas.drawRect(const Rect.fromLTWH(-18, -5, 36, 2), wall);
      for (var i = -1; i <= 1; i++) {
        final left = i * 10.0;
        final arch = Path()
          ..moveTo(left - 3, 15)
          ..lineTo(left - 3, 5)
          ..quadraticBezierTo(left - 3, 2, left, 1)
          ..quadraticBezierTo(left + 3, 2, left + 3, 5)
          ..lineTo(left + 3, 15)
          ..close();
        canvas.drawPath(arch, lamps);
      }
      canvas.drawPath(
        Path()
          ..moveTo(-15, -5)
          ..cubicTo(-19, -17, -5, -18, 0, -26)
          ..cubicTo(5, -18, 19, -17, 15, -5)
          ..close(),
        wall,
      );
      canvas.drawRect(const Rect.fromLTWH(-0.75, -33, 1.5, 12), wall);
      canvas.drawCircle(const Offset(0, -28), 1.8, wall);
      canvas.restore();
    }

    pavilion(0.045, 22, 0.84);
    pavilion(0.113, 18, 0.48);
    pavilion(0.62, 16, 0.55);
    pavilion(0.89, 19, 0.58);
    pavilion(0.97, 27, 1.18);
    final bird = Paint()
      ..color = ink.withValues(alpha: sunset ? 0.78 : 0.54)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..strokeCap = StrokeCap.round;
    for (final (x, y, z) in [(-43.0, -12.0, 0.8), (-31.0, -21.0, 0.58), (-23.0, -9.0, 0.44), (27.0, -5.0, 0.54)]) {
      canvas.save();
      canvas.translate(sun.dx + x * k, sun.dy - bottom + y * k);
      canvas.scale(k * z);
      canvas.drawPath(
        Path()
          ..moveTo(-6, -2)
          ..quadraticBezierTo(-2, -2, 0, 1)
          ..quadraticBezierTo(2, -3, 6, -4),
        bird,
      );
      canvas.restore();
    }
    canvas.restore();
    if (!sunset) {
      canvas.drawRect(
        rect,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [paper.withAlpha(0), paper],
            stops: const [0.44, 0.74],
          ).createShader(rect),
      );
    }
  }

  @override
  bool shouldRepaint(_CityPainter old) => paper != old.paper || day != old.day || sunset != old.sunset;
}
