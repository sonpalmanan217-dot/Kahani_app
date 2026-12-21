/// "Immersive by default" chrome shared by the episode Player and the
/// Stories tab: while a story plays, only the video (and a 2 dp progress
/// line, which a horizontal drag or a tap scrubs, like Reels and Shorts:
/// [VideoScrubLine]) is on screen; a tap pauses and shows everything; play
/// clears the screen again. Exported by `video_chrome.dart`, so importing
/// that file is enough.
///
/// ```dart
/// final chrome = ChromeController();               // playing = clean
/// VideoTapSurface(onTap: togglePause, onDoubleTap: like)
/// ChromeLayer(controller: chrome, child: pausedControls)   // hidden = gone
/// chrome.pause();  chrome.play();                  // play: 1 s, then fade
/// PlayerSystemUi.set(this, playing && !chrome.showsControls);
/// ```
///
/// Rules: nothing sits in [captionZone] (top 22 % of the video frame) while
/// playing; hidden controls leave the semantics tree and hit testing; a
/// screen reader (`MediaQuery.accessibleNavigation`) pins the controls on;
/// reduce motion makes every change a cut or a fade.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import '../../design/widgets/widgets.dart';
import '../../l10n/strings.dart';
import '../../services/net_warmup.dart';
import '../../state/rules.dart' show formatDuration;
import 'video_chrome.dart';

// ==================================================================== timing

/// Android's recommended accessibility timeout ("Time to take action"),
/// as a multiplier of the chrome timings ([KMotion.chromeLinger],
/// [KMotion.partReveal]). 1x on iOS, in tests and until Android answers.
class A11yTimeouts {
  A11yTimeouts._();

  static const _channel = MethodChannel('kahani/a11y');
  static double _scale = 1;
  static bool _asked = false;

  /// ≥ 1.
  static double get scale => _scale;

  /// [d] stretched by the viewer's accessibility timeout.
  static Duration scaled(Duration d) => _scale <= 1 ? d : d * _scale;

  /// Asks Android once (MainActivity, channel `kahani/a11y`).
  static void warmUp() {
    if (_asked) return;
    _asked = true;
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    unawaited(
      _channel.invokeMethod<int>('recommendedTimeoutMillis', 1000).then((ms) {
        if (ms != null && ms > 1000) _scale = ms / 1000;
      }, onError: (Object _) {}),
    );
  }

  @visibleForTesting
  static set debugScale(double v) {
    _asked = true;
    _scale = math.max(1, v);
  }
}

// ==================================================================== state

/// What the chrome shows. [playing] is the only state without controls.
enum ChromeState {
  /// Playing: only the video (and the progress line).
  playing,

  /// Just resumed, or a tap while loading: controls for a moment, then
  /// [playing] (the timer restarts on [ChromeController.touch]).
  peek,

  /// Paused by the viewer: everything shows and never auto-hides.
  paused,

  /// Dragging the paused seek bar (a scrub on the playing line leaves the
  /// state alone: the screen stays clear).
  scrubbing,

  /// A sheet ("⋯", Episodes) opened from the controls.
  sheetOpen,
}

/// Shared chrome state for one video page. Dispose with the page.
class ChromeController extends ValueNotifier<ChromeState> {
  ChromeController([super.value = ChromeState.playing]);

  Timer? _timer;
  Duration _peekFor = KMotion.chromeLinger;
  ChromeState _before = ChromeState.paused;
  bool _disposed = false;

  /// Anything but [ChromeState.playing] shows the controls.
  bool get showsControls => value != ChromeState.playing;

  void _cancel() {
    _timer?.cancel();
    _timer = null;
  }

  /// Paused: everything shows until [play].
  void pause() {
    _cancel();
    value = ChromeState.paused;
  }

  /// Play pressed: the controls stay [linger] (× [A11yTimeouts]) so the
  /// viewer sees the story resume, then fade out. Zero = clear at once.
  void play({Duration linger = KMotion.chromeLinger}) {
    if (linger <= Duration.zero) {
      hide();
    } else {
      peek(linger);
    }
  }

  /// Controls for [d] (× [A11yTimeouts]), then clear.
  void peek([Duration d = KMotion.chromeLinger]) {
    _cancel();
    _peekFor = d;
    value = ChromeState.peek;
    _timer = Timer(A11yTimeouts.scaled(d), () {
      if (!_disposed && value == ChromeState.peek) value = ChromeState.playing;
    });
  }

  /// Clean screen now (double-tap like, Clean view switched on).
  void hide() {
    _cancel();
    value = ChromeState.playing;
  }

  /// Any touch on the controls restarts the peek timer.
  void touch() {
    if (value == ChromeState.peek) peek(_peekFor);
  }

  void scrubStart() => _overlay(ChromeState.scrubbing);
  void scrubEnd() => _restore();
  void sheetOpened() => _overlay(ChromeState.sheetOpen);
  void sheetClosed() => _restore();

  void _overlay(ChromeState s) {
    _cancel();
    if (value != ChromeState.scrubbing && value != ChromeState.sheetOpen) _before = value;
    value = s;
  }

  void _restore() {
    if (value != ChromeState.scrubbing && value != ChromeState.sheetOpen) return;
    switch (_before) {
      case ChromeState.paused || ChromeState.scrubbing || ChromeState.sheetOpen:
        pause();
      case ChromeState.playing:
        hide();
      case ChromeState.peek:
        peek(_peekFor);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _cancel();
    super.dispose();
  }
}

/// Controls never hide while a screen reader is on (Flutter: timeouts
/// "should be disabled" under accessibleNavigation).
bool chromePinned(BuildContext context) => MediaQuery.maybeAccessibleNavigationOf(context) ?? false;

/// Fades [child] in ([KMotion.chromeIn]) and out ([KMotion.chromeOut]);
/// cuts with reduce motion. Hidden really means hidden: from the moment
/// it starts to fade out, [child] ignores touches and leaves the semantics
/// tree, and once transparent it goes offstage (no layout cost, tickers
/// off, finders skip it) while keeping its state.
class ChromeFade extends StatefulWidget {
  const ChromeFade({
    super.key,
    required this.visible,
    required this.child,
    this.fadeIn = KMotion.chromeIn,
    this.fadeOut = KMotion.chromeOut,
  });

  final bool visible;
  final Widget child;
  final Duration fadeIn;
  final Duration fadeOut;

  @override
  State<ChromeFade> createState() => _ChromeFadeState();
}

class _ChromeFadeState extends State<ChromeFade> with SingleTickerProviderStateMixin {
  late final AnimationController _a = AnimationController(vsync: this, value: widget.visible ? 1 : 0);

