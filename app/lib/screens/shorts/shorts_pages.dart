part of 'shorts_screen.dart';

/// The share disc uses WhatsApp green. Rail buttons, circles and scrims are
/// shared with the Player (`video_chrome.dart`).
const _pauseBg = Color(0x66000000);
const _shareGreen = KAccent.shareGreen;

// ---------------------------------------------------------------- clip page

/// One Stories reel = a story's Part 1: video (poster until ready),
/// double-tap like, tap to pause, right rail, series line, title, summary,
/// "Continue story" CTA. Playing it counts as watching Part 1 (progress,
/// completion, view), as in the episode player; at the end it loops.
class _ClipPage extends StatefulWidget {
  const _ClipPage({super.key, required this.episode, required this.active, this.warm = false, this.onHealthy});

  final Episode episode;

  /// Current page and the screen is visible: play.
  final bool active;

  /// The pool is loading this reel ahead: show its first frame when ready.
  /// Pages that are neither active nor warm never create a player.
  final bool warm;

  /// Called once per visit when the reel plays well (first frame + ~2 s):
  /// the screen then loads the next reel.
  final VoidCallback? onHealthy;

  @override
  State<_ClipPage> createState() => _ClipPageState();
}

class _ClipPageState extends State<_ClipPage> with TickerProviderStateMixin {
  late final VideoPool _pool = context.read<VideoPool>();
  late final UserPrefs _prefs;
  VideoPlayerController? _controller;
  bool _failed = false;
  bool _userPaused = false;
  int _token = 0;
  int _autoRetries = 0;
  bool _healthy = false;

  /// The video was ready when the page appeared: no fade from the poster.
  bool _instant = false;

  /// Global position of the last double-tap (the hearts burst there).
  Offset? _doubleTapAt;

  /// Double-tap love: pops the rail heart even when already liked.
  int _likePop = 0;

  /// "Continue story" rises in 1.2 s after the reel first plays on this
  /// page (once per page).
  late final AnimationController _cta = AnimationController(vsync: this, duration: const Duration(milliseconds: 1520));
  late final Animation<double> _ctaIn = CurvedAnimation(parent: _cta, curve: const Interval(1200 / 1520, 1));

  /// At 60 % of the clip, one ember sweep around the CTA (600 ms), then gone.
  late final AnimationController _sweep = AnimationController(vsync: this, duration: const Duration(milliseconds: 600));
  bool _swept = false;

  /// Position of the last frame played here (saved when the page leaves).
  Duration _lastPos = Duration.zero;

  /// Past the 1-second mark since the last start (an end seen while a
  /// resume seek is still landing is not the end).
  bool _armed = false;

  /// Restarting from the end (seek to 0, then play).
  bool _looping = false;

  /// Marked completed during this page's life (the loop that follows does
  /// not save progress again).
  bool _completed = false;

  /// ≥5 s watched: counted as a view (Analytics + bump_view) and from then
  /// on the position is saved, so a reel only swiped past never lands in
  /// Continue Watching.
  bool _viewed = false;

  Episode get ep => widget.episode;

  /// Pool key: the episode id, shared with the episode player.
  String get _key => ep.id;

  @override
  void initState() {
    super.initState();
    _prefs = context.read<UserPrefs>();
    // Preloaded: take it now (no async gap, no poster flash).
    final pre = _pool.peek(_key);
    if (pre != null && pre.value.isInitialized && !pre.value.hasError) {
      _attach(pre);
      _instant = true;
    }
    if (widget.active) {
      _apply();
    } else if (widget.warm) {
      unawaited(_attachWhenReady());
    }
    _sweep.addStatusListener((st) {
      if (st == AnimationStatus.completed && mounted) _sweep.value = 0;
    });
    // Design QA (still posters): the CTA rises as if the clip had started.
    if (widget.active && QaScreens.posterOnly) _startCta();
  }

  void _startCta() {
    if (_cta.value > 0 || _cta.isAnimating) return;
    unawaited(_cta.forward());
  }

