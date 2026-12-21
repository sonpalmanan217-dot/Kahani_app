import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../design/widgets/widgets.dart';

export 'player_chrome.dart';

/// Shared chrome for the full-screen video surfaces (Player, Shorts), so
/// both look the same. The scrims are const: no blur, nothing to cost a frame.
/// The immersive controls (chrome state, compact actions, seek bar,
/// progress line, system UI) live in `player_chrome.dart`, exported here.

/// Bottom scrim behind titles and captions (Jump Cut mockup): clear, then
/// 60 % black at 40 % of its height, 82 % at the bottom. No visible edge.
/// Legacy always-on scrim (Stories until it moves to [videoPausedScrim]).
const videoBottomScrim = LinearGradient(
  begin: Alignment.topCenter,
  end: Alignment.bottomCenter,
  colors: [Color(0x00000000), Color(0x99000000), Color(0xD1000000)],
  stops: [0, 0.4, 1],
);

/// Top scrim behind the header (45 % black fading to clear). Legacy: the
/// player no longer darkens the caption band (see [captionZone]).
const videoTopScrim = LinearGradient(
  begin: Alignment.topCenter,
  end: Alignment.bottomCenter,
  colors: [Color(0x73000000), Color(0x00000000)],
);

/// Height of [videoBottomScrim] for a [screenHeight]: 46 % of the screen,
/// at least 340 dp. Legacy: the player uses the paused-only
/// [videoPausedScrimHeight] (220 dp).
double videoBottomScrimHeight(double screenHeight) => math.max(340, screenHeight * 0.46);

/// Right-rail disc: 35 % black, no blur, no border ([KAccent.railDisc]).
const railCircle = BoxDecoration(color: KAccent.railDisc, shape: BoxShape.circle);

/// Gap between rail buttons.
const railGap = 16.0;

/// Shadow under rail labels so they read over bright art.
const railLabelShadows = [Shadow(color: Color(0x99000000), blurRadius: 3, offset: Offset(0, 1))];

/// Width / height of the stories (video and poster art): 9:16, 1080 × 1920.
const storyAspectRatio = 9 / 16;

/// The most of the video's width or height [BoxFit.cover] may cut before
/// the whole video shows instead (2 %). The art runs to its edges (thin
/// border, caption box near the top, handle top right): at 7 % a 390-wide
/// iPhone cut the handle on Stories.
const wholeVideoCropTolerance = 0.02;

/// Share of the video's width (tall box) or height (wide box) that
/// [BoxFit.cover] cuts off in [box]: 0 when it fits exactly, 0.2 for a 9:16
/// video on a 20:9 phone.
double coverCropFraction(Size box, {double aspectRatio = storyAspectRatio}) {
  if (box.isEmpty || aspectRatio <= 0) return 0;
  final b = box.width / box.height;
  return b < aspectRatio ? 1 - b / aspectRatio : 1 - aspectRatio / b;
}

/// The whole video ([BoxFit.contain], centred over [VideoBackdrop]) unless
/// cover would crop no more than [wholeVideoCropTolerance]: a 16:9 phone
/// fills its screen, 18:9 to 21:9 phones, tablets and foldables show the
/// whole frame. Poster, video and Hero flight must all use this one answer
/// so nothing jumps when the poster gives way to the first frame.
bool showWholeVideo(Size box, {double aspectRatio = storyAspectRatio}) =>
    coverCropFraction(box, aspectRatio: aspectRatio) > wholeVideoCropTolerance;

/// A video of [size] is a 9:16 story within [wholeVideoCropTolerance]
/// (1080×1920, 480×854, ...): it can fill the story's frame rect exactly
/// (stretched by at most that much, which nobody sees).
bool storyShaped(Size size) => !size.isEmpty && coverCropFraction(size) <= wholeVideoCropTolerance;

/// Where the whole story sits in [box] when [showWholeVideo]: centred,
/// [BoxFit.contain].
Rect wholeVideoRect(Size box, {double aspectRatio = storyAspectRatio}) {
  final fitted = applyBoxFit(BoxFit.contain, Size(aspectRatio, 1), box).destination;
  return Alignment.center.inscribe(fitted, Offset.zero & box);
}

/// Where the story's frame is in [box]: [wholeVideoRect] when
/// [showWholeVideo], else the whole box (cover: at most 2 % cut off the
/// sides).
Rect videoFrameRect(Size box, {double aspectRatio = storyAspectRatio}) =>
    showWholeVideo(box, aspectRatio: aspectRatio) ? wholeVideoRect(box, aspectRatio: aspectRatio) : Offset.zero & box;

/// Share of the frame's height, from its top, reserved for burned-in
/// captions and the creator's handle (top right).
const captionZoneFraction = 0.22;

/// The caption zone: the top 22 % of [videoRect], full width. While a story
/// plays nothing (button, text, gradient, toast, pill) sits here; the only
/// exception is the paused close button (48 × 48, top left).
Rect captionZone(Rect videoRect) =>
    Rect.fromLTWH(videoRect.left, videoRect.top, videoRect.width, videoRect.height * captionZoneFraction);

/// Decode width of [VideoBackdrop] and NextUp's soft background: the 32 px
/// [PosterBlur] decode. Precache with this width so the keys match what is
/// drawn (the bars never flash black on a whole-video phone).
const videoBackdropCacheWidth = 32;

/// Soft, darkened poster behind a video shown whole ([showWholeVideo]): a
/// [videoBackdropCacheWidth] px decode scaled up ([PosterBlur]), never a
/// live blur.
class VideoBackdrop extends StatelessWidget {
  const VideoBackdrop({super.key, required this.source});

  /// Poster image source (`KImage` string).
  final String source;

  @override
  Widget build(BuildContext context) => PosterBlur(source: source, tint: const Color(0x99000000));
}

/// Legacy rail button (Stories until it moves to [VideoActionButton]): a 48 dp disc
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
  const RailPopIcon({
    super.key,
    required this.on,
    required this.icon,
    this.color = Colors.white,
    this.popTick = 0,
    this.shadows,
  });

  final bool on;
  final IconData icon;
  final Color color;
  final int popTick;

  /// [videoIconShadows] when drawn straight on video (compact actions).
  final List<Shadow>? shadows;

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
      child: Icon(widget.icon, key: ValueKey(widget.icon), size: 26, color: widget.color, shadows: widget.shadows),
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