  @override
  void didUpdateWidget(ChromeFade old) {
    super.didUpdateWidget(old);
    if (widget.visible == old.visible) return;
    final target = widget.visible ? 1.0 : 0.0;
    if (context.reduceMotion) {
      _a.value = target;
    } else {
      unawaited(_a.animateTo(target, duration: widget.visible ? widget.fadeIn : widget.fadeOut, curve: Curves.easeOut));
    }
  }

  @override
  void dispose() {
    _a.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hidden = !widget.visible;
    return AnimatedBuilder(
      animation: _a,
      child: FadeTransition(opacity: _a, child: widget.child),
      builder: (context, child) => Visibility(
        visible: !(hidden && _a.value == 0),
        maintainState: true,
        child: IgnorePointer(
          ignoring: hidden,
          child: ExcludeSemantics(excluding: hidden, child: child!),
        ),
      ),
    );
  }
}

/// [ChromeFade] driven by a [ChromeController]: visible in every state but
/// [ChromeState.playing], always with a screen reader ([chromePinned]) or
/// when [force] is set (locked page, error, loading tap).
class ChromeLayer extends StatelessWidget {
  const ChromeLayer({super.key, required this.controller, required this.child, this.force = false});

  final ChromeController controller;
  final Widget child;
  final bool force;

  @override
  Widget build(BuildContext context) {
    final pinned = chromePinned(context);
    return ValueListenableBuilder<ChromeState>(
      valueListenable: controller,
      child: child,
      builder: (context, state, child) =>
          ChromeFade(visible: force || pinned || state != ChromeState.playing, child: child!),
    );
  }
}

// ==================================================================== system UI

/// Status and navigation bars hide while a story plays (Android
/// `immersiveSticky`: hidden temporarily, a swipe from the edge shows them;
/// the same call hides the iOS status bar) and come back on pause, when
/// covered, and on dispose. Ref-counted by holder like [PlaybackWakelock];
/// changes settle in a microtask so a page handover does not flicker.
class PlayerSystemUi {
  PlayerSystemUi._();

  static final Set<Object> _holders = {};
  static bool _on = false;
  static bool _queued = false;

  /// [holder] wants the bars hidden ([immersive]) or no longer does.
  static void set(Object holder, bool immersive) {
    final changed = immersive ? _holders.add(holder) : _holders.remove(holder);
    if (!changed || _queued) return;
    _queued = true;
    scheduleMicrotask(_flush);
  }

  static void _flush() {
    _queued = false;
    final want = _holders.isNotEmpty;
    if (want == _on) return;
    _on = want;
    unawaited(
      SystemChrome.setEnabledSystemUIMode(want ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge)
          .catchError((Object _) {}),
    );
  }

  @visibleForTesting
  static bool get isImmersive => _on;
}

/// Safe-area padding that does not shrink when the bars hide in
/// immersive mode (Android then reports 0 for the hidden bars), so nothing
/// jumps when the status bar goes: the largest padding seen for this
/// screen size.
EdgeInsets stableVideoPadding(BuildContext context) {
  final now = MediaQuery.paddingOf(context);
  final size = MediaQuery.sizeOf(context);
  final key = '${size.width.round()}x${size.height.round()}';
  final seen = _stablePadding[key];
  final merged = seen == null
      ? now
      : EdgeInsets.fromLTRB(
          math.max(seen.left, now.left),
          math.max(seen.top, now.top),
          math.max(seen.right, now.right),
          math.max(seen.bottom, now.bottom),
        );
  _stablePadding[key] = merged;
  return merged;
}

final _stablePadding = <String, EdgeInsets>{};
final _stableGestureBottom = <String, double>{};

/// Where the playing scrub strip ([VideoScrubLine]) may start: above the
/// bottom safe area and above the system gesture area (Android's gesture
/// navigation, the iOS home indicator), so a swipe home never seeks. Stable
/// like [stableVideoPadding] (immersive mode reports smaller insets).
double videoScrubBottom(BuildContext context) {
  final size = MediaQuery.sizeOf(context);
  final key = '${size.width.round()}x${size.height.round()}';
  final gesture = math.max(_stableGestureBottom[key] ?? 0, MediaQuery.systemGestureInsetsOf(context).bottom);
  _stableGestureBottom[key] = gesture;
  return math.max(stableVideoPadding(context).bottom, gesture);
}

@visibleForTesting
void debugResetStableVideoPadding() {
  _stablePadding.clear();
  _stableGestureBottom.clear();
}

/// Session-wide player choices from the "⋯" sheet.
class PlayerSession {
  PlayerSession._();

  /// Clean view: hides even the progress line and the part reveal for the
  /// rest of the app session (pausing still shows everything).
  static final cleanView = ValueNotifier<bool>(false);

  /// Playback speed chosen in "⋯" (long-press 2× returns to it).
  static double speed = 1;

  static const speeds = [1.0, 1.25, 1.5, 2.0];

  @visibleForTesting
  static void debugReset() {
    cleanView.value = false;
    speed = 1;
  }
}

// ==================================================================== gestures

/// The gesture surface under the chrome. A tap acts at once (no
/// double-tap wait); a second tap within [KMotion.doubleTap] and
/// [KMotion.doubleTapSlop] of the first calls [onDoubleTap] instead, which
/// should undo the first tap and like. Long-press = 2× while held.
/// Screen readers get [semanticLabel] with "double tap to pause/play" and
/// the extra [semanticActions] (Like, Next part, Previous part).
class VideoTapSurface extends StatefulWidget {
  const VideoTapSurface({
    super.key,
    required this.onTap,
    required this.onDoubleTap,
    this.onLongPressStart,
    this.onLongPressEnd,
    this.semanticLabel,
    this.semanticTapHint,
    this.semanticActions = const {},
  });

  final VoidCallback onTap;

  /// Global position of the second tap (for the heart burst).
  final ValueChanged<Offset> onDoubleTap;
  final VoidCallback? onLongPressStart;
  final VoidCallback? onLongPressEnd;
  final String? semanticLabel;

  /// "pause" / "play": TalkBack reads "double tap to pause".
  final String? semanticTapHint;
  final Map<CustomSemanticsAction, VoidCallback> semanticActions;

  @override
  State<VideoTapSurface> createState() => _VideoTapSurfaceState();
}

class _VideoTapSurfaceState extends State<VideoTapSurface> {
  Timer? _window;
  Offset? _first;

