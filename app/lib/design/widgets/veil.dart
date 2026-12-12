import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../motion.dart';
import '../tokens.dart';
import 'motion_widgets.dart';

/// Every unlock is a reveal. A locked part sits under a veil (72 % black,
/// colour alpha only: no Opacity/saveLayer) with a lock in the centre.
///
/// * `locked` true → false: the shackle opens (0–220 ms), then the veil
///   wipes away left → right (280 ms, emphasized) and the lock fades with it.
/// * false → true: the veil wipes back (280 ms).
/// * [shakeTick] changes → the lock shakes ([ShakeX]).
/// * Reduce motion: lock and veil fade (160 ms).
///
/// ```dart
/// VeilReveal(locked: !access.canPlay(ep), premium: gate == Gate.premiumOnly,
///   child: KImage(ep.poster))
/// ```
class VeilReveal extends StatefulWidget {
  const VeilReveal({
    super.key,
    required this.child,
    required this.locked,
    this.showLock = true,
    this.lockSize = 28,
    this.shakeTick = 0,
    this.premium = false,
    this.lockDisc = false,
  });

  final Widget child;
  final bool locked;
  final bool showLock;
  final double lockSize;
  final int shakeTick;

  /// Gold lock (Premium-only parts).
  final bool premium;

  /// The lock sits in a black-35 % disc (1.6 × [lockSize] + 16).
  final bool lockDisc;

  @override
  State<VeilReveal> createState() => _VeilRevealState();
}

class _VeilRevealState extends State<VeilReveal> with SingleTickerProviderStateMixin {
  /// 0 = fully veiled (locked), 1 = revealed. Timeline when unlocking:
  /// 0–0.44 shackle opens, 0.44–1 veil wipes (500 ms total).
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 500),
    value: widget.locked ? 0 : 1,
  );

  @override
  void didUpdateWidget(VeilReveal old) {
    super.didUpdateWidget(old);
    if (old.locked == widget.locked) return;
    final reduce = context.reduceMotion;
    _c.duration = reduce ? KMotion.micro : const Duration(milliseconds: 500);
    if (widget.locked) {
      // Reverse wipe: 280 ms of the veil part only.
      _c.animateTo(0, duration: reduce ? KMotion.micro : const Duration(milliseconds: 280));
    } else {
      _c.forward();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final reduce = context.reduceMotion;
    final lockColor = widget.premium ? c.gold : Colors.white;
    return Stack(
      fit: StackFit.passthrough,
      children: [
        widget.child,
        Positioned.fill(
          child: IgnorePointer(
            child: AnimatedBuilder(
              animation: _c,
              builder: (context, _) {
                final v = _c.value;
                if (v >= 1) return const SizedBox.shrink();
                // Shackle phase 0..0.44, wipe phase 0.44..1.
                final shackle = (v / 0.44).clamp(0.0, 1.0);
                final wipe = KMotion.emphasized.transform(((v - 0.44) / 0.56).clamp(0.0, 1.0));
                final veil = reduce
                    ? ColoredBox(color: c.veil.withValues(alpha: c.veil.a * (1 - v)))
                    : ClipRect(
                        child: Align(
                          alignment: Alignment.centerRight,
                          widthFactor: 1 - wipe,
                          child: ColoredBox(color: c.veil, child: const SizedBox.expand()),
                        ),
                      );
                Widget? lock;
                if (widget.showLock) {
                  final lockAlpha = reduce ? 1 - v : 1 - wipe;
                  Widget glyph = AnimatedLockGlyph(
                    open: !widget.locked,
                    progress: reduce ? 0 : shackle,
                    size: widget.lockSize,
                    color: lockColor.withValues(alpha: lockColor.a * lockAlpha),
                  );
                  if (widget.lockDisc) {
                    final d = widget.lockSize * 1.6 + 16;
                    glyph = Container(
                      width: d,
                      height: d,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Color.fromRGBO(0, 0, 0, 0.35 * lockAlpha),
                      ),
                      child: glyph,
                    );
                  }
                  lock = Center(
                    child: ShakeX(trigger: widget.shakeTick, child: glyph),
                  );
                }
                return Stack(fit: StackFit.expand, children: [veil, ?lock]);
              },
            ),
          ),
        ),
      ],
    );
  }
}

/// A padlock drawn with a CustomPainter: body + shackle. [progress] 0 → 1
/// opens it (the shackle rotates -28° about its left hinge and lifts by
/// 20 % of [size], overshoot curve). With no [progress], [open] picks the
/// end state.
class AnimatedLockGlyph extends StatelessWidget {
  const AnimatedLockGlyph({super.key, required this.open, this.size = 28, this.color = Colors.white, this.progress});

  final bool open;
  final double size;
  final Color color;

  /// 0 = closed, 1 = open. Null → [open] (0 or 1).
  final double? progress;

  @override
  Widget build(BuildContext context) {
    final p = progress ?? (open ? 1.0 : 0.0);
    return ExcludeSemantics(
      child: CustomPaint(
        size: Size.square(size),
        painter: _LockPainter(KMotion.overshoot.transform(p.clamp(0.0, 1.0)), color),
      ),
    );
  }
}

class _LockPainter extends CustomPainter {
  _LockPainter(this.t, this.color);
  final double t;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final k = size.width / 24;
    // SVG: body rect x5 y10.5 w14 h10.5 rx2.6; shackle M8 10.5 V7.6 a4 4 0 0 1 8 0 v2.9, stroke 2.2.
    final body = RRect.fromLTRBR(5 * k, 10.5 * k, 19 * k, 21 * k, Radius.circular(2.6 * k));
    canvas.drawRRect(body, Paint()..color = color);
    final shackle = Path()
      ..moveTo(8 * k, 10.5 * k)
      ..lineTo(8 * k, 7.6 * k)
      ..arcTo(Rect.fromCircle(center: Offset(12 * k, 7.6 * k), radius: 4 * k), math.pi, math.pi, false)
      ..lineTo(16 * k, 10.5 * k);
    canvas.save();
    // Hinge at the left leg's foot.
    canvas.translate(8 * k, 10.5 * k - size.height * 0.2 * t);
    canvas.rotate(-28 * math.pi / 180 * t);
    canvas.translate(-8 * k, -10.5 * k);
    canvas.drawPath(
      shackle,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2 * k
        ..strokeCap = StrokeCap.butt,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_LockPainter old) => old.t != t || old.color != color;
}
