import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../motion.dart';
import '../perf.dart';
import '../tokens.dart';

/// Small, cheap motion building blocks (transform / fade only). Every one
/// honours reduce motion and disposes its controller; none uses a Timer (a
/// delay runs on the widget's own ticker, so widget tests never end with a
/// pending timer).

/// Shakes [child] sideways (0, -a, a, -.66a, .66a, 0 over 300 ms) every time
/// [trigger] changes (wrong code, failed unlock, locked lock). Reduce motion:
/// no movement.
class ShakeX extends StatefulWidget {
  const ShakeX({super.key, required this.child, required this.trigger, this.amplitude = 6});

  final Widget child;
  final Object? trigger;
  final double amplitude;

  @override
  State<ShakeX> createState() => _ShakeXState();
}

class _ShakeXState extends State<ShakeX> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 300));

  static const _keys = [0.0, -1.0, 1.0, -0.66, 0.66, 0.0];

  @override
  void didUpdateWidget(ShakeX old) {
    super.didUpdateWidget(old);
    if (old.trigger != widget.trigger && !context.reduceMotion) _c.forward(from: 0);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _c,
    builder: (context, child) {
      final v = _c.value;
      if (v == 0 || v == 1) return child!;
      final seg = v * (_keys.length - 1);
      final i = seg.floor().clamp(0, _keys.length - 2);
      final f = seg - i;
      final x = (_keys[i] + (_keys[i + 1] - _keys[i]) * f) * widget.amplitude;
      return Transform.translate(offset: Offset(x, 0), child: child);
    },
    child: widget.child,
  );
}

/// Pops [child] in (scale 0 → 1 with overshoot + fade) when [visible] turns
/// true (also on first build when [visible]), after [delay]. Turning
/// [visible] false shrinks it out. Reduce motion: a 160 ms fade.
class PopIn extends StatefulWidget {
  const PopIn({
    super.key,
    required this.child,
    this.visible = true,
    this.duration = const Duration(milliseconds: 260),
    this.delay = Duration.zero,
    this.alignment = Alignment.center,
  });

  final Widget child;
  final bool visible;
  final Duration duration;
  final Duration delay;
  final Alignment alignment;

  @override
  State<PopIn> createState() => _PopInState();
}

class _PopInState extends State<PopIn> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: widget.delay + widget.duration);
  bool _started = false;

  double get _start => _c.duration!.inMicroseconds == 0
      ? 0
      : widget.delay.inMicroseconds / (widget.delay + widget.duration).inMicroseconds;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (widget.visible) {
      if (context.reduceMotion && widget.delay == Duration.zero) {
        _c.duration = KMotion.micro;
      }
      _c.forward();
    }
  }

  @override
  void didUpdateWidget(PopIn old) {
    super.didUpdateWidget(old);
    if (old.visible == widget.visible) return;
    _c.duration = widget.delay + widget.duration;
    if (widget.visible) {
      _c.forward(from: 0);
    } else {
      _c.animateBack(0, duration: KMotion.micro);
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduce = context.reduceMotion;
    return AnimatedBuilder(
      animation: _c,
      builder: (context, child) {
        final raw = _c.value;
        if (raw >= 1) return child!;
        final start = _start;
        final t = start >= 1 ? raw : ((raw - start) / (1 - start)).clamp(0.0, 1.0);
        if (t <= 0) return const SizedBox.shrink();
        final fade = FadeTransition(opacity: AlwaysStoppedAnimation(math.min(1.0, t * 2)), child: child);
        if (reduce) return fade;
        return Transform.scale(scale: KMotion.overshoot.transform(t), alignment: widget.alignment, child: fade);
      },
      child: widget.child,
    );
  }
}

/// First-appearance entrance for list items: fade + rise ([rise] dp → 0)
/// after `min(index, 7) * step` (emphasized curve). With [onceKey] it plays
/// once per session per key and later builds are static (never replays on
/// scroll-back). Reduce motion: shows at once.
class StaggerIn extends StatefulWidget {
  const StaggerIn({
    super.key,
    required this.index,
    required this.child,
    this.onceKey,
    this.rise = 16,
    this.duration = KMotion.reveal,
    this.step = KMotion.staggerStep,
  });

  final int index;
  final Widget child;
  final String? onceKey;
  final double rise;
  final Duration duration;
  final Duration step;

  static final _played = <String>{};

  /// Tests: forget which once-keys have played.
  static void debugReset() => _played.clear();

  @override
  State<StaggerIn> createState() => _StaggerInState();
}

class _StaggerInState extends State<StaggerIn> with SingleTickerProviderStateMixin {
  AnimationController? _c;
  double _start = 0;