  void _onTapUp(TapUpDetails d) {
    final p = d.globalPosition;
    final first = _first;
    if ((_window?.isActive ?? false) && first != null && (p - first).distance <= KMotion.doubleTapSlop) {
      _window?.cancel();
      _window = null;
      _first = null;
      widget.onDoubleTap(p);
      return;
    }
    _first = p;
    _window?.cancel();
    _window = Timer(KMotion.doubleTap, () => _first = null);
    widget.onTap();
  }

  @override
  void dispose() {
    _window?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      label: widget.semanticLabel,
      onTapHint: widget.semanticTapHint,
      onTap: widget.onTap,
      customSemanticsActions: widget.semanticActions,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTapUp: _onTapUp,
        onLongPressStart: widget.onLongPressStart == null ? null : (_) => widget.onLongPressStart!(),
        onLongPressEnd: widget.onLongPressEnd == null ? null : (_) => widget.onLongPressEnd!(),
        onLongPressCancel: widget.onLongPressEnd,
      ),
    );
  }
}

// ==================================================================== geometry

/// Paused-only bottom gradient: 220 dp, clear to 55 % black on an ease-out
/// curve (replaces the always-on [videoBottomScrim]).
const videoPausedScrimHeight = 220.0;
const videoPausedScrim = LinearGradient(
  begin: Alignment.topCenter,
  end: Alignment.bottomCenter,
  colors: [Color(0x00000000), Color(0x3D000000), Color(0x69000000), Color(0x82000000), Color(0x8C000000)],
  stops: [0, 0.25, 0.5, 0.75, 1],
);

/// Shadow under icons and text drawn straight on video.
const videoIconShadows = [Shadow(color: Color(0x80000000), blurRadius: 6, offset: Offset(0, 1))];

/// Playing progress ([VideoScrubLine]): a transparent strip this tall,
/// its bottom at [videoScrubBottom], takes horizontal drags and taps (scrub
/// like Reels / Shorts). The 2 dp line runs through its middle.
const videoScrubStripHeight = 32.0;

/// The progress line's centre above [videoScrubBottom] (mid-strip).
const videoHairlineInset = videoScrubStripHeight / 2;

/// Things shown in the bottom band while playing (part reveal, 2×, hint)
/// sit this far above [videoScrubBottom] (over the line). The next pill
/// sits on the strip's top edge, so it never takes a scrub.
const videoBandInset = videoScrubStripHeight - 4;

/// A scrub never lands in the last half second: a seek alone never ends a
/// part (the end comes from playing into it, never from a paused drag).
const videoScrubEndGuard = Duration(milliseconds: 500);

/// Where a scrub to [fraction] of [duration] seeks ([videoScrubEndGuard]).
Duration videoScrubTarget(Duration duration, double fraction) {
  final t = duration * fraction.clamp(0.0, 1.0);
  final last = duration - videoScrubEndGuard;
  if (last <= Duration.zero) return Duration.zero;
  return t > last ? last : t;
}

/// A live preview seek to [at] is cheap: between the playing position and
/// the end of what is downloaded (episodes keep no back buffer, so a step
/// back would fetch again; that one waits for the release).
bool videoCanPreview(VideoPlayerValue v, Duration at) {
  if (!v.isInitialized || at < v.position) return false;
  var end = Duration.zero;
  for (final r in v.buffered) {
    if (r.end > end) end = r.end;
  }
  return at <= end;
}

/// Playback actually watched during a visit: forward steps of the playing
/// position, so a seek (or a resume jump) never counts as watching (the
/// view at 5 s is a view, not a scrub past 0:05).
class VideoWatchClock {
  Duration? _last;
  Duration _total = Duration.zero;

  Duration get watched => _total;

  void reset() {
    _last = null;
    _total = Duration.zero;
  }

  void update(VideoPlayerValue v) {
    if (!v.isInitialized) return;
    final p = v.position;
    final last = _last;
    _last = p;
    if (last == null || !v.isPlaying) return;
    final step = p - last;
    if (step > Duration.zero && step <= const Duration(seconds: 2)) _total += step;
  }
}

// ==================================================================== pieces

/// 20 % black over the frame while paused (colour alpha, no layer).
class VideoDim extends StatelessWidget {
  const VideoDim({super.key, required this.on, this.alpha = 0.2});
  final bool on;
  final double alpha;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: TweenAnimationBuilder<double>(
      tween: Tween(end: on ? 1 : 0),
      duration: context.reduceMotion ? Duration.zero : KMotion.micro,
      builder: (context, v, _) => ColoredBox(color: Color.fromRGBO(0, 0, 0, alpha * v)),
    ),
  );
}

/// Centre glyph: a 64 dp disc at 40 % black with a 32 dp play (paused) or
/// pause icon. Decorative: the video surface carries the semantics.
class VideoPlayGlyph extends StatelessWidget {
  const VideoPlayGlyph({super.key, required this.paused});
  final bool paused;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: ExcludeSemantics(
      child: Container(
        width: 64,
        height: 64,
        decoration: const BoxDecoration(color: Color(0x66000000), shape: BoxShape.circle),
        alignment: Alignment.center,
        child: Icon(paused ? Icons.play_arrow_rounded : Icons.pause_rounded, size: 32, color: Colors.white),
      ),
    ),
  );
}

/// Paused top-left close: a 24 dp chevron on a 32 dp disc at 35 % black,
/// inside a 48 × 48 tap area. The only control allowed in [captionZone].
class VideoCloseButton extends StatelessWidget {
  const VideoCloseButton({super.key, required this.onTap, required this.semanticLabel});
  final VoidCallback onTap;
  final String semanticLabel;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    semanticLabel: semanticLabel,
    child: SizedBox.square(
      dimension: KSize.tapTarget,
      child: Center(
        child: Container(
          width: 32,
          height: 32,
          decoration: railCircle,
          alignment: Alignment.center,
          child: const Icon(Icons.keyboard_arrow_down_rounded, size: 24, color: Colors.white),
        ),
      ),
    ),
  );
}

/// One compact action (Like, Save, Share, "⋯"): a 26 dp white icon with a
/// soft shadow, no disc, no label, in a 48 × 48 tap area. Only Like shows
/// a small 12 sp [count]. [toggled] = Liked / Saved for screen readers.
class VideoActionButton extends StatelessWidget {
  const VideoActionButton({
    super.key,
    required this.icon,
    required this.onTap,
    required this.semanticLabel,
    this.count,
    this.toggled,
  });

  /// Usually an `Icon(size: 26, shadows: videoIconShadows)` or a
  /// [RailPopIcon].
  final Widget icon;
  final VoidCallback onTap;
  final String semanticLabel;
  final String? count;
  final bool? toggled;

