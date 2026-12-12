import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';

import '../../app/routes.dart';
import '../../config.dart';
import '../../design/widgets/widgets.dart';
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../services/download_service.dart';
import '../../services/video_pool.dart';
import '../../state/access.dart';
import '../../state/catalog.dart';
import '../../state/user_prefs.dart';
import 'episode_row.dart';

const double _headerHeight = 250;

/// Screen 06 — series page: poster/trailer header, badges, stats, Continue
/// CTA, My List / Download / Share and the episode list.
class SeriesScreen extends StatefulWidget {
  const SeriesScreen({super.key, required this.seriesId});

  final String seriesId;

  @override
  State<SeriesScreen> createState() => _SeriesScreenState();
}

class _SeriesScreenState extends State<SeriesScreen> {
  final _scroll = ScrollController();

  /// 0 → header fully visible, 1 → scrolled past it (solid top bar).
  final _collapsed = ValueNotifier<double>(0);
  UserPrefs? _prefs;
  ModalRoute<dynamic>? _route;
  bool _downloadRunning = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // UserPrefs notifies every second while the player (on top of us) saves
    // progress. Listen by hand and only rebuild while this page is showing;
    // ModalRoute.of makes us rebuild anyway when the player pops.
    _route = ModalRoute.of(context);
    if (_prefs == null) {
      _prefs = context.read<UserPrefs>();
      _prefs!.addListener(_onPrefs);
    }
  }

  void _onPrefs() {
    if (!mounted) return;
    if (_route?.isCurrent ?? true) setState(() {});
  }

  void _onScroll() {
    final top = MediaQuery.paddingOf(context).top;
    final start = _headerHeight - top - 72;
    final v = ((_scroll.offset - start) / 40).clamp(0.0, 1.0);
    if (v != _collapsed.value) _collapsed.value = v;
  }

  @override
  void dispose() {
    _prefs?.removeListener(_onPrefs);
    _scroll.dispose();
    _collapsed.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------- actions

  Future<void> _toggleMyList(S s) async {
    final added = await context.read<UserPrefs>().toggleMyList(widget.seriesId);
    if (!mounted) return;
    AppNav.toast(context, added ? s.addedToMyList : s.removedFromMyList);
  }

  /// Downloads the series' unlocked mp4 episodes (free plan keeps a few).
  Future<void> _download(S s, List<Episode> episodes) async {
    if (_downloadRunning) return;
    final downloads = context.read<DownloadService>();
    final access = context.read<AccessController>();
    final todo = episodes.where((e) => access.canPlay(e) && downloads.canDownload(e)).toList();
    if (todo.isEmpty) {
      AppNav.toast(context, s.nothingToDownload);
      return;
    }
    final pending = todo.where((e) => !downloads.isDownloaded(e.id)).toList();
    if (pending.isEmpty) {
      AppNav.toast(context, s.downloaded);
      return;
    }
    if (!downloads.canDownloadMore) {
      AppNav.toast(context, s.downloadLimit(AppConfig.freeDownloadLimit));
      return;
    }
    _downloadRunning = true;
    AppNav.toast(context, s.downloadStarted);
    try {
      for (final e in pending) {
        final r = await downloads.download(e);
        if (!mounted) return;
        if (r == DownloadResult.limitReached) {
          AppNav.toast(context, s.downloadLimit(AppConfig.freeDownloadLimit));
          return;
        }
        if (r == DownloadResult.locked) {
          AppNav.toast(context, s.downloadLocked);
          return;
        }
        if (r == DownloadResult.failed) {
          AppNav.toast(context, s.downloadFailed);
          return;
        }
      }
    } finally {
      _downloadRunning = false;
    }
  }

  void _openTrailer(Series series) {
    Navigator.of(context, rootNavigator: true).push(KFadeRoute<void>(builder: (_) => _TrailerPage(series: series)));
  }

  // ---------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.colors;
    final catalog = context.watch<Catalog>();
    final access = context.watch<AccessController>();
    final prefs = context.read<UserPrefs>();
    final series = catalog.seriesById(widget.seriesId);

    Widget body;
    if (series == null) {
      body = catalog.isReady ? _NotFound(message: s.seriesNotFound) : const _SeriesSkeleton();
    } else {
      body = _buildContent(context, s, c, catalog, access, prefs, series);
    }

    return Scaffold(
      backgroundColor: c.bg,
      body: Stack(
        children: [
          Positioned.fill(child: body),
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            child: _TopBar(
              collapsed: _collapsed,
              title: series?.titleFor(s.lang) ?? '',
              onBack: () => Navigator.of(context).maybePop(),
              backLabel: s.back,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildContent(
    BuildContext context,
    S s,
    KahaniColors c,
    Catalog catalog,
    AccessController access,
    UserPrefs prefs,
    Series series,
  ) {
    final lang = s.lang;
    final episodes = catalog.episodesOf(series.id);
    final resume = catalog.resumeEpisode(series.id, prefs);
    final started = episodes.any((e) => prefs.isCompleted(e.id) || prefs.positionOf(e.id) > Duration.zero);
    final first = episodes.isEmpty ? null : episodes.first;
    final ctaEp = started ? resume : first;
    final inProgressId = resume != null && prefs.positionOf(resume.id) > Duration.zero ? resume.id : null;

    return CustomScrollView(
      controller: _scroll,
      slivers: [
        SliverToBoxAdapter(
          child: _Header(
            series: series,
            trailerLabel: series.hasTrailer ? s.trailerLabel : null,
            onTrailer: () => _openTrailer(series),
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(KSpace.gutter, KSpace.s4, KSpace.gutter, 0),
          sliver: SliverList.list(
            children: [
              if (series.appOnly || series.newEpDaily)
                Padding(
                  padding: const EdgeInsets.only(bottom: KSpace.s3),
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      if (series.appOnly) _InfoBadge(text: s.appOnlyBadge, accent: true),
                      if (series.newEpDaily) _InfoBadge(text: s.newEpDailyBadge),
                    ],
                  ),
                ),
              Text(
                series.titleFor(lang),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: KText.display.copyWith(fontSize: 24, height: 32 / 24, color: c.ink),
              ),
              const SizedBox(height: KSpace.s3),
              Text(
                s.dotJoin([s.episodesCount(catalog.episodeCount(series)), s.minEach, s.viewsCount(series.views)]),
                style: KText.caption.copyWith(color: c.inkMuted, fontWeight: FontWeight.w400, height: 19.5 / 13),
              ),
              const SizedBox(height: KSpace.s3),
              if (ctaEp != null)
                KButton(
                  label: started ? s.continueEpisode(ctaEp.episodeNumber) : s.playEpisode(ctaEp.episodeNumber),
                  icon: Icons.play_arrow_rounded,
                  onTap: () => AppNav.openPlayer(context, ctaEp.id),
                ),
              const SizedBox(height: KSpace.s3),
              _Actions(
                series: series,
                episodes: episodes,
                shareEpisode: ctaEp ?? first,
                onMyList: () => _toggleMyList(s),
                onDownload: () => _download(s, episodes),
              ),
              const SizedBox(height: KSpace.s4),
              Text(s.episodes, style: KText.heading.copyWith(color: c.ink)),
              const SizedBox(height: KSpace.s2),
            ],
          ),
        ),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            KSpace.gutter,
            0,
            KSpace.gutter,
            KSpace.s6 + MediaQuery.paddingOf(context).bottom,
          ),
          sliver: SliverList.builder(
            itemCount: episodes.length,
            itemBuilder: (context, i) {
              final e = episodes[i];
              return EpisodeRow(
                episode: e,
                info: EpisodeRowInfo.of(s, e, prefs, access),
                title: s.numberedTitle(e.episodeNumber, e.titleFor(lang)),
                highlight: e.id == inProgressId,
                heroTag: HeroTags.episode(e.id),
                onTap: () => AppNav.openPlayer(context, e.id),
              );
            },
          ),
        ),
      ],
    );
  }
}

// ------------------------------------------------------------------ header

class _Header extends StatelessWidget {
  const _Header({required this.series, required this.trailerLabel, required this.onTrailer});

  final Series series;
  final String? trailerLabel;
  final VoidCallback onTrailer;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: _headerHeight,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Hero(
            tag: HeroTags.series(series.id),
            child: KImage(
              series.poster,
              seed: series.id,
              // Biased up: portrait art keeps its subject (faces, sky) in the
              // upper half; the lower third is usually dark ground.
              alignment: const Alignment(0, -0.2),
              placeholderColor: KahaniColors.light.artIndigo,
            ),
          ),
          // Soft scrims only where chrome sits: the back button (top) and the
          // Trailer pill (bottom). No flat overlay, so the art stays vivid.
          const Positioned(
            left: 0,
            right: 0,
            top: 0,
            height: 120,
            child: IgnorePointer(
              child: DecoratedBox(decoration: BoxDecoration(gradient: KScrim.top)),
            ),
          ),
          if (trailerLabel != null)
            const Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: 96,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Color(0x00000000), Color(0x59000000)],
                    ),
                  ),
                ),
              ),
            ),
          if (trailerLabel != null)
            Positioned(
              left: KSpace.gutter,
              bottom: KSpace.gutter,
              child: Pressable(
                onTap: onTrailer,
                semanticLabel: trailerLabel,
                child: Container(
                  height: KSize.chipHeight,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  decoration: BoxDecoration(
                    color: const Color(0x99000000),
                    borderRadius: BorderRadius.circular(KRadius.full),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.play_arrow_rounded, size: 18, color: Colors.white),
                      const SizedBox(width: 6),
                      Text(
                        trailerLabel!,
                        style: KText.caption.copyWith(color: Colors.white, fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Fixed back button over the poster; a solid bar with the title fades in
/// once the poster has scrolled away.
class _TopBar extends StatelessWidget {
  const _TopBar({required this.collapsed, required this.title, required this.onBack, required this.backLabel});

  final ValueNotifier<double> collapsed;
  final String title;
  final VoidCallback onBack;
  final String backLabel;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final top = MediaQuery.paddingOf(context).top;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return ValueListenableBuilder<double>(
      valueListenable: collapsed,
      builder: (context, t, _) {
        final style = t > 0.5 && !isDark ? SystemUiOverlayStyle.dark : SystemUiOverlayStyle.light;
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: style.copyWith(statusBarColor: Colors.transparent),
          child: SizedBox(
            height: top + 60,
            child: Stack(
              children: [
                Positioned.fill(
                  child: IgnorePointer(
                    child: Opacity(
                      opacity: t,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: c.bg,
                          border: Border(bottom: BorderSide(color: c.border)),
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: KSpace.gutter,
                  right: KSpace.gutter,
                  top: top + 4,
                  child: Row(
                    children: [
                      Pressable(
                        onTap: onBack,
                        semanticLabel: backLabel,
                        child: Container(
                          width: KSize.tapTarget,
                          height: KSize.tapTarget,
                          decoration: BoxDecoration(
                            color: Color.lerp(const Color(0x80000000), c.surface, t),
                            shape: BoxShape.circle,
                          ),
                          alignment: Alignment.center,
                          child: Icon(
                            Icons.arrow_back_ios_new_rounded,
                            size: 20,
                            color: Color.lerp(Colors.white, c.ink, t),
                          ),
                        ),
                      ),
                      const SizedBox(width: KSpace.s3),
                      Expanded(
                        child: IgnorePointer(
                          child: Opacity(
                            opacity: t,
                            child: Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: KText.bodyStrong.copyWith(color: c.ink),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _InfoBadge extends StatelessWidget {
  const _InfoBadge({required this.text, this.accent = false});
  final String text;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final fg = accent ? (isDark ? c.primary : const Color(0xFFC2570D)) : c.inkMuted;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(6)),
      child: Text(
        text,
        style: KText.label.copyWith(color: fg, letterSpacing: 0, height: 16.5 / 11),
      ),
    );
  }
}

// ------------------------------------------------------------------ actions

class _Actions extends StatelessWidget {
  const _Actions({
    required this.series,
    required this.episodes,
    required this.shareEpisode,
    required this.onMyList,
    required this.onDownload,
  });

  final Series series;
  final List<Episode> episodes;
  final Episode? shareEpisode;
  final VoidCallback onMyList;
  final VoidCallback onDownload;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.colors;
    final inList = context.select<UserPrefs, bool>((p) => p.inMyList(series.id));
    final downloads = context.watch<DownloadService>();
    final access = context.read<AccessController>();

    final candidates = episodes.where((e) => access.canPlay(e) && downloads.canDownload(e)).toList();
    final busy = candidates.any((e) => downloads.isDownloading(e.id));
    final allDone = candidates.isNotEmpty && candidates.every((e) => downloads.isDownloaded(e.id));
    final (IconData dlIcon, String dlLabel) = busy
        ? (Icons.downloading_rounded, s.downloading)
        : allDone
        ? (Icons.download_done_rounded, s.downloaded)
        : (Icons.download_rounded, s.download);

    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: c.border)),
      ),
      child: Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Row(
          children: [
            _Action(
              icon: inList ? Icons.check_rounded : Icons.add_rounded,
              label: s.myList,
              active: inList,
              onTap: onMyList,
            ),
            _Action(icon: dlIcon, label: dlLabel, onTap: onDownload),
            _Action(
              icon: Icons.ios_share_rounded,
              label: s.share,
              onTap: shareEpisode == null ? null : () => AppNav.showShareSheet(context, shareEpisode!.id),
            ),
          ],
        ),
      ),
    );
  }
}

class _Action extends StatelessWidget {
  const _Action({required this.icon, required this.label, this.onTap, this.active = false});
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Expanded(
      child: Pressable(
        onTap: onTap,
        semanticLabel: label,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedSwitcher(
                duration: KMotion.base,
                transitionBuilder: (child, a) => ScaleTransition(
                  scale: CurvedAnimation(parent: a, curve: KMotion.overshoot),
                  child: FadeTransition(opacity: a, child: child),
                ),
                child: Icon(icon, key: ValueKey(icon), size: KSize.icon, color: c.ink),
              ),
              const SizedBox(height: 4),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: KText.caption.copyWith(fontSize: 12, color: c.ink, fontWeight: active ? FontWeight.w600 : null),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ------------------------------------------------------------------ states

class _SeriesSkeleton extends StatelessWidget {
  const _SeriesSkeleton();

  @override
  Widget build(BuildContext context) {
    return Shimmer(
      child: ListView(
        physics: const NeverScrollableScrollPhysics(),
        padding: EdgeInsets.zero,
        children: [
          const Skeleton(height: _headerHeight, radius: 0),
          Padding(
            padding: const EdgeInsets.all(KSpace.gutter),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Skeleton.line(width: 160, height: 18),
                const SizedBox(height: KSpace.s3),
                const Skeleton.line(width: 260, height: 26),
                const SizedBox(height: KSpace.s3),
                const Skeleton.line(width: 220),
                const SizedBox(height: KSpace.s4),
                const Skeleton(height: KSize.buttonHeight),
                const SizedBox(height: KSpace.s6),
                for (var i = 0; i < 4; i++)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: KSpace.s2),
                    child: Row(
                      children: [
                        Skeleton(width: 64, height: 88, radius: 10),
                        SizedBox(width: KSpace.s3),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Skeleton.line(width: 180, height: 14),
                            SizedBox(height: 8),
                            Skeleton.line(width: 100),
                          ],
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _NotFound extends StatelessWidget {
  const _NotFound({required this.message});
  final String message;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(KSpace.s8),
        child: Text(
          message,
          textAlign: TextAlign.center,
          style: KText.body.copyWith(color: c.inkMuted),
        ),
      ),
    );
  }
}

// ------------------------------------------------------------------ trailer

/// Full-screen trailer (black). Uses the shared [VideoPool] with a
/// stand-in episode so it counts toward the 3-controller limit.
class _TrailerPage extends StatefulWidget {
  const _TrailerPage({required this.series});
  final Series series;

  @override
  State<_TrailerPage> createState() => _TrailerPageState();
}

class _TrailerPageState extends State<_TrailerPage> {
  late final Episode _ep = Episode(
    id: 'trailer:${widget.series.id}',
    seriesId: widget.series.id,
    episodeNumber: 0,
    title: widget.series.title,
    titleEn: widget.series.titleEn,
    videoUrl: widget.series.trailerUrl,
    durationSec: 0,
    publishAt: DateTime.utc(2000),
    poster: widget.series.poster,
  );
  late final VideoPool _pool = context.read<VideoPool>();
  VideoPlayerController? _c;
  bool _error = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() => _error = false);
    try {
      final c = await _pool.episode(_ep);
      if (!mounted) return;
      await c.seekTo(Duration.zero);
      await c.play();
      if (mounted) setState(() => _c = c);
    } catch (_) {
      if (mounted) setState(() => _error = true);
    }
  }

  void _toggle() {
    final c = _c;
    if (c == null) return;
    if (c.value.isPlaying) {
      c.pause();
    } else {
      if (c.value.isCompleted) c.seekTo(Duration.zero);
      c.play();
    }
    setState(() {});
  }

  @override
  void dispose() {
    _pool.release(_ep.id);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = _c;
    final top = MediaQuery.paddingOf(context).top;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          fit: StackFit.expand,
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _toggle,
              child: c == null
                  ? KImage(widget.series.poster, seed: widget.series.id)
                  : RepaintBoundary(child: _FittedVideo(controller: c)),
            ),
            if (_error)
              Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(s.videoError, style: KText.body.copyWith(color: Colors.white)),
                    const SizedBox(height: KSpace.s3),
                    KButton(label: s.retry, variant: KButtonVariant.light, expand: false, onTap: _load),
                  ],
                ),
              ),
            if (c != null)
              ValueListenableBuilder<VideoPlayerValue>(
                valueListenable: c,
                builder: (context, v, _) => IgnorePointer(
                  child: AnimatedOpacity(
                    opacity: v.isPlaying ? 0 : 1,
                    duration: KMotion.base,
                    child: Center(
                      child: Container(
                        width: 72,
                        height: 72,
                        decoration: const BoxDecoration(color: Color(0x66000000), shape: BoxShape.circle),
                        child: Icon(
                          v.isCompleted ? Icons.replay_rounded : Icons.play_arrow_rounded,
                          size: 40,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            Positioned(
              top: top + 4,
              left: 12,
              right: 12,
              child: Row(
                children: [
                  KIconButton(
                    icon: Icons.close_rounded,
                    onVideo: true,
                    semanticLabel: s.close,
                    onTap: () => Navigator.of(context).maybePop(),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      s.dotJoin([s.trailerLabel, widget.series.titleFor(s.lang)]),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: KText.caption.copyWith(color: Colors.white, fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),
            if (c != null)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: ValueListenableBuilder<VideoPlayerValue>(
                  valueListenable: c,
                  builder: (context, v, _) {
                    final d = v.duration.inMilliseconds;
                    return ProgressLine(
                      value: d == 0 ? 0 : v.position.inMilliseconds / d,
                      height: 3,
                      track: const Color(0x33FFFFFF),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Fills the screen with a vertical video; letterboxes wide (16:9) ones.
class _FittedVideo extends StatelessWidget {
  const _FittedVideo({required this.controller});
  final VideoPlayerController controller;

  @override
  Widget build(BuildContext context) {
    final ar = controller.value.aspectRatio;
    final wide = ar > 0.8;
    return ColoredBox(
      color: Colors.black,
      child: SizedBox.expand(
        child: FittedBox(
          fit: wide ? BoxFit.contain : BoxFit.cover,
          clipBehavior: Clip.hardEdge,
          child: SizedBox(width: 1000 * ar, height: 1000, child: VideoPlayer(controller)),
        ),
      ),
    );
  }
}
