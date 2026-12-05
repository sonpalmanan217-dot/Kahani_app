import 'dart:async';
import 'dart:io';
import 'dart:ui' show ImageFilter;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../models/models.dart';
import '../../services/ad_service.dart';
import '../../services/download_service.dart';
import '../../state/catalog_controller.dart';
import '../../state/rules.dart';
import '../actions.dart';
import '../strings.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'series_screen.dart';

/// Full-screen story opened from a card. Swipe up for the next one.
class StoryFeedScreen extends StatelessWidget {
  const StoryFeedScreen({super.key, required this.episodes, this.initialIndex = 0});

  final List<Episode> episodes;
  final int initialIndex;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: StoryFeed(episodes: episodes, initialIndex: initialIndex, showBack: true),
    );
  }
}

/// Vertical, reels-style feed of full stories. Only the visible story has a
/// video player; others show their poster until swiped to.
class StoryFeed extends StatefulWidget {
  const StoryFeed({
    super.key,
    required this.episodes,
    this.initialIndex = 0,
    this.active = true,
    this.showBack = false,
    this.bottomInset = 0,
  });

  final List<Episode> episodes;
  final int initialIndex;

  /// False while another tab is showing: the video pauses.
  final bool active;
  final bool showBack;

  /// Space kept free at the bottom (the tab bar).
  final double bottomInset;

  /// Tests and screenshots only: no video plugin calls.
  @visibleForTesting
  static bool disableVideo = false;

  @override
  State<StoryFeed> createState() => _StoryFeedState();
}

class _StoryFeedState extends State<StoryFeed> {
  late final PageController _pages = PageController(initialPage: widget.initialIndex);
  late int _index = widget.initialIndex;

  VideoPlayerController? _video;
  String? _videoFor;
  bool _countedWatch = false;
  bool _completed = false;
  bool _userPaused = false;
  bool _fast = false;
  bool _failed = false;
  Timer? _saveTimer;

  late final CatalogController _catalog = context.read<CatalogController>();
  late final AdService _ads = context.read<AdService>();
  late final DownloadService _downloads = context.read<DownloadService>();

  Episode get _current => widget.episodes[_index];

  @override
  void initState() {
    super.initState();
    if (widget.active) WidgetsBinding.instance.addPostFrameCallback((_) => _start(_index));
  }

  @override
  void didUpdateWidget(StoryFeed old) {
    super.didUpdateWidget(old);
    if (old.active != widget.active) {
      if (widget.active) {
        if (_videoFor == _current.id) {
          _resume();
        } else {
          _start(_index);
        }
      } else {
        _pauseForAway();
      }
    }
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
    _stopVideo();
    _pages.dispose();
    _setWakelock(false);
    super.dispose();
  }

  void _setWakelock(bool on) {
    if (StoryFeed.disableVideo) return;
    unawaited(on ? WakelockPlus.enable() : WakelockPlus.disable());
  }

  bool _playable(Episode e) => isPlayable(_catalog.access(e));

  Future<void> _start(int index) async {
    _stopVideo();
    final e = widget.episodes[index];
    _countedWatch = false;
    _completed = false;
    _userPaused = false;
    _failed = false;
    if (!_playable(e) || StoryFeed.disableVideo || !mounted) {
      setState(() {});
      return;
    }
    final local = _downloads.localPath(e.id);
    final c = local != null
        ? VideoPlayerController.file(File(local))
        : VideoPlayerController.networkUrl(Uri.parse(e.videoUrl));
    _video = c;
    _videoFor = e.id;
    setState(() {});
    try {
      await c.initialize();
      if (!mounted || _video != c) return;
      final saved = _catalog.store.positionOf(e.id);
      if (saved > Duration.zero && saved < c.value.duration - const Duration(seconds: 5)) {
        await c.seekTo(saved);
      }
      c.addListener(_onTick);
      if (widget.active) {
        await c.play();
        _setWakelock(true);
      }
      _saveTimer = Timer.periodic(const Duration(seconds: 5), (_) => _savePosition());
      setState(() {});
    } catch (err) {
      debugPrint('Video failed for ${e.id}: $err');
      if (mounted && _video == c) setState(() => _failed = true);
    }
  }