  @override
  Widget build(BuildContext context) {
    final count = this.count;
    Widget body = icon;
    if (count != null) {
      body = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          icon,
          MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1.3,
            child: OdometerText(
              count,
              style: KText.caption.copyWith(
                fontSize: 12,
                height: 16 / 12,
                color: Colors.white,
                fontWeight: FontWeight.w600,
                shadows: videoIconShadows,
              ),
            ),
          ),
        ],
      );
    }
    final button = Pressable(
      onTap: onTap,
      semanticLabel: semanticLabel,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: KSize.tapTarget, minHeight: KSize.tapTarget),
        child: Center(widthFactor: 1, heightFactor: 1, child: ExcludeSemantics(child: body)),
      ),
    );
    return toggled == null ? button : Semantics(toggled: toggled, child: button);
  }
}

/// The compact action column: [VideoActionButton]s 8 dp apart (four of
/// them = 48 × 216 dp). Shown only with the controls.
class VideoActionColumn extends StatelessWidget {
  const VideoActionColumn({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      for (var i = 0; i < children.length; i++) ...[if (i > 0) const SizedBox(height: 8), children[i]],
    ],
  );
}

/// Playing-state progress line: 2 dp ([height]), watched part white 90 %,
/// rest white 20 %, an ember sweep while loading / buffering. Drawn only:
/// [VideoScrubLine] makes it scrubbable.
class VideoHairline extends StatelessWidget {
  const VideoHairline({super.key, required this.fraction, this.loading = false, this.height = 2});
  final ValueListenable<double> fraction;
  final bool loading;
  final double height;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: ExcludeSemantics(
      child: EmberProgress(
        listenable: fraction,
        height: height,
        radius: height / 2,
        head: false,
        onVideo: true,
        buffering: loading,
        trackColor: const Color(0x33FFFFFF),
        fillColor: const Color(0xE6FFFFFF),
      ),
    ),
  );
}

// ==================================================================== loading

/// A start faster than this shows no loading ring at all.
const videoLoaderDelay = Duration(milliseconds: 280);

/// A stall after the first frame shows the ring only once it lasts this long
/// (a hiccup between two segments shows nothing).
const videoStallDelay = Duration(milliseconds: 400);

/// Ready and playing but no picture yet (the poster still shows): the ring
/// waits this long, as the first frame normally lands within ~0.5 s.
const videoFrameWaitDelay = Duration(milliseconds: 1200);

/// A ready player that has not played forward by then (or a player error):
/// the page retries once with a fresh token and the plain key file, then
/// shows "Couldn't play". Loading and growing downloads are not counted, see
/// [VideoProgressWatch.keepWaiting].
const videoFirstFrameTimeout = Duration(seconds: 12);

/// Watches a playing video for real progress: the position moving forward by
/// a playback-sized step (a seek or a resume jump does not count), so a
/// player that is "playing" without ever drawing a frame is caught.
class VideoProgressWatch {
  Duration? _last;
  bool _moved = false;
  Duration _buffered = Duration.zero;

  /// The video has played forward since [reset].
  bool get moved => _moved;

  void reset() {
    _last = null;
    _moved = false;
    _buffered = Duration.zero;
  }

  /// At a [videoFirstFrameTimeout] check: true = give the start another
  /// period instead of retrying. A player that is not initialised yet is
  /// still loading (the pool's own load timeout ends that one with an error),
  /// and a buffering one whose download grew since the last check is slow,
  /// not stuck: weak networks keep what they already fetched. Only a ready
  /// player that neither plays forward nor downloads is retried.
  bool keepWaiting(VideoPlayerValue v) {
    if (!v.isInitialized) return true;
    var end = Duration.zero;
    for (final r in v.buffered) {
      if (r.end > end) end = r.end;
    }
    final grew = end > _buffered;
    _buffered = end;
    return v.isBuffering && grew;
  }

  /// Feeds a controller value; returns true when [moved] just turned true.
  bool update(VideoPlayerValue v) {
    if (_moved || !v.isInitialized) return false;
    final p = v.position;
    final last = _last;
    _last = p;
    if (last == null || !v.isPlaying) return false;
    final step = p - last;
    if (step > Duration.zero && step <= const Duration(seconds: 2)) {
      _moved = true;
      return true;
    }
    return false;
  }
}

/// The loading state over a story: a 38 dp ring (white at 85 %) on a soft
/// dark 56 dp disc, centred on the frame (never in the caption zone). It
/// appears only after [delay] of [loading], so a fast start shows nothing,
/// and goes at once when loading ends. Reduce motion: a still ring. Screen
/// readers hear "Loading" (a live region). Never takes a touch.
class VideoLoadingRing extends StatefulWidget {
  const VideoLoadingRing({super.key, required this.loading, this.delay = videoLoaderDelay});

  final bool loading;
  final Duration delay;

  @override
  State<VideoLoadingRing> createState() => _VideoLoadingRingState();
}

class _VideoLoadingRingState extends State<VideoLoadingRing> {
  Timer? _timer;
  bool _shown = false;

  /// How long this loading spell has been waited out so far (the delay may
  /// change meanwhile: loading → no frame yet → stalled).
  Duration _waited = Duration.zero;

  @override
  void initState() {
    super.initState();
    _sync();
  }

  /// The delay got shorter while waiting (no picture yet → buffering): the
  /// ring shows by then even if the running [_timer] would end later.
  Timer? _sooner;

  @override
  void didUpdateWidget(VideoLoadingRing old) {
    super.didUpdateWidget(old);
    if (old.loading != widget.loading || old.delay != widget.delay) _sync();
    if (widget.delay > old.delay) {
      _sooner?.cancel();
      _sooner = null;
    }
    if (widget.loading && !_shown && _timer != null && widget.delay < old.delay) {
      // At least [_waited] has passed already (the running timer's own part
      // is not counted, so this is never earlier than the new delay).
      _sooner?.cancel();
      final left = widget.delay - _waited;
      if (left <= Duration.zero) {
        _show();
      } else {
        _sooner = Timer(left, () {
          _sooner = null;
          if (mounted && widget.loading && !_shown) setState(_show);
        });
      }
    }
  }

  void _show() {
    _timer?.cancel();
    _timer = null;
    _sooner?.cancel();
    _sooner = null;
    _shown = true;
  }

  void _sync() {
    if (!widget.loading) {
      _timer?.cancel();
      _timer = null;
      _sooner?.cancel();
      _sooner = null;
      _shown = false;
      _waited = Duration.zero;
      return;
    }
    if (_shown || _timer != null) return;
    _wait(widget.delay - _waited);
  }

