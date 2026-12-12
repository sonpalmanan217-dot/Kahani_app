part of 'shorts_screen.dart';

/// Design colours that are not tokens: the share button uses WhatsApp green,
/// the CTA keeps the light-theme saffron with white text (exact design values
/// on every theme). Rail circles and scrims are shared with the Player
/// (`video_chrome.dart`).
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

class _ClipPageState extends State<_ClipPage> {
  late final VideoPool _pool = context.read<VideoPool>();
  VideoPlayerController? _controller;
  bool _failed = false;
  bool _userPaused = false;
  int _token = 0;
  int _autoRetries = 0;
  bool _healthy = false;

  /// The video was ready when the page appeared: no fade from the poster.
  bool _instant = false;
  final _bursts = <_Burst>[];
  int _burstId = 0;
  Offset? _doubleTapAt;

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
      if (widget.active) unawaited(_load());
      return;
    }
    if (widget.warm && !old.warm && _controller == null) unawaited(_attachWhenReady());
    if (old.active != widget.active) {
      if (!widget.active) _userPaused = false;
      if (widget.active) _healthy = false;
      _apply();
    }
  }

  @override
  void dispose() {
    _detach();
    PlaybackWakelock.set(this, false);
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
      }
      return;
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

  void _onDoubleTap(Size size) {
    HapticFeedback.lightImpact();
    unawaited(context.read<UserPrefs>().like(widget.short.id));
    final at = _doubleTapAt ?? size.center(Offset.zero);
    setState(() => _bursts.add(_Burst(_burstId++, at)));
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
    final reduce = context.reduceMotion;
    final top = MediaQuery.paddingOf(context).top;

    return LayoutBuilder(
      builder: (context, box) {
        final size = box.biggest;
        // Tablets / unfolded foldables: the whole clip over a blurred poster.
        final whole = showWholeVideo(size);
        return Stack(
          fit: StackFit.expand,
          children: [
            if (whole)
              VideoBackdrop(
                child: KImage(short.poster, seed: short.seriesId, placeholderColor: Colors.black, cacheWidth: 360),
              ),
            // Poster until the first frame, then the looping video.
            KImage(
              short.poster,
              seed: short.seriesId,
              placeholderColor: Colors.black,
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
                  : TweenAnimationBuilder<double>(
                      key: ObjectKey(c),
                      tween: Tween(begin: _instant || reduce ? 1 : 0, end: 1),
                      duration: KMotion.imageFade,
                      builder: (context, o, child) => o >= 1 ? child! : Opacity(opacity: o, child: child),
                      child: RepaintBoundary(
                        child: _VideoCover(controller: c, whole: whole),
                      ),
                    ),
            ),

            // Tap = pause/play, double-tap = like (heart pop at the finger).
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _togglePause,
              onDoubleTapDown: (d) => _doubleTapAt = d.localPosition,
              onDoubleTap: () => _onDoubleTap(size),
            ),
            IgnorePointer(
              child: AnimatedOpacity(
                opacity: _userPaused && c != null ? 1 : 0,
                duration: KMotion.base,
                child: Center(
                  child: Container(
                    width: 72,
                    height: 72,
                    decoration: const BoxDecoration(color: _pauseBg, shape: BoxShape.circle),
                    child: const Icon(Icons.play_arrow_rounded, size: 44, color: Colors.white),
                  ),
                ),
              ),
            ),

            // Soft bottom scrim behind the text block and CTA (same ramp as the Player).
            const Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: 320,
              child: IgnorePointer(
                child: DecoratedBox(decoration: BoxDecoration(gradient: videoBottomScrim)),
              ),
            ),

            for (final b in _bursts)
              _HeartBurst(
                key: ValueKey(b.id),
                at: b.at,
                reduce: reduce,
                onDone: () => setState(() => _bursts.removeWhere((x) => x.id == b.id)),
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
                        style: KText.bodyStrong.copyWith(color: Colors.white),
                      ),
                    ),
                    const SizedBox(height: KSpace.s3),
                    _GlassPill(label: s.retry, onTap: _retry),
                  ],
                ),
              ),

            // Right rail: below the header's search button, above the
            // captions, whatever the phone height and text size.
            Positioned(
              right: 0,
              top: top + 56,
              bottom: 178,
              child: VideoRail(
                children: [
                  _RailButton(
                    icon: liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                    iconColor: liked ? KAccent.heartRed : Colors.white,
                    label: s.compactCount(short.likes + (liked ? 1 : 0)),
                    semanticLabel: s.compactCount(short.likes + (liked ? 1 : 0)),
                    pop: liked,
                    onTap: () => unawaited(_toggleLike()),
                  ),
                  _RailButton(
                    icon: saved ? Icons.bookmark_rounded : Icons.bookmark_border_rounded,
                    label: saved ? s.saved : s.save,
                    semanticLabel: saved ? s.saved : s.save,
                    pop: saved,
                    onTap: () => unawaited(_toggleSave(s)),
                  ),
                  _RailButton(
                    icon: Icons.ios_share_rounded,
                    background: _shareGreen,
                    label: s.share,
                    semanticLabel: s.share,
                    onTap: _share,
                  ),
                ],
              ),
            ),

            // Series line, title, caption.
            Positioned(
              left: KSpace.gutter,
              right: 76,
              bottom: 78,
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
                            const SizedBox(height: 6),
                          ],
                          Text(
                            short.titleFor(s.lang),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: KText.title.copyWith(
                              color: Colors.white,
                              fontSize: 19,
                              height: 26 / 19,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (short.captionFor(s.lang).isNotEmpty) ...[
                    const SizedBox(height: 6),
                    IgnorePointer(
                      child: Text(
                        short.captionFor(s.lang),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: KText.caption.copyWith(
                          color: Colors.white.withValues(alpha: .9),
                          fontWeight: FontWeight.w400,
                          height: 19 / 13,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),

            // "Watch full story · N episodes" → series + player at ep 1.
            if (series != null)
              Positioned(
                left: KSpace.gutter,
                right: KSpace.gutter,
                bottom: 16,
                child: _FullStoryButton(
                  label: s.watchFullStory(total),
                  onTap: () => unawaited(AppNav.openShortsFullStory(context, short.seriesId)),
                ),
              ),

            // Playback progress (white on 25 % white), flush with the tab bar.
            if (c != null) Positioned(left: 0, right: 0, bottom: 0, height: 3, child: _ProgressLine(controller: c)),
          ],
        );
      },
    );
  }
}

