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

/// Height of the fixed top bar below the status bar.
const double _barHeight = 60;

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

  /// 0 → the Continue button is in view, 1 → it has scrolled under the top
  /// bar. Drives the bar's compact play pill so the two never show together.
  final _ctaGone = ValueNotifier<double>(0);
  final _ctaKey = GlobalKey();
  UserPrefs? _prefs;
  ModalRoute<dynamic>? _route;
  bool _downloadRunning = false;

  /// Watched episodes before the one to continue start folded away, so the
  /// next episode sits right under the "Episodes" heading.
  bool _showEarlier = false;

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

    // Fade the pill in only once the CTA's bottom edge is under the bar.
    final cta = _ctaKey.currentContext?.findRenderObject() as RenderBox?;
    final page = context.findRenderObject() as RenderBox?;
    double gone;
    if (cta != null && cta.attached && cta.hasSize && page != null) {
      final bottom = cta.localToGlobal(Offset(0, cta.size.height), ancestor: page).dy;
      gone = ((top + _barHeight - bottom) / 24).clamp(0.0, 1.0);
    } else {
      // Not laid out: either no CTA, or scrolled far enough that the list
      // dropped it (it sits below the poster, so past the poster = gone).
      gone = _scroll.offset > _headerHeight ? 1 : 0;
    }
    if (gone != _ctaGone.value) _ctaGone.value = gone;
  }

  @override
  void dispose() {
    _prefs?.removeListener(_onPrefs);
    _scroll.dispose();
    _collapsed.dispose();
    _ctaGone.dispose();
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

    final cta = series == null ? null : _Cta.of(catalog, prefs, series);

    Widget body;
    if (series == null) {
      body = catalog.isReady ? _NotFound(message: s.seriesNotFound) : const _SeriesSkeleton();
    } else {
      body = _buildContent(context, s, c, catalog, access, prefs, series, cta!);
    }
    final ctaEp = cta?.episode;

    return Scaffold(
      backgroundColor: c.bg,
      body: Stack(
        children: [
          // Tablets / foldables: a centred phone-width column.
          Positioned.fill(child: KContentWidth(child: body)),
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            child: _TopBar(
              collapsed: _collapsed,
              ctaGone: _ctaGone,
              title: series?.titleFor(s.lang) ?? '',
              onBack: () => Navigator.of(context).maybePop(),
              backLabel: s.back,
              playLabel: ctaEp == null ? null : s.epShort(ctaEp.episodeNumber),
              playSemanticLabel: ctaEp == null ? null : _ctaLabel(s, cta!),
              onPlay: ctaEp == null ? null : () => AppNav.openPlayer(context, ctaEp.id),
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
    _Cta cta,
  ) {
    final lang = s.lang;
    final episodes = cta.episodes;
    final started = cta.started;
    final first = episodes.isEmpty ? null : episodes.first;
    final ctaEp = cta.episode;
    // The episode the CTA plays is the one to highlight (in progress or next up).
    final highlightId = started ? ctaEp?.id : null;
    final ctaIndex = ctaEp == null ? -1 : episodes.indexWhere((e) => e.id == ctaEp.id);
    // Fold the watched run before it (keep one row of context above it).
    // The fold stays open once unfolded and is not re-applied while the page
    // is open. If the player was opened for a folded episode some other way
    // (e.g. a deep link), its Hero has no target here on the way back and the
    // transition simply snaps; accepted as a rare path.
    final hidden = !_showEarlier && started && ctaIndex > 2 ? ctaIndex - 1 : 0;
    final shown = hidden == 0 ? episodes : episodes.sublist(hidden);
    final description = series.descriptionFor(lang).trim();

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
              if (series.exclusive || series.appOnly || series.newEpDaily)
                Padding(
                  padding: const EdgeInsets.only(bottom: KSpace.s3),
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      if (series.exclusive) ExclusiveBadge(s.premiumExclusiveBadge),
                      // Same App-only treatment as the Search code-match card.
                      if (series.appOnly) KBadge(s.appOnlyBadge, tone: KBadgeTone.accent),
                      if (series.newEpDaily) KBadge(s.newEpDailyBadge, tone: KBadgeTone.surface),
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
              if (series.exclusive && !access.isPremium) ...[
                const SizedBox(height: KSpace.s1),
                Text(
                  s.exclusiveSeriesNote,
                  style: KText.caption.copyWith(color: c.ink, fontWeight: FontWeight.w600, height: 19.5 / 13),
                ),
              ],
              if (description.isNotEmpty) ...[const SizedBox(height: KSpace.s3), _Synopsis(text: description)],
              const SizedBox(height: KSpace.s3),
              if (ctaEp != null)
                KButton(
                  key: _ctaKey,
                  label: _ctaLabel(s, cta),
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
              if (hidden > 0)
                _EarlierEpisodes(
                  label: s.showEarlierEpisodes(hidden),
                  onTap: () => setState(() => _showEarlier = true),
                ),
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
            itemCount: shown.length,
            itemBuilder: (context, i) {
              final e = shown[i];
              return EpisodeRow(
                episode: e,
                info: EpisodeRowInfo.of(s, e, prefs, access),
                title: s.numberedTitle(e.episodeNumber, e.titleFor(lang)),
                highlight: e.id == highlightId,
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

String _ctaLabel(S s, _Cta cta) {
  final n = cta.episode!.episodeNumber;
  return cta.started ? s.continueEpisode(n) : s.playEpisode(n);
}

/// The episode the page's play actions open: where the viewer left off, or
/// episode 1 for a series they have not started.
class _Cta {
  const _Cta({required this.episodes, required this.episode, required this.started});

  final List<Episode> episodes;
  final Episode? episode;
  final bool started;

  static _Cta of(Catalog catalog, UserPrefs prefs, Series series) {
    final episodes = catalog.episodesOf(series.id);
    final started = episodes.any((e) => prefs.isCompleted(e.id) || prefs.positionOf(e.id) > Duration.zero);
    final first = episodes.isEmpty ? null : episodes.first;
    return _Cta(
      episodes: episodes,
      episode: started ? catalog.resumeEpisode(series.id, prefs) : first,
      started: started,
    );
  }
}

/// Logline under the stats: 3 lines, then a More / Less toggle when it is
/// longer than that.
class _Synopsis extends StatefulWidget {
  const _Synopsis({required this.text});
  final String text;

  @override
  State<_Synopsis> createState() => _SynopsisState();
}

class _SynopsisState extends State<_Synopsis> {
  static const _lines = 3;
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.colors;
    final style = KText.body.copyWith(color: c.ink.withValues(alpha: 0.8));
    return LayoutBuilder(
      builder: (context, box) {
        final painter = TextPainter(
          text: TextSpan(text: widget.text, style: style),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          maxLines: _lines,
        )..layout(maxWidth: box.maxWidth);
        final overflows = painter.didExceedMaxLines;
        painter.dispose();
        final text = AnimatedSize(
          duration: context.reduceMotion ? Duration.zero : KMotion.base,
          curve: KMotion.easeOut,
          alignment: Alignment.topCenter,
          child: Text(
            widget.text,
            maxLines: _open ? null : _lines,
            overflow: _open ? TextOverflow.clip : TextOverflow.ellipsis,
            style: style,
          ),
        );
        if (!overflows) return text;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            text,
            // 48 dp hit area; pulled up so the link sits close to the text.
            Transform.translate(
              offset: const Offset(-KSpace.s3, -6),
              child: Pressable(
                onTap: () => setState(() => _open = !_open),
                semanticLabel: _open ? s.less : s.more,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: KSize.tapTarget, minWidth: KSize.tapTarget),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: KSpace.s3),
                    child: Align(
                      widthFactor: 1,
                      heightFactor: 1,
                      child: Text(
                        _open ? s.less : s.more,
                        style: KText.caption.copyWith(color: c.primary, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// "Show 7 earlier episodes": unfolds the watched run above the next episode.
class _EarlierEpisodes extends StatelessWidget {
  const _EarlierEpisodes({required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Pressable(
      onTap: onTap,
      scale: 0.98,
      semanticLabel: label,
      child: Container(
        constraints: const BoxConstraints(minHeight: KSize.tapTarget),
        margin: const EdgeInsets.only(bottom: KSpace.s1),
        padding: const EdgeInsets.symmetric(horizontal: KSpace.s3, vertical: KSpace.s2),
        decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(KRadius.md)),
        child: Row(
          children: [
            Icon(Icons.expand_more_rounded, size: 22, color: c.ink),
            const SizedBox(width: KSpace.s2),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: KText.caption.copyWith(color: c.ink, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      ),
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
            // Flies the shelf thumbnail (already decoded), not a loading box.
            flightShuttleBuilder: thumbFlightShuttle,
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
              // 36 high pill inside a 48 dp hit area (6 above and below).
              bottom: KSpace.gutter - 6,
              child: Pressable(
                onTap: onTrailer,
                semanticLabel: trailerLabel,
                child: Container(
                  margin: const EdgeInsets.symmetric(vertical: 6),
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
  const _TopBar({
    required this.collapsed,
    required this.ctaGone,
    required this.title,
    required this.onBack,
    required this.backLabel,
    this.playLabel,
    this.playSemanticLabel,
    this.onPlay,
  });

  final ValueNotifier<double> collapsed;
  final ValueNotifier<double> ctaGone;
  final String title;
  final VoidCallback onBack;
  final String backLabel;

  /// Compact play pill ("Ep 9") shown once the Continue button has scrolled away.
  final String? playLabel;
  final String? playSemanticLabel;
  final VoidCallback? onPlay;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final top = MediaQuery.paddingOf(context).top;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return ListenableBuilder(
      listenable: Listenable.merge([collapsed, ctaGone]),
      builder: (context, _) {
        final t = collapsed.value;
        // The pill needs the bar behind it and the Continue button gone.
        final pill = t < ctaGone.value ? t : ctaGone.value;
        final style = t > 0.5 && !isDark ? SystemUiOverlayStyle.dark : SystemUiOverlayStyle.light;
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: style.copyWith(statusBarColor: Colors.transparent),
          child: SizedBox(
            height: top + _barHeight,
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
                          // 60% black + a faint light rim so it reads on dark, busy art.
                          decoration: BoxDecoration(
                            color: Color.lerp(const Color(0x99000000), c.surface, t),
                            shape: BoxShape.circle,
                            border: Border.all(color: Color.lerp(const Color(0x40FFFFFF), c.surface, t)!),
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
                      if (playLabel != null && onPlay != null) ...[
                        const SizedBox(width: KSpace.s2),
                        IgnorePointer(
                          ignoring: pill < 0.5,
                          child: ExcludeSemantics(
                            excluding: pill < 0.5,
                            child: Opacity(
                              opacity: pill,
                              child: Pressable(
                                onTap: onPlay,
                                semanticLabel: playSemanticLabel ?? playLabel,
                                child: SizedBox(
                                  height: KSize.tapTarget,
                                  child: Center(
                                    child: Container(
                                      height: KSize.chipHeight,
                                      padding: const EdgeInsets.only(left: 10, right: 14),
                                      decoration: BoxDecoration(
                                        color: c.primary,
                                        borderRadius: BorderRadius.circular(KRadius.full),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(Icons.play_arrow_rounded, size: 20, color: c.onPrimary),
                                          const SizedBox(width: 4),
                                          Text(
                                            playLabel!,
                                            maxLines: 1,
                                            style: KText.caption.copyWith(
                                              fontWeight: FontWeight.w600,
                                              color: c.onPrimary,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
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
