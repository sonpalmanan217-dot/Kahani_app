import 'dart:math' as math;

import 'package:google_mobile_ads/google_mobile_ads.dart' show AdRequest, AdSize, BannerAd, BannerAdListener;
import 'package:material_ui/material_ui.dart' hide Thumb;
import 'package:provider/provider.dart';

import '../../app/routes.dart';
import '../../app/shell.dart';
import '../../config.dart';
import '../../design/widgets/widgets.dart';
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../services/ad_service.dart';
import '../../services/premium_service.dart';
import '../../state/catalog.dart';
import '../../state/rules.dart';
import '../../state/user_prefs.dart';
import '../insta/reel_code.dart';

/// Screen 05 · Home (tab body; the shell draws the tab bar).
///
/// Header (logo, streak, Premium), search field, genre chips that filter the
/// page in place, Today's pick, From Instagram · Part 2s, Continue watching,
/// a tasteful banner slot, genre shelves and New episodes.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _scroll = ScrollController();

  /// Selected genre chip (null = "For you").
  String? _genreId;
  int? _lastReselect;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _onReselect(int count) {
    final first = _lastReselect == null;
    if (_lastReselect == count) return;
    _lastReselect = count;
    if (first) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      if (_scroll.offset <= 0 && _genreId != null) {
        setState(() => _genreId = null);
        return;
      }
      if (context.reduceMotion) {
        _scroll.jumpTo(0);
      } else {
        _scroll.animateTo(0, duration: KMotion.slow, curve: KMotion.easeOut);
      }
    });
  }

  void _selectGenre(String? id) {
    if (_genreId == id) return;
    setState(() => _genreId = id);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    // Only content changes rebuild the page (not the loading flag).
    final catalog = context.read<Catalog>();
    context.select<Catalog, int>((x) => x.version);
    final ready = context.select<Catalog, bool>((x) => x.isReady);
    final offline = context.select<Catalog, bool>((x) => x.offline);
    final onHomeTab = context.select<ShellController, bool>((s) => s.tab == AppTab.home);
    _onReselect(context.select<ShellController, int>((s) => s.reselectCount));
    // New viewers (nothing watched yet) get the reel-code entry under search.
    final newViewer = context.select<UserPrefs, bool>((p) => !p.hasHistory);

    final empty = ready && catalog.series.isEmpty;
    // A genre chip may vanish after a refresh.
    final genreId = (_genreId != null && catalog.byGenre(_genreId!).isNotEmpty) ? _genreId : null;
    final tags = _HeroTagBook();

    final Widget body;
    if (!ready) {
      body = const _HomeSkeleton(key: ValueKey('skeleton'));
    } else if (empty) {
      body = _EmptyState(key: const ValueKey('empty'), offline: offline);
    } else if (genreId == null) {
      body = _ForYouSections(key: const ValueKey('for-you'), tags: tags);
    } else {
      body = _GenreSections(key: ValueKey('genre-$genreId'), genreId: genreId, tags: tags);
    }

    return HeroMode(
      enabled: onHomeTab,
      child: ColoredBox(
        color: c.bg,
        child: SafeArea(
          bottom: false,
          // Tablets / foldables: a centred phone-width column.
          child: KContentWidth(
            child: RefreshIndicator.adaptive(
              color: c.primary,
              backgroundColor: c.bg,
              displacement: 24,
              onRefresh: catalog.refresh,
              child: CustomScrollView(
                controller: _scroll,
                physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
                slivers: [
                  const SliverToBoxAdapter(child: _Header()),
                  const SliverToBoxAdapter(child: SizedBox(height: 18)),
                  const SliverToBoxAdapter(child: _SearchField()),
                  if (newViewer)
                    const SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(KSpace.gutter, 12, KSpace.gutter, 0),
                        child: ReelCodePrompt(),
                      ),
                    ),
                  // Chips draw 36 high in a 48 dp row: 6 of the 18 gap is inside it.
                  const SliverToBoxAdapter(child: SizedBox(height: 18 - _chipSlop)),
                  SliverToBoxAdapter(
                    child: ready && !empty
                        ? _GenreChips(selected: genreId, onSelect: _selectGenre)
                        : const _ChipsSkeleton(),
                  ),
                  if (offline && !empty)
                    const SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.only(top: 18 - _chipSlop),
                        child: _OfflineBanner(),
                      ),
                    ),
                  SliverToBoxAdapter(child: SizedBox(height: offline && !empty ? 18 : 18 - _chipSlop)),
                  SliverToBoxAdapter(
                    child: AnimatedSwitcher(
                      duration: KMotion.base,
                      switchInCurve: KMotion.easeOut,
                      switchOutCurve: Curves.easeIn,
                      layoutBuilder: (current, previous) =>
                          Stack(alignment: Alignment.topCenter, children: [...previous, ?current]),
                      child: body,
                    ),
                  ),
                  // Genre page: the series grid builds (and decodes) only the rows on screen.
                  if (ready && !empty && genreId != null) ...[
                    _SeriesGridSliver(series: catalog.byGenre(genreId)),
                    SliverToBoxAdapter(
                      child: _GenreLatest(key: ValueKey('genre-latest-$genreId'), genreId: genreId, tags: tags),
                    ),
                  ],
                  const SliverToBoxAdapter(child: SizedBox(height: KSpace.s8)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// =============================================================================
// Header + search + chips
// =============================================================================

class _Header extends StatelessWidget {
  const _Header();

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.colors;
    final streak = context.select<UserPrefs, int>((p) => p.streak.current);
    final premium = context.watch<PremiumService>();
    final showPremium = premium.available && !premium.isPremium;
    return Padding(
      padding: const EdgeInsets.fromLTRB(KSpace.gutter, 4, KSpace.gutter, 0),
      child: SizedBox(
        height: 44,
        child: LayoutBuilder(
          builder: (context, box) {
            // Narrow phone + large text: the Premium pill shrinks to its crown
            // so the wordmark never truncates.
            final scale = MediaQuery.textScalerOf(context).scale(1);
            final compactPremium = box.maxWidth < 300 * scale;
            return Row(
              children: [
                const KahaniLogo(height: 26),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    s.appName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    // The wordmark is a logo, not body copy: it does not scale with text size.
                    textScaler: TextScaler.noScaling,
                    style: KText.title.copyWith(fontSize: 24, height: 1.2, fontWeight: FontWeight.w700, color: c.ink),
                  ),
                ),
                const SizedBox(width: 8),
                StreakBadge(label: s.streakDays(streak), onTap: () => AppNav.switchTab(context, AppTab.profile)),
                if (showPremium) ...[
                  const SizedBox(width: 8),
                  PremiumPill(label: s.premium, compact: compactPremium, onTap: () => AppNav.openPremium(context)),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}

class _SearchField extends StatelessWidget {
  const _SearchField();

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: KSpace.gutter),
      child: Pressable(
        scale: 0.98,
        semanticLabel: s.searchHint,
        onTap: () => AppNav.openSearch(context),
        child: Container(
          height: KSize.searchHeight,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(KRadius.md)),
          child: Row(
            children: [
              Icon(Icons.search_rounded, size: 22, color: c.inkMuted),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  s.searchHint,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: KText.body.copyWith(fontSize: 14, color: c.inkMuted),
                ),
              ),
              const SizedBox(width: 10),
              const _CodeHintBadge(),
            ],
          ),
        ),
      ),
    );
  }
}

/// "K482" hint chip: white with hairline border, 12/600.
class _CodeHintBadge extends StatelessWidget {
  const _CodeHintBadge();

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: c.bg,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: c.border),
      ),
      child: Text(
        'K482',
        style: KText.caption.copyWith(fontSize: 12, fontWeight: FontWeight.w600, color: c.ink),
      ),
    );
  }
}

