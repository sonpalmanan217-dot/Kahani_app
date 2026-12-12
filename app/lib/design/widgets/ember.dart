import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../motion.dart';
import '../tokens.dart';

/// The ember: a saffron glowing dot meaning "your story is moving forward".
/// Glows are pre-painted radial gradients (never blurs), at most 2 per screen.
class KEmber {
  KEmber._();

  /// `[ember @ alpha, ember @ 0]`, centre → edge.
  static RadialGradient glow(Color ember, {double alpha = 0.55}) => RadialGradient(
    colors: [
      ember.withValues(alpha: alpha),
      ember.withValues(alpha: 0),
    ],
    stops: const [0, 1],
  );
}

/// A pre-painted glow disc (no blur). Put it behind a play button, a node, a
/// flame. [color] defaults to the theme's ember.
class KEmberGlow extends StatelessWidget {
  const KEmberGlow({super.key, required this.size, this.opacity = 1, this.color});

  final double size;
  final double opacity;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final ember = color ?? context.colors.ember;
    return IgnorePointer(
      child: SizedBox.square(
        dimension: size,
        child: DecoratedBox(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: KEmber.glow(ember, alpha: 0.55 * opacity.clamp(0.0, 1.0)),
          ),
        ),
      ),
    );
  }
}

/// Every progress bar: a rounded track, a saffron fill and a STATIC ember
/// head (20 dp glow + 6 dp core) at the fill end. Painted (one
/// CustomPainter, own RepaintBoundary): with [listenable] it repaints only,
/// never rebuilds (the player feeds a `ValueNotifier<double>`).
///
/// ```dart
/// EmberProgress(value: 0.33)                               // static
/// EmberProgress(listenable: _position, height: 3)          // player
/// EmberProgress(value: 0, buffering: true)                 // sweep while loading
/// ```
class EmberProgress extends StatelessWidget {
  const EmberProgress({
    super.key,
    this.value = 0,
    this.listenable,
    this.height = 3,
    this.trackColor,
    this.fillColor,
    this.head = true,
    this.buffering = false,
    this.radius = 2,
    this.onVideo = false,
  });

  /// 0..1, used when [listenable] is null.
  final double value;

  /// Repaint-only updates (player).
  final ValueListenable<double>? listenable;
  final double height;

  /// Track: [trackColor] ?? white 24 % on video, else `c.border` (paper:
  /// a warm #EFE5D8-ish hairline).
  final Color? trackColor;

  /// Fill: [fillColor] ?? `c.primary`.
  final Color? fillColor;
  final bool head;

  /// Shows an [EmberSweep] along the track (mount it only while loading).
  final bool buffering;
  final double radius;

  /// On video: white-24 % track and the video ember.
  final bool onVideo;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final track = trackColor ?? (onVideo ? const Color(0x3DFFFFFF) : c.border);
    final fill = fillColor ?? (onVideo ? KahaniColors.video.primary : c.primary);
    final ember = onVideo ? KAccent.emberOnVideo : c.ember;
    final bar = RepaintBoundary(
      child: CustomPaint(
        painter: _EmberBarPainter(
          value: value,
          listenable: listenable,
          track: track,
          fill: fill,
          ember: ember,
          head: head,
          radius: radius,
        ),
        child: SizedBox(height: height, width: double.infinity),
      ),
    );
    if (!buffering) return bar;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        bar,
        Positioned.fill(
          child: EmberSweep(height: height, color: ember),
        ),
      ],
    );
  }
}

class _EmberBarPainter extends CustomPainter {
  _EmberBarPainter({
    required this.value,
    required this.listenable,
    required this.track,
    required this.fill,
    required this.ember,
    required this.head,
    required this.radius,
  }) : super(repaint: listenable);

