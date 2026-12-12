import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../tokens.dart';
import 'ember.dart';

/// THE STORY SPINE: Part 1 (Instagram) → Part 2 (now) → Part 3 …, so the
/// viewer always sees the app is ahead of Instagram. The line is primary up
/// to the current part, the current part has the ember node, parts unlocked
/// by one ad are joined by a dashed primary line, Premium parts get a gold
/// ring.
enum SpineState { watched, current, open, ad, premium, upcoming }

/// done = primary solid, todo = border solid, batch = primary dashed.
enum SpineLine { none, done, todo, batch }

/// One bead of the spine.
///
/// * watched: 12 dp primary disc + 8 dp check.
/// * current: 16 dp ember disc + 28 dp glow.
/// * open: 12 dp hollow ring (inkMuted). ad: hollow ring (primary).
/// * premium: hollow ring (gold) + tiny lock. upcoming: 8 dp ring (border).
class SpineNode extends StatelessWidget {
  const SpineNode(this.state, {super.key, this.size, this.onDark});

  final SpineState state;

  /// Overrides the node diameter.
  final double? size;

  /// Colours for art/video backgrounds (white-ish rings). Null → theme.
  final bool? onDark;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final muted = onDark == true ? const Color(0xB3FFFFFF) : c.inkMuted;
    switch (state) {
      case SpineState.current:
        final d = size ?? 16;
        return SizedBox.square(
          dimension: 28,
          child: Stack(
            alignment: Alignment.center,
            children: [
              KEmberGlow(size: 28, color: c.ember),
              if (c.isLight && onDark != true)
                // Paper halo so the node reads on a primary line.
                Container(
                  width: d + 6,
                  height: d + 6,
                  decoration: BoxDecoration(shape: BoxShape.circle, color: c.bg.withValues(alpha: 0.9)),
                ),
              Container(
                width: d,
                height: d,
                decoration: BoxDecoration(shape: BoxShape.circle, color: c.ember),
              ),
            ],
          ),
        );
      case SpineState.watched:
        final d = size ?? 12;
        return Container(
          width: d,
          height: d,
          decoration: BoxDecoration(shape: BoxShape.circle, color: c.primary),
          alignment: Alignment.center,
          child: Icon(Icons.check_rounded, size: d * 0.7, color: c.onPrimary),
        );
      case SpineState.open || SpineState.ad || SpineState.premium || SpineState.upcoming:
        final upcoming = state == SpineState.upcoming;
        final d = size ?? (upcoming ? 8 : 12);
        final ring = switch (state) {
          SpineState.ad => c.primary,
          SpineState.premium => c.gold,
          SpineState.upcoming => onDark == true ? const Color(0x4DFFFFFF) : c.border,
          _ => muted,
        };
        final node = Container(
          width: d,
          height: d,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: ring, width: 1.5),
          ),
        );
        if (state != SpineState.premium) return node;
        return SizedBox(
          width: d + 10,
          height: d,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              node,
              Positioned(
                left: d + 2,
                top: (d - 8) / 2,
                child: Icon(Icons.lock_rounded, size: 8, color: c.gold),
              ),
            ],
          ),
        );
    }
  }
}

/// One spine segment per list row (fixed width, no tall painter): a 2 dp
/// line above and below the node. Put it at the start of an episode row.
class SpineGutter extends StatelessWidget {
  const SpineGutter({
    super.key,
    required this.node,
    this.above = SpineLine.none,
    this.below = SpineLine.none,
    this.width = 32,
    this.nodeAlignY = 0,
  });

  final SpineState node;
  final SpineLine above;
  final SpineLine below;
  final double width;