  @override
  void didUpdateWidget(covariant _ClipPage old) {
    super.didUpdateWidget(old);
    if (old.episode.id != widget.episode.id) {
      // Never leave the old reel playing unseen.
      final c = _controller;
      if (c != null && identical(_pool.peek(old.episode.id), c) && c.value.isPlaying) {
        unawaited(c.pause());
      }
      if (old.active) _saveOnLeave(old.episode.id);
      _detach();
      _resetWatch();
      _failed = false;
      _userPaused = false;
      _instant = false;
      _healthy = false;
      _swept = false;
      _cta.value = 0;
      if (widget.active) unawaited(_load());
      return;
    }
    if (widget.warm && !old.warm && _controller == null) unawaited(_attachWhenReady());
    if (old.active != widget.active) {
      if (!widget.active) {
        _userPaused = false;
        _saveOnLeave(ep.id);
      }
      if (widget.active) {
        _healthy = false;
        _armed = false;
      }
      if (widget.active && QaScreens.posterOnly) _startCta();
      _apply();
    }
  }

  @override
  void dispose() {
    if (widget.active) _saveOnLeave(ep.id);
    _guard?.cancel();
    _detach();
    PlaybackWakelock.set(this, false);
    _cta.dispose();
    _sweep.dispose();
    super.dispose();
  }

  void _attach(VideoPlayerController c) {
    if (identical(c, _controller)) return;
    _controller?.removeListener(_onValue);
    _controller = c..addListener(_onValue);
  }

  void _detach() {
    _controller?.removeListener(_onValue);
    _controller = null;
  }

  /// While this reel plays, re-check once a second that its controller is
  /// still the pool's live one. The episode player shares the same pool slot
  /// ("Continue story" keeps Part 1 as its previous page) and releases it when
  /// it closes, which sends this page no update: reload instead of freezing.
  Timer? _guard;

