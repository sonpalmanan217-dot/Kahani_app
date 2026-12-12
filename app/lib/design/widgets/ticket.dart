import 'package:material_ui/material_ui.dart';

import '../motion.dart';
import '../tokens.dart';
import 'motion_widgets.dart';

/// A rounded rectangle with semicircle notches at the middle of the left
/// and right edges: the reel-code ticket shape. Use it in a
/// `ShapeDecoration` (code tickets, the Search code-match card).
class TicketBorder extends OutlinedBorder {
  const TicketBorder({this.radius = 10, this.notch = 5, super.side = BorderSide.none});

  final double radius;
  final double notch;

  Path _path(Rect rect) {
    final r = RRect.fromRectAndRadius(rect, Radius.circular(radius.clamp(0, rect.shortestSide / 2)));
    final n = notch.clamp(0.0, rect.height / 2);
    final cy = rect.center.dy;
    final base = Path()..addRRect(r);
    final holes = Path()
      ..addOval(Rect.fromCircle(center: Offset(rect.left, cy), radius: n))
      ..addOval(Rect.fromCircle(center: Offset(rect.right, cy), radius: n));
    return Path.combine(PathOperation.difference, base, holes);
  }

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.all(side.strokeInset);

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) => _path(rect.deflate(side.strokeInset));

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) => _path(rect);

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {
    if (side.style == BorderStyle.none || side.width == 0) return;
    canvas.drawPath(_path(rect.deflate(side.width / 2)), side.toPaint());
  }

  @override
  ShapeBorder scale(double t) => TicketBorder(radius: radius * t, notch: notch * t, side: side.scale(t));

  @override
  TicketBorder copyWith({BorderSide? side, double? radius, double? notch}) =>
      TicketBorder(radius: radius ?? this.radius, notch: notch ?? this.notch, side: side ?? this.side);

  @override
  ShapeBorder? lerpFrom(ShapeBorder? a, double t) {
    if (a is TicketBorder) {
      return TicketBorder(
        radius: a.radius + (radius - a.radius) * t,
        notch: a.notch + (notch - a.notch) * t,
        side: BorderSide.lerp(a.side, side, t),
      );
    }
    return super.lerpFrom(a, t);
  }

  @override
  bool operator ==(Object other) =>
      other is TicketBorder && other.radius == radius && other.notch == notch && other.side == side;

  @override
  int get hashCode => Object.hash(radius, notch, side);
}

enum CodeTicketSize {
  /// 24 dp tall: on cards.
  small,

  /// 32 dp tall: search field, FromInsta meta, Home search.
  medium,
}

/// The reel code as a little ticket ("K482"). On art pass [onDark]; on
/// paper it is white with a hairline. [matched] → saffron fill + check
/// (Search code accepted), popping in over 200 ms.
class CodeTicket extends StatelessWidget {
  const CodeTicket(this.code, {super.key, this.matched = false, this.onDark = false, this.size = CodeTicketSize.small});

  final String code;
  final bool matched;
  final bool onDark;
  final CodeTicketSize size;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final medium = size == CodeTicketSize.medium;
    final h = medium ? 32.0 : 24.0;
    final Color fill, border, fg;
    if (matched) {
      (fill, border, fg) = (c.primary, c.primary, c.onPrimary);
    } else if (onDark) {
      (fill, border, fg) = (const Color(0x73000000), const Color(0x59FFFFFF), Colors.white);
    } else {
      (fill, border, fg) = (c.surfaceRaised, c.border, c.ink);
    }
    final style = KText.caption.copyWith(
      fontSize: medium ? 14 : 13,
      height: medium ? 18 / 14 : 16 / 13,
      fontWeight: FontWeight.w700,
      letterSpacing: 1.2,
      color: fg,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final label = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (matched) ...[
          PopIn(
            duration: const Duration(milliseconds: 200),
            child: Icon(Icons.check_rounded, size: 14, color: fg),
          ),
          const SizedBox(width: 4),
        ],
        Text(code, maxLines: 1, softWrap: false, style: style),
      ],
    );
    return Semantics(
      label: code,
      excludeSemantics: true,
      child: MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.3,
        child: AnimatedContainer(
          duration: KMotion.micro,
          curve: KMotion.easeOut,
          constraints: BoxConstraints(minHeight: h),
          padding: EdgeInsets.symmetric(horizontal: medium ? 14 : 11),
          decoration: ShapeDecoration(
            color: fill,
            shape: TicketBorder(
              radius: medium ? 10 : 8,
              notch: 5,
              side: BorderSide(color: border),
            ),
          ),
          child: label,
        ),
      ),
    );
  }
}