/// Half the difference between the 48 dp chip row and the 36 high chips.
const _chipSlop = (KSize.tapTarget - KSize.chipHeight) / 2;

/// Genre chips. The selected chip glides to the middle of the row (or as far
/// as the row can scroll), so it is never left cut off at the screen edge.
class _GenreChips extends StatefulWidget {
  const _GenreChips({required this.selected, required this.onSelect});

  final String? selected;
  final ValueChanged<String?> onSelect;

  @override
  State<_GenreChips> createState() => _GenreChipsState();
}

class _GenreChipsState extends State<_GenreChips> {
  final _scroll = ScrollController();
  final _keys = <String, GlobalKey>{};

  // '' stands for "For you".
  GlobalKey _keyFor(String? id) => _keys.putIfAbsent(id ?? '', GlobalKey.new);

  @override
  void didUpdateWidget(_GenreChips old) {
    super.didUpdateWidget(old);
    if (old.selected != widget.selected) _centerSelected();
  }

  void _centerSelected() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final chip = _keys[widget.selected ?? '']?.currentContext;
      if (chip == null) {
        // Not built (scrolled far away): "For you" is always at the start.
        if (widget.selected == null) _scroll.animateTo(0, duration: KMotion.slow, curve: KMotion.easeOut);
        return;
      }
      final box = chip.findRenderObject() as RenderBox?;
      final row = context.findRenderObject() as RenderBox?;
      if (box == null || row == null || !box.attached) return;
      final chipLeft = box.localToGlobal(Offset.zero, ancestor: row).dx;
      final target = (_scroll.offset + chipLeft + box.size.width / 2 - row.size.width / 2).clamp(
        _scroll.position.minScrollExtent,
        _scroll.position.maxScrollExtent,
      );
      if (context.reduceMotion) {
        _scroll.jumpTo(target);
      } else {
        _scroll.animateTo(target, duration: KMotion.slow, curve: KMotion.easeOut);
      }
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final catalog = context.read<Catalog>();
    context.select<Catalog, int>((x) => x.version);
    final interests = context.select<UserPrefs, String>((p) => p.interests.join(',')).split(',');
    final genres = _orderedGenres(catalog, interests);
    final selected = widget.selected;
    return SizedBox(
      // Full 48 dp hit area for each 36 high chip.
      height: KSize.tapTarget,
      child: ListView.separated(
        controller: _scroll,
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: KSpace.gutter),
        itemCount: genres.length + 1,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, i) {
          if (i == 0) {
            return KChip(
              key: _keyFor(null),
              label: s.forYou,
              selected: selected == null,
              onTap: () => widget.onSelect(null),
            );
          }
          final g = genres[i - 1];
          return KChip(
            key: _keyFor(g.id),
            label: g.titleFor(s.lang),
            selected: selected == g.id,
            onTap: () => widget.onSelect(g.id),
          );
        },
      ),
    );
  }
}