  String? get _key => widget.onceKey == null ? null : '${widget.onceKey}#${widget.index}';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_c != null) return;
    final key = _key;
    final skip =
        context.reduceMotion ||
        widget.index >= KMotion.staggerMaxItems ||
        (key != null && StaggerIn._played.contains(key));
    if (key != null) StaggerIn._played.add(key);
    if (skip) {
      _c = AnimationController(vsync: this, value: 1);
      return;
    }
    final delay = widget.step * math.min(widget.index, KMotion.staggerMaxItems - 1);
    final total = delay + widget.duration;
    _start = total.inMicroseconds == 0 ? 0 : delay.inMicroseconds / total.inMicroseconds;
    _c = AnimationController(vsync: this, duration: total)..forward();
  }

  @override
  void dispose() {
    _c?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = _c!;
    return AnimatedBuilder(
      animation: c,
      builder: (context, child) {
        if (c.value >= 1) return child!;
        final t = KMotion.emphasized.transform(((c.value - _start) / (1 - _start)).clamp(0.0, 1.0));
        return FadeTransition(
          opacity: AlwaysStoppedAnimation(t),
          child: Transform.translate(offset: Offset(0, widget.rise * (1 - t)), child: child),
        );
      },
      child: widget.child,
    );
  }
}

/// ONE slow push-in (1.0 → [scale], linear) and then it holds: never a
/// loop. Runs only when [KPerf.ambient] (not on low-end phones or with
/// reduce motion), pauses with TickerMode (hidden tabs, covered routes).
/// Before a Hero flight from inside it, call `KenBurns.reset(key)` (or keep
/// a `GlobalKey<KenBurnsState>` and call `.reset()`) so the flight starts
/// from the unscaled rect.
class KenBurns extends StatefulWidget {
  const KenBurns({super.key, required this.child, this.scale = 1.05, this.duration = KMotion.kenBurns});

  final Widget child;
  final double scale;
  final Duration duration;

  /// Jumps the Ken Burns that owns [key] back to 1.0.
  static void reset(GlobalKey<KenBurnsState> key) => key.currentState?.reset();

  @override
  State<KenBurns> createState() => KenBurnsState();
}

class KenBurnsState extends State<KenBurns> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: widget.duration);
  bool _started = false;

  /// Back to scale 1.0 at once (and stays there).
  void reset() {
    _c.stop();
    _c.value = 0;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (KPerf.ambient(context)) _c.forward();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _c,
    builder: (context, child) =>
        _c.value == 0 ? child! : Transform.scale(scale: 1 + (widget.scale - 1) * _c.value, child: child),
    child: widget.child,
  );
}

/// A diagonal light band (60 dp, white 0 → 28 % → 0) sweeping across
/// [child] once after [firstDelay], then every [every], at most [maxRuns]
/// times (700 ms each). Clipped to [borderRadius]. Only when
/// [KPerf.ambient]. Premium pill (1 run), Premium CTA (3), Try free (3).
class Sheen extends StatefulWidget {
  const Sheen({
    super.key,
    required this.child,
    required this.borderRadius,
    this.firstDelay = const Duration(seconds: 1),
    this.every = const Duration(seconds: 5),
    this.maxRuns = 3,
  });

  final Widget child;
  final BorderRadius borderRadius;
  final Duration firstDelay;
  final Duration every;
  final int maxRuns;

  @override
  State<Sheen> createState() => _SheenState();
}

class _SheenState extends State<Sheen> with SingleTickerProviderStateMixin {
  static const _run = Duration(milliseconds: 700);
  AnimationController? _c;

  // Whole schedule on one controller: [firstDelay, run, (every - run, run)…].
  Duration get _total =>
      widget.firstDelay + _run + (widget.every > _run ? widget.every : _run) * math.max(0, widget.maxRuns - 1);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_c != null || widget.maxRuns <= 0 || !KPerf.ambient(context)) return;
    _c = AnimationController(vsync: this, duration: _total)..forward();
  }

  @override
  void dispose() {
    _c?.dispose();
    super.dispose();
  }

  /// Band position 0..1 at controller time, or null between runs.
  double? _band(double v) {
    final at = _total * v;
    if (at < widget.firstDelay) return null;
    final period = widget.every > _run ? widget.every : _run;
    final since = at - widget.firstDelay;
    final i = since.inMicroseconds ~/ period.inMicroseconds;
    if (i >= widget.maxRuns) return null;
    final inRun = since - period * i;
    if (inRun > _run) return null;
    return inRun.inMicroseconds / _run.inMicroseconds;
  }

  @override
  Widget build(BuildContext context) {
    final c = _c;
    if (c == null) return widget.child;
    return Stack(
      fit: StackFit.passthrough,
      children: [
        widget.child,
        Positioned.fill(
          child: IgnorePointer(
            child: ClipRRect(
              borderRadius: widget.borderRadius,
              child: RepaintBoundary(child: CustomPaint(painter: _SheenPainter(c, _band))),
            ),
          ),
        ),
      ],
    );
  }
}

class _SheenPainter extends CustomPainter {
  _SheenPainter(this.c, this.band) : super(repaint: c);
  final AnimationController c;
  final double? Function(double) band;

  @override
  void paint(Canvas canvas, Size size) {
    final b = band(c.value);
    if (b == null) return;
    const w = 60.0;
    final x = -w * 2 + (size.width + w * 3) * Curves.easeInOut.transform(b);
    canvas.save();
    canvas.translate(x, size.height / 2);
    canvas.rotate(20 * math.pi / 180);
    final rect = Rect.fromLTWH(0, -size.height, w, size.height * 2);
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(colors: [Color(0x00FFFFFF), Color(0x47FFFFFF), Color(0x00FFFFFF)])
            .createShader(rect),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_SheenPainter old) => old.c != c;
}