  void _armGuard(bool on) {
    if (!on) {
      _guard?.cancel();
      _guard = null;
      return;
    }
    _guard ??= Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && widget.active && _controller != null && !_valid) {
        setState(_detach);
        unawaited(_load());
      }
    });
  }

  /// Another reel in this page: its own watch state.
  void _resetWatch() {
    _lastPos = Duration.zero;
    _armed = false;
    _looping = false;
    _completed = false;
    _viewed = false;
  }

  /// Leaving a reel watched ≥5 s: keep where the viewer was (Continue
  /// Watching resumes there). Outside the build phase: UserPrefs notifies.
  void _saveOnLeave(String id) {
    final pos = _lastPos;
    if (!_viewed || _completed || pos <= Duration.zero) return;
    final prefs = _prefs;
    scheduleMicrotask(() => prefs.saveProgress(id, pos));
  }

  /// The controller is still the pool's live one (it may have been evicted
  /// while another screen played).
  bool get _valid {
    final c = _controller;
    if (c == null || !mounted) return false;
    return identical(_pool.peek(_key), c) && c.value.isInitialized;
  }

  /// Warm neighbour: show the first frame once the preload is ready.
  Future<void> _attachWhenReady() async {
    final token = _token;
    final c = await _pool.whenReady(_key);
    if (!mounted || c == null || token != _token || _controller != null) return;
    setState(() => _attach(c));
    _apply();
  }

  Future<void> _load() async {
    if (QaScreens.posterOnly) return;
    final token = ++_token;
    try {
      // Same path as the episode player: offline copy or `video-token`
      // kind 'episode', from the saved position.
      final c = await _pool.episode(ep, startAt: _prefs.positionOf(ep.id));
      if (!mounted || token != _token) return;
      setState(() {
        _attach(c);
        _failed = false;
      });
      _apply();
    } on VideoReleased {
      // Released while loading (fast swipes / tab switch): ask again if
      // this clip is still the one on screen.
      if (mounted && token == _token && widget.active) {
        _controller = null;
        unawaited(_load());
      }
    } catch (_) {
      if (mounted && token == _token) setState(() => _failed = true);
    }
  }

  /// Errors after the start (network drop, expired token, codec lost):
  /// drop the player and retry once on its own; then show Retry.
  void _onValue() {
    final c = _controller;
    if (c == null || !mounted) return;
    final v = c.value;
    // Hidden (e.g. the episode player on top plays this same pooled
    // controller): that screen owns its errors and progress.
    if (!widget.active) {
      if (v.hasError) setState(_detach);
      return;
    }
    if (v.hasError) {
      _detach();
      PlaybackWakelock.set(this, false);
      if (identical(_pool.peek(_key), c)) _pool.release(_key);
      if (widget.active && _autoRetries++ < 1) {
        setState(() {});
        unawaited(_load());
      } else {
        setState(() => _failed = true);
        // The story is still one tap away.
        _cta.value = 1;
      }
      return;
    }
    if (v.isPlaying) _startCta();
    _track(c, v);
    // 60 %: one ember sweep around "Continue story".
    if (!_swept && v.duration > Duration.zero && v.position >= v.duration * 0.6) {
      _swept = true;
      if (!context.reduceMotion) unawaited(_sweep.forward(from: 0));
    }
    // Healthy = 2 s played and 10 s (or the rest) downloaded ahead, so the
    // next reel's preload does not starve this one on weak 4G.
    if (!_healthy &&
        v.isPlaying &&
        v.position >= const Duration(seconds: 2) &&
        VideoPool.hasBufferedAhead(v, const Duration(seconds: 10))) {
      _healthy = true;
      _autoRetries = 0;
      widget.onHealthy?.call();
    }
  }

  /// Counts the reel as watching Part 1, like the episode player: the view
  /// at 5 s, the position from then on, completion at the end; then the
  /// reel loops (an episode player does not loop on its own).
  void _track(VideoPlayerController c, VideoPlayerValue v) {
    if (!v.isInitialized || _looping) return;
    if (v.position > Duration.zero) _lastPos = v.position;
    if (v.isPlaying && !_viewed && v.position >= const Duration(seconds: 5)) {
      _viewed = true;
      Analytics.I.episodeStart(ep);
      Provider.of<UserSyncService?>(context, listen: false)?.reportView(ep.id);
    }
    if (v.isPlaying && _viewed && !_completed) _prefs.saveProgress(ep.id, v.position);
    if (!_armed) {
      if (v.duration > Duration.zero && v.position < v.duration - const Duration(seconds: 1)) _armed = true;
      return;
    }
    final atEnd =
        v.isCompleted ||
        (v.duration > Duration.zero && !v.isPlaying && v.position >= v.duration - const Duration(milliseconds: 250));
    if (!atEnd || _userPaused) return;
    _armed = false;
    _lastPos = Duration.zero;
    if (!_completed) {
      _completed = true;
      unawaited(_prefs.markCompleted(ep.id));
      Analytics.I.episodeComplete(ep);
    }
    _looping = true;
    // After "completed" the plugin pauses and seeks to the end itself;
    // queue behind that, then restart (unless paused or left meanwhile).
    unawaited(
      c
          .pause()
          .then((_) => c.seekTo(Duration.zero))
          .then((_) async {
            if (mounted && widget.active && !_userPaused && identical(_controller, c) && _valid) await c.play();
          })
          .catchError((Object _) {})
          .whenComplete(() => _looping = false),
    );
  }

  void _apply() {
    final c = _controller;
    if (!_valid || c == null) {
      PlaybackWakelock.set(this, false);
      if (widget.active && !_failed) {
        _detach();
        unawaited(_load());
      }
      return;
    }
    final play = widget.active && !_userPaused;
    PlaybackWakelock.set(this, play);
    _armGuard(widget.active);
    if (play) {
      // Left at its end (an earlier visit, or the episode player): start over.
      final v = c.value;
      if (!_looping && v.duration > Duration.zero && v.position >= v.duration - const Duration(milliseconds: 250)) {
        _armed = false;
        unawaited(c.seekTo(Duration.zero));
      }
      if (!v.isPlaying) unawaited(c.play());
    } else if (c.value.isPlaying) {
      unawaited(c.pause());
    }
  }

  void _togglePause() {
    if (!_valid) return;
    setState(() => _userPaused = !_userPaused);
    _apply();
  }

  void _retry() {
    _autoRetries = 0;
    setState(() => _failed = false);
    unawaited(_load());
  }

  /// Double-tap love: like, a burst of hearts at the finger, the rail heart
  /// pops.
  void _onDoubleTap(Size size) {
    KHaptics.light();
    unawaited(_prefs.like(ep.id));
    var at = _doubleTapAt;
    if (at == null) {
      final box = context.findRenderObject();
      at = box is RenderBox && box.hasSize ? box.localToGlobal(size.center(Offset.zero)) : Offset.zero;
    }
    KBurst.show(context, globalPosition: at, kind: BurstKind.hearts);
    setState(() => _likePop++);
  }

  // Rail: the episode's like, the series' My List, the episode's share
  // sheet (the same actions as the episode player's rail).
  Future<void> _toggleLike() => _prefs.toggleLike(ep.id);

  Future<void> _toggleSave(S s) async {
    final added = await _prefs.toggleMyList(ep.seriesId);
    if (!mounted) return;
    AppNav.toast(context, added ? s.addedToMyList : s.removedFromMyList);
  }

  void _share() => unawaited(AppNav.showShareSheet(context, ep.id));

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final catalog = context.watch<Catalog>();
    final series = catalog.seriesById(ep.seriesId);
    final total = series == null ? 0 : catalog.episodeCount(series);
    final next = AppNav.storyContinuation(catalog, context.watch<AccessController>(), ep.id);
    final liked = context.select<UserPrefs, bool>((p) => p.isLiked(ep.id));
    final saved = context.select<UserPrefs, bool>((p) => p.inMyList(ep.seriesId));
    final c = _valid ? _controller : null;
    final top = MediaQuery.paddingOf(context).top;
    final title = ep.titleFor(s.lang);
    final caption = ep.summaryFor(s.lang);
    final likes = s.compactCount(ep.likes + (liked ? 1 : 0));

    return LayoutBuilder(
      builder: (context, box) {
        final size = box.biggest;
        // Unless cover would crop only a sliver (16:9 phones), the whole
        // clip shows over a soft poster. Poster and video share the fit, so
        // nothing moves when the first frame replaces the poster.
        final whole = showWholeVideo(size);
        return Stack(
          fit: StackFit.expand,
          children: [
            if (whole) VideoBackdrop(source: ep.poster),
            // Poster until the first frame, then the looping video (never a
            // black frame).
            KImage(
              ep.poster,
              seed: ep.seriesId,
              placeholderColor: Colors.black,
              cacheWidth: storyPosterCacheWidth,
              fit: whole ? BoxFit.contain : BoxFit.cover,
            ),
            // FLAG_SECURE / capture blur / watermark while this reel is on screen.
            SecureVideoGuard(
              active: widget.active,
              watermark: c != null && _pool.watermarkOf(_key),
              userId: context.select<AuthService?, String?>((a) => a?.userId),
              child: c == null
                  ? const SizedBox.expand()
                  // Poster → first frame without a hard cut (instant when
                  // the clip was ready before the page appeared).
                  : _ClipFade(
                      key: ObjectKey(c),
                      instant: _instant,
                      child: RepaintBoundary(
                        child: _VideoCover(controller: c, whole: whole),
                      ),
                    ),
            ),

            // Tap = pause/play, double-tap = like (hearts at the finger).
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _togglePause,
              onDoubleTapDown: (d) => _doubleTapAt = d.globalPosition,
              onDoubleTap: () => _onDoubleTap(size),
            ),
            IgnorePointer(
              child: AnimatedOpacity(
                opacity: _userPaused && c != null ? 1 : 0,
                duration: const Duration(milliseconds: 150),
                child: Center(
                  child: Container(
                    width: 72,
                    height: 72,
                    decoration: const BoxDecoration(color: _pauseBg, shape: BoxShape.circle),
                    child: const Icon(Icons.play_arrow_rounded, size: 42, color: Colors.white),
                  ),
                ),
              ),
            ),

            // Soft bottom scrim behind the text block and CTA (same ramp as the Player).
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: videoBottomScrimHeight(size.height) - 40,
              child: const IgnorePointer(
                child: DecoratedBox(decoration: BoxDecoration(gradient: videoBottomScrim)),
              ),
            ),

            if (_failed)
              Align(
                alignment: const Alignment(0, -0.25),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 32),
                      child: Text(
                        s.videoError,
                        textAlign: TextAlign.center,
                        style: KText.forText(KText.bodyStrong.copyWith(color: Colors.white), s.videoError),
                      ),
                    ),
                    const SizedBox(height: KSpace.s3),
                    _GlassPill(label: s.retry, onTap: _retry),
                  ],
                ),
              ),

            // Right rail (same as the Player's): below the header's search
            // button, above the captions, whatever the phone height and text
            // size.
            Positioned(
              right: 0,
              top: top + 56,
              bottom: 178,
              child: VideoRail(
                children: [
                  VideoRailButton(
                    label: likes,
                    semanticLabel: s.like,
                    onTap: () => unawaited(_toggleLike()),
                    labelWidget: OdometerText(
                      likes,
                      style: KText.rail.copyWith(color: Colors.white, shadows: railLabelShadows),
                    ),
                    child: RailPopIcon(
                      on: liked,
                      popTick: _likePop,
                      icon: liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                      color: liked ? KAccent.heartRed : Colors.white,
                    ),
                  ),
                  VideoRailButton(
                    label: saved ? s.saved : s.save,
                    onTap: () => unawaited(_toggleSave(s)),
                    child: RailPopIcon(on: saved, icon: saved ? Icons.bookmark_rounded : Icons.bookmark_border_rounded),
                  ),
                  VideoRailButton(
                    label: s.share,
                    background: _shareGreen,
                    onTap: _share,
                    child: const Icon(Icons.share_rounded, size: 24, color: Colors.white),
                  ),
                ],
              ),
            ),

            // Series line, title, caption.
            Positioned(
              left: KSpace.gutter,
              right: 88,
              bottom: 82,
              // Only the series line + title open the series; the caption
              // lets taps through to the video (tap to pause).
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Pressable(
                    onTap: series == null ? null : () => unawaited(AppNav.openSeries(context, ep.seriesId)),
                    scale: .98,
                    semanticLabel: series?.titleFor(s.lang),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: KSize.tapTarget),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          if (series != null) ...[
                            _SeriesLine(
                              series: series.titleFor(s.lang),
                              episode: s.episodeOf(ep.episodeNumber, total),
                            ),
                            const SizedBox(height: 4),
                          ],
                          Text(
                            title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: KText.forText(
                              KText.title.copyWith(color: Colors.white, shadows: railLabelShadows),
                              title,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (caption.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    IgnorePointer(
                      child: Text(
                        caption,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: KText.forText(
                          KText.body.copyWith(
                            fontSize: 14,
                            height: 20 / 14,
                            color: const Color(0xCCFFFFFF),
                            shadows: railLabelShadows,
                          ),
                          caption,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),

            // "Continue story · Part 2" → Part 2 in the episode player; only
            // Part 1 out → the series page. Rises in 1.2 s after the reel
            // first starts on this page.
            if (series != null)
              Positioned(
                left: KSpace.gutter,
                right: KSpace.gutter,
                bottom: 16,
                child: _CtaIn(
                  animation: _ctaIn,
                  child: CountdownBorder(
                    progress: _sweep,
                    radius: 26,
                    color: KAccent.emberOnVideo,
                    child: KButton(
                      label: next == null || KContentWidth.tight(context)
                          ? s.continueStory
                          : s.continueStoryPart(next.episodeNumber),
                      icon: Icons.play_arrow_rounded,
                      variant: KButtonVariant.video,
                      onTap: () => unawaited(AppNav.continueStory(context, ep.id)),
                    ),
                  ),
                ),
              ),

            // Playback progress (ember), flush with the tab bar.
            if (c != null) Positioned(left: 0, right: 0, bottom: 0, height: 3, child: _ProgressLine(controller: c)),
          ],
        );
      },
    );
  }
}