  void _wait(Duration d) {
    if (d <= Duration.zero) {
      _show();
      return;
    }
    _timer = Timer(d, () {
      _timer = null;
      _waited += d;
      if (!mounted || !widget.loading) return;
      final left = widget.delay - _waited;
      if (left > Duration.zero) {
        _wait(left);
      } else {
        setState(_show);
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _sooner?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_shown) return const SizedBox.shrink();
    final still = context.reduceMotion;
    final ring = Container(
      width: 56,
      height: 56,
      decoration: const BoxDecoration(color: Color(0x66000000), shape: BoxShape.circle),
      alignment: Alignment.center,
      child: SizedBox.square(
        dimension: 38,
        child: CircularProgressIndicator(
          // Reduce motion: a still three-quarter ring on a faint track.
          value: still ? 0.75 : null,
          strokeWidth: 3,
          strokeCap: StrokeCap.round,
          color: const Color(0xD9FFFFFF),
          backgroundColor: still ? const Color(0x33FFFFFF) : Colors.transparent,
        ),
      ),
    );
    return IgnorePointer(
      child: Semantics(
        key: const ValueKey('video-loading'),
        container: true,
        liveRegion: true,
        label: S.of(context).videoLoading,
        child: ExcludeSemantics(
          child: still
              ? ring
              : TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0, end: 1),
                  duration: const Duration(milliseconds: 160),
                  builder: (context, t, child) => Opacity(opacity: t, child: child),
                  child: ring,
                ),
        ),
      ),
    );
  }
}

/// A short line or pill in the bottom band (part reveal, first-time hint,
/// 2×). [boxed] = on a 55 % black pill (hint, 2×) for 4.5:1 contrast.
class VideoBandLabel extends StatelessWidget {
  const VideoBandLabel({super.key, required this.text, this.icon, this.boxed = false});
  final String text;
  final IconData? icon;
  final bool boxed;

  @override
  Widget build(BuildContext context) {
    final style = KText.forText(
      KText.body.copyWith(
        fontSize: 14,
        height: 22 / 14,
        fontWeight: boxed ? FontWeight.w600 : FontWeight.w500,
        color: boxed ? Colors.white : const Color(0xD9FFFFFF),
        shadows: boxed ? null : videoIconShadows,
      ),
      text,
    );
    Widget label = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[Icon(icon, size: 16, color: Colors.white), const SizedBox(width: 6)],
        Flexible(
          child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: style),
        ),
      ],
    );
    if (boxed) {
      label = DecoratedBox(
        decoration: BoxDecoration(color: const Color(0x8C000000), borderRadius: BorderRadius.circular(KRadius.full)),
        child: Padding(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5), child: label),
      );
    }
    return IgnorePointer(child: MediaQuery.withClampedTextScaling(maxScaleFactor: 1.5, child: label));
  }
}

