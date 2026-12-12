import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../perf.dart';
import '../tokens.dart';

enum BurstKind {
  /// Double-tap love: a big heart + mini hearts (Player, Shorts).
  hearts,

  /// Streak milestone: ember dots radiating.
  embers,

  /// Premium crowning: gold flecks with gravity.
  gold,
}

/// One-shot particle bursts. An OverlayEntry with ONE RepaintBoundary, ONE
/// CustomPainter and ONE controller; it removes itself and disposes when
/// done. Angle/velocity tables are precomputed (const). Reduce motion:
/// hearts → the big heart fades only; embers/gold → nothing.
class KBurst {
  KBurst._();

  static void show(BuildContext context, {required Offset globalPosition, required BurstKind kind}) {
    final reduce = context.reduceMotion;
    if (reduce && kind != BurstKind.hearts) return;
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return;
    final box = overlay.context.findRenderObject() as RenderBox?;
    final local = box == null ? globalPosition : box.globalToLocal(globalPosition);
    late OverlayEntry entry;
    entry = OverlayEntry(
      builder: (_) => _Burst(
        origin: local,
        kind: kind,
        reduce: reduce,
        onDone: () {
          if (entry.mounted) entry.remove();
          entry.dispose();
        },
      ),
    );
    overlay.insert(entry);
  }
}

class _Burst extends StatefulWidget {
  const _Burst({required this.origin, required this.kind, required this.reduce, required this.onDone});

  final Offset origin;
  final BurstKind kind;
  final bool reduce;
  final VoidCallback onDone;

  @override
  State<_Burst> createState() => _BurstState();
}

class _BurstState extends State<_Burst> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: switch (widget.kind) {
      BurstKind.hearts => const Duration(milliseconds: 600),
      BurstKind.embers => const Duration(milliseconds: 900),
      BurstKind.gold => const Duration(milliseconds: 1200),
    },
  );

  @override
  void initState() {
    super.initState();
    _c.forward().whenCompleteOrCancel(() {
      if (mounted) widget.onDone();
    });
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return IgnorePointer(
      child: RepaintBoundary(
        child: CustomPaint(
          size: Size.infinite,
          painter: _BurstPainter(
            t: _c,
            origin: widget.origin,
            kind: widget.kind,
            reduce: widget.reduce,
            ember: c.ember,
            gold: c.gold,
          ),
        ),
      ),
    );
  }
}

class _BurstPainter extends CustomPainter {
  _BurstPainter({
    required this.t,
    required this.origin,
    required this.kind,
    required this.reduce,
    required this.ember,
    required this.gold,
  }) : super(repaint: t);

  final Animation<double> t;
  final Offset origin;
  final BurstKind kind;
  final bool reduce;
  final Color ember;
  final Color gold;

  // Mini hearts: fixed angles -150°..-30° and distances.
  static const _heartAngles = [-150.0, -126.0, -102.0, -78.0, -54.0, -30.0];
  static const _heartDist = [52.0, 66.0, 44.0, 70.0, 58.0, 40.0];

  // Embers: 16 directions, 30-80 dp.
  static const _emberDist = [
    62.0,
    40.0,
    78.0,
    50.0,
    70.0,
    34.0,
    58.0,
    80.0,
    44.0,
    66.0,
    30.0,
    74.0,
    52.0,
    38.0,
    68.0,
    48.0,
  ];

  // Gold: angle (deg from up), speed dp/s.
  static const _goldAngle = [
    -40.0, -32.0, -24.0, -18.0, -10.0, -4.0, 2.0, 8.0, 14.0, 20.0, 28.0, 36.0, //
    -36.0, -26.0, -16.0, -8.0, 0.0, 6.0, 12.0, 22.0, 30.0, 40.0, -20.0, 18.0,
  ];
  static const _goldSpeed = [
    180.0, 240.0, 150.0, 260.0, 200.0, 130.0, 220.0, 170.0, 250.0, 140.0, 210.0, 190.0, //
    230.0, 160.0, 120.0, 245.0, 205.0, 175.0, 135.0, 215.0, 155.0, 195.0, 225.0, 165.0,
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final v = t.value;
    switch (kind) {
      case BurstKind.hearts:
        _hearts(canvas, v);
      case BurstKind.embers:
        _embers(canvas, v);
      case BurstKind.gold:
        _gold(canvas, v);
    }
  }