/// Decode width of a Stories reel poster (the page and the next-reel
/// precache share it).
const storyPosterCacheWidth = 720;

/// Poster → first frame fade (180 ms), a FadeTransition (no layer once
/// opaque). Instant when the clip was ready before the page appeared.
class _ClipFade extends StatefulWidget {
  const _ClipFade({super.key, required this.instant, required this.child});
  final bool instant;
  final Widget child;

  @override
  State<_ClipFade> createState() => _ClipFadeState();
}

class _ClipFadeState extends State<_ClipFade> with SingleTickerProviderStateMixin {
  late final AnimationController _a = AnimationController(
    vsync: this,
    duration: KMotion.videoFade,
    value: widget.instant ? 1 : 0,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (context.reduceMotion) {
      _a.value = 1;
    } else if (_a.value < 1 && !_a.isAnimating) {
      unawaited(_a.forward());
    }
  }

  @override
  void dispose() {
    _a.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(opacity: _a, child: widget.child);
}

/// The CTA's entrance: slides up 16 dp and fades in (overshoot). Taps pass
/// through until it is in.
class _CtaIn extends StatelessWidget {
  const _CtaIn({required this.animation, required this.child});
  final Animation<double> animation;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final curved = CurvedAnimation(parent: animation, curve: KMotion.overshoot);
    return AnimatedBuilder(
      animation: animation,
      builder: (context, child) => IgnorePointer(
        ignoring: animation.value < 1,
        child: Transform.translate(
          offset: Offset(0, 16 * (1 - curved.value)),
          child: FadeTransition(opacity: animation, child: child),
        ),
      ),
      child: child,
    );
  }
}