/// Genres that have series: the viewer's picks first, then catalog order.
List<Genre> _orderedGenres(Catalog catalog, List<String> interests) {
  final list = catalog.genres.where((g) => catalog.byGenre(g.id).isNotEmpty).toList();
  int rank(Genre g) {
    final i = interests.indexOf(g.id);
    return i < 0 ? interests.length : i;
  }

  final indexed = list.asMap().entries.toList()
    ..sort((a, b) {
      final r = rank(a.value).compareTo(rank(b.value));
      return r != 0 ? r : a.key.compareTo(b.key);
    });
  return [for (final e in indexed) e.value];
}

// =============================================================================
// "For you" page
// =============================================================================

/// Hands out each Hero tag to one row per page (the same episode can show in
/// several rows; duplicate Hero tags in one route are an error). A row that
/// rebuilds on its own gets its own tags back.
class _HeroTagBook {
  final _owner = <Object, String>{};
  Object? take(Object tag, String row) => _owner.putIfAbsent(tag, () => row) == row ? tag : null;
}

class _ForYouSections extends StatelessWidget {
  const _ForYouSections({super.key, required this.tags});

  final _HeroTagBook tags;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final catalog = context.read<Catalog>();
    context.select<Catalog, int>((x) => x.version);
    final interests = context.select<UserPrefs, String>((p) => p.interests.join(',')).split(',')
      ..removeWhere((e) => e.isEmpty);

    final pick = catalog.todaysPick(interests);
    final insta = catalog.fromInstagram;
    final genres = _orderedGenres(catalog, interests);
    final latest = catalog.latest.take(12).toList();
    // Genres with a real shelf (3+ series, so a row never looks half empty);
    // everything else goes into "More stories". A small catalog where no
    // genre reaches 3 falls back to 2+, so Home never ends up with a single
    // catch-all shelf.
    var shelfGenres = genres.where((g) => catalog.byGenre(g.id).length >= 3).take(4).toList();
    if (shelfGenres.isEmpty) {
      shelfGenres = genres.where((g) => catalog.byGenre(g.id).length >= 2).take(4).toList();
    }
    final shelfIds = {for (final g in shelfGenres) g.id};
    final moreSeries = catalog.forYou(interests).where((x) => !shelfIds.contains(x.genre)).toList();
    final pickTag = pick == null ? null : tags.take(HeroTags.episode(pick.id), 'pick');