/// Near-end "Next: Part 10 ›": 44 dp tall (48 dp tap area), 60 % black,
/// 13 sp, no countdown. Fade it in with [ChromeFade].
class VideoNextPill extends StatelessWidget {
  const VideoNextPill({super.key, required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final style = KText.forText(KText.caption.copyWith(color: Colors.white, fontWeight: FontWeight.w600), label);
    return Pressable(
      onTap: onTap,
      // The next part starts next: warm the media socket on finger down.
      onTapDown: NetWarmup.warmTapDown,
      semanticLabel: label,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: KSize.tapTarget),
        child: Center(
          heightFactor: 1,
          child: Container(
            constraints: const BoxConstraints(minHeight: 44, maxWidth: 220),
            padding: const EdgeInsets.fromLTRB(16, 4, 10, 4),
            decoration: BoxDecoration(
              color: const Color(0x99000000),
              borderRadius: BorderRadius.circular(KRadius.full),
            ),
            child: MediaQuery.withClampedTextScaling(
              maxScaleFactor: 1.3,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: style),
                  ),
                  const Icon(Icons.chevron_right_rounded, size: 20, color: Colors.white),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ==================================================================== progress

/// Position of one video as repaint-only notifiers: [fraction] (0..1,
/// interpolated every frame between the plugin's updates while playing) and
/// [second] (whole seconds, for labels). Feed both the playing
/// [VideoHairline] and the paused [VideoSeekBar] from one tracker.
class VideoProgressTracker {
  VideoProgressTracker({required TickerProvider vsync, this.fallbackDuration = Duration.zero}) {
    _ticker = vsync.createTicker(_onTick);
  }

  late final Ticker _ticker;

  /// Shown until the controller knows its duration.
  Duration fallbackDuration;

  final fraction = ValueNotifier<double>(0);
  final second = ValueNotifier<int>(0);

  VideoPlayerController? _c;
  double? _preview;
  double? _hold;
  Duration _basePos = Duration.zero;
  Duration _baseAt = Duration.zero;
  Duration _now = Duration.zero;

  VideoPlayerController? get controller => _c;

  Duration get duration {
    final c = _c;
    if (c != null && c.value.duration > Duration.zero) return c.value.duration;
    return fallbackDuration;
  }

  /// Follows [c] (null = none: [preview] or 0).
  void bind(VideoPlayerController? c, {double? preview}) {
    _preview = preview;
    if (!identical(c, _c)) {
      _c?.removeListener(_onValue);
      _c = c;
      c?.addListener(_onValue);
    }
    _onValue();
  }

  /// Dragging: show [f] and ignore playback until [release].
  void hold(double f) {
    _hold = f;
    fraction.value = f;
    second.value = (duration * f).inSeconds;
  }

  /// Drag done (seeked to [at]): shows [at] at once (paused, nothing else
  /// would replace the held finger position).
  void release({double? at}) {
    _hold = null;
    if (at != null) {
      _basePos = duration * at;
      _baseAt = _now;
      _update(_basePos);
    }
  }

  void _onValue() {
    final c = _c;
    if (c == null) {
      final p = _preview;
      fraction.value = p ?? 0;
      second.value = p == null ? 0 : (duration * p).inSeconds;
      _syncTicker();
      return;
    }
    final v = c.value;
    _basePos = v.position;
    _baseAt = _now;
    _syncTicker();
    _update(v.position);
  }

  void _syncTicker() {
    final run = _c?.value.isPlaying ?? false;
    if (run && !_ticker.isActive) {
      _ticker.start();
      _now = Duration.zero;
      _baseAt = Duration.zero;
    } else if (!run && _ticker.isActive) {
      _ticker.stop();
    }
  }

  void _onTick(Duration elapsed) {
    _now = elapsed;
    final c = _c;
    if (c == null) return;
    final v = c.value;
    final est = _basePos + (elapsed - _baseAt) * v.playbackSpeed;
    _update(est > v.duration ? v.duration : est);
  }

  void _update(Duration pos) {
    if (_hold != null) return;
    final d = duration;
    fraction.value = d.inMilliseconds == 0 ? 0 : (pos.inMilliseconds / d.inMilliseconds).clamp(0.0, 1.0);
    second.value = pos.inSeconds;
  }

  void dispose() {
    _c?.removeListener(_onValue);
    _ticker.dispose();
    fraction.dispose();
    second.dispose();
  }
}

// ==================================================================== scrub

/// Seconds-and-total label of a scrub ("0:42 / 1:24"), tabular digits.
TextStyle _scrubTimeStyle() => KText.caption.copyWith(
  fontSize: 12,
  height: 16 / 12,
  color: Colors.white,
  fontWeight: FontWeight.w600,
  fontFeatures: const [FontFeature.tabularFigures()],
  shadows: videoIconShadows,
);

/// Thumb while dragging (both bars).
const _scrubThumb = 14.0;

/// Bar while dragging (both bars).
const _scrubThickness = 4.0;

/// The drag logic shared by [VideoScrubLine] (playing) and [VideoSeekBar]
/// (paused): a light haptic at the start and the end; while dragging the
/// tracker holds the finger's position and [VideoScrubLine.onPreview]
/// seeks live at most every [_previewEvery] (the latest position wins); on
/// release one precise [onSeek]. [onScrubEnd] always follows
/// [onScrubStart], even when the bar goes away mid-drag.
mixin _Scrubbing<T extends StatefulWidget> on State<T> {
  VideoProgressTracker get scrubProgress;
  Future<void> Function(double fraction) get scrubSeek;
  Future<void> Function(double fraction)? get scrubPreview;
  VoidCallback? get scrubStarted;
  VoidCallback? get scrubEnded;

  static const _previewEvery = Duration(milliseconds: 200);

  bool dragging = false;
  Timer? _cooldown;
  double? _want;

  double fractionAt(double dx, double left, double width) => width <= 0 ? 0 : ((dx - left) / width).clamp(0.0, 1.0);

  /// [tap]: the start of a tap ([tapTo]), which seeks once on its commit:
  /// no preview seek and no start haptic (one buzz per tap).
  void dragTo(double f, {bool tap = false}) {
    if (!dragging) {
      if (!tap) KHaptics.light();
      setState(() => dragging = true);
      scrubStarted?.call();
    }
    scrubProgress.hold(f);
    if (!tap && scrubPreview != null) {
      _want = f;
      if (_cooldown == null) _preview();
    }
  }

  void _preview() {
    final f = _want;
    _want = null;
    if (f == null || !dragging || !mounted) {
      _cooldown = null;
      return;
    }
    unawaited(scrubPreview!(f).catchError((Object _) {}));
    _cooldown = Timer(_previewEvery, _preview);
  }

  void _stopPreview() {
    _cooldown?.cancel();
    _cooldown = null;
    _want = null;
  }

  Future<void> commit() async {
    if (!dragging) return;
    _stopPreview();
    final f = scrubProgress.fraction.value;
    KHaptics.light();
    final end = scrubEnded;
    try {
      await scrubSeek(f);
    } finally {
      // Where the seek lands (never the last 0.5 s, [videoScrubTarget]), not
      // the raw finger: a scrub to the end shows 1:23.5, not 1:24.
      final d = scrubProgress.duration;
      final landed = d > Duration.zero ? videoScrubTarget(d, f).inMicroseconds / d.inMicroseconds : f;
      scrubProgress.release(at: landed);
      if (mounted) setState(() => dragging = false);
      dragging = false;
      end?.call();
    }
  }

  /// A tap on the bar: seek there.
  void tapTo(double f) {
    dragTo(f, tap: true);
    unawaited(commit());
  }

  @override
  void dispose() {
    _stopPreview();
    if (dragging) {
      // Gone mid-drag: the page still gets its end (outside the tree lock).
      dragging = false;
      scrubProgress.release();
      final end = scrubEnded;
      if (end != null) scheduleMicrotask(end);
    }
    super.dispose();
  }
}

/// Track, thumb and time bubble of a scrub bar, [height] tall, the track
/// through its middle between [left] and [right]. Idle: [idleThickness]
/// and an [idleThumb] (0 = none); dragging: 4 dp with a 14 dp thumb and
/// "0:42 / 1:24" in a bubble above the thumb. Reduce motion: no growing.
class _ScrubTrack extends StatelessWidget {
  const _ScrubTrack({
    required this.progress,
    required this.dragging,
    required this.loading,
    required this.height,
    required this.idleThickness,
    required this.idleThumb,
    this.line = false,
    this.left = 0,
    this.right = 0,
  });

  final VideoProgressTracker progress;
  final bool dragging;
  final bool loading;
  final double height;
  final double idleThickness;
  final double idleThumb;

  /// The playing line's look ([VideoHairline]: white on white 20 %).
  final bool line;
  final double left;
  final double right;

  @override
  Widget build(BuildContext context) {
    final still = context.reduceMotion;
    final grow = still ? Duration.zero : KMotion.fast;
    final thickness = dragging ? _scrubThickness : idleThickness;
    final thumb = dragging ? _scrubThumb : idleThumb;
    return LayoutBuilder(
      builder: (context, box) {
        final w = box.maxWidth;
        final trackW = math.max(0.0, w - left - right);
        return SizedBox(
          height: height,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned(
                left: left,
                right: right,
                top: 0,
                bottom: 0,
                child: Center(
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(end: thickness),
                    duration: grow,
                    builder: (context, t, _) => line
                        ? VideoHairline(fraction: progress.fraction, loading: loading && !dragging, height: t)
                        : EmberProgress(
                            listenable: progress.fraction,
                            height: t,
                            radius: t / 2,
                            head: false,
                            onVideo: true,
                            buffering: loading && !dragging,
                          ),
                  ),
                ),
              ),
              // The thumb (none on the idle line: it grows in from 0).
              ValueListenableBuilder<double>(
                valueListenable: progress.fraction,
                builder: (context, f, _) => Positioned(
                  left: left + trackW * f - _scrubThumb / 2,
                  top: height / 2 - _scrubThumb / 2,
                  child: SizedBox.square(
                    dimension: _scrubThumb,
                    child: Center(
                      child: AnimatedContainer(
                        key: const ValueKey('scrub-thumb'),
                        duration: grow,
                        width: thumb,
                        height: thumb,
                        decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
                      ),
                    ),
                  ),
                ),
              ),
              if (dragging)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: height / 2 + _scrubThumb / 2 + 6,
                  child: _ScrubBubble(progress: progress, x: left, width: trackW),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// "0:42 / 1:24" on a dark pill, centred over the thumb, kept inside the
/// bar's width.
class _ScrubBubble extends StatelessWidget {
  const _ScrubBubble({required this.progress, required this.x, required this.width});
  final VideoProgressTracker progress;

  /// Track start and width inside the bubble's box.
  final double x;
  final double width;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final style = _scrubTimeStyle().copyWith(shadows: const []);
    return IgnorePointer(
      child: MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.3,
        child: ValueListenableBuilder<int>(
          valueListenable: progress.second,
          builder: (context, sec, _) {
            final label = s.positionOf(formatDuration(Duration(seconds: sec)), formatDuration(progress.duration));
            return CustomSingleChildLayout(
              delegate: _BubbleLayout(x + width * progress.fraction.value),
              child: Container(
                key: const ValueKey('scrub-bubble'),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: const Color(0xE6171513),
                  borderRadius: BorderRadius.circular(KRadius.full),
                ),
                child: Text(label, maxLines: 1, style: style),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Lays the bubble out at its own size, centred on [x], inside the box.
class _BubbleLayout extends SingleChildLayoutDelegate {
  const _BubbleLayout(this.x);
  final double x;

  @override
  Size getSize(BoxConstraints constraints) => Size(constraints.maxWidth, 28);

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) => constraints.loosen();

  @override
  Offset getPositionForChild(Size size, Size child) =>
      Offset((x - child.width / 2).clamp(0.0, math.max(0.0, size.width - child.width)), size.height - child.height);

  @override
  bool shouldRelayout(_BubbleLayout old) => old.x != x;
}

/// Playing-state progress you can scrub, like Reels and Shorts: the 2 dp
/// [VideoHairline] through the middle of a transparent
/// [videoScrubStripHeight] strip (place its bottom at [videoScrubBottom]:
/// clear of the system gesture area). A horizontal drag scrubs (vertical
/// swipes still turn the page), a tap seeks there. Dragging: the line grows
/// to 4 dp with a 14 dp thumb and "0:42 / 1:24" above it; the controls stay
/// hidden (the page pauses the video in [onScrubStart], previews in
/// [onPreview], seeks in [onSeek] and plays again in [onScrubEnd]). Not in
/// the semantics tree: screen readers keep the controls and their slider
/// ([VideoSeekBar]). Disabled (loading): touches reach the video.
class VideoScrubLine extends StatefulWidget {
  const VideoScrubLine({
    super.key,
    required this.progress,
    required this.onSeek,
    this.onPreview,
    this.onScrubStart,
    this.onScrubEnd,
    this.enabled = true,
    this.loading = false,
    this.left = 0,
    this.right = 0,
  });

  final VideoProgressTracker progress;
  final Future<void> Function(double fraction) onSeek;

  /// Live seek while dragging (at most every 200 ms; the page decides if it
  /// is cheap, see [videoCanPreview]).
  final Future<void> Function(double fraction)? onPreview;
  final VoidCallback? onScrubStart;
  final VoidCallback? onScrubEnd;
  final bool enabled;
  final bool loading;

  /// Where the line starts and ends inside the strip (the strip itself
  /// takes touches edge to edge).
  final double left;
  final double right;

  @override
  State<VideoScrubLine> createState() => _VideoScrubLineState();
}

class _VideoScrubLineState extends State<VideoScrubLine> with _Scrubbing<VideoScrubLine> {
  @override
  VideoProgressTracker get scrubProgress => widget.progress;
  @override
  Future<void> Function(double) get scrubSeek => widget.onSeek;
  @override
  Future<void> Function(double)? get scrubPreview => widget.onPreview;
  @override
  VoidCallback? get scrubStarted => widget.onScrubStart;
  @override
  VoidCallback? get scrubEnded => widget.onScrubEnd;

  @override
  Widget build(BuildContext context) {
    // A drag under way keeps its recognizer even if the bar turns disabled
    // (it always ends with a seek and [VideoScrubLine.onScrubEnd]).
    final enabled = widget.enabled || dragging;
    return ExcludeSemantics(
      child: IgnorePointer(
        ignoring: !enabled,
        child: LayoutBuilder(
          builder: (context, box) {
            final w = box.maxWidth;
            final trackW = w - widget.left - widget.right;
            double at(Offset p) => fractionAt(p.dx, widget.left, trackW);
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              excludeFromSemantics: true,
              onHorizontalDragStart: enabled ? (d) => dragTo(at(d.localPosition)) : null,
              onHorizontalDragUpdate: enabled ? (d) => dragTo(at(d.localPosition)) : null,
              onHorizontalDragEnd: enabled ? (_) => unawaited(commit()) : null,
              onHorizontalDragCancel: enabled ? () => unawaited(commit()) : null,
              onTapUp: enabled ? (d) => tapTo(at(d.localPosition)) : null,
              child: _ScrubTrack(
                progress: widget.progress,
                dragging: dragging,
                loading: widget.loading,
                height: videoScrubStripHeight,
                idleThickness: 2,
                idleThumb: 0,
                line: true,
                left: widget.left,
                right: widget.right,
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Paused seek bar: a 4 dp bar with a 12 dp handle, current time at the
/// left end, total at the right (12 sp, tabular). Its tap area is 48 dp
/// tall. Drags and taps work like [VideoScrubLine] (14 dp thumb, the time
/// bubble, haptics, [onPreview]). Screen readers get a slider ("1:02 of
/// 1:34") that moves 5 s per step.
class VideoSeekBar extends StatefulWidget {
  const VideoSeekBar({
    super.key,
    required this.progress,
    required this.onSeek,
    this.onPreview,
    this.enabled = true,
    this.loading = false,
    this.onScrubStart,
    this.onScrubEnd,
  });

  final VideoProgressTracker progress;
  final Future<void> Function(double fraction) onSeek;
  final Future<void> Function(double fraction)? onPreview;
  final bool enabled;
  final bool loading;
  final VoidCallback? onScrubStart;
  final VoidCallback? onScrubEnd;

  /// Screen-reader step.
  static const step = Duration(seconds: 5);

  @override
  State<VideoSeekBar> createState() => _VideoSeekBarState();
}

class _VideoSeekBarState extends State<VideoSeekBar> with _Scrubbing<VideoSeekBar> {
  VideoProgressTracker get _p => widget.progress;

  @override
  VideoProgressTracker get scrubProgress => widget.progress;
  @override
  Future<void> Function(double) get scrubSeek => widget.onSeek;
  @override
  Future<void> Function(double)? get scrubPreview => widget.onPreview;
  @override
  VoidCallback? get scrubStarted => widget.onScrubStart;
  @override
  VoidCallback? get scrubEnded => widget.onScrubEnd;

  Future<void> _stepBy(Duration by) async {
    final d = _p.duration;
    if (d <= Duration.zero) return;
    final now = d * _p.fraction.value;
    final f = ((now + by).inMilliseconds / d.inMilliseconds).clamp(0.0, 1.0);
    _p.hold(f);
    await widget.onSeek(f);
    if (mounted) _p.release(at: f);
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final enabled = widget.enabled;
    // A drag under way keeps its recognizer even if the bar turns disabled.
    final live = enabled || dragging;
    final timeStyle = _scrubTimeStyle();
    final bar = LayoutBuilder(
      builder: (context, box) {
        final w = box.maxWidth;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onHorizontalDragStart: live ? (d) => dragTo(fractionAt(d.localPosition.dx, 0, w)) : null,
          onHorizontalDragUpdate: live ? (d) => dragTo(fractionAt(d.localPosition.dx, 0, w)) : null,
          onHorizontalDragEnd: live ? (_) => unawaited(commit()) : null,
          onHorizontalDragCancel: live ? () => unawaited(commit()) : null,
          onTapUp: live ? (d) => tapTo(fractionAt(d.localPosition.dx, 0, w)) : null,
          child: _ScrubTrack(
            progress: _p,
            dragging: dragging,
            loading: widget.loading,
            height: KSize.tapTarget,
            idleThickness: 4,
            idleThumb: 12,
          ),
        );
      },
    );
    final row = MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: Row(
        children: [
          ValueListenableBuilder<int>(
            valueListenable: _p.second,
            builder: (context, sec, _) => Text(formatDuration(Duration(seconds: sec)), style: timeStyle),
          ),
          const SizedBox(width: 12),
          Expanded(child: bar),
          const SizedBox(width: 12),
          Text(formatDuration(_p.duration), style: timeStyle),
        ],
      ),
    );
    return ValueListenableBuilder<int>(
      valueListenable: _p.second,
      child: ExcludeSemantics(child: row),
      builder: (context, sec, child) {
        final d = _p.duration;
        String at(Duration p) =>
            s.timeOf(formatDuration(p < Duration.zero ? Duration.zero : (p > d ? d : p)), formatDuration(d));
        final pos = Duration(seconds: sec);
        return Semantics(
          slider: true,
          enabled: enabled,
          label: s.playbackPosition,
          value: at(pos),
          increasedValue: at(pos + VideoSeekBar.step),
          decreasedValue: at(pos - VideoSeekBar.step),
          onIncrease: enabled ? () => unawaited(_stepBy(VideoSeekBar.step)) : null,
          onDecrease: enabled ? () => unawaited(_stepBy(-VideoSeekBar.step)) : null,
          child: child,
        );
      },
    );
  }
}

// ==================================================================== sheet

/// The "⋯" sheet: Playback speed, Clean view and Report a problem (the
/// latter only when [onReport] is set). Returns when closed.
Future<void> showVideoOptionsSheet(
  BuildContext context, {
  required double speed,
  required ValueChanged<double> onSpeed,
  required bool cleanView,
  required ValueChanged<bool> onCleanView,
  VoidCallback? onReport,
}) {
  return showKSheet<void>(
    context,
    dark: true,
    builder: (ctx) => _VideoOptions(
      speed: speed,
      onSpeed: onSpeed,
      cleanView: cleanView,
      onCleanView: onCleanView,
      onReport: onReport,
    ),
  );
}

class _VideoOptions extends StatefulWidget {
  const _VideoOptions({
    required this.speed,
    required this.onSpeed,
    required this.cleanView,
    required this.onCleanView,
    required this.onReport,
  });

  final double speed;
  final ValueChanged<double> onSpeed;
  final bool cleanView;
  final ValueChanged<bool> onCleanView;
  final VoidCallback? onReport;

  @override
  State<_VideoOptions> createState() => _VideoOptionsState();
}

class _VideoOptionsState extends State<_VideoOptions> {
  late double _speed = widget.speed;
  late bool _clean = widget.cleanView;

  void _setClean(bool on) {
    setState(() => _clean = on);
    widget.onCleanView(on);
  }

  static String _speedLabel(double x) => '${x == x.roundToDouble() ? x.toStringAsFixed(0) : x.toString()}×';

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final heading = KText.heading.copyWith(color: Colors.white);
    final label = KText.bodyStrong.copyWith(color: Colors.white);
    final note = KText.caption.copyWith(color: const Color(0xB3FFFFFF));
    const speeds = PlayerSession.speeds;
    final index = math.max(0, speeds.indexOf(_speed));
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(KSpace.gutter, KSpace.s2, KSpace.gutter, KSpace.s4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(s.moreOptions, style: KText.forText(heading, s.moreOptions)),
          const SizedBox(height: KSpace.s4),
          Text(s.playbackSpeed, style: KText.forText(label, s.playbackSpeed)),
          const SizedBox(height: KSpace.s2),
          KSegmented(
            labels: [for (final x in speeds) _speedLabel(x)],
            index: index,
            onDark: true,
            onChanged: (i) {
              setState(() => _speed = speeds[i]);
              widget.onSpeed(speeds[i]);
            },
          ),
          const SizedBox(height: KSpace.s4),
          Pressable(
            onTap: () => _setClean(!_clean),
            scale: KMotion.cardPressScale,
            button: false,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: KSize.tapTarget),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(s.cleanView, style: KText.forText(label, s.cleanView)),
                        Text(s.cleanViewNote, style: KText.forText(note, s.cleanViewNote)),
                      ],
                    ),
                  ),
                  const SizedBox(width: KSpace.s3),
                  KToggle(value: _clean, onChanged: _setClean, semanticLabel: s.cleanView),
                ],
              ),
            ),
          ),
          if (widget.onReport != null) ...[
            const SizedBox(height: KSpace.s3),
            Pressable(
              onTap: widget.onReport,
              scale: KMotion.cardPressScale,
              semanticLabel: s.reportProblem,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: KSize.tapTarget),
                child: Row(
                  children: [
                    const Icon(Icons.flag_outlined, size: 22, color: Colors.white),
                    const SizedBox(width: KSpace.s3),
                    Expanded(child: Text(s.reportProblem, style: KText.forText(label, s.reportProblem))),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