class _Burst {
  _Burst(this.id, this.at);
  final int id;
  final Offset at;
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

/// 3 px progress bar; rebuilds only itself on each video tick.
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
            return ColoredBox(
              color: const Color(0x40FFFFFF),
              child: Align(
                alignment: Alignment.centerLeft,
                child: FractionallySizedBox(
                  widthFactor: f,
                  heightFactor: 1,
                  child: const ColoredBox(color: Colors.white),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// 48 px translucent circle + 12/600 label. Pops when [pop] turns on.
class _RailButton extends StatelessWidget {
  const _RailButton({
    required this.icon,
    required this.label,
    required this.semanticLabel,
    required this.onTap,
    this.iconColor = Colors.white,
    this.background,
    this.pop = false,
  });

  final IconData icon;
  final String label;
  final String semanticLabel;
  final VoidCallback onTap;
  final Color iconColor;

  /// Fill colour; null = the shared translucent rail circle.
  final Color? background;
  final bool pop;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      semanticLabel: semanticLabel,
      child: SizedBox(
        width: 72,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: background == null ? railCircle : BoxDecoration(color: background, shape: BoxShape.circle),
              alignment: Alignment.center,
              child: _Pop(
                on: pop,
                child: AnimatedSwitcher(
                  duration: KMotion.fast,
                  child: Icon(icon, key: ValueKey(icon), size: 24, color: iconColor),
                ),
              ),
            ),
            const SizedBox(height: 4),
            // The rail is 72 wide (circle centred 36 px from the edge, as in the
            // design) so Hindi labels like "48 हज़ार" fit.
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: KText.caption.copyWith(
                color: Colors.white,
                fontSize: 12,
                height: 16 / 12,
                fontWeight: FontWeight.w600,
                shadows: railLabelShadows,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Small scale pop (1 → 1.25 → 1, 300 ms) when [on] flips to true.
class _Pop extends StatefulWidget {
  const _Pop({required this.on, required this.child});
  final bool on;
  final Widget child;

  @override
  State<_Pop> createState() => _PopState();
}

class _PopState extends State<_Pop> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: KMotion.like);
  late final Animation<double> _scale = TweenSequence<double>([
    TweenSequenceItem(tween: Tween(begin: 1.0, end: 1.25).chain(CurveTween(curve: Curves.easeOut)), weight: 45),
    TweenSequenceItem(tween: Tween(begin: 1.25, end: 1.0).chain(CurveTween(curve: KMotion.overshoot)), weight: 55),
  ]).animate(_c);

  @override
  void didUpdateWidget(covariant _Pop old) {
    super.didUpdateWidget(old);
    if (widget.on && !old.on && !context.reduceMotion) unawaited(_c.forward(from: 0));
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ScaleTransition(scale: _scale, child: widget.child);
}

/// Double-tap heart: pops to 135 % with a ring burst in 300 ms, then fades.
/// Reduce motion → a plain fade in/out.
class _HeartBurst extends StatefulWidget {
  const _HeartBurst({super.key, required this.at, required this.reduce, required this.onDone});
  final Offset at;
  final bool reduce;
  final VoidCallback onDone;

  @override
  State<_HeartBurst> createState() => _HeartBurstState();
}

class _HeartBurstState extends State<_HeartBurst> with SingleTickerProviderStateMixin {
  static const _size = 96.0;
  // 300 ms pop + hold + fade = 750 ms; the pop is the first 40 %.
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 750));

  late final Animation<double> _scale = TweenSequence<double>([
    TweenSequenceItem(
      tween: Tween(begin: 0.4, end: KMotion.likeScale).chain(CurveTween(curve: KMotion.easeOut)),
      weight: 40,
    ),
    TweenSequenceItem(
      tween: Tween(begin: KMotion.likeScale, end: 1.0).chain(CurveTween(curve: Curves.easeInOut)),
      weight: 20,
    ),
    TweenSequenceItem(tween: ConstantTween(1.0), weight: 40),
  ]).animate(_c);

  late final Animation<double> _opacity = TweenSequence<double>([
    TweenSequenceItem(tween: Tween(begin: 0.0, end: 1.0), weight: 15),
    TweenSequenceItem(tween: ConstantTween(1.0), weight: 55),
    TweenSequenceItem(tween: Tween(begin: 1.0, end: 0.0), weight: 30),
  ]).animate(_c);

  late final Animation<double> _ring = CurvedAnimation(
    parent: _c,
    curve: const Interval(0, 0.45, curve: Curves.easeOut),
  );

  @override
  void initState() {
    super.initState();
    _c.forward().whenComplete(() {
      if (mounted) widget.onDone();
    });
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const box = _size * 2.4;
    return Positioned(
      left: widget.at.dx - box / 2,
      top: widget.at.dy - box / 2,
      width: box,
      height: box,
      child: IgnorePointer(
        child: AnimatedBuilder(
          animation: _c,
          builder: (context, _) {
            const heart = Icon(Icons.favorite_rounded, size: _size, color: KAccent.heartRed);
            if (widget.reduce) {
              return Center(
                child: Opacity(opacity: _opacity.value, child: heart),
              );
            }
            final r = _ring.value;
            return Stack(
              alignment: Alignment.center,
              children: [
                if (r < 1)
                  Opacity(
                    opacity: (1 - r) * 0.8,
                    child: Container(
                      width: _size * (0.8 + 1.4 * r),
                      height: _size * (0.8 + 1.4 * r),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: KAccent.heartRed, width: 3 * (1 - r) + 1),
                      ),
                    ),
                  ),
                Opacity(
                  opacity: _opacity.value,
                  child: Transform.scale(scale: _scale.value, child: heart),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// 48-high saffron CTA, 14 radius, play glyph + 15/600 label (design values).
class _FullStoryButton extends StatelessWidget {
  const _FullStoryButton({required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    const fg = Color(0xFFFFFFFF);
    return Pressable(
      onTap: onTap,
      semanticLabel: label,
      child: Container(
        height: 48,
        padding: const EdgeInsets.symmetric(horizontal: KSpace.gutter),
        decoration: BoxDecoration(color: KahaniColors.light.primary, borderRadius: BorderRadius.circular(KRadius.md)),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.play_arrow_rounded, size: 20, color: fg),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: KText.bodyStrong.copyWith(color: fg),
              ),
            ),
          ],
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
            KBadge(s.sponsored, tone: KBadgeTone.outline),
            const SizedBox(height: KSpace.s3),
            SizedBox(
              height: 320,
              width: double.infinity,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(KRadius.md),
                child: AdWidget(ad: ad),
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

/// "Ramayan · Episode 1 of 32": a long series name is ellipsised, the
/// "· Episode n of N" part always stays visible.
class _SeriesLine extends StatelessWidget {
  const _SeriesLine({required this.series, required this.full});
  final String series;
  final String full;

  @override
  Widget build(BuildContext context) {
    final style = KText.caption.copyWith(color: Colors.white.withValues(alpha: .9), fontWeight: FontWeight.w600);
    if (!full.startsWith(series) || series.isEmpty) {
      return Text(full, maxLines: 1, overflow: TextOverflow.ellipsis, style: style);
    }
    return Row(
      children: [
        Flexible(
          // longestLine: an ellipsised name shrinks to its glyphs, so the
          // suffix sits right after the "…" (no gap).
          child: Text(
            series,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textWidthBasis: TextWidthBasis.longestLine,
            style: style,
          ),
        ),
        Text(full.substring(series.length), maxLines: 1, style: style),
      ],
    );
  }
}