    var i = 0;
    Widget rise(Widget child) => _Rise(index: i++, child: child);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (pick != null) rise(_TodaysPickCard(episode: pick, badge: s.todaysPick, heroTag: pickTag)),
        if (insta.isNotEmpty) ...[
          SizedBox(height: _sectionGapBeforeAction),
          rise(_FromInstagramRow(episodes: insta, tags: tags)),
        ],
        _ContinueWatchingRow(tags: tags, leadingGap: 18),
        const _BannerSlot(),
        for (final g in shelfGenres) ...[
          const SizedBox(height: 18),
          rise(_SeriesShelf(title: s.popularIn(g.titleFor(s.lang)), series: catalog.byGenre(g.id))),
        ],
        if (moreSeries.isNotEmpty) ...[
          const SizedBox(height: 18),
          rise(_SeriesShelf(title: s.moreStories, series: moreSeries)),
        ],
        if (latest.isNotEmpty) ...[
          const SizedBox(height: 18),
          rise(_EpisodeShelf(title: s.newEpisodes, episodes: latest, tags: tags)),
        ],
      ],
    );
  }
}

// =============================================================================
// Genre-filtered page
// =============================================================================

/// Top of a genre page; the series grid and New episodes follow as slivers
/// ([_SeriesGridSliver], [_GenreLatest]).
class _GenreSections extends StatelessWidget {
  const _GenreSections({super.key, required this.genreId, required this.tags});

  final String genreId;
  final _HeroTagBook tags;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.colors;
    final catalog = context.read<Catalog>();
    context.select<Catalog, int>((x) => x.version);
    final genre = catalog.genreById(genreId);
    final inGenre = _inGenre(catalog, genreId);

    final latest = catalog.latest.where(inGenre).toList();
    final pick = latest.isEmpty ? null : latest.first;
    final insta = catalog.fromInstagram.where(inGenre).toList();
    final genreTitle = genre?.titleFor(s.lang) ?? s.genreName(genreId);
    final pickTag = pick == null ? null : tags.take(HeroTags.episode(pick.id), 'pick');

    var i = 0;
    Widget rise(Widget child) => _Rise(index: i++, child: child);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (pick != null)
          rise(
            _TodaysPickCard(
              episode: pick,
              badge: genre?.labelFor(s.lang) ?? genreTitle,
              badgeTone: KBadgeTone.dark,
              heroTag: pickTag,
            ),
          ),
        if (insta.isNotEmpty) ...[
          SizedBox(height: _sectionGapBeforeAction),
          rise(_FromInstagramRow(episodes: insta, tags: tags)),
        ],
        _ContinueWatchingRow(tags: tags, leadingGap: 18, filter: inGenre),
        const SizedBox(height: 18),
        rise(
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: KSpace.gutter),
            child: Text(
              s.popularIn(genreTitle),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: KText.heading.copyWith(color: c.ink),
            ),
          ),
        ),
        const SizedBox(height: _rowGap),
      ],
    );
  }
}

bool Function(Episode e) _inGenre(Catalog catalog, String genreId) {
  final ids = {for (final x in catalog.byGenre(genreId)) x.id};
  return (e) => ids.contains(e.seriesId);
}

/// "New episodes" under the genre grid (the newest one is the hero card).
class _GenreLatest extends StatelessWidget {
  const _GenreLatest({super.key, required this.genreId, required this.tags});

  final String genreId;
  final _HeroTagBook tags;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final catalog = context.read<Catalog>();
    context.select<Catalog, int>((x) => x.version);
    final latest = catalog.latest.where(_inGenre(catalog, genreId)).skip(1).take(12).toList();
    if (latest.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 18),
      child: _Rise(
        index: 4,
        child: _EpisodeShelf(title: s.newEpisodes, episodes: latest, tags: tags, row: 'latest'),
      ),
    );
  }
}

// =============================================================================
// Hero card
// =============================================================================

class _TodaysPickCard extends StatelessWidget {
  const _TodaysPickCard({
    required this.episode,
    required this.badge,
    this.badgeTone = KBadgeTone.primary,
    this.heroTag,
  });