/// Shows the whole clip (contain) when [whole] ([showWholeVideo]);
/// otherwise fills the page like `object-fit: cover` (16:9 phones, where
/// that crops only a sliver).
class _VideoCover extends StatelessWidget {
  const _VideoCover({required this.controller, this.whole = false});
  final VideoPlayerController controller;
  final bool whole;

  @override
  Widget build(BuildContext context) {
    final v = controller.value.size;
    if (v.width <= 0 || v.height <= 0) return const SizedBox.expand();
    return FittedBox(
      fit: whole ? BoxFit.contain : BoxFit.cover,
      clipBehavior: Clip.hardEdge,
      child: SizedBox(width: v.width, height: v.height, child: VideoPlayer(controller)),
    );
  }
}

/// 3 dp ember progress; rebuilds only itself on each video tick.
class _ProgressLine extends StatelessWidget {
  const _ProgressLine({required this.controller});
  final VideoPlayerController controller;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: RepaintBoundary(
        child: ValueListenableBuilder<VideoPlayerValue>(
          valueListenable: controller,
          builder: (context, v, _) {
            final total = v.duration.inMilliseconds;
            final f = total <= 0 ? 0.0 : (v.position.inMilliseconds / total).clamp(0.0, 1.0);
            return EmberProgress(value: f, height: 3, radius: 0, onVideo: true);
          },
        ),
      ),
    );
  }
}

