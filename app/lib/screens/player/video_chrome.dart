import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../design/widgets/widgets.dart';

/// Shared chrome for the full-screen video surfaces (Player, Shorts), so
/// both look the same. The scrims are const: no blur, nothing to cost a frame.

/// Bottom scrim behind titles and captions (Jump Cut mockup): clear, then
/// 60 % black at 40 % of its height, 82 % at the bottom. No visible edge.
const videoBottomScrim = LinearGradient(
  begin: Alignment.topCenter,
  end: Alignment.bottomCenter,
  colors: [Color(0x00000000), Color(0x99000000), Color(0xD1000000)],
  stops: [0, 0.4, 1],
);

/// Top scrim behind the header (45 % black fading to clear).
const videoTopScrim = LinearGradient(
  begin: Alignment.topCenter,
  end: Alignment.bottomCenter,
  colors: [Color(0x73000000), Color(0x00000000)],
);

/// Height of [videoBottomScrim] for a [screenHeight]: 46 % of the screen,
/// at least 340 dp.
double videoBottomScrimHeight(double screenHeight) => math.max(340, screenHeight * 0.46);

/// Right-rail disc: 35 % black, no blur, no border ([KAccent.railDisc]).
const railCircle = BoxDecoration(color: KAccent.railDisc, shape: BoxShape.circle);

/// Gap between rail buttons.
const railGap = 16.0;

/// Shadow under rail labels so they read over bright art.
const railLabelShadows = [Shadow(color: Color(0x99000000), blurRadius: 3, offset: Offset(0, 1))];

/// Phones fill the screen with the vertical video (cropped a little); on
/// tablets and unfolded foldables (box wider than ~0.65) cropping would cut
/// faces and captions, so the whole video shows over [VideoBackdrop].
bool showWholeVideo(Size box) => box.height > 0 && box.width / box.height > 0.65;

/// Soft, darkened poster behind a letterboxed video (tablets): a 32 px
/// decode scaled up ([PosterBlur]), never a live blur.
class VideoBackdrop extends StatelessWidget {
  const VideoBackdrop({super.key, required this.source});

  /// Poster image source (`KImage` string).
  final String source;

  @override
  Widget build(BuildContext context) => PosterBlur(source: source, tint: const Color(0x99000000));
}

/// One rail button (Player and Shorts share it): a 48 dp disc
/// ([railCircle], or [background]) over a [KText.rail] label. Grows with the
/// label ("Episodes" at 1.3x text) between 72 and 84 dp, so the disc sits
/// 36 dp from the screen edge as in the design.
class VideoRailButton extends StatelessWidget {
  const VideoRailButton({
    super.key,
    required this.label,
    required this.child,
    required this.onTap,
    this.background,
    this.semanticLabel,
    this.labelWidget,
  });

  final String label;

  /// The icon inside the disc.
  final Widget child;
  final VoidCallback onTap;

  /// Disc fill; null = [railCircle].
  final Color? background;
  final String? semanticLabel;

  /// Replaces the plain label (e.g. an [OdometerText] like count).
  final Widget? labelWidget;

  @override
  Widget build(BuildContext context) {
    final style = KText.rail.copyWith(color: Colors.white, shadows: railLabelShadows);
    return Pressable(
      onTap: onTap,
      semanticLabel: semanticLabel ?? label,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 72, maxWidth: 84),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: KSize.railButton,
              height: KSize.railButton,
              decoration: background == null ? railCircle : BoxDecoration(color: background, shape: BoxShape.circle),
              alignment: Alignment.center,
              child: child,
            ),
            const SizedBox(height: 4),
            DefaultTextStyle.merge(
              style: style,
              child:
                  labelWidget ??
                  Padding(
                    // Keep the label distinct from both the summary and screen edge.
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(label, maxLines: 1, textAlign: TextAlign.center, style: style),
                    ),
                  ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A rail icon that pops 1 → 1.25 → 1 (240 ms) when [on] turns true, or
/// whenever [popTick] changes (double-tap love on an already-liked part).
class RailPopIcon extends StatefulWidget {
  const RailPopIcon({super.key, required this.on, required this.icon, this.color = Colors.white, this.popTick = 0});

  final bool on;
  final IconData icon;
  final Color color;
  final int popTick;

  @override
  State<RailPopIcon> createState() => _RailPopIconState();
}

class _RailPopIconState extends State<RailPopIcon> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 240));
  late final Animation<double> _scale = TweenSequence<double>([
    TweenSequenceItem(tween: Tween(begin: 1.0, end: 1.25).chain(CurveTween(curve: Curves.easeOut)), weight: 45),
    TweenSequenceItem(tween: Tween(begin: 1.25, end: 1.0).chain(CurveTween(curve: KMotion.overshoot)), weight: 55),
  ]).animate(_c);

  @override
  void didUpdateWidget(RailPopIcon old) {
    super.didUpdateWidget(old);
    final pop = (widget.on && !old.on) || widget.popTick != old.popTick;
    if (pop && !context.reduceMotion) unawaited(_c.forward(from: 0));
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ScaleTransition(
    scale: _scale,
    child: AnimatedSwitcher(
      duration: KMotion.micro,
      child: Icon(widget.icon, key: ValueKey(widget.icon), size: 26, color: widget.color),
    ),
  );
}

/// Right rail of round buttons that always fits between the top chrome and
/// the captions: gaps shrink first, then the whole rail scales down (small
/// phones at large text). Give it a bounded height (Positioned top + bottom).
class VideoRail extends StatelessWidget {
  const VideoRail({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final n = children.length;
        // 48 circle + 4 + one 12/16 label line per button.
        final label = MediaQuery.textScalerOf(context).scale(12) * 16 / 12 + 1;
        final content = n * (48 + 4 + label);
        final gap = n < 2 || !box.maxHeight.isFinite
            ? railGap
            : ((box.maxHeight - content) / (n - 1)).clamp(2.0, railGap);
        return FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.bottomRight,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < n; i++) ...[if (i > 0) SizedBox(height: gap), children[i]],
            ],
          ),
        );
      },
    );
  }
}

/// Keeps the screen awake only while some video is actually playing
/// (not while paused, finished or covered). Ref-counted by holder;
/// changes settle in a microtask so a page handover does not flicker.
class PlaybackWakelock {
  PlaybackWakelock._();

  static final Set<Object> _holders = {};
  static bool _on = false;
  static bool _queued = false;

  static void set(Object holder, bool playing) {
    final changed = playing ? _holders.add(holder) : _holders.remove(holder);
    if (!changed || _queued) return;
    _queued = true;
    scheduleMicrotask(_flush);
  }

  static void _flush() {
    _queued = false;
    final want = _holders.isNotEmpty;
    if (want == _on) return;
    _on = want;
    unawaited((want ? WakelockPlus.enable() : WakelockPlus.disable()).catchError((Object _) {}));
  }

  @visibleForTesting
  static bool get isOn => _on;
}