  final Episode episode;
  final String badge;
  final KBadgeTone badgeTone;
  final Object? heroTag;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.colors;
    final catalog = context.read<Catalog>();
    final series = catalog.seriesOf(episode);
    final image = episode.poster.isNotEmpty ? episode.poster : (series?.poster ?? '');
    final title = episode.titleFor(s.lang);
    final subtitle = s.dotJoin([
      series?.titleFor(s.lang) ?? '',
      s.epShort(episode.episodeNumber),
      if (series?.appOnly ?? false) s.appOnly,
    ]);
    Widget art = KImage(image, alignment: const Alignment(0, 0.3), seed: episode.id, placeholderColor: c.artIndigo);
    if (heroTag != null) art = Hero(tag: heroTag!, transitionOnUserGestures: true, child: art);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: KSpace.gutter),
      child: Pressable(
        scale: 0.97,
        semanticLabel: '$title, $subtitle',
        onTap: () => AppNav.openPlayer(context, episode.id),
        child: RepaintBoundary(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(KRadius.md),
            child: SizedBox(
              height: _heroHeight(context),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  art,
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: Container(
                      decoration: const BoxDecoration(gradient: KScrim.bottomStrong),
                      padding: const EdgeInsets.fromLTRB(14, 40, 14, 14),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Expanded(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: KText.title.copyWith(fontWeight: FontWeight.w700, color: c.onVideo),
                                ),
                                Text(
                                  subtitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: KText.caption.copyWith(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w400,
                                    color: c.onVideo.withValues(alpha: 0.85),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 10),
                          const _RoundPlay(),
                        ],
                      ),
                    ),
                  ),
                  Positioned(
                    top: 12,
                    left: 12,
                    right: 72,
                    child: Align(
                      alignment: Alignment.topLeft,
                      child: KBadge(badge, tone: badgeTone),
                    ),
                  ),
                  Positioned(top: 12, right: 12, child: KBadge(formatDuration(episode.duration))),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 210 on phones; taller on tablets so the art is not a thin strip.
double _heroHeight(BuildContext context) {
  final w = math.min(MediaQuery.sizeOf(context).width, KContentWidth.maxWidth) - 2 * KSpace.gutter;
  return (w * 0.56).clamp(210.0, 360.0);
}

/// 48 px saffron circle with a white play glyph.
class _RoundPlay extends StatelessWidget {
  const _RoundPlay();

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      width: 48,
      height: 48,
      decoration: BoxDecoration(color: c.primary, shape: BoxShape.circle),
      alignment: Alignment.center,
      child: Icon(Icons.play_arrow_rounded, size: 30, color: c.onPrimary),
    );
  }
}

// =============================================================================
// Rows
// =============================================================================

const _rowGap = 10.0;

/// The 18 section gap, minus the part of a "See all" header's 48 hit area
/// that sits above its title, so headed rows keep the same rhythm.
final _sectionGapBeforeAction = 18 - SectionHeader.slopAbove(_rowGap);

/// Section header + a horizontal list of fixed-size tiles.
class _Shelf extends StatelessWidget {
  const _Shelf({
    required this.title,
    required this.height,
    required this.itemCount,
    required this.itemBuilder,
    this.actionLabel,
    this.onAction,
  });

  final String title;
  final double height;
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final header = actionLabel == null
        ? Padding(
            padding: const EdgeInsets.symmetric(horizontal: KSpace.gutter),
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: KText.heading.copyWith(color: c.ink),
            ),
          )
        : SectionHeader(title: title, actionLabel: actionLabel, onAction: onAction, gap: _rowGap);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        header,
        if (actionLabel == null) const SizedBox(height: _rowGap),
        SizedBox(
          height: height,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: KSpace.gutter),
            itemCount: itemCount,
            separatorBuilder: (_, _) => const SizedBox(width: _rowGap),
            itemBuilder: itemBuilder,
          ),
        ),
      ],
    );
  }
}

class _FromInstagramRow extends StatelessWidget {
  const _FromInstagramRow({required this.episodes, required this.tags});

  final List<Episode> episodes;
  final _HeroTagBook tags;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final heroTags = [for (final e in episodes) tags.take(HeroTags.episode(e.id), 'insta')];
    return _Shelf(
      title: s.fromInstagramRow,
      actionLabel: s.seeAll,
      onAction: () => _showAllFromInstagram(context, episodes),
      height: 196,
      itemCount: episodes.length,
      itemBuilder: (context, i) => _PartTwoTile(episode: episodes[i], heroTag: heroTags[i]),
    );
  }
}

class _PartTwoTile extends StatelessWidget {
  const _PartTwoTile({required this.episode, this.heroTag, this.width = 112, this.height = 196});

  final Episode episode;
  final Object? heroTag;
  final double? width;
  final double? height;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final part = episode.partLabelFor(s.lang);
    return Thumb(
      image: episode.poster,
      width: width,
      height: height,
      seed: episode.id,
      title: episode.titleFor(s.lang),
      // Same 3 lines as the series shelves on Home, so both truncate alike.
      maxTitleLines: 3,
      subtitle: s.codeLabel(episode.appCode),
      topLeft: part.isEmpty ? null : KBadge(part.toUpperCase(), tone: KBadgeTone.primary),
      heroTag: heroTag,
      onTap: () => AppNav.openFromInsta(context, episode.id),
    );
  }
}