  final double value;
  final ValueListenable<double>? listenable;
  final Color track;
  final Color fill;
  final Color ember;
  final bool head;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final v = (listenable?.value ?? value).clamp(0.0, 1.0);
    final r = Radius.circular(math.min(radius, size.height / 2));
    final full = Offset.zero & size;
    canvas.drawRRect(RRect.fromRectAndRadius(full, r), Paint()..color = track);
    if (v <= 0) return;
    final w = size.width * v;
    canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(0, 0, w, size.height), r), Paint()..color = fill);
    if (!head || v <= 0.005) return;
    final c = Offset(w, size.height / 2);
    // Glow: 20 dp, painted (may overflow the bar vertically; not laid out).
    canvas.drawCircle(c, 10, Paint()..shader = KEmber.glow(ember).createShader(Rect.fromCircle(center: c, radius: 10)));
    canvas.drawCircle(c, 3, Paint()..color = ember);
  }

  @override
  bool shouldRepaint(_EmberBarPainter old) =>
      old.value != value ||
      old.listenable != listenable ||
      old.track != track ||
      old.fill != fill ||
      old.ember != ember ||
      old.head != head ||
      old.radius != radius;
}

/// Replaces every spinner: a soft ember band (30 % of the width) sliding
/// left → right, 1100 ms, repeating while mounted. Mount it only while
/// something is loading. Reduce motion: a static dim band.
class EmberSweep extends StatefulWidget {
  const EmberSweep({super.key, this.height = 2, this.color});

  final double height;
  final Color? color;

  @override
  State<EmberSweep> createState() => _EmberSweepState();
}

class _EmberSweepState extends State<EmberSweep> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (context.reduceMotion) {
      _c.stop();
      _c.value = 0.5;
    } else if (!_c.isAnimating) {
      _c.repeat();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ember = widget.color ?? context.colors.ember;
    return IgnorePointer(
      child: Align(
        alignment: Alignment.bottomCenter,
        child: RepaintBoundary(
          child: ClipRect(
            child: CustomPaint(
              painter: _SweepPainter(_c, ember),
              child: SizedBox(height: widget.height, width: double.infinity),
            ),
          ),
        ),
      ),
    );
  }
}

class _SweepPainter extends CustomPainter {
  _SweepPainter(this.t, this.ember) : super(repaint: t);
  final Animation<double> t;
  final Color ember;

  @override
  void paint(Canvas canvas, Size size) {
    final bw = size.width * 0.3;
    final x = -bw + (size.width + bw) * t.value;
    final rect = Rect.fromLTWH(x, 0, bw, size.height);
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(colors: [ember.withValues(alpha: 0), ember, ember.withValues(alpha: 0)])
            .createShader(rect),
    );
  }

  @override
  bool shouldRepaint(_SweepPainter old) => old.ember != ember || old.t != t;
}

/// The "new part" dot: an ember core with a 2x glow. On first build it
/// pulses (1 → 1.4 → 1) [pulses] times over 900 ms, then stays static.
class EmberDot extends StatefulWidget {
  const EmberDot({super.key, this.size = 8, this.pulses = 3, this.color});

  final double size;
  final int pulses;
  final Color? color;

  @override
  State<EmberDot> createState() => _EmberDotState();
}

class _EmberDotState extends State<EmberDot> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: KMotion.celebrate);
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (!context.reduceMotion && widget.pulses > 0) _c.forward();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ember = widget.color ?? context.colors.ember;
    final s = widget.size;
    final dot = SizedBox.square(
      dimension: s * 2,
      child: Stack(
        alignment: Alignment.center,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(shape: BoxShape.circle, gradient: KEmber.glow(ember, alpha: 0.6)),
            child: SizedBox.square(dimension: s * 2),
          ),
          DecoratedBox(
            decoration: BoxDecoration(shape: BoxShape.circle, color: ember),
            child: SizedBox.square(dimension: s),
          ),
        ],
      ),
    );
    return ExcludeSemantics(
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, child) {
          final n = math.max(1, widget.pulses);
          final phase = (_c.value * n) % 1.0;
          final k = _c.isCompleted || _c.value == 0 ? 1.0 : 1 + 0.4 * math.sin(phase * math.pi);
          return Transform.scale(scale: k, child: child);
        },
        child: dot,
      ),
    );
  }
}
