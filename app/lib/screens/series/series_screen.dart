import 'dart:async';
import 'dart:math' as math;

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
import '../onboarding/legal_notice.dart';
import 'episode_row.dart';

/// Height of the fixed top bar below the status bar.
const double _barHeight = 60;

/// How far the title block rises into the poster (it melts into the page).
const double _overlap = 76;

/// Poster height: ~36 % of the screen (mockup 303 of 844).
double _posterHeight(BuildContext context) => (MediaQuery.sizeOf(context).height * 0.36).clamp(260.0, 420.0);

/// Screen 06 — series page (Jump Cut, follows the theme: paper by default).
///
/// The poster fades into the page, the title block (badges, Rozha title with
/// a saffron flourish, meta, logline) rises into it, then the big gradient
/// Continue button with its watched-so-far band, My List / Download / Share,
/// and the episode list on THE STORY SPINE: what you watched (on Instagram
/// too), where you are (the ember), what's next (ad batches dashed, Premium
/// in gold). A compact play pill takes over in the top bar once the Continue
/// button scrolls away (sticky continue).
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
  /// next episode sits right under the actions.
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
    final header = _posterHeight(context) - _overlap;
    final start = header - top - 72;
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
      gone = _scroll.offset > header ? 1 : 0;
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
    // No Premium on this platform: no "get Premium" in the messages.
    final limitMsg = access.premiumAvailable
        ? s.downloadLimit(AppConfig.freeDownloadLimit)
        : s.downloadLimitBasic(AppConfig.freeDownloadLimit);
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
      AppNav.toast(context, limitMsg);
      return;
    }
    _downloadRunning = true;
    AppNav.toast(context, s.downloadStarted);
    try {
      for (final e in pending) {
        final r = await downloads.download(e);
        if (!mounted) return;
        if (r == DownloadResult.limitReached) {
          AppNav.toast(context, limitMsg);
          return;
        }
        if (r == DownloadResult.locked) {
          AppNav.toast(context, access.premiumAvailable ? s.downloadLocked : s.downloadLockedAd);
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
          // Paper grain over the whole page (skipped on dark).
          const Positioned.fill(child: KGrain()),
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
    final ctaIndex = ctaEp == null ? -1 : episodes.indexWhere((e) => e.id == ctaEp.id);
    // Fold the watched run before it (keep one row of context above it).
    // The fold stays open once unfolded and is not re-applied while the page
    // is open. If the player was opened for a folded episode some other way
    // (e.g. a deep link), its Hero has no target here on the way back and the
    // transition simply snaps; accepted as a rare path.
    final hidden = !_showEarlier && started && ctaIndex > 2 ? ctaIndex - 1 : 0;
    final description = series.descriptionFor(lang).trim();
    final genre = catalog.genreOfSeries(series);
    final watchedCount = episodes.where((e) => prefs.isCompleted(e.id)).length;
    final spine = _Spine.of(episodes, ctaIndex, prefs, access);

    // Rows: optional "show earlier" fold, then episodes with the "only on
    // the app from here" divider above the first app-only part.
    final items = <_Item>[];
    if (hidden > 0) items.add(const _Item.fold());
    for (var i = hidden; i < episodes.length; i++) {
      if (i == spine.appOnlyFrom && i > 0) items.add(_Item.divider(i));
      items.add(_Item.episode(i));
    }
    final scaler = MediaQuery.textScalerOf(context);
    final rowH = math.max(104.0, 8 + scaler.scale(22.5) * 2 + 2 + scaler.scale(19.5));

    return CustomScrollView(
      controller: _scroll,
      slivers: [
        SliverToBoxAdapter(
          child: _Header(
            series: series,
            trailerLabel: series.hasTrailer ? s.trailerLabel : null,
            onTrailer: () => _openTrailer(series),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (series.exclusive || series.appOnly || series.newEpDaily)
                  Padding(
                    padding: const EdgeInsets.only(bottom: KSpace.s2),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        if (series.exclusive) ExclusiveBadge(s.premiumExclusiveBadge),
                        // Same App-only treatment as the Search code-match card.
                        if (series.appOnly) KBadge(s.appOnlyBadge, tone: KBadgeTone.accent),
                        if (series.newEpDaily) KBadge(s.newEpDailyBadge, tone: KBadgeTone.surface),
                      ],
                    ),
                  ),
                KDisplayText(series.titleFor(lang), style: KText.marquee.copyWith(color: c.ink)),
                const ExcludeSemantics(child: _Flourish()),
                const SizedBox(height: 4),
                KMetaLine([
                  genre?.titleFor(lang) ?? '',
                  s.episodesCount(catalog.episodeCount(series)),
                  s.viewsCount(series.views),
                ], style: KText.caption.copyWith(color: c.inkMuted)),
                if (series.exclusive && !access.isPremium) ...[
                  const SizedBox(height: KSpace.s1),
                  Text(
                    s.exclusiveSeriesNote,
                    style: KText.caption.copyWith(color: c.goldText, fontWeight: FontWeight.w600),
                  ),
                ],
                if (description.isNotEmpty) ...[const SizedBox(height: KSpace.s2), _Synopsis(text: description)],
                const SizedBox(height: 14),
                if (ctaEp != null)
                  _ContinueButton(
                    key: _ctaKey,
                    label: _ctaLabel(s, cta),
                    watched: episodes.isEmpty ? 0 : watchedCount / episodes.length,
                    onTap: () => AppNav.openPlayer(context, ctaEp.id),
                  ),
                const SizedBox(height: KSpace.s2),
                _Actions(
                  series: series,
                  episodes: episodes,
                  shareEpisode: ctaEp ?? first,
                  onMyList: () => _toggleMyList(s),
                  onDownload: () => _download(s, episodes),
                ),
                // A series link on first open skips setup and lands here.
                const LegalNotice(acceptOnLeave: true, padding: EdgeInsets.only(top: KSpace.s2)),
                const SizedBox(height: 6),
              ],
            ),
          ),
        ),
        SliverPadding(
          padding: EdgeInsets.only(bottom: KSpace.s6 + MediaQuery.paddingOf(context).bottom),
          sliver: SliverList.builder(
            itemCount: items.length,
            itemBuilder: (context, k) {
              final item = items[k];
              switch (item.kind) {
                case _ItemKind.fold:
                  return Padding(
                    padding: const EdgeInsets.fromLTRB(KSpace.gutter, 0, KSpace.gutter, KSpace.s2),
                    child: _EarlierEpisodes(
                      label: s.showEarlierEpisodes(hidden),
                      onTap: () => setState(() => _showEarlier = true),
                    ),
                  );
                case _ItemKind.divider:
                  return _AppOnlyDivider(line: spine.lineBefore(item.index), label: s.appOnlyFromHere);
                case _ItemKind.episode:
                  final i = item.index;
                  final e = episodes[i];
                  return SizedBox(
                    height: rowH,
                    child: EpisodeRow(
                      episode: e,
                      info: EpisodeRowInfo.of(
                        s,
                        e,
                        prefs,
                        access,
                        adBatchSize: spine.batchLeadSize[i],
                        onInstagram: spine.appOnlyFrom > 0 && i < spine.appOnlyFrom,
                      ),
                      title: s.numberedTitle(e.episodeNumber, e.titleFor(lang)),
                      highlight: started && i == ctaIndex,
                      heroTag: HeroTags.episode(e.id),
                      thumbSize: const Size(KSize.rowThumbW, KSize.rowThumbH),
                      shadow: true,
                      leading: Padding(
                        padding: const EdgeInsets.only(left: 8),
                        child: SpineGutter(
                          node: spine.nodes[i],
                          // Rows folded away above still continue the line.
                          above: i == 0 ? SpineLine.none : spine.lineBefore(i),
                          below: i == episodes.length - 1 ? SpineLine.none : spine.lineBefore(i + 1),
                        ),
                      ),
                      onTap: () => AppNav.openPlayer(context, e.id),
                    ),
                  );
              }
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

// ------------------------------------------------------------------ spine

/// The story spine for a series, worked out once per build from prefs +
/// access (read only: no rule changes). Index = episode index.
class _Spine {
  _Spine({
    required this.nodes,
    required this.batchOf,
    required this.batchLeadSize,
    required this.cta,
    required this.appOnlyFrom,
  });

  final List<SpineState> nodes;

  /// Ad-batch group per episode (-1 = not in a still-locked ad batch).
  final List<int> batchOf;

  /// Size of the ad batch an episode leads ("1 ad unlocks 3"), else null.
  final List<int?> batchLeadSize;
  final int cta;

  /// Index of the first app-only part (the first `fromInstagram` episode),
  /// or -1. Parts before it ran on Instagram.
  final int appOnlyFrom;

  static _Spine of(List<Episode> episodes, int cta, UserPrefs prefs, AccessController access) {
    final n = episodes.length;
    final appOnlyFrom = episodes.indexWhere((e) => e.fromInstagram);
    final batchOf = List<int>.filled(n, -1);
    final lead = List<int?>.filled(n, null);
    final index = {for (var i = 0; i < n; i++) episodes[i].id: i};
    var group = 0;
    for (var i = 0; i < n; i++) {
      final e = episodes[i];
      if (batchOf[i] >= 0 || access.gate(e) != Gate.adOrPremium) continue;
      // What one ad on this part would open (the same rule the unlock uses),
      // counting only parts that are still locked.
      final ids = [
        for (final b in access.adBatch(e))
          if (access.gate(b) == Gate.adOrPremium) b.id,
      ];
      for (final id in ids) {
        final j = index[id];
        if (j != null && batchOf[j] < 0) batchOf[j] = group;
      }
      batchOf[i] = group;
      lead[i] = ids.isEmpty ? 1 : ids.length;
      group++;
    }
    final nodes = <SpineState>[
      for (var i = 0; i < n; i++)
        if (i == cta)
          SpineState.current
        else if (prefs.isCompleted(episodes[i].id) || (appOnlyFrom > 0 && i < appOnlyFrom && i < cta))
          SpineState.watched
        else
          switch (access.gate(episodes[i])) {
            Gate.open => SpineState.open,
            Gate.adOrPremium => SpineState.ad,
            Gate.premiumOnly => SpineState.premium,
            Gate.hidden => SpineState.upcoming,
          },
    ];
    return _Spine(nodes: nodes, batchOf: batchOf, batchLeadSize: lead, cta: cta, appOnlyFrom: appOnlyFrom);
  }

  /// The line joining episode [i - 1] to episode [i]: done up to the
  /// current part, dashed inside one ad batch, plain after.
  SpineLine lineBefore(int i) {
    if (i <= 0) return SpineLine.none;
    if (cta >= 0 && i <= cta) return SpineLine.done;
    if (batchOf[i] >= 0 && batchOf[i] == batchOf[i - 1]) return SpineLine.batch;
    return SpineLine.todo;
  }
}

enum _ItemKind { fold, divider, episode }

class _Item {
  const _Item.fold() : kind = _ItemKind.fold, index = -1;
  const _Item.divider(this.index) : kind = _ItemKind.divider;
  const _Item.episode(this.index) : kind = _ItemKind.episode;

  final _ItemKind kind;

  /// Episode index (divider: the episode below it).
  final int index;
}

/// "ONLY ON THE APP FROM HERE": a 40 dp row on the spine with a saffron
/// kicker and a hairline running to the edge.
class _AppOnlyDivider extends StatelessWidget {
  const _AppOnlyDivider({required this.line, required this.label});

  final SpineLine line;
  final String label;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final lineColor = line == SpineLine.done ? c.primary : c.border;
    return Semantics(
      header: true,
      child: SizedBox(
        // The spine line runs through it: a bounded height (grows with text).
        height: math.max(40, MediaQuery.textScalerOf(context).scale(19.5) * 2 + 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.only(left: 8),
              child: SizedBox(
                width: 32,
                child: Center(
                  child: SizedBox(width: 2, child: ColoredBox(color: lineColor)),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: KText.forText(KText.kickerSmall.copyWith(fontSize: 13, color: c.primary), label),
                ),
              ),
            ),
            SizedBox(
              width: 54,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 0, KSpace.gutter, 0),
                child: Center(
                  child: SizedBox(
                    height: 1,
                    width: double.infinity,
                    child: ColoredBox(color: c.primary.withValues(alpha: 0.7)),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ------------------------------------------------------------------ title block

/// The saffron brush flourish under the title (two soft strokes).
class _Flourish extends StatelessWidget {
  const _Flourish();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 2),
    child: CustomPaint(size: const Size(132, 12), painter: _FlourishPainter(context.colors.ember)),
  );
}

class _FlourishPainter extends CustomPainter {
  _FlourishPainter(this.ember);
  final Color ember;

  @override
  void paint(Canvas canvas, Size size) {
    final a = Paint()
      ..color = ember.withValues(alpha: 0.9)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round;
    final b = Paint()
      ..color = const Color(0xB3F4A23E)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.1
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(
      Path()
        ..moveTo(2, 8.2)
        ..cubicTo(24, 3.6, 52, 2.4, 78, 4.2)
        ..cubicTo(104, 6, 118, 7.6, 130, 3.6),
      a,
    );
    canvas.drawPath(
      Path()
        ..moveTo(14, 10.2)
        ..quadraticBezierTo(59, 6.6, 104, 8.4),
      b,
    );
  }

  @override
  bool shouldRepaint(_FlourishPainter old) => old.ember != ember;
}

/// THE play CTA (gradient, 56 dp) with a thin band along its bottom edge:
/// how much of the series is watched.
class _ContinueButton extends StatelessWidget {
  const _ContinueButton({super.key, required this.label, required this.watched, required this.onTap});

  final String label;
  final double watched;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        KButton(label: label, variant: KButtonVariant.play, height: KSize.ctaHeight, onTap: onTap),
        if (watched > 0)
          Positioned(
            left: 28,
            right: 28,
            bottom: 7,
            height: 3,
            child: IgnorePointer(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(2),
                child: ColoredBox(
                  color: const Color(0x1F1B1712),
                  child: FractionallySizedBox(
                    alignment: Alignment.centerLeft,
                    widthFactor: watched.clamp(0.0, 1.0),
                    child: const ColoredBox(color: Color(0x731B1712)),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Logline under the meta: 3 lines, then a More / Less toggle when it is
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
    final style = KText.forText(
      KText.body.copyWith(color: c.isLight ? const Color(0xFF3D3630) : c.ink.withValues(alpha: 0.82)),
      widget.text,
    );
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
                        style: KText.caption.copyWith(fontSize: 14, color: c.primary, fontWeight: FontWeight.w600),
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
        padding: const EdgeInsets.symmetric(horizontal: KSpace.s3, vertical: KSpace.s2),
        decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(KRadius.full)),
        child: Row(
          children: [
            Icon(Icons.expand_more_rounded, size: 22, color: c.primary),
            const SizedBox(width: KSpace.s2),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: KText.caption.copyWith(fontSize: 14, color: c.ink, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ------------------------------------------------------------------ header

/// The poster melting into the page: the art at full height under a soft
/// top scrim (back button) and a fade into `c.bg` over its lower 72 %, so
/// the title block ([child]) rises into it with no hard edge. One box, so
/// the title paints over the art (slivers would paint the other way round).
class _Header extends StatelessWidget {
  const _Header({required this.series, required this.trailerLabel, required this.onTrailer, required this.child});

  final Series series;
  final String? trailerLabel;
  final VoidCallback onTrailer;

  /// The title block, CTA and actions.
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final h = _posterHeight(context);
    final box = h - _overlap;
    final width = math.min(MediaQuery.sizeOf(context).width, KContentWidth.maxWidth);
    return Stack(
      children: [
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          // 2 dp short of the fade's end: no anti-aliased seam at the foot.
          height: h - 2,
          child: Hero(
            tag: HeroTags.series(series.id),
            // Flies the shelf thumbnail (already decoded), not a loading box.
            flightShuttleBuilder: thumbFlightShuttle,
            child: KImage(
              series.poster,
              seed: series.id,
              // Biased up: portrait art keeps its subject (faces, sky) in the
              // upper half; the lower part melts into the page.
              alignment: const Alignment(0, -0.78),
              placeholderColor: c.surface,
              cacheWidth: KImage.cacheWidthFor(context, width),
            ),
          ),
        ),
        // Soft scrim only where chrome sits: the back button.
        const Positioned(
          left: 0,
          right: 0,
          top: 0,
          height: 120,
          child: IgnorePointer(
            child: DecoratedBox(decoration: BoxDecoration(gradient: KScrim.top)),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          top: h * 0.28,
          height: h * 0.72 + 1,
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [c.bg.withAlpha(0), c.bg.withAlpha(0x8C), c.bg.withAlpha(0xEB), c.bg],
                  stops: const [0, 0.36, 0.62, 0.84],
                ),
              ),
            ),
          ),
        ),
        // The page: starts [_overlap] above the poster's foot.
        Padding(padding: EdgeInsets.fromLTRB(KSpace.gutter, box, KSpace.gutter, 0), child: child),
        if (trailerLabel != null)
          Positioned(
            left: KSpace.gutter,
            // 40 high pill inside a 48 dp hit area, above the title block.
            top: box - 32 - KSize.tapTarget,
            child: Pressable(
              onTap: onTrailer,
              semanticLabel: trailerLabel,
              child: Container(
                margin: const EdgeInsets.symmetric(vertical: 4),
                height: 40,
                padding: const EdgeInsets.only(left: 10, right: 14),
                decoration: BoxDecoration(
                  color: const Color(0x8C000000),
                  borderRadius: BorderRadius.circular(KRadius.full),
                  border: Border.all(color: const Color(0x33FFFFFF)),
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
    );
  }
}

/// Fixed back button over the poster; a paper bar with the title fades in
/// once the poster has scrolled away, and a compact gradient play pill
/// ("Ep 9") once the Continue button has gone under it.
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
    return ListenableBuilder(
      listenable: Listenable.merge([collapsed, ctaGone]),
      builder: (context, _) {
        final t = collapsed.value;
        // The pill needs the bar behind it and the Continue button gone.
        final pill = t < ctaGone.value ? t : ctaGone.value;
        final style = t > 0.5 && c.isLight ? SystemUiOverlayStyle.dark : SystemUiOverlayStyle.light;
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: style.copyWith(statusBarColor: Colors.transparent),
          child: SizedBox(
            height: top + _barHeight,
            child: Stack(
              children: [
                Positioned.fill(
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: c.bg.withValues(alpha: t),
                        border: Border(
                          bottom: BorderSide(color: c.border.withValues(alpha: t)),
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
                          // Black 40 % disc on the art; the surface once the bar is in.
                          decoration: BoxDecoration(
                            color: Color.lerp(const Color(0x66000000), c.surface, t),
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
                              style: KText.forText(KText.heading.copyWith(color: c.ink), title),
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
                                strongHaptic: true,
                                semanticLabel: playSemanticLabel ?? playLabel,
                                child: SizedBox(
                                  height: KSize.tapTarget,
                                  child: Center(
                                    child: Container(
                                      height: KSize.chipHeight + 4,
                                      padding: const EdgeInsets.only(left: 10, right: 16),
                                      decoration: BoxDecoration(
                                        gradient: KGradients.play,
                                        borderRadius: BorderRadius.circular(KRadius.full),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          const Icon(Icons.play_arrow_rounded, size: 20, color: KAccent.onPlay),
                                          const SizedBox(width: 4),
                                          Text(
                                            playLabel!,
                                            maxLines: 1,
                                            style: KText.caption.copyWith(
                                              fontSize: 14,
                                              fontWeight: FontWeight.w600,
                                              color: KAccent.onPlay,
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
    final inList = context.select<UserPrefs, bool>((p) => p.inMyList(series.id));
    final downloads = context.watch<DownloadService>();
    final access = context.read<AccessController>();

    final candidates = episodes.where((e) => access.canPlay(e) && downloads.canDownload(e)).toList();
    final running = candidates.where((e) => downloads.isDownloading(e.id)).toList();
    final busy = running.isNotEmpty;
    final allDone = candidates.isNotEmpty && candidates.every((e) => downloads.isDownloaded(e.id));
    final dlLabel = busy
        ? s.downloading
        : allDone
        ? s.downloaded
        : s.download;

    return Row(
      children: [
        _Action(
          label: s.myList,
          active: inList,
          onTap: onMyList,
          icon: _BookmarkGlyph(filled: inList),
        ),
        _Action(
          label: dlLabel,
          onTap: onDownload,
          icon: _DownloadGlyph(
            busy: busy,
            done: allDone,
            progress: busy ? downloads.progressOf(running.first.id) : null,
          ),
        ),
        _Action(
          label: s.share,
          onTap: shareEpisode == null ? null : () => AppNav.showShareSheet(context, shareEpisode!.id),
          icon: Icon(Icons.ios_share_rounded, size: 22, color: context.colors.ink),
        ),
      ],
    );
  }
}

class _Action extends StatelessWidget {
  const _Action({required this.icon, required this.label, this.onTap, this.active = false});
  final Widget icon;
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
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 64),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: active ? c.primarySoft : (c.isLight ? c.surface : c.surfaceRaised),
                    shape: BoxShape.circle,
                  ),
                  alignment: Alignment.center,
                  child: icon,
                ),
                const SizedBox(height: 4),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: KText.caption.copyWith(color: active ? c.primary : c.inkMuted, fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Bookmark that fills bottom-up (220 ms) when saved, with a small check
/// popping in.
class _BookmarkGlyph extends StatelessWidget {
  const _BookmarkGlyph({required this.filled});
  final bool filled;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return SizedBox(
      width: 28,
      height: 28,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.center,
        children: [
          Icon(Icons.bookmark_border_rounded, size: 24, color: filled ? c.primary : c.ink),
          TweenAnimationBuilder<double>(
            tween: Tween(end: filled ? 1 : 0),
            duration: context.reduceMotion ? KMotion.micro : const Duration(milliseconds: 220),
            curve: KMotion.easeOut,
            builder: (context, t, child) => t == 0
                ? const SizedBox.shrink()
                : ClipRect(
                    child: Align(alignment: Alignment.bottomCenter, heightFactor: t, child: child),
                  ),
            child: Icon(Icons.bookmark_rounded, size: 24, color: c.primary),
          ),
          Positioned(
            right: -4,
            top: -2,
            child: PopIn(
              visible: filled,
              child: Container(
                width: 14,
                height: 14,
                decoration: BoxDecoration(color: c.primary, shape: BoxShape.circle),
                alignment: Alignment.center,
                child: Icon(Icons.check_rounded, size: 10, color: c.onPrimary),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Download arrow → a 24 dp progress ring while downloading → a check.
class _DownloadGlyph extends StatelessWidget {
  const _DownloadGlyph({required this.busy, required this.done, this.progress});
  final bool busy;
  final bool done;
  final double? progress;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final Widget child;
    if (busy) {
      child = SizedBox(
        key: const ValueKey('ring'),
        width: 24,
        height: 24,
        child: TweenAnimationBuilder<double>(
          tween: Tween(end: (progress ?? 0).clamp(0.0, 1.0)),
          duration: KMotion.base,
          builder: (context, v, _) => CustomPaint(painter: _RingPainter(v, c.primary, c.border)),
        ),
      );
    } else if (done) {
      child = Icon(Icons.download_done_rounded, key: const ValueKey('done'), size: 22, color: c.primary);
    } else {
      child = Icon(Icons.download_rounded, key: const ValueKey('dl'), size: 22, color: c.ink);
    }
    return AnimatedSwitcher(
      duration: KMotion.base,
      transitionBuilder: (child, a) => ScaleTransition(
        scale: CurvedAnimation(parent: a, curve: KMotion.overshoot),
        child: FadeTransition(opacity: a, child: child),
      ),
      child: child,
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter(this.value, this.color, this.track);
  final double value;
  final Color color;
  final Color track;

  @override
  void paint(Canvas canvas, Size size) {
    final r = Rect.fromLTWH(1.5, 1.5, size.width - 3, size.height - 3);
    canvas.drawArc(
      r,
      0,
      math.pi * 2,
      false,
      Paint()
        ..color = track
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3,
    );
    canvas.drawArc(
      r,
      -math.pi / 2,
      math.pi * 2 * value,
      false,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.value != value || old.color != color;
}

// ------------------------------------------------------------------ states

class _SeriesSkeleton extends StatelessWidget {
  const _SeriesSkeleton();

  @override
  Widget build(BuildContext context) {
    final h = _posterHeight(context);
    return Shimmer(
      child: ListView(
        physics: const NeverScrollableScrollPhysics(),
        padding: EdgeInsets.zero,
        children: [
          Skeleton(height: h - _overlap, radius: 0),
          Padding(
            padding: const EdgeInsets.all(KSpace.gutter),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Skeleton.line(width: 96, height: 20),
                const SizedBox(height: KSpace.s3),
                const Skeleton.line(width: 260, height: 30),
                const SizedBox(height: KSpace.s3),
                const Skeleton.line(width: 220),
                const SizedBox(height: KSpace.s4),
                const Skeleton(height: KSize.ctaHeight, radius: KRadius.full),
                const SizedBox(height: KSpace.s6),
                for (var i = 0; i < 4; i++)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: KSpace.s1),
                    child: Row(
                      children: [
                        SizedBox(width: 24),
                        Skeleton.card(width: KSize.rowThumbW, height: KSize.rowThumbH, radius: 14),
                        SizedBox(width: 14),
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
    return Center(
      child: KEmptyState(
        icon: Icons.auto_stories_outlined,
        illustration: const KahaniLogo(height: 56),
        message: message,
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
                    return EmberProgress(
                      value: d == 0 ? 0 : v.position.inMilliseconds / d,
                      height: 3,
                      radius: 0,
                      onVideo: true,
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