Future<void> _showAllFromInstagram(BuildContext context, List<Episode> episodes) {
  return showKSheet<void>(
    context,
    builder: (context) {
      final s = S.of(context);
      final c = context.colors;
      final height = MediaQuery.sizeOf(context).height * 0.75;
      return SizedBox(
        height: height,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(KSpace.gutter, 4, KSpace.gutter, 12),
              child: Text(s.fromInstagramRow, style: KText.title.copyWith(color: c.ink)),
            ),
            Expanded(
              child: GridView.builder(
                padding: const EdgeInsets.fromLTRB(KSpace.gutter, 0, KSpace.gutter, KSpace.gutter),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3,
                  mainAxisSpacing: 10,
                  crossAxisSpacing: 10,
                  childAspectRatio: 112 / 196,
                ),
                itemCount: episodes.length,
                itemBuilder: (context, i) => _PartTwoTile(episode: episodes[i], width: null, height: null),
              ),
            ),
          ],
        ),
      );
    },
  );
}

/// Rebuilds on its own (prefs tick while a video plays) so the page doesn't.
class _ContinueWatchingRow extends StatelessWidget {
  const _ContinueWatchingRow({required this.tags, this.leadingGap = 0, this.filter});

  final _HeroTagBook tags;
  final double leadingGap;
  final bool Function(Episode e)? filter;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    // Re-render only when the set of in-progress episodes or their rough
    // position (5 s buckets) changes.
    context.select<UserPrefs, String>(
      (p) => p.inProgressIds.map((id) => '$id:${p.positionOf(id).inSeconds ~/ 5}').join(','),
    );
    final prefs = context.read<UserPrefs>();
    final catalog = context.read<Catalog>();
    context.select<Catalog, int>((x) => x.version);
    var list = catalog.continueWatching(prefs);
    if (filter != null) list = list.where(filter!).toList();
    if (list.isEmpty) return const SizedBox.shrink();
    final heroTags = [for (final e in list) tags.take(HeroTags.episode(e.id), 'continue')];

    return Padding(
      padding: EdgeInsets.only(top: leadingGap),
      child: _Rise(
        index: 2,
        child: _Shelf(
          title: s.continueWatching,
          height: 112,
          itemCount: list.length,
          itemBuilder: (context, i) {
            final e = list[i];
            final pos = prefs.positionOf(e.id);
            final left = e.duration - pos;
            final progress = prefs.progressFraction(e.id, e.durationSec);
            final series = catalog.seriesOf(e);
            return Thumb(
              image: e.poster,
              width: 200,
              height: 112,
              seed: e.id,
              alignment: const Alignment(0, 0.5),
              // Which story is this? Title + "Ep 3 · 40 sec left" in the caption.
              title: series?.titleFor(s.lang) ?? e.titleFor(s.lang),
              maxTitleLines: 1,
              subtitle: s.dotJoin([
                s.epShort(e.episodeNumber),
                pos > Duration.zero && left > Duration.zero ? s.timeLeft(left) : formatDuration(e.duration),
              ]),
              progress: progress > 0 ? progress : null,
              heroTag: heroTags[i],
              semanticLabel: s.dotJoin([series?.titleFor(s.lang) ?? '', e.titleFor(s.lang)]),
              onTap: () => AppNav.openPlayer(context, e.id),
            );
          },
        ),
      ),
    );
  }
}

class _SeriesShelf extends StatelessWidget {
  const _SeriesShelf({required this.title, required this.series});

  final String title;
  final List<Series> series;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final catalog = context.read<Catalog>();
    return _Shelf(
      title: title,
      height: 196,
      itemCount: series.length,
      itemBuilder: (context, i) {
        final x = series[i];
        return Thumb(
          image: x.poster,
          width: 112,
          height: 196,
          seed: x.id,
          title: x.titleFor(s.lang),
          // Series names run long ("Untold Tales of the Mahabharat"); the tall tile fits 3 lines.
          maxTitleLines: 3,
          subtitle: s.episodesCount(catalog.episodeCount(x)),
          topLeft: x.exclusive ? ExclusiveBadge(s.premiumBadge) : null,
          heroTag: HeroTags.series(x.id),
          onTap: () => AppNav.openSeries(context, x.id),
        );
      },
    );
  }
}