  void _onTick() {
    final c = _video;
    if (c == null || !c.value.isInitialized) return;
    final v = c.value;
    if (!_countedWatch && v.position >= InterstitialPolicy.watchedAfter) {
      _countedWatch = true;
      _ads.onStoryWatched();
    }
    final ended = v.duration > Duration.zero && v.position >= v.duration - const Duration(milliseconds: 300);
    if (ended && !_completed) {
      _completed = true;
      _catalog.markCompleted(_current);
      if (!_countedWatch) {
        _countedWatch = true;
        _ads.onStoryWatched();
      }
      if (_index + 1 < widget.episodes.length) {
        _pages.nextPage(duration: const Duration(milliseconds: 450), curve: Curves.easeOutCubic);
      }
    }
  }

  void _savePosition() {
    final c = _video;
    final id = _videoFor;
    if (c == null || id == null || !c.value.isInitialized || _completed) return;
    final e = widget.episodes.firstWhere((x) => x.id == id, orElse: () => _current);
    _catalog.store.savePosition(e.id, c.value.position);
  }

  void _stopVideo() {
    _saveTimer?.cancel();
    _saveTimer = null;
    _savePosition();
    final c = _video;
    _video = null;
    _videoFor = null;
    _fast = false;
    if (c != null) {
      c.removeListener(_onTick);
      c.dispose();
    }
  }

  void _pauseForAway() {
    _video?.pause();
    _savePosition();
    _setWakelock(false);
  }

  void _resume() {
    if (_userPaused) return;
    _video?.play();
    _setWakelock(true);
  }

  Future<void> _onPageChanged(int i) async {
    final forward = i > _index;
    _index = i;
    _stopVideo();
    setState(() {});
    // An interstitial only ever shows between stories, never mid-story.
    if (forward) await _ads.maybeShowInterstitial();
    if (!mounted || _index != i || !widget.active) return;
    await _start(i);
  }

  void _togglePlay() {
    final c = _video;
    if (c == null || !c.value.isInitialized) return;
    setState(() {
      if (c.value.isPlaying) {
        c.pause();
        _userPaused = true;
        _setWakelock(false);
      } else {
        c.play();
        _userPaused = false;
        _setWakelock(true);
      }
    });
  }

  void _setFast(bool on) {
    final c = _video;
    if (c == null || !c.value.isInitialized) return;
    c.setPlaybackSpeed(on ? 2 : 1);
    setState(() => _fast = on);
  }

  Future<void> _unlock(Episode e) async {
    final ok = await unlockStory(context, e);
    if (ok && mounted && widget.episodes[_index].id == e.id) await _start(_index);
  }

  Future<void> _openLandscape() async {
    final c = _video;
    if (c == null) return;
    await c.pause();
    _setWakelock(false);
    if (!mounted) return;
    final e = _current;
    final pos = await Navigator.of(context).push<Duration>(
      MaterialPageRoute(builder: (_) => LandscapePlayerScreen(episode: e, startAt: c.value.position)),
    );
    if (!mounted || _video != c) return;
    if (pos != null) await c.seekTo(pos);
    if (widget.active) _resume();
  }

  @override
  Widget build(BuildContext context) {
    context.watch<CatalogController>(); // locks change after unlocking
    return PageView.builder(
      controller: _pages,
      scrollDirection: Axis.vertical,
      itemCount: widget.episodes.length,
      onPageChanged: _onPageChanged,
      itemBuilder: (context, i) {
        final e = widget.episodes[i];
        final isCurrent = i == _index && _videoFor == e.id;
        return _StoryPage(
          episode: e,
          video: isCurrent ? _video : null,
          failed: i == _index && _failed,
          fast: i == _index && _fast,
          showBack: widget.showBack,
          bottomInset: widget.bottomInset,
          hasNext: i + 1 < widget.episodes.length,
          onTap: _togglePlay,
          onFast: _setFast,
          onUnlock: () => _unlock(e),
          onLandscape: _openLandscape,
        );
      },
    );
  }
}

