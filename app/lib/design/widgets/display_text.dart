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

/// A kicker / meta line whose [parts] are joined by a painted ✦ ("THE LAST
/// LOCAL ✦ EP 3", "Mythology ✦ 1:52"). Empty parts are skipped. One line,
/// ellipsis. Screen readers hear the parts joined by commas.
///
/// ```dart
/// KStarLine([series.titleFor(l).toUpperCase(), s.epShort(n).toUpperCase()],
///   style: KText.kicker.copyWith(color: Colors.white70))
/// ```
class KStarLine extends StatelessWidget {
  const KStarLine(this.parts, {super.key, required this.style, this.maxLines = 1, this.starColor, this.textAlign});

  final List<String> parts;
  final TextStyle style;
  final int maxLines;
  final Color? starColor;
  final TextAlign? textAlign;

  @override
  Widget build(BuildContext context) {
    final items = parts.where((p) => p.trim().isNotEmpty).toList();
    final st = KText.forText(style, items.join(), minHeight: 1.4);
    final size = (st.fontSize ?? 13) * 0.62;
    final gap = (st.fontSize ?? 13) * 0.45;
    final spans = <InlineSpan>[];
    for (var i = 0; i < items.length; i++) {
      if (i > 0) {
        spans.add(
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: gap),
              child: KStar(size: size, color: starColor ?? st.color),
            ),
          ),
        );
      }
      spans.add(TextSpan(text: items[i]));
    }
    return Text.rich(
      TextSpan(style: st, children: spans),
      maxLines: maxLines,
      overflow: TextOverflow.ellipsis,
      textAlign: textAlign,
      semanticsLabel: items.join(', '),
    );
  }
}
