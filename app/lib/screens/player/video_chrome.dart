import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

/// Shared chrome for the full-screen video surfaces (Player, Shorts), so
/// both look the same. The scrims are const: no blur, nothing to cost a frame.

/// Bottom scrim behind titles and captions: a long, soft ramp with no
/// visible edge across the video.
const videoBottomScrim = LinearGradient(
  begin: Alignment.topCenter,
  end: Alignment.bottomCenter,
  colors: [Color(0x00000000), Color(0x33000000), Color(0x8C000000), Color(0xB3000000)],
  stops: [0, 0.35, 0.7, 1],
);

/// Right-rail circle: translucent black with a 1 px light hairline so it
/// stays visible over the dark bottom scrim.
const railCircle = BoxDecoration(
  color: Color(0x59000000),
  shape: BoxShape.circle,
  border: Border.fromBorderSide(BorderSide(color: Color(0x33FFFFFF))),
);

/// Gap between rail buttons.
const railGap = 16.0;

/// Shadow under rail labels so they read over bright art.
const railLabelShadows = [Shadow(color: Color(0x80000000), blurRadius: 4)];

/// Phones fill the screen with the vertical video (cropped a little); on
/// tablets and unfolded foldables (box wider than ~0.65) cropping would cut
/// faces and captions, so the whole video shows over [VideoBackdrop].
bool showWholeVideo(Size box) => box.height > 0 && box.width / box.height > 0.65;

/// Blurred, darkened poster behind a letterboxed video (tablets).
class VideoBackdrop extends StatelessWidget {
  const VideoBackdrop({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      ImageFiltered(imageFilter: ImageFilter.blur(sigmaX: 24, sigmaY: 24), child: child),
      const ColoredBox(color: Color(0x99000000)),
    ],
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
        // 48 circle + 4 + one 12 px label line per button.
        final label = MediaQuery.textScalerOf(context).scale(12) * 1.4;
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