/// Compact translucent pill (Retry on black screens); sizes to its label.
class _GlassPill extends StatelessWidget {
  const _GlassPill({required this.label, required this.onTap});
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      semanticLabel: label,
      child: AnimatedOpacity(
        duration: KMotion.base,
        opacity: onTap == null ? 0.45 : 1,
        child: Container(
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 24),
          decoration: BoxDecoration(color: const Color(0x29FFFFFF), borderRadius: BorderRadius.circular(KRadius.full)),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.refresh_rounded, size: 18, color: Colors.white),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: KText.bodyStrong.copyWith(color: Colors.white),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Keep the story name visible even when the episode number alone
/// would use the whole row. The separator belongs on a shared line only.
class _SeriesLine extends StatelessWidget {
  const _SeriesLine({required this.series, required this.episode});
  final String series;
  final String episode;

  @override
  Widget build(BuildContext context) {
    final style = KText.forText(
      KText.kickerSmall.copyWith(color: const Color(0xCCFFFFFF), shadows: railLabelShadows),
      '$series $episode',
    );
    final name = Text(
      series.toUpperCase(),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textWidthBasis: TextWidthBasis.longestLine,
      style: style,
    );
    final number = Text(episode.toUpperCase(), maxLines: 1, overflow: TextOverflow.ellipsis, style: style);
    if (series.isEmpty) return number;
    return LayoutBuilder(
      builder: (context, box) {
        final scale = MediaQuery.textScalerOf(context).scale(12) / 12;
        if (box.maxWidth < 264 * scale) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [name, const SizedBox(height: 2), number],
          );
        }
        return Row(
          children: [
            Flexible(child: name),
            Text(' · ', style: style),
            number,
          ],
        );
      },
    );
  }
}
