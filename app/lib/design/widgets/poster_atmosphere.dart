import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../perf.dart';

/// A short, silent layer of practical effects over still art. The painter
/// ticks independently of the image and the rest of the page, then rests.
/// Unknown genres use a few drifting specks of projector dust.
class PosterAtmosphere extends StatelessWidget {
  const PosterAtmosphere({super.key, required this.genre});

  final String genre;

  @override
  Widget build(BuildContext context) {
    if (!KPerf.ambient(context)) return const SizedBox.shrink();
    return IgnorePointer(
      child: RepaintBoundary(
        child: _Exposure(key: ValueKey(genre), genre: genre),
      ),
    );
  }
}

class _Exposure extends StatefulWidget {
  const _Exposure({super.key, required this.genre});
  final String genre;

  @override
  State<_Exposure> createState() => _ExposureState();
}

class _ExposureState extends State<_Exposure> with SingleTickerProviderStateMixin {
  late final _time = AnimationController(vsync: this, duration: const Duration(milliseconds: 4600))..forward();

  @override
  void dispose() {
    _time.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size.infinite, painter: _AtmospherePainter(widget.genre, _time));
}

class _AtmospherePainter extends CustomPainter {
  _AtmospherePainter(this.genre, this.time) : super(repaint: time);
  final String genre;
  final Animation<double> time;

  // One small constellation shared by all posters. The radius is also a
  // depth coordinate, so nearer particles travel faster than distant ones.
  static final _dust = () {
    final random = math.Random(187);
    return List.generate(60, (_) => (random.nextDouble(), random.nextDouble(), random.nextDouble()));
  }();

  @override
  void paint(Canvas canvas, Size size) {
    final t = time.value;
    final w = size.width, h = size.height;
    final paint = Paint()..strokeCap = StrokeCap.round;
    final rain = genre == 'suspense' || genre == 'horror';
    final petals = genre == 'romance';
    final stars = genre == 'facts';
    final count = rain ? 60 : (petals ? 11 : 28);
    final fade = math.min(1.0, (1 - t) * 5);
    if (fade == 0) return;
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    for (var i = 0; i < count; i++) {
      final (x, y, z) = _dust[i];
      final speed = 0.5 + z;
      if (rain) {
        final dy = (y + t * speed * 5) % 1;
        final end = Offset(x * w - (dy - 0.5) * 26, dy * h);
        paint
          ..color = const Color(0xFFDAF8FF).withValues(alpha: fade * (0.08 + z * 0.27))
          ..strokeWidth = 0.45 + z * 0.45;
        canvas.drawLine(end - Offset(-1.3, h * 0.05) * speed, end, paint);
      } else if (petals) {
        final phase = 7 * t + y * 10;
        final dy = (y + t * speed * 0.7) % 1;
        canvas.save();
        canvas.translate(x * w + 19 * math.sin(phase), dy * h);
        canvas.rotate(phase);
        canvas.scale(0.5 + z, (0.3 + math.cos(phase).abs()) * speed);
        paint.color = const Color(0xFFFFBCA0).withValues(alpha: fade * 0.8 * math.sin(math.pi * dy));
        canvas.drawPath(_petal, paint);
        canvas.restore();
      } else {
        final wave = math.sin(8 * t + x * 24);
        final dy = stars ? y : (y - t * speed * 0.35) % 1;
        final p = Offset(x * w + (stars ? 0 : wave * 7), dy * h);
        final light = fade * (0.65 + wave * 0.35) * math.sin(math.pi * dy);
        final color = stars ? const Color(0xFFE3F5FF) : const Color(0xFFFFB75D);
        paint.color = color.withValues(alpha: light * 0.15);
        canvas.drawCircle(p, speed * 3, paint);
        paint.color = Color.lerp(color, Colors.white, z)!.withValues(alpha: light);
        canvas.drawCircle(p, speed * 1.25, paint);
        if (stars && z > 0.6) {
          paint.strokeWidth = 0.7;
          final r = light * 6;
          canvas.drawLine(p - Offset(r, 0), p + Offset(r, 0), paint);
          canvas.drawLine(p - Offset(0, r), p + Offset(0, r), paint);
        }
      }
    }
    canvas.restore();
  }

  static final _petal = Path()
    ..moveTo(-4, 0)
    ..quadraticBezierTo(-1, -5, 5, -1)
    ..quadraticBezierTo(1, 4, -4, 0);

  @override
  bool shouldRepaint(_AtmospherePainter old) => genre != old.genre || time != old.time;
}