class _StoryPage extends StatelessWidget {
  const _StoryPage({
    required this.episode,
    required this.video,
    required this.failed,
    required this.fast,
    required this.showBack,
    required this.bottomInset,
    required this.hasNext,
    required this.onTap,
    required this.onFast,
    required this.onUnlock,
    required this.onLandscape,
  });

  final Episode episode;
  final VideoPlayerController? video;
  final bool failed;
  final bool fast;
  final bool showBack;
  final double bottomInset;
  final bool hasNext;
  final VoidCallback onTap;
  final ValueChanged<bool> onFast;
  final VoidCallback onUnlock;
  final VoidCallback onLandscape;

  @override
  Widget build(BuildContext context) {
    final catalog = context.watch<CatalogController>();
    final access = catalog.access(episode);
    final locked = !isPlayable(access);
    final page = PageInfo.byId(episode.page);
    final pageColor = Color(page.colorValue);
    final series = catalog.seriesById(episode.seriesId);
    final top = MediaQuery.paddingOf(context).top;
    final bottom = MediaQuery.paddingOf(context).bottom + bottomInset;

    return Stack(
      fit: StackFit.expand,
      children: [
        // Poster stays underneath until the first video frame is ready.
        _Backdrop(episode: episode, landscape: episode.isLandscape),
        if (video != null) _VideoLayer(controller: video!, landscapeHint: episode.isLandscape),

        // Readability gradients.
        const IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: [0, 0.18, 0.55, 1],
                colors: [Color(0xAA000000), Colors.transparent, Colors.transparent, Color(0xF2000000)],
              ),
            ),
          ),
        ),

        if (!locked)
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            onLongPressStart: (_) => onFast(true),
            onLongPressEnd: (_) => onFast(false),
          ),

        if (!locked && video != null) _CenterPlayIcon(controller: video!),
        if (!locked && video == null && !failed && !StoryFeed.disableVideo)
          const Center(child: SizedBox(width: 34, height: 34, child: CircularProgressIndicator(strokeWidth: 2.5))),
        if (failed)
          Center(
            child: GlassChip(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Text(S.videoError, style: K.label(14)),
            ),
          ),
        if (fast)
          Positioned(
            top: top + 64,
            left: 0,
            right: 0,
            child: Center(
              child: GlassChip(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.fast_forward_rounded, size: 16, color: K.goldLight),
                    const SizedBox(width: 4),
                    Text('2x', style: K.label(14, color: K.goldLight, weight: FontWeight.w700)),
                  ],
                ),
              ),
            ),
          ),

        // Top bar.
        Positioned(
          top: top + 8,
          left: 8,
          right: 16,
          child: Row(
            children: [
              if (showBack)
                IconButton(
                  icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 32, color: K.cream),
                  onPressed: () => Navigator.of(context).maybePop(),
                )
              else
                Padding(
                  padding: const EdgeInsets.only(left: 12),
                  child: GoldText(S.reels, style: const TextStyle(fontFamily: K.display, fontSize: 26)),
                ),
              const Spacer(),
              GlassChip(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(color: pageColor, shape: BoxShape.circle, boxShadow: K.glow(pageColor, blur: 8)),
                    ),
                    const SizedBox(width: 6),
                    Text('@${page.instagram}', style: K.label(13, weight: FontWeight.w600)),
                  ],
                ),
              ),
            ],
          ),
        ),

        // Right-hand actions.
        if (!locked)
          Positioned(
            right: 12,
            bottom: bottom + 120,
            child: _ActionColumn(
              episode: episode,
              landscape: episode.isLandscape && video != null,
              onLandscape: onLandscape,
              onSeries: series == null
                  ? null
                  : () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => SeriesScreen(series: series))),
            ),
          ),

        // Title block.
        Positioned(
          left: 18,
          right: 86,
          bottom: bottom + 34,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  ?accessPill(catalog, episode),
                  if (series != null)
                    GlassChip(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      child: Text(
                        episode.episodeNumber != null ? '${series.title} · ${S.episode} ${episode.episodeNumber}' : series.title,
                        style: K.label(12, color: K.goldLight, weight: FontWeight.w600),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                episode.title,
                style: K.title(30, height: 1.25).copyWith(
                  shadows: const [Shadow(color: Colors.black87, blurRadius: 16)],
                ),
              ),
              if (episode.summary.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  episode.summary,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: K.label(15, color: K.cream.withValues(alpha: 0.85), weight: FontWeight.w400),
                ),
              ],
              const SizedBox(height: 8),
              Row(
                children: [
                  const Icon(Icons.schedule_rounded, size: 14, color: K.muted),
                  const SizedBox(width: 4),
                  Text(minutesLabel(episode.duration), style: K.label(13, color: K.muted)),
                  if (hasNext) ...[
                    const SizedBox(width: 14),
                    const Icon(Icons.swipe_up_rounded, size: 15, color: K.muted),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(S.swipeUp, overflow: TextOverflow.ellipsis, style: K.label(13, color: K.muted)),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),

        // Progress bar, scrubbable.
        Positioned(
          left: 0,
          right: 0,
          bottom: bottom + 8,
          child: video != null
              ? VideoProgressIndicator(
                  video!,
                  allowScrubbing: true,
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  colors: VideoProgressColors(
                    playedColor: K.gold,
                    bufferedColor: K.cream.withValues(alpha: 0.25),
                    backgroundColor: K.cream.withValues(alpha: 0.12),
                  ),
                )
              : Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  child: WatchProgress(value: catalog.progressOf(episode), height: 4),
                ),
        ),

        if (locked) _LockOverlay(episode: episode, access: access, onUnlock: onUnlock),
      ],
    );
  }
}

