part of 'shorts_screen.dart';

/// The share disc uses WhatsApp green. Rail buttons, circles and scrims are
/// shared with the Player (`video_chrome.dart`).
const _pauseBg = Color(0x66000000);
const _shareGreen = KAccent.shareGreen;

// ---------------------------------------------------------------- clip page

/// One Shorts clip: video (poster until ready), double-tap like, tap to
/// pause, right rail, series line, title, caption, "Watch full story" CTA.
class _ClipPage extends StatefulWidget {
  const _ClipPage({super.key, required this.short, required this.active, this.warm = false, this.onHealthy});

  final Short short;

  /// Current page and the screen is visible: play.
  final bool active;

  /// The pool is loading this clip ahead: show its first frame when ready.
  /// Pages that are neither active nor warm never create a player.
  final bool warm;

  /// Called once per visit when the clip plays well (first frame + ~2 s):
  /// the screen then loads the next clip.
  final VoidCallback? onHealthy;

  @override
  State<_ClipPage> createState() => _ClipPageState();
}

class _ClipPageState extends State<_ClipPage> with TickerProviderStateMixin {
  late final VideoPool _pool = context.read<VideoPool>();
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

  /// "Watch full story" rises in 1.2 s after the clip first plays on this
  /// page (once per page).
  late final AnimationController _cta = AnimationController(vsync: this, duration: const Duration(milliseconds: 1520));
  late final Animation<double> _ctaIn = CurvedAnimation(parent: _cta, curve: const Interval(1200 / 1520, 1));

  /// At 60 % of the clip, one ember sweep around the CTA (600 ms), then gone.
  late final AnimationController _sweep = AnimationController(vsync: this, duration: const Duration(milliseconds: 600));
  bool _swept = false;

  String get _key => VideoPool.shortKey(widget.short.id);

  @override
  void initState() {
    super.initState();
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
    if (old.short.id != widget.short.id) {
      // Never leave the old clip playing unseen.
      final c = _controller;
      if (c != null && identical(_pool.peek(VideoPool.shortKey(old.short.id)), c) && c.value.isPlaying) {
        unawaited(c.pause());
      }
      _detach();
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
      if (!widget.active) _userPaused = false;
      if (widget.active) _healthy = false;
      if (widget.active && QaScreens.posterOnly) _startCta();
      _apply();
    }
  }

