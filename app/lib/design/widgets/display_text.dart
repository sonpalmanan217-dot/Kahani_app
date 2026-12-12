import 'package:material_ui/material_ui.dart';

import '../tokens.dart';

/// Big Rozha One text done right: maxLines + ellipsis, text scale clamped
/// to 1.15 (display rules), and taller lines when the text is Devanagari so
/// matras and conjuncts never clip or collide (Hindi titles in Rozha's own
/// Devanagari). Use for every [KText.marquee] / [KText.cliff] /
/// [KText.section] / numeral string.
///
/// ```dart
/// KDisplayText(ep.titleFor(lang), style: KText.marquee.copyWith(color: Colors.white), maxLines: 2)
/// ```
class KDisplayText extends StatelessWidget {
  const KDisplayText(
    this.text, {
    super.key,
    required this.style,
    this.maxLines = 2,
    this.textAlign,
    this.semanticsLabel,
    this.maxScale = 1.15,
  });

  final String text;
  final TextStyle style;
  final int maxLines;
  final TextAlign? textAlign;
  final String? semanticsLabel;
  final double maxScale;

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: maxScale);
    return Text(
      text,
      maxLines: maxLines,
      overflow: TextOverflow.ellipsis,
      textAlign: textAlign,
      textScaler: scaler,
      semanticsLabel: semanticsLabel,
      style: KText.forText(style, text),
    );
  }
}

/// The ✦ separator, painted (neither Poppins nor Rozha has the glyph, and a
/// system fallback would differ per phone). Sized from the text it sits in.
class KStar extends StatelessWidget {
  const KStar({super.key, this.size = 10, this.color});

  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final col = color ?? DefaultTextStyle.of(context).style.color ?? context.colors.inkMuted;
    return ExcludeSemantics(
      child: CustomPaint(size: Size.square(size), painter: _StarPainter(col)),
    );
  }
}

class _StarPainter extends CustomPainter {
  _StarPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size s) {
    final w = s.width, h = s.height;
    final cx = w / 2, cy = h / 2;
    const k = 0.12; // waist: how pinched the star is
    final p = Path()
      ..moveTo(cx, 0)
      ..quadraticBezierTo(cx + w * k, cy - h * k, w, cy)
      ..quadraticBezierTo(cx + w * k, cy + h * k, cx, h)
      ..quadraticBezierTo(cx - w * k, cy + h * k, 0, cy)
      ..quadraticBezierTo(cx - w * k, cy - h * k, cx, 0)
      ..close();
    canvas.drawPath(p, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_StarPainter old) => old.color != color;
}

/// A single text run keeps separators on the type baseline, also at
/// large text sizes. Screen readers pause between pieces of metadata.
class KMetaLine extends StatelessWidget {
  const KMetaLine(this.parts, {required this.style, this.maxLines = 1, this.textAlign, super.key});

  final List<String> parts;
  final TextStyle style;
  final int maxLines;
  final TextAlign? textAlign;

  @override
  Widget build(BuildContext context) {
    final items = parts.where((part) => part.trim().isNotEmpty);
    final line = items.join(' · ');
    return Text(
      line,
      style: KText.forText(style, line, minHeight: 1.4),
      maxLines: maxLines,
      overflow: TextOverflow.ellipsis,
      textAlign: textAlign,
      semanticsLabel: items.join(', '),
    );
  }
}