/// Genre page grid: a lazy sliver, so a genre with many series only builds
/// and decodes the rows on screen (tiles decode at their cell width).
class _SeriesGridSliver extends StatelessWidget {
  const _SeriesGridSliver({required this.series});

  final List<Series> series;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final catalog = context.read<Catalog>();
    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: KSpace.gutter),
      sliver: SliverGrid.builder(
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 3,
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          childAspectRatio: 112 / 196,
        ),
        itemCount: series.length,
        itemBuilder: (context, i) {
          final x = series[i];
          return Thumb(
            image: x.poster,
            seed: x.id,
            title: x.titleFor(s.lang),
            maxTitleLines: 3,
            subtitle: s.episodesCount(catalog.episodeCount(x)),
            topLeft: x.exclusive ? ExclusiveBadge(s.premiumBadge) : null,
            heroTag: HeroTags.series(x.id),
            onTap: () => AppNav.openSeries(context, x.id),
          );
        },
      ),
    );
  }
}

class _EpisodeShelf extends StatelessWidget {
  const _EpisodeShelf({required this.title, required this.episodes, required this.tags, this.row = 'latest'});

  final String title;
  final List<Episode> episodes;
  final _HeroTagBook tags;
  final String row;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final catalog = context.read<Catalog>();
    final heroTags = [for (final e in episodes) tags.take(HeroTags.episode(e.id), row)];
    return _Shelf(
      title: title,
      height: 196,
      itemCount: episodes.length,
      itemBuilder: (context, i) {
        final e = episodes[i];
        final series = catalog.seriesOf(e);
        return Thumb(
          image: e.poster,
          width: 112,
          height: 196,
          seed: e.id,
          title: e.titleFor(s.lang),
          subtitle: s.dotJoin([series?.titleFor(s.lang) ?? '', s.epShort(e.episodeNumber)]),
          duration: formatDuration(e.duration),
          durationAtTop: true,
          heroTag: heroTags[i],
          onTap: () => AppNav.openPlayer(context, e.id),
        );
      },
    );
  }
}

// =============================================================================
// Banner ad slot (collapsed until an ad has loaded; never for Premium)
// =============================================================================

class _BannerSlot extends StatefulWidget {
  const _BannerSlot();

  @override
  State<_BannerSlot> createState() => _BannerSlotState();
}

class _BannerSlotState extends State<_BannerSlot> {
  BannerAd? _ad;
  bool _loaded = false;
  bool _failed = false;

  void _load() {
    if (_ad != null || _failed) return;
    _ad = BannerAd(
      adUnitId: AppConfig.bannerUnitId,
      size: AdSize.banner,
      request: const AdRequest(),
      listener: BannerAdListener(
        onAdLoaded: (_) {
          if (mounted) setState(() => _loaded = true);
        },
        onAdFailedToLoad: (ad, _) {
          ad.dispose();
          _ad = null;
          if (mounted) setState(() => _failed = true);
        },
      ),
    )..load();
  }

  void _drop() {
    _ad?.dispose();
    _ad = null;
    _loaded = false;
  }

  @override
  void dispose() {
    _drop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final enabled = context.select<AdService, bool>((a) => a.enabled);
    if (!enabled) {
      if (_ad != null) _drop();
    } else if (_ad == null && !_failed) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && context.read<AdService>().enabled) _load();
      });
    }
    final ad = _ad;
    final show = enabled && _loaded && ad != null;
    return AnimatedSize(
      duration: KMotion.base,
      curve: KMotion.easeOut,
      alignment: Alignment.topCenter,
      child: show ? _BannerCard(ad: ad) : const SizedBox(width: double.infinity),
    );
  }
}

class _BannerCard extends StatelessWidget {
  const _BannerCard({required this.ad});