  @override
  void dispose() {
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
      final c = await _pool.short(widget.short);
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
    if (widget.active && v.isPlaying) _startCta();
    // 60 %: one ember sweep around "Watch full story".
    if (!_swept && widget.active && v.duration > Duration.zero && v.position >= v.duration * 0.6) {
      _swept = true;
      if (!context.reduceMotion) unawaited(_sweep.forward(from: 0));
    }
    // Healthy = 2 s played and 10 s (or the rest) downloaded ahead, so the
    // next clip's preload does not starve this one on weak 4G.
    if (!_healthy &&
        widget.active &&
        v.isPlaying &&
        v.position >= const Duration(seconds: 2) &&
        VideoPool.hasBufferedAhead(v, const Duration(seconds: 10))) {
      _healthy = true;
      _autoRetries = 0;
      widget.onHealthy?.call();
    }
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
    if (play) {
      if (!c.value.isPlaying) unawaited(c.play());
    } else {
      _pool.holdLoop(_key); // a loop restart under way must not play it again
      if (c.value.isPlaying) unawaited(c.pause());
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
    unawaited(context.read<UserPrefs>().like(widget.short.id));
    var at = _doubleTapAt;
    if (at == null) {
      final box = context.findRenderObject();
      at = box is RenderBox && box.hasSize ? box.localToGlobal(size.center(Offset.zero)) : Offset.zero;
    }
    KBurst.show(context, globalPosition: at, kind: BurstKind.hearts);
    setState(() => _likePop++);
  }

  Future<void> _toggleLike() => context.read<UserPrefs>().toggleLike(widget.short.id);

  Future<void> _toggleSave(S s) async {
    final added = await context.read<UserPrefs>().toggleMyList(widget.short.seriesId);
    if (!mounted) return;
    AppNav.toast(context, added ? s.addedToMyList : s.removedFromMyList);
  }

  void _share() {
    final catalog = context.read<Catalog>();
    final id = catalog.episodeById(widget.short.episodeId)?.id ?? catalog.firstEpisode(widget.short.seriesId)?.id;
    if (id == null) return;
    unawaited(AppNav.showShareSheet(context, id));
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final short = widget.short;
    final catalog = context.watch<Catalog>();
    final series = catalog.seriesById(short.seriesId);
    final linked = catalog.episodeById(short.episodeId);
    final total = series == null ? 0 : catalog.episodeCount(series);
    final liked = context.select<UserPrefs, bool>((p) => p.isLiked(short.id));
    final saved = context.select<UserPrefs, bool>((p) => p.inMyList(short.seriesId));
    final c = _valid ? _controller : null;
    final top = MediaQuery.paddingOf(context).top;
    final title = short.titleFor(s.lang);
    final caption = short.captionFor(s.lang);
    final likes = s.compactCount(short.likes + (liked ? 1 : 0));

    return LayoutBuilder(
      builder: (context, box) {
        final size = box.biggest;
        // Tablets / unfolded foldables: the whole clip over a soft poster.
        final whole = showWholeVideo(size);
        return Stack(
          fit: StackFit.expand,
          children: [
            if (whole) VideoBackdrop(source: short.poster),
            // Poster until the first frame, then the looping video (never a
            // black frame).
            KImage(
              short.poster,
              seed: short.seriesId,
              placeholderColor: Colors.black,
              cacheWidth: shortPosterCacheWidth,
              fit: whole ? BoxFit.contain : BoxFit.cover,
            ),
            // FLAG_SECURE / capture blur / watermark while this clip is on screen.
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
                    semanticLabel: likes,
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
                    onTap: series == null ? null : () => unawaited(AppNav.openSeries(context, short.seriesId)),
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
                              full: s.seriesEpisodeOf(series.titleFor(s.lang), linked?.episodeNumber ?? 1, total),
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

            // "Watch full story · N episodes" → series + player at ep 1.
            // Rises in 1.2 s after the clip first starts on this page.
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
                      label: s.watchFullStory(total),
                      icon: Icons.play_arrow_rounded,
                      variant: KButtonVariant.video,
                      onTap: () => unawaited(AppNav.openShortsFullStory(context, short.seriesId)),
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

/// Decode width of a Shorts poster (the page and the next-clip precache
/// share it).
const shortPosterCacheWidth = 720;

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

/// Fills the page with the video, cropped like `object-fit: cover`; on
/// tablets ([whole]) the whole clip shows (contain).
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

// ---------------------------------------------------------------- ad page

/// Native ad page (every Nth item, only when an ad has loaded).
class _AdPage extends StatelessWidget {
  const _AdPage({super.key, required this.ad});
  final NativeAd ad;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final top = MediaQuery.paddingOf(context).top;
    return ColoredBox(
      color: Colors.black,
      child: Padding(
        padding: EdgeInsets.fromLTRB(KSpace.gutter, top + 66 + KSpace.s4, KSpace.gutter, KSpace.s4),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              s.sponsored,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: KText.forText(KText.kickerSmall.copyWith(color: const Color(0xB3FFFFFF)), s.sponsored),
            ),
            const SizedBox(height: KSpace.s3),
            // Rounded frame around the ad, never a clip of the ad view itself:
            // a corner clip would cut off the AdChoices badge the SDK draws
            // in the ad's corner (same pattern as the ad break card). The
            // padding keeps the frame's arc clear of the ad view.
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 400),
                child: Container(
                  key: const ValueKey('shorts-ad-frame'),
                  padding: const EdgeInsets.all(KSpace.s2),
                  decoration: BoxDecoration(
                    color: Colors.black,
                    borderRadius: BorderRadius.circular(KRadius.md),
                    border: Border.all(color: const Color(0x1FFFFFFF)),
                  ),
                  child: SizedBox(height: 320, width: double.infinity, child: AdWidget(ad: ad)),
                ),
              ),
            ),
            const SizedBox(height: KSpace.s6),
            Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.keyboard_arrow_up_rounded, size: 28, color: Colors.white70),
                  Text(
                    s.swipeForMoreStories,
                    textAlign: TextAlign.center,
                    style: KText.caption.copyWith(color: Colors.white70),
                  ),
                ],
              ),
            ),
          ],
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

/// "RAMAYAN · EPISODE 1 OF 32" (a tracked kicker): a long series name is
/// ellipsised, the "· Episode n of N" part always stays visible.
class _SeriesLine extends StatelessWidget {
  const _SeriesLine({required this.series, required this.full});
  final String series;
  final String full;

  @override
  Widget build(BuildContext context) {
    final style = KText.forText(
      KText.kickerSmall.copyWith(color: const Color(0xCCFFFFFF), shadows: railLabelShadows),
      full,
    );
    if (!full.startsWith(series) || series.isEmpty) {
      return Text(full.toUpperCase(), maxLines: 1, overflow: TextOverflow.ellipsis, style: style);
    }
    return Row(
      children: [
        Flexible(
          // longestLine: an ellipsised name shrinks to its glyphs, so the
          // suffix sits right after the "…" (no gap).
          child: Text(
            series.toUpperCase(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textWidthBasis: TextWidthBasis.longestLine,
            style: style,
          ),
        ),
        Text(full.substring(series.length).toUpperCase(), maxLines: 1, style: style),
      ],
    );
  }
}