  /// -1 (top) … 0 (centre) … 1 (bottom).
  final double nodeAlignY;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return ExcludeSemantics(
      child: SizedBox(
        width: width,
        child: LayoutBuilder(
          builder: (context, box) {
            final h = box.maxHeight.isFinite ? box.maxHeight : 104.0;
            final y = h / 2 + nodeAlignY * h / 2;
            return Stack(
              clipBehavior: Clip.none,
              children: [
                if (above != SpineLine.none)
                  Positioned(
                    left: width / 2 - 1,
                    top: 0,
                    height: y,
                    width: 2,
                    child: _Line(kind: above, c: c),
                  ),
                if (below != SpineLine.none)
                  Positioned(
                    left: width / 2 - 1,
                    top: y,
                    bottom: 0,
                    width: 2,
                    child: _Line(kind: below, c: c),
                  ),
                Positioned(
                  left: 0,
                  right: 0,
                  top: y - 14,
                  height: 28,
                  child: Center(child: SpineNode(node)),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _Line extends StatelessWidget {
  const _Line({required this.kind, required this.c, this.horizontal = false, this.onDark = false});
  final SpineLine kind;
  final KahaniColors c;
  final bool horizontal;
  final bool onDark;

  @override
  Widget build(BuildContext context) {
    switch (kind) {
      case SpineLine.none:
        return const SizedBox.shrink();
      case SpineLine.done:
        return ColoredBox(color: c.primary);
      case SpineLine.todo:
        return ColoredBox(color: onDark ? const Color(0x4DFFFFFF) : c.border);
      case SpineLine.batch:
        return CustomPaint(painter: _DashPainter(c.primary, horizontal: horizontal, dash: 6, gap: 4));
    }
  }
}

class _DashPainter extends CustomPainter {
  _DashPainter(this.color, {required this.horizontal, required this.dash, required this.gap});
  final Color color;
  final bool horizontal;
  final double dash;
  final double gap;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()..color = color;
    final len = horizontal ? size.width : size.height;
    for (var o = 0.0; o < len; o += dash + gap) {
      final e = math.min(o + dash, len);
      canvas.drawRect(horizontal ? Rect.fromLTRB(o, 0, e, size.height) : Rect.fromLTRB(0, o, size.width, e), p);
    }
  }

  @override
  bool shouldRepaint(_DashPainter old) => old.color != color || old.horizontal != horizontal;
}

/// A stop on a horizontal [StoryThread].
class ThreadStop {
  const ThreadStop({required this.label, required this.state});
  final String label;
  final SpineState state;
}

/// The horizontal story thread (FromInsta, Unlock sheet): nodes evenly
/// spaced with a caption under each (maxLines 1, ellipsis). With [animate],
/// the line from the watched stop to the current one draws (500 ms
/// easeOutCubic from 200 ms) and the current node pops (0.6 → 1.15 → 1)
/// when the line arrives. Beyond the current stop the line is dotted.
/// Consecutive `ad` stops are joined by a dashed primary line (one ad
/// unlocks them all). Screen readers hear one sentence: pass [semanticsLabel].
class StoryThread extends StatefulWidget {
  const StoryThread({super.key, required this.stops, this.animate = true, this.onDark = true, this.semanticsLabel});

  final List<ThreadStop> stops;
  final bool animate;

  /// White-ish labels and dotted line (over art / video stages). On paper
  /// pass false.
  final bool onDark;

  /// E.g. "Part 1 on Instagram, watched. Part 2, now."
  final String? semanticsLabel;

  @override
  State<StoryThread> createState() => _StoryThreadState();
}

class _StoryThreadState extends State<StoryThread> with SingleTickerProviderStateMixin {
  // 0..1 over 800 ms: line draws 200→700 ms, node pops 640→800 ms.
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 800));
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (!widget.animate || context.reduceMotion) {
      _c.value = 1;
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
    final stops = widget.stops;
    if (stops.isEmpty) return const SizedBox.shrink();
    final onDark = widget.onDark;
    final labelMuted = onDark ? const Color(0xB3FFFFFF) : c.inkMuted;
    final labelCur = onDark ? Colors.white : c.ink;
    final cur = stops.indexWhere((s) => s.state == SpineState.current);
    final scaler = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3);
    return Semantics(
      label: widget.semanticsLabel ?? stops.map((s) => s.label).join('. '),
      excludeSemantics: true,
      child: LayoutBuilder(
        builder: (context, box) {
          final w = box.maxWidth;
          final n = stops.length;
          const nodeBox = 28.0;
          // Node centres: first at the left edge (+6), last at the right edge (-6).
          double cx(int i) => n == 1 ? w / 2 : 6 + (w - 12) * i / (n - 1);
          return AnimatedBuilder(
            animation: _c,
            builder: (context, _) {
              final v = _c.value;
              final draw = Curves.easeOutCubic.transform(((v - 0.25) / 0.625).clamp(0.0, 1.0));
              final popT = ((v - 0.8) / 0.2).clamp(0.0, 1.0);
              final pop = v >= 1
                  ? 1.0
                  : popT <= 0
                  ? 0.6
                  : (popT < 0.5 ? 0.6 + 0.55 * (popT / 0.5) : 1.15 - 0.15 * ((popT - 0.5) / 0.5));
              final lines = <Widget>[];
              for (var i = 0; i < n - 1; i++) {
                final a = stops[i].state, b = stops[i + 1].state;
                final x0 = cx(i), x1 = cx(i + 1);
                SpineLine kind;
                if (cur >= 0 && i < cur) {
                  kind = SpineLine.done;
                } else if (a == SpineState.ad && b == SpineState.ad) {
                  kind = SpineLine.batch;
                } else {
                  kind = SpineLine.none; // dotted, below
                }
                final isDraw = cur >= 0 && i == cur - 1;
                final width = (x1 - x0) * (isDraw ? draw : 1);
                lines.add(
                  Positioned(
                    left: x0,
                    top: nodeBox / 2 - 1,
                    width: math.max(0, kind == SpineLine.none ? x1 - x0 : width),
                    height: 2,
                    child: kind == SpineLine.none
                        ? CustomPaint(
                            painter: _DashPainter(
                              onDark ? const Color(0x4DFFFFFF) : const Color(0x4717130F),
                              horizontal: true,
                              dash: 3,
                              gap: 4,
                            ),
                          )
                        : _Line(kind: kind, c: c, horizontal: true, onDark: onDark),
                  ),
                );
              }
              final nodes = <Widget>[];
              for (var i = 0; i < n; i++) {
                final s = stops[i];
                Widget node = SpineNode(s.state, onDark: onDark);
                if (i == cur) {
                  node = Transform.scale(scale: pop, child: node);
                }
                final last = i == n - 1 && n > 1;
                // Labels start at their node (the last one ends at it), each
                // in its own slot up to the next node, so they never overlap.
                double from, to;
                if (n == 1) {
                  (from, to) = (0, w);
                } else if (last) {
                  (from, to) = ((cx(i - 1) + cx(i)) / 2 + 4, w);
                } else if (i == n - 2) {
                  (from, to) = (cx(i) - 6, (cx(i) + cx(i + 1)) / 2 - 4);
                } else {
                  (from, to) = (cx(i) - 6, cx(i + 1) - 14);
                }
                nodes.add(
                  Positioned(
                    top: 0,
                    left: cx(i) - nodeBox / 2,
                    width: nodeBox,
                    height: nodeBox,
                    child: Center(child: node),
                  ),
                );
                nodes.add(
                  Positioned(
                    top: nodeBox + 4,
                    left: from,
                    width: math.max(0, to - from),
                    child: Text(
                      s.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textScaler: scaler,
                      textAlign: last ? TextAlign.end : TextAlign.start,
                      style: KText.forText(
                        KText.caption.copyWith(
                          color: i == cur ? labelCur : labelMuted,
                          fontWeight: i == cur ? FontWeight.w600 : FontWeight.w500,
                        ),
                        s.label,
                        minHeight: 1.45,
                      ),
                    ),
                  ),
                );
              }
              final labelH = scaler.scale(stops.any((s) => KText.hasDevanagari(s.label)) ? 13 * 1.45 : 18);
              return SizedBox(
                height: nodeBox + 4 + labelH,
                child: Stack(clipBehavior: Clip.none, children: [...lines, ...nodes]),
              );
            },
          );
        },
      ),
    );
  }
}
