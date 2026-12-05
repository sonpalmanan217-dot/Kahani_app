import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Generated "mythic" artwork used whenever a story has no poster yet:
/// a dusk sky, a glowing sun with a mandala halo, stars, and a silhouette
/// (temple, Kailash peaks, ocean waves or lotus). Same id = same art.
class MythicArt extends StatelessWidget {
  const MythicArt({super.key, required this.seed});

  final String seed;

  @override
  Widget build(BuildContext context) => CustomPaint(painter: _MythicPainter(seed), child: const SizedBox.expand());
}

class _Palette {
  const _Palette(this.top, this.bottom, this.accent, this.glow);
  final Color top;
  final Color bottom;
  final Color accent;
  final Color glow;
}

const _palettes = [
  _Palette(Color(0xFF1C0603), Color(0xFF9A3412), Color(0xFFFFC46B), Color(0xFFFF8A1F)), // saffron dusk
  _Palette(Color(0xFF07081F), Color(0xFF3B1C74), Color(0xFFF7D98B), Color(0xFFB57BFF)), // royal indigo
  _Palette(Color(0xFF021512), Color(0xFF0F5C4C), Color(0xFFF2D27A), Color(0xFF3DDBB4)), // emerald temple
  _Palette(Color(0xFF16030A), Color(0xFF8C1C33), Color(0xFFFFC46B), Color(0xFFFF5A5F)), // crimson
  _Palette(Color(0xFF030F20), Color(0xFF0D4F80), Color(0xFFF5D08A), Color(0xFF4FC3F7)), // ocean night
  _Palette(Color(0xFF140818), Color(0xFF6E2C5E), Color(0xFFFFD1A1), Color(0xFFFF8FB1)), // lotus pink
];

class _MythicPainter extends CustomPainter {
  _MythicPainter(this.seed) : _hash = _stableHash(seed);

  final String seed;
  final int _hash;