  void _hearts(Canvas canvas, double v) {
    // Big heart: scale 0 → 1.35 → 1.0 (first 300 ms), drift up 24, fade by 600 ms.
    final ms = v * 600;
    double scale;
    if (reduce) {
      scale = 1;
    } else if (ms < 150) {
      scale = 1.35 * Curves.easeOut.transform(ms / 150);
    } else if (ms < 300) {
      scale = 1.35 - 0.35 * Curves.easeOut.transform((ms - 150) / 150);
    } else {
      scale = 1;
    }
    final alpha = ms < 300 ? 1.0 : (1 - (ms - 300) / 300).clamp(0.0, 1.0);
    final big = origin.translate(0, reduce ? 0 : -24 * v);
    _heart(canvas, big, 96 * scale, KAccent.heartRed.withValues(alpha: alpha));
    if (reduce) return;
    final n = KPerf.particles(_heartAngles.length);
    for (var i = 0; i < n; i++) {
      final a = _heartAngles[i] * math.pi / 180;
      final d = _heartDist[i] * Curves.easeOut.transform(v);
      final p = origin + Offset(math.cos(a) * d, math.sin(a) * d);
      _heart(canvas, p, 14, KAccent.heartRed.withValues(alpha: (1 - v).clamp(0.0, 1.0)));
    }
  }

  void _heart(Canvas canvas, Offset c, double size, Color color) {
    if (size <= 0) return;
    final s = size / 24;
    // Material "favorite" path, centred.
    final p = Path()
      ..moveTo(12, 21.35)
      ..lineTo(10.55, 20.03)
      ..cubicTo(5.4, 15.36, 2, 12.28, 2, 8.5)
      ..cubicTo(2, 5.42, 4.42, 3, 7.5, 3)
      ..cubicTo(9.24, 3, 10.91, 3.81, 12, 5.09)
      ..cubicTo(13.09, 3.81, 14.76, 3, 16.5, 3)
      ..cubicTo(19.58, 3, 22, 5.42, 22, 8.5)
      ..cubicTo(22, 12.28, 18.6, 15.36, 13.45, 20.04)
      ..close();
    canvas.save();
    canvas.translate(c.dx - 12 * s, c.dy - 12 * s);
    canvas.scale(s);
    canvas.drawPath(p, Paint()..color = color);
    canvas.restore();
  }

  void _embers(Canvas canvas, double v) {
    final e = Curves.easeOut.transform(v);
    final n = KPerf.particles(_emberDist.length);
    final paint = Paint()..color = ember.withValues(alpha: (1 - v).clamp(0.0, 1.0));
    for (var i = 0; i < n; i++) {
      final a = (i / n) * 2 * math.pi;
      final d = _emberDist[i] * e;
      canvas.drawCircle(origin + Offset(math.cos(a) * d, math.sin(a) * d), 2, paint);
    }
  }

  void _gold(Canvas canvas, double v) {
    final secs = v * 1.2;
    final n = KPerf.particles(_goldAngle.length);
    final paint = Paint()..color = gold.withValues(alpha: (1 - v * v).clamp(0.0, 1.0));
    for (var i = 0; i < n; i++) {
      final a = _goldAngle[i] * math.pi / 180;
      final sp = _goldSpeed[i];
      final x = math.sin(a) * sp * secs;
      final y = -math.cos(a) * sp * secs + 0.5 * 600 * secs * secs;
      canvas.save();
      canvas.translate(origin.dx + x, origin.dy + y);
      canvas.rotate(secs * (i.isEven ? 6 : -5));
      canvas.drawRect(const Rect.fromLTWH(-1.5, -3, 3, 6), paint);
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_BurstPainter old) => old.t != t || old.origin != origin || old.kind != kind;
}