class _Backdrop extends StatelessWidget {
  const _Backdrop({required this.episode, required this.landscape});

  final Episode episode;
  final bool landscape;

  @override
  Widget build(BuildContext context) {
    final poster = Poster(seed: episode.id, url: episode.posterUrl);
    if (!landscape) return poster;
    return Stack(
      fit: StackFit.expand,
      children: [
        ImageFiltered(imageFilter: ImageFilter.blur(sigmaX: 30, sigmaY: 30), child: poster),
        Container(color: Colors.black.withValues(alpha: 0.45)),
        Center(child: AspectRatio(aspectRatio: 16 / 9, child: poster)),
      ],
    );
  }
}

class _VideoLayer extends StatelessWidget {
  const _VideoLayer({required this.controller, required this.landscapeHint});

  final VideoPlayerController controller;
  final bool landscapeHint;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<VideoPlayerValue>(
      valueListenable: controller,
      builder: (context, v, _) {
        if (!v.isInitialized) return const SizedBox.shrink();
        final size = v.size;
        final isWide = size.width > size.height;
        if (isWide) {
          // Landscape story: centred, with the blurred poster behind it.
          return ColoredBox(
            color: Colors.black.withValues(alpha: 0.35),
            child: Center(child: AspectRatio(aspectRatio: v.aspectRatio, child: VideoPlayer(controller))),
          );
        }
        // 9:16 reel: fill the screen.
        return FittedBox(
          fit: BoxFit.cover,
          clipBehavior: Clip.hardEdge,
          child: SizedBox(width: size.width, height: size.height, child: VideoPlayer(controller)),
        );
      },
    );
  }
}

class _CenterPlayIcon extends StatelessWidget {
  const _CenterPlayIcon({required this.controller});