  static int _stableHash(String s) {
    var h = 2166136261;
    for (final c in s.codeUnits) {
      h = ((h ^ c) * 16777619) & 0x7fffffff;
    }
    return h;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final rnd = math.Random(_hash);
    final p = _palettes[_hash % _palettes.length];
    final w = size.width, h = size.height;
    final rect = Offset.zero & size;

    // Sky.
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [p.top, p.bottom, p.top],
          stops: const [0, 0.62, 1],
        ).createShader(rect),
    );

    // Stars.
    final star = Paint()..color = p.accent.withValues(alpha: 0.7);
    for (var i = 0; i < 40; i++) {
      final o = Offset(rnd.nextDouble() * w, rnd.nextDouble() * h * 0.5);
      canvas.drawCircle(o, rnd.nextDouble() * 1.1 + 0.2, star..color = p.accent.withValues(alpha: rnd.nextDouble() * 0.6 + 0.1));
    }

    // Sun / moon with glow and mandala halo.
    final c = Offset(w * (0.38 + rnd.nextDouble() * 0.24), h * (0.30 + rnd.nextDouble() * 0.08));
    final r = math.min(w, h) * 0.17;
    canvas.drawCircle(
      c,
      r * 4,
      Paint()
        ..shader = RadialGradient(
          colors: [p.glow.withValues(alpha: 0.55), p.glow.withValues(alpha: 0)],
        ).createShader(Rect.fromCircle(center: c, radius: r * 4)),
    );

    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(0.8, w / 260)
      ..color = p.accent.withValues(alpha: 0.35);
    // Rays.
    for (var i = 0; i < 48; i++) {
      final a = i * math.pi * 2 / 48;
      canvas.drawLine(
        c + Offset(math.cos(a), math.sin(a)) * r * 1.9,
        c + Offset(math.cos(a), math.sin(a)) * r * (i.isEven ? 2.6 : 2.25),
        ring,
      );
    }
    // Petal rings.
    for (final (radius, count) in [(r * 1.35, 12), (r * 1.7, 18)]) {
      for (var i = 0; i < count; i++) {
        final a = i * math.pi * 2 / count;
        canvas.save();
        canvas.translate(c.dx, c.dy);
        canvas.rotate(a);
        canvas.drawOval(Rect.fromCenter(center: Offset(radius, 0), width: r * 0.55, height: r * 0.22), ring);
        canvas.restore();
      }
    }
    canvas.drawCircle(c, r * 2.0, ring);
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..shader = RadialGradient(
          colors: [Colors.white.withValues(alpha: 0.95), p.accent, p.glow],
          stops: const [0, 0.55, 1],
        ).createShader(Rect.fromCircle(center: c, radius: r)),
    );

    // Silhouette.
    final dark = Color.lerp(p.top, Colors.black, 0.35)!;
    final sil = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color.lerp(dark, p.bottom, 0.25)!, dark],
      ).createShader(Rect.fromLTWH(0, h * 0.55, w, h * 0.45));
    switch (_hash % 4) {
      case 0:
        _temple(canvas, size, sil, p);
      case 1:
        _peaks(canvas, size, sil, rnd);
      case 2:
        _waves(canvas, size, sil, p);
      default:
        _lotus(canvas, size, sil, p);
    }

    // Vignette for depth.
    canvas.drawRect(
      rect,
      Paint()
        ..shader = RadialGradient(
          radius: 0.95,
          colors: [Colors.transparent, Colors.black.withValues(alpha: 0.45)],
        ).createShader(rect),
    );
  }

  void _temple(Canvas canvas, Size s, Paint paint, _Palette p) {
    final w = s.width, h = s.height;
    final ground = h * 0.86;
    final path = Path()..moveTo(0, h);
    path.lineTo(0, ground);
    // Shikhara: stacked tiers.
    final cx = w * 0.5;
    final base = w * 0.42;
    path.lineTo(cx - base / 2, ground);
    path.lineTo(cx - base / 2, ground - h * 0.06);
    for (var i = 0; i < 4; i++) {
      final half = base / 2 * (1 - i * 0.2);
      final y = ground - h * 0.06 - i * h * 0.07;
      path.lineTo(cx - half, y);
      path.lineTo(cx - half * 0.86, y - h * 0.05);
    }
    path.quadraticBezierTo(cx, ground - h * 0.5, cx + base * 0.07 * 1.9, ground - h * 0.06 - 3 * h * 0.07 - h * 0.05);
    for (var i = 3; i >= 0; i--) {
      final half = base / 2 * (1 - i * 0.2);
      final y = ground - h * 0.06 - i * h * 0.07;
      path.lineTo(cx + half * 0.86, y - h * 0.05);
      path.lineTo(cx + half, y);
    }
    path.lineTo(cx + base / 2, ground);
    path.lineTo(w, ground);
    path.lineTo(w, h);
    path.close();
    canvas.drawPath(path, paint);
    // Flag on top.
    final top = Offset(cx, ground - h * 0.47);
    canvas.drawLine(top, top - Offset(0, h * 0.05), Paint()..color = p.accent..strokeWidth = 1.5);
    canvas.drawPath(
      Path()
        ..moveTo(top.dx, top.dy - h * 0.05)
        ..lineTo(top.dx + w * 0.07, top.dy - h * 0.04)
        ..lineTo(top.dx, top.dy - h * 0.03)
        ..close(),
      Paint()..color = p.glow,
    );
  }

  void _peaks(Canvas canvas, Size s, Paint paint, math.Random rnd) {
    final w = s.width, h = s.height;
    final path = Path()..moveTo(0, h);
    path.lineTo(0, h * 0.78);
    path.lineTo(w * 0.18, h * 0.66);
    path.lineTo(w * 0.32, h * 0.72);
    path.lineTo(w * 0.52, h * 0.5);
    path.lineTo(w * 0.7, h * 0.68);
    path.lineTo(w * 0.84, h * 0.62);
    path.lineTo(w, h * 0.74);
    path.lineTo(w, h);
    path.close();
    canvas.drawPath(path, paint);
    // Snow cap on the tallest peak (Kailash).
    canvas.drawPath(
      Path()
        ..moveTo(w * 0.45, h * 0.565)
        ..lineTo(w * 0.52, h * 0.5)
        ..lineTo(w * 0.59, h * 0.565)
        ..lineTo(w * 0.555, h * 0.55)
        ..lineTo(w * 0.52, h * 0.575)
        ..lineTo(w * 0.485, h * 0.55)
        ..close(),
      Paint()..color = Colors.white.withValues(alpha: 0.75),
    );
  }

  void _waves(Canvas canvas, Size s, Paint paint, _Palette p) {
    final w = s.width, h = s.height;
    for (var layer = 0; layer < 3; layer++) {
      final y0 = h * (0.72 + layer * 0.08);
      final path = Path()..moveTo(0, h);
      path.lineTo(0, y0);
      const n = 6;
      for (var i = 0; i < n; i++) {
        final x1 = w * (i + 0.5) / n, x2 = w * (i + 1) / n;
        path.quadraticBezierTo(x1, y0 - h * 0.035 * (layer.isEven ? 1 : -1), x2, y0);
      }
      path.lineTo(w, h);
      path.close();
      canvas.drawPath(path, paint);
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = p.accent.withValues(alpha: 0.25),
      );
    }
  }

  void _lotus(Canvas canvas, Size s, Paint paint, _Palette p) {
    final w = s.width, h = s.height;
    canvas.drawRect(Rect.fromLTWH(0, h * 0.86, w, h * 0.14), paint);
    final c = Offset(w * 0.5, h * 0.86);
    final petal = Paint()
      ..shader = LinearGradient(
        begin: Alignment.bottomCenter,
        end: Alignment.topCenter,
        colors: [Color.lerp(p.bottom, Colors.black, 0.3)!, p.glow.withValues(alpha: 0.9)],
      ).createShader(Rect.fromLTWH(0, h * 0.6, w, h * 0.3));
    for (final (angle, len, wide) in [
      (-1.1, 0.16, 0.10),
      (1.1, 0.16, 0.10),
      (-0.55, 0.21, 0.12),
      (0.55, 0.21, 0.12),
      (0.0, 0.25, 0.13),
    ]) {
      canvas.save();
      canvas.translate(c.dx, c.dy);
      canvas.rotate(angle);
      final L = h * len, W = w * wide;
      canvas.drawPath(
        Path()
          ..moveTo(0, 0)
          ..quadraticBezierTo(-W, -L * 0.5, 0, -L)
          ..quadraticBezierTo(W, -L * 0.5, 0, 0),
        petal,
      );
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_MythicPainter old) => old.seed != seed;
}