  final BannerAd ad;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(KSpace.gutter, 18, KSpace.gutter, 0),
      child: Container(
        padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
        decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(KRadius.md)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(s.sponsored, style: KText.label.copyWith(color: c.inkMuted)),
            const SizedBox(height: 6),
            Center(
              child: SizedBox(
                width: ad.size.width.toDouble(),
                height: ad.size.height.toDouble(),
                child: AdWidget(ad: ad),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// =============================================================================
// Offline / empty / loading
// =============================================================================

class _OfflineBanner extends StatelessWidget {
  const _OfflineBanner();

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.colors;
    final loading = context.select<Catalog, bool>((x) => x.loading);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: KSpace.gutter),
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
        decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(KRadius.md)),
        child: Row(
          children: [
            Icon(Icons.cloud_off_rounded, size: 18, color: c.inkMuted),
            const SizedBox(width: 10),
            Expanded(
              child: Text(s.offlineBanner, style: KText.caption.copyWith(color: c.ink)),
            ),
            KButton(
              label: s.retry,
              variant: KButtonVariant.text,
              expand: false,
              height: KSize.tapTarget,
              busy: loading,
              onTap: () => context.read<Catalog>().refresh(),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({super.key, required this.offline});

  final bool offline;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(KSpace.gutter * 2, 64, KSpace.gutter * 2, 0),
      child: Column(
        children: [
          Icon(offline ? Icons.cloud_off_rounded : Icons.auto_stories_outlined, size: 40, color: c.inkMuted),
          const SizedBox(height: 12),
          Text(
            offline ? s.offlineBanner : s.emptyCatalog,
            textAlign: TextAlign.center,
            style: KText.body.copyWith(color: c.inkMuted),
          ),
          const SizedBox(height: 16),
          KButton(
            label: s.retry,
            variant: KButtonVariant.secondary,
            expand: false,
            onTap: () => context.read<Catalog>().refresh(),
          ),
        ],
      ),
    );
  }
}

class _ChipsSkeleton extends StatelessWidget {
  const _ChipsSkeleton();

  @override
  Widget build(BuildContext context) {
    return const SizedBox(
      height: KSize.tapTarget,
      child: Shimmer(
        child: Row(
          children: [
            SizedBox(width: KSpace.gutter),
            Skeleton(width: 76, height: KSize.chipHeight, radius: KRadius.full),
            SizedBox(width: 8),
            Skeleton(width: 96, height: KSize.chipHeight, radius: KRadius.full),
            SizedBox(width: 8),
            Skeleton(width: 92, height: KSize.chipHeight, radius: KRadius.full),
            SizedBox(width: 8),
            Expanded(
              child: Skeleton(height: KSize.chipHeight, radius: KRadius.full),
            ),
          ],
        ),
      ),
    );
  }
}

class _HomeSkeleton extends StatelessWidget {
  const _HomeSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    Widget row(double w, double h) => SizedBox(
      height: h,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        physics: const NeverScrollableScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: KSpace.gutter),
        itemCount: 4,
        separatorBuilder: (_, _) => const SizedBox(width: _rowGap),
        itemBuilder: (_, _) => Skeleton(width: w, height: h),
      ),
    );
    const header = Padding(
      padding: EdgeInsets.symmetric(horizontal: KSpace.gutter),
      child: Align(alignment: Alignment.centerLeft, child: Skeleton.line(width: 180, height: 16)),
    );
    return Shimmer(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: KSpace.gutter),
            child: Skeleton(height: _heroHeight(context)),
          ),
          const SizedBox(height: 22),
          header,
          const SizedBox(height: 14),
          row(112, 196),
          const SizedBox(height: 22),
          header,
          const SizedBox(height: 14),
          row(200, 112),
        ],
      ),
    );
  }
}

// =============================================================================
// Motion
// =============================================================================

/// Entrance: rise 14 px, 500 ms ease-out, staggered by [index] (design
/// `.thumb{animation:up .5s cubic-bezier(.2,.8,.2,1)}`). Plays once. No
/// fade per section: the page switcher already fades the page in, and
/// stacked opacity layers are slow on low-end GPUs. Reduce motion → none.
class _Rise extends StatefulWidget {
  const _Rise({required this.index, required this.child});

  final int index;
  final Widget child;

  @override
  State<_Rise> createState() => _RiseState();
}

class _RiseState extends State<_Rise> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 500));
  late final Animation<double> _t = CurvedAnimation(parent: _c, curve: KMotion.easeOut);
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (context.reduceMotion) {
      _c.duration = KMotion.imageFade;
      _c.forward();
      return;
    }
    final delay = Duration(milliseconds: 40 * widget.index.clamp(0, 6));
    if (delay == Duration.zero) {
      _c.forward();
    } else {
      Future<void>.delayed(delay, () {
        if (mounted) _c.forward();
      });
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (context.reduceMotion) return widget.child;
    return AnimatedBuilder(
      animation: _t,
      child: widget.child,
      builder: (context, child) => Transform.translate(offset: Offset(0, 14 * (1 - _t.value)), child: child),
    );
  }
}