  final VideoPlayerController controller;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: ValueListenableBuilder<VideoPlayerValue>(
        valueListenable: controller,
        builder: (context, v, _) {
          final paused = v.isInitialized && !v.isPlaying && !v.isCompleted;
          return Center(
            child: AnimatedOpacity(
              opacity: paused ? 1 : 0,
              duration: const Duration(milliseconds: 180),
              child: AnimatedScale(
                scale: paused ? 1 : 1.4,
                duration: const Duration(milliseconds: 220),
                child: Container(
                  width: 84,
                  height: 84,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.black.withValues(alpha: 0.35),
                    border: Border.all(color: K.gold.withValues(alpha: 0.6), width: 1.5),
                  ),
                  child: const Icon(Icons.play_arrow_rounded, size: 52, color: K.goldLight),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _ActionColumn extends StatelessWidget {
  const _ActionColumn({required this.episode, required this.landscape, required this.onLandscape, this.onSeries});

  final Episode episode;
  final bool landscape;
  final VoidCallback onLandscape;
  final VoidCallback? onSeries;

  @override
  Widget build(BuildContext context) {
    final downloads = context.watch<DownloadService>();
    final progress = downloads.progress[episode.id];
    final done = downloads.isDownloaded(episode.id);
    return Column(
      children: [
        _RoundAction(
          icon: done ? Icons.download_done_rounded : Icons.download_rounded,
          label: done ? S.downloaded.split(' ').first : S.save,
          highlight: done,
          progress: progress,
          onTap: progress != null ? null : () => downloadStory(context, episode),
        ),
        _RoundAction(icon: Icons.share_rounded, label: S.share, onTap: () => shareEpisode(episode)),
        if (onSeries != null) _RoundAction(icon: Icons.video_library_rounded, label: S.episodes, onTap: onSeries),
        if (landscape) _RoundAction(icon: Icons.screen_rotation_rounded, label: S.fullScreen, onTap: onLandscape),
      ],
    );
  }
}

class _RoundAction extends StatelessWidget {
  const _RoundAction({required this.icon, required this.label, this.onTap, this.highlight = false, this.progress});

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool highlight;
  final double? progress;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Pressable(
        onTap: onTap,
        child: Column(
          children: [
            SizedBox(
              width: 50,
              height: 50,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  GlassChip(
                    padding: EdgeInsets.zero,
                    child: SizedBox(
                      width: 50,
                      height: 50,
                      child: Icon(icon, size: 26, color: highlight ? K.gold : K.cream),
                    ),
                  ),
                  if (progress != null)
                    SizedBox(
                      width: 50,
                      height: 50,
                      child: CircularProgressIndicator(value: progress! > 0 ? progress : null, strokeWidth: 2.5),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 4),
            Text(label, style: K.label(12, weight: FontWeight.w600).copyWith(shadows: const [Shadow(blurRadius: 8)])),
          ],
        ),
      ),
    );
  }
}

class _LockOverlay extends StatelessWidget {
  const _LockOverlay({required this.episode, required this.access, required this.onUnlock});

  final Episode episode;
  final EpisodeAccess access;
  final VoidCallback onUnlock;

  @override
  Widget build(BuildContext context) {
    final early = access == EpisodeAccess.lockedEarly;
    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 6, sigmaY: 6),
        child: Container(
          color: Colors.black.withValues(alpha: 0.35),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 76,
                height: 76,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: K.goldGradient,
                  boxShadow: K.glow(K.saffron, blur: 40, opacity: 0.6),
                ),
                child: Icon(
                  early ? Icons.bolt_rounded : Icons.workspace_premium_rounded,
                  size: 40,
                  color: const Color(0xFF2A1A06),
                ),
              ),
              const SizedBox(height: 18),
              Text(early ? S.comingTomorrow : S.lockedPremium, textAlign: TextAlign.center, style: K.title(26)),
              const SizedBox(height: 6),
              Text(
                early ? S.lockedEarly : S.premiumBenefits.first,
                textAlign: TextAlign.center,
                style: K.label(15, color: K.muted, weight: FontWeight.w400),
              ),
              const SizedBox(height: 22),
              GoldButton(
                label: early ? S.watchAdToUnlock : S.getPremium,
                icon: early ? Icons.ondemand_video_rounded : Icons.workspace_premium_rounded,
                onPressed: onUnlock,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Landscape full-screen player for stories shot 16:9.
class LandscapePlayerScreen extends StatefulWidget {
  const LandscapePlayerScreen({super.key, required this.episode, required this.startAt});

  final Episode episode;
  final Duration startAt;

  @override
  State<LandscapePlayerScreen> createState() => _LandscapePlayerScreenState();
}

class _LandscapePlayerScreenState extends State<LandscapePlayerScreen> {
  VideoPlayerController? _c;
  bool _controls = true;
  Timer? _hide;

  @override
  void initState() {
    super.initState();
    SystemChrome.setPreferredOrientations([DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    if (StoryFeed.disableVideo) return;
    final local = context.read<DownloadService>().localPath(widget.episode.id);
    final c = local != null
        ? VideoPlayerController.file(File(local))
        : VideoPlayerController.networkUrl(Uri.parse(widget.episode.videoUrl));
    _c = c;
    c.initialize().then((_) async {
      if (!mounted) return;
      await c.seekTo(widget.startAt);
      await c.play();
      WakelockPlus.enable();
      setState(() {});
      _scheduleHide();
    });
  }

  void _scheduleHide() {
    _hide?.cancel();
    _hide = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _controls = false);
    });
  }

  @override
  void dispose() {
    _hide?.cancel();
    _c?.dispose();
    if (!StoryFeed.disableVideo) WakelockPlus.disable();
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  void _close() => Navigator.of(context).pop(_c?.value.position);

  @override
  Widget build(BuildContext context) {
    final c = _c;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _close();
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            setState(() => _controls = !_controls);
            if (_controls) _scheduleHide();
          },
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (c != null && c.value.isInitialized)
                Center(child: AspectRatio(aspectRatio: c.value.aspectRatio, child: VideoPlayer(c)))
              else
                Poster(seed: widget.episode.id, url: widget.episode.posterUrl),
              AnimatedOpacity(
                opacity: _controls ? 1 : 0,
                duration: const Duration(milliseconds: 200),
                child: IgnorePointer(
                  ignoring: !_controls,
                  child: Stack(
                    children: [
                      const Positioned.fill(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [Color(0x99000000), Colors.transparent, Color(0xCC000000)],
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        top: 12,
                        left: 12,
                        right: 12,
                        child: Row(
                          children: [
                            IconButton(icon: const Icon(Icons.close_rounded, color: K.cream), onPressed: _close),
                            Expanded(child: Text(widget.episode.title, style: K.title(20))),
                          ],
                        ),
                      ),
                      if (c != null)
                        Center(
                          child: IconButton(
                            iconSize: 64,
                            icon: ValueListenableBuilder<VideoPlayerValue>(
                              valueListenable: c,
                              builder: (_, v, _) => Icon(
                                v.isPlaying ? Icons.pause_circle_filled_rounded : Icons.play_circle_fill_rounded,
                                color: K.goldLight,
                              ),
                            ),
                            onPressed: () {
                              c.value.isPlaying ? c.pause() : c.play();
                              _scheduleHide();
                            },
                          ),
                        ),
                      if (c != null)
                        Positioned(
                          left: 24,
                          right: 24,
                          bottom: 16,
                          child: VideoProgressIndicator(
                            c,
                            allowScrubbing: true,
                            colors: VideoProgressColors(
                              playedColor: K.gold,
                              bufferedColor: K.cream.withValues(alpha: 0.25),
                              backgroundColor: K.cream.withValues(alpha: 0.12),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
