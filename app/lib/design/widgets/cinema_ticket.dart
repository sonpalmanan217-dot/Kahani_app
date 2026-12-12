import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../tokens.dart';

/// A paper ticket with a tear-off tab for the play action. Draw the
/// silhouette directly so the notches show the real background underneath
/// (including during a swipe). Nothing here measures or clips the child.
class CinemaTicket extends StatelessWidget {
  const CinemaTicket({super.key, required this.child, this.stub = 68, this.radius = 18});

  final Widget child;
  final double stub;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return CustomPaint(
      painter: _TicketPainter(
        paper: c.isLight ? c.surfaceRaised : c.surface,
        line: c.border,
        tint: c.primarySoft,
        stub: stub,
        radius: radius,
      ),
      child: child,
    );
  }
}

class _TicketPainter extends CustomPainter {
  const _TicketPainter({
    required this.paper,
    required this.line,
    required this.tint,
    required this.stub,
    required this.radius,
  });
  final Color paper;
  final Color line;
  final Color tint;
  final double stub;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= stub + radius + 8 || size.height < 18) return;
    final w = size.width - 0.5, h = size.height - 0.5;
    final x = size.width - stub;
    final r = math.min(radius, h / 2);
    const cut = 8.0;
    const edge = 0.5;
    final outline = Path()
      ..moveTo(r, edge)
      ..lineTo(x - cut, edge)
      ..arcToPoint(Offset(x + cut, edge), radius: const Radius.circular(cut), clockwise: false)
      ..lineTo(w - r, edge)
      ..quadraticBezierTo(w, edge, w, r)
      ..lineTo(w, h - r)
      ..quadraticBezierTo(w, h, w - r, h)
      ..lineTo(x + cut, h)
      ..arcToPoint(Offset(x - cut, h), radius: const Radius.circular(cut), clockwise: false)
      ..lineTo(r, h)
      ..quadraticBezierTo(edge, h, edge, h - r)
      ..lineTo(edge, r)
      ..quadraticBezierTo(edge, edge, r, edge)
      ..close();

    final tab = Color.lerp(paper, tint, 0.70)!;
    final split = x / size.width;
    final paperPaint = Paint()
      ..shader = LinearGradient(
        colors: [paper, paper, tab, tab],
        stops: [0, split, split, 1],
      ).createShader(Offset.zero & size);
    canvas.drawPath(outline, paperPaint);
    final pen = Paint()
      ..color = line
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    canvas.drawPath(outline, pen);
    pen.strokeCap = StrokeCap.round;
    for (var y = cut + 4; y < h - cut - 5; y += 7) {
      canvas.drawLine(Offset(x, y), Offset(x, y + 3), pen);
    }
  }

  @override
  bool shouldRepaint(_TicketPainter old) =>
      paper != old.paper || line != old.line || tint != old.tint || stub != old.stub || radius != old.radius;
}
