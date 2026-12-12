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

/// Screen 05 · Home (tab body; the shell draws the tab bar and the grain).
///
/// Jump Cut, light edition: header (logo, streak, Premium), a white search
/// pill with the K482 code ticket, genre chips that filter the page in
/// place, a compact Today's Pick hero, the big Continue watching resume card
/// (only while something is in progress), the Part 2s from Instagram row
/// (giant "2" + reel-code ticket), New tonight, a tasteful banner slot and
/// genre shelves.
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
        _scroll.animateTo(0, duration: const Duration(milliseconds: 420), curve: KMotion.easeOut);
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
            child: KRefresh(
              onRefresh: catalog.refresh,
              child: Stack(
                children: [
                  CustomScrollView(
                    controller: _scroll,
                    physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
                    slivers: [
                      const SliverToBoxAdapter(child: _Header()),
                      const SliverToBoxAdapter(child: SizedBox(height: 6)),
                      const SliverToBoxAdapter(child: _SearchField()),
                      if (newViewer)
                        const SliverToBoxAdapter(
                          child: Padding(
                            padding: EdgeInsets.fromLTRB(KSpace.gutter, 12, KSpace.gutter, 0),
                            child: ReelCodePrompt(),
                          ),
                        ),
                      // Chips draw 36 high in a 48 dp row: 6 of the 14 gap is inside it.
                      const SliverToBoxAdapter(child: SizedBox(height: 14 - _chipSlop)),
                      SliverToBoxAdapter(
                        child: ready && !empty
                            ? _GenreChips(selected: genreId, onSelect: _selectGenre)
                            : const _ChipsSkeleton(),
                      ),
                      if (offline && !empty)
                        const SliverToBoxAdapter(
                          child: Padding(
                            padding: EdgeInsets.only(top: 14 - _chipSlop),
                            child: _OfflineBanner(),
                          ),
                        ),
                      SliverToBoxAdapter(child: SizedBox(height: offline && !empty ? 14 : 14 - _chipSlop)),
                      SliverToBoxAdapter(
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 200),
                          switchInCurve: KMotion.emphasized,
                          switchOutCurve: Curves.easeIn,
                          transitionBuilder: _riseFade,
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
                  // Content scrolling up softens into the paper under the
                  // status bar instead of being cut at a hard edge.
                  Positioned(
                    left: 0,
                    right: 0,
                    top: 0,
                    height: 16,
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [c.bg, c.bg.withAlpha(0)],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Genre switch: the page fades in with a 12 dp rise (transform + fade only).
Widget _riseFade(Widget child, Animation<double> a) {
  if (a.status == AnimationStatus.completed) return child;
  return FadeTransition(
    opacity: a,
    child: AnimatedBuilder(
      animation: a,
      child: child,
      builder: (context, child) =>
          context.reduceMotion ? child! : Transform.translate(offset: Offset(0, 12 * (1 - a.value)), child: child),
    ),
  );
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
      padding: const EdgeInsets.symmetric(horizontal: KSpace.gutter),
      child: SizedBox(
        height: 56,
        child: LayoutBuilder(
          builder: (context, box) {
            // Narrow phone + large text: the Premium pill shrinks to its crown
            // so the wordmark never truncates.
            final scale = MediaQuery.textScalerOf(context).scale(1);
            final compactPremium = box.maxWidth < 330 * scale;
            return Row(
              children: [
                const KahaniLogo(height: 28),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    s.appName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    // The wordmark is a logo, not body copy: it does not scale with text size.
                    textScaler: TextScaler.noScaling,
                    style: KText.title.copyWith(
                      fontSize: 22,
                      height: 28 / 22,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.2,
                      color: c.ink,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                StreakBadge(
                  label: s.streakDays(streak),
                  count: streak,
                  onTap: () => AppNav.switchTab(context, AppTab.profile),
                ),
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

/// White search pill (paper) with the static K482 code ticket: the viewer
/// learns at a glance that reel codes work here. Static (no cycling hint).
class _SearchField extends StatelessWidget {
  const _SearchField();

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.colors;
    final light = c.isLight;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: KSpace.gutter),
      child: Pressable(
        scale: 0.98,
        semanticLabel: s.searchHint,
        onTap: () => AppNav.openSearch(context),
        child: Container(
          constraints: const BoxConstraints(minHeight: KSize.searchHeight),
          padding: const EdgeInsets.only(left: 14, right: 8),
          decoration: BoxDecoration(
            color: light ? c.surfaceRaised : c.surface,
            borderRadius: BorderRadius.circular(KRadius.xl),
            border: light ? null : Border.all(color: c.border),
            boxShadow: light ? KShadows.soft : null,
          ),
          child: Row(
            children: [
              Icon(Icons.search_rounded, size: 22, color: c.inkMuted),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  s.searchHint,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: KText.body.copyWith(color: c.inkMuted),
                ),
              ),
              const SizedBox(width: 10),
              const ExcludeSemantics(child: CodeTicket('K482', size: CodeTicketSize.medium)),
            ],
          ),
        ),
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

  void _select(String? id) => widget.onSelect(id);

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
            return KChip(key: _keyFor(null), label: s.forYou, selected: selected == null, onTap: () => _select(null));
          }
          final g = genres[i - 1];
          return KChip(
            key: _keyFor(g.id),
            label: g.titleFor(s.lang),
            selected: selected == g.id,
            onTap: () => _select(g.id),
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

/// Space between sections (paper breathes; mockup 20-24).
const _sectionGap = 24.0;

/// Space under a section title, before its row.
const _rowGap = 12.0;

/// The section gap, minus the part of a "See all" header's 48 hit area that
/// sits above its title, so headed rows keep the same rhythm.
final _gapBeforeAction = _sectionGap - SectionHeader.slopAbove(_rowGap);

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
    Widget rise(Widget child) => StaggerIn(index: i++, onceKey: 'home-for-you', child: child);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (pick != null) rise(_TodaysPickCard(episode: pick, badge: s.todaysPick, heroTag: pickTag)),
        _ContinueWatching(tags: tags, leadingGap: pick == null ? 0 : _sectionGap - 8),
        if (insta.isNotEmpty) ...[
          SizedBox(height: _gapBeforeAction),
          rise(_FromInstagramRow(episodes: insta, tags: tags)),
        ],
        if (latest.isNotEmpty) ...[
          const SizedBox(height: _sectionGap - 8),
          rise(_NewTonightRow(episodes: latest, tags: tags)),
        ],
        const _BannerSlot(),
        for (final g in shelfGenres) ...[
          SizedBox(height: _gapBeforeAction),
          rise(
            _SeriesShelf(
              title: s.genreForYou(g.titleFor(s.lang)),
              series: catalog.byGenre(g.id),
              onSeeAll: () => AppNav.openSearch(context, genreId: g.id),
            ),
          ),
        ],
        if (moreSeries.isNotEmpty) ...[
          const SizedBox(height: _sectionGap - 8),
          rise(_SeriesShelf(title: s.moreStories, series: moreSeries)),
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
    Widget rise(Widget child) => StaggerIn(index: i++, rise: 12, child: child);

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
        _ContinueWatching(tags: tags, leadingGap: pick == null ? 0 : _sectionGap - 8, filter: inGenre),
        if (insta.isNotEmpty) ...[
          SizedBox(height: _gapBeforeAction),
          rise(_FromInstagramRow(episodes: insta, tags: tags)),
        ],
        const SizedBox(height: _sectionGap - 8),
        rise(SectionHeader(title: s.popularIn(genreTitle), gap: _rowGap)),
      ],
    );
  }
}

bool Function(Episode e) _inGenre(Catalog catalog, String genreId) {
  final ids = {for (final x in catalog.byGenre(genreId)) x.id};
  return (e) => ids.contains(e.seriesId);
}

/// "New tonight" under the genre grid (the newest one is the hero card).
class _GenreLatest extends StatelessWidget {
  const _GenreLatest({super.key, required this.genreId, required this.tags});

  final String genreId;
  final _HeroTagBook tags;

  @override
  Widget build(BuildContext context) {
    final catalog = context.read<Catalog>();
    context.select<Catalog, int>((x) => x.version);
    final latest = catalog.latest.where(_inGenre(catalog, genreId)).skip(1).take(12).toList();
    if (latest.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: _sectionGap - 8),
      child: _NewTonightRow(episodes: latest, tags: tags),
    );
  }
}

// =============================================================================
// Hero card: Today's Pick
// =============================================================================

/// Compact hero (~250 dp on a phone): art under a soft bottom scrim, the
/// "TODAY'S PICK" badge, a tracked kicker, the title in Rozha and THE
/// gradient play button. The art gets one slow Ken Burns push-in (ambient
/// phones only) and an art-tinted shadow on paper.
class _TodaysPickCard extends StatefulWidget {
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
  State<_TodaysPickCard> createState() => _TodaysPickCardState();
}

class _TodaysPickCardState extends State<_TodaysPickCard> {
  final _kenBurns = GlobalKey<KenBurnsState>();

  void _open() {
    // The Hero flies from the unscaled rect.
    KenBurns.reset(_kenBurns);
    AppNav.openPlayer(context, widget.episode.id);
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.colors;
    final episode = widget.episode;
    final catalog = context.read<Catalog>();
    final series = catalog.seriesOf(episode);
    final image = episode.poster.isNotEmpty ? episode.poster : (series?.poster ?? '');
    final title = episode.titleFor(s.lang);
    final kicker = [series?.titleFor(s.lang).toUpperCase() ?? '', s.epShort(episode.episodeNumber).toUpperCase()];
    final width = _contentWidth(context);
    final height = _heroHeight(context);
    const radius = BorderRadius.all(Radius.circular(28));

    Widget art = KImage(
      image,
      alignment: const Alignment(0, -0.3),
      seed: episode.id,
      placeholderColor: c.artIndigo,
      cacheWidth: KImage.cacheWidthFor(context, width),
    );
    if (widget.heroTag != null) {
      art = Hero(tag: widget.heroTag!, transitionOnUserGestures: true, child: art);
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: KSpace.gutter),
      child: ArtShadow(
        source: image,
        borderRadius: radius,
        depth: 1.2,
        child: Pressable(
          scale: KMotion.cardPressScale,
          semanticLabel: s.dotJoin([widget.badge, title, ...kicker]),
          onTap: _open,
          child: RepaintBoundary(
            child: ClipRRect(
              borderRadius: radius,
              child: SizedBox(
                height: height,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    KenBurns(key: _kenBurns, child: art),
                    // linear-gradient(transparent, black .6 at 40%, black .82)
                    // over the bottom 65 %.
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      height: height * 0.65,
                      child: const DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [Color(0x00000000), Color(0x99000000), Color(0xD1000000)],
                            stops: [0, 0.4, 1],
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      top: 16,
                      left: 16,
                      right: 88,
                      child: Align(
                        alignment: Alignment.topLeft,
                        child: KBadge(widget.badge, tone: widget.badgeTone),
                      ),
                    ),
                    Positioned(
                      top: 16,
                      right: 16,
                      child: KBadge(formatDuration(episode.duration), tone: KBadgeTone.dark),
                    ),
                    Positioned(
                      left: 16,
                      right: 16 + 64 + 12,
                      bottom: 18,
                      child: ExcludeSemantics(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            KStarLine(
                              kicker,
                              style: KText.kickerSmall.copyWith(color: Colors.white.withValues(alpha: 0.8)),
                            ),
                            const SizedBox(height: 4),
                            KDisplayText(title, style: KText.marquee.copyWith(color: Colors.white)),
                          ],
                        ),
                      ),
                    ),
                    Positioned(
                      right: 16,
                      bottom: 16,
                      child: KPlayButton(onTap: _open, semanticLabel: s.play, glow: true),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

double _contentWidth(BuildContext context) =>
    math.min(MediaQuery.sizeOf(context).width, KContentWidth.maxWidth) - 2 * KSpace.gutter;

/// Compact: ~250 on a phone, so the resume card and the Part-2 row header
/// show above the fold; a little taller on tablets.
double _heroHeight(BuildContext context) => (_contentWidth(context) * 0.7).clamp(220.0, 340.0);

// =============================================================================
// Continue watching (big resume card)
// =============================================================================

/// Rebuilds on its own (prefs tick while a video plays) so the page doesn't.
/// One story in progress: one big resume card. More: a carousel of resume
/// cards with the next one peeking, so every half-watched story is a swipe
/// away.
class _ContinueWatching extends StatelessWidget {
  const _ContinueWatching({required this.tags, this.leadingGap = 0, this.filter});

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

    Widget card(int i) {
      final e = list[i];
      final pos = prefs.positionOf(e.id);
      final left = e.duration - pos;
      final progress = prefs.progressFraction(e.id, e.durationSec);
      final series = catalog.seriesOf(e);
      final part = e.partLabelFor(s.lang);
      final seriesTitle = series?.titleFor(s.lang) ?? '';
      return ResumeCard(
        image: e.poster,
        heroTag: heroTags[i],
        eyebrow: seriesTitle.toUpperCase(),
        title: s.partTitle(part, e.titleFor(s.lang)),
        meta: s.dotJoin([
          s.epShort(e.episodeNumber),
          pos > Duration.zero && left > Duration.zero ? s.timeLeft(left) : formatDuration(e.duration),
        ]),
        progress: progress,
        playLabel: s.play,
        semanticLabel: s.dotJoin([seriesTitle, e.titleFor(s.lang), s.timeLeft(left.isNegative ? Duration.zero : left)]),
        onTap: () => AppNav.openPlayer(context, e.id),
      );
    }

    final Widget body;
    if (list.length == 1) {
      body = Padding(
        padding: const EdgeInsets.symmetric(horizontal: KSpace.gutter),
        child: card(0),
      );
    } else {
      final w = math.min(_contentWidth(context) - 28, 420.0);
      final h = _resumeCardHeight(context, [
        for (final e in list) ...[e.titleFor(s.lang), catalog.seriesOf(e)?.titleFor(s.lang) ?? ''],
      ]);
      body = SizedBox(
        height: h,
        child: ListView.builder(
          scrollDirection: Axis.horizontal,
          // The warm card shadows fall outside the cards.
          clipBehavior: Clip.none,
          padding: const EdgeInsets.symmetric(horizontal: KSpace.gutter),
          itemExtent: w + 12,
          itemCount: list.length,
          itemBuilder: (context, i) => Padding(padding: const EdgeInsets.only(right: 12), child: card(i)),
        ),
      );
    }

    return Padding(
      padding: EdgeInsets.only(top: leadingGap),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          SectionHeader(title: s.continueWatching, caption: s.wherePaused, gap: _rowGap),
          body,
        ],
      ),
    );
  }
}

/// Height of a [ResumeCard] for [texts] at the current text size (so a
/// carousel of them never clips a grown card).
double _resumeCardHeight(BuildContext context, List<String> texts) {
  final scaler = MediaQuery.textScalerOf(context);
  final hindi = texts.any(KText.hasDevanagari);
  final text = scaler.scale(hindi ? 13 * 1.5 : 18) + scaler.scale(hindi ? 15 * 1.5 : 20) + 1 + scaler.scale(18) + 7 + 4;
  return 16 + math.max(80.0, text) + 2;
}

// =============================================================================
// Part 2s from Instagram (the money row)
// =============================================================================

class _FromInstagramRow extends StatelessWidget {
  const _FromInstagramRow({required this.episodes, required this.tags});

  final List<Episode> episodes;
  final _HeroTagBook tags;

  static const _w = 132.0;
  static const _h = 232.0;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final heroTags = [for (final e in episodes) tags.take(HeroTags.episode(e.id), 'insta')];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        SectionHeader(
          title: s.fromInstagramRow,
          actionLabel: s.seeAll,
          onAction: () => _showAllFromInstagram(context, episodes),
          gap: _rowGap,
        ),
        SizedBox(
          height: _h,
          child: ListView.builder(
            scrollDirection: Axis.horizontal,
            // Art-tinted shadows fall below the cards: never clip them.
            clipBehavior: Clip.none,
            padding: const EdgeInsets.symmetric(horizontal: KSpace.gutter),
            itemExtent: _w + 12,
            itemCount: episodes.length,
            itemBuilder: (context, i) {
              Widget card = _PartTwoCard(episode: episodes[i], heroTag: heroTags[i], width: _w, height: _h);
              if (i < 4) card = StaggerIn(index: i, onceKey: 'home-part2', child: card);
              return Padding(padding: const EdgeInsets.only(right: 12), child: card);
            },
          ),
        ),
      ],
    );
  }
}

/// A Part-2 card: the art at full brightness, a giant Rozha "2" with its
/// PART kicker, a small Instagram disc (Part 1 was on Instagram), the title
/// and the reel-code ticket. Casts a soft shadow in its own colours on
/// paper. Tap → FromInsta (the jump), long-press → peek.
class _PartTwoCard extends StatelessWidget {
  const _PartTwoCard({required this.episode, this.heroTag, this.width, this.height});

  final Episode episode;
  final Object? heroTag;
  final double? width;
  final double? height;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final title = episode.titleFor(s.lang);
    final n = partNumberOf(episode);
    const radius = BorderRadius.all(Radius.circular(KRadius.lg));

    Widget artAt(double w) {
      Widget art = KImage(episode.poster, seed: episode.id, cacheWidth: KImage.cacheWidthFor(context, w));
      if (heroTag != null) {
        art = Hero(tag: heroTag!, transitionOnUserGestures: true, flightShuttleBuilder: thumbFlightShuttle, child: art);
      }
      return art;
    }

    final art = width != null
        ? artAt(width!)
        : LayoutBuilder(builder: (context, box) => artAt(box.maxWidth.isFinite ? box.maxWidth : 132));

    Widget card = ClipRRect(
      borderRadius: radius,
      child: Stack(
        fit: StackFit.expand,
        children: [
          art,
          // Top: a light veil behind the numeral; bottom: the caption scrim.
          // Art in between stays at full brightness.
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0x73000000), Color(0x00000000), Color(0x00000000), Color(0x8C000000), Color(0xBF000000)],
                stops: [0, 0.42, 0.5, 0.72, 1],
              ),
            ),
          ),
          Positioned(left: 10, top: 10, child: PartNumeral(number: n, shadow: true)),
          Positioned(
            top: 10,
            right: 10,
            child: Semantics(
              label: s.part1OnInstagram,
              child: Container(
                width: 24,
                height: 24,
                alignment: Alignment.center,
                decoration: const BoxDecoration(color: Color(0x8C000000), shape: BoxShape.circle),
                child: const BrandLogo(ShareBrand.instagram, size: 14),
              ),
            ),
          ),
          Positioned(
            left: 10,
            right: 10,
            bottom: 10,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: KText.forText(KText.bodyStrong.copyWith(height: 20 / 15, color: Colors.white), title),
                ),
                if (episode.hasCode) ...[const SizedBox(height: 8), CodeTicket(episode.appCode, onDark: true)],
              ],
            ),
          ),
        ],
      ),
    );
    card = RepaintBoundary(
      child: width != null || height != null ? SizedBox(width: width, height: height, child: card) : card,
    );
    return ArtShadow(
      source: episode.poster,
      borderRadius: radius,
      child: Pressable(
        onTap: () => AppNav.openFromInsta(context, episode.id),
        onLongPress: () => _showPeek(context, episode),
        scale: KMotion.cardPressScale,
        semanticLabel: s.dotJoin([s.partN(n), title, if (episode.hasCode) episode.appCode]),
        child: card,
      ),
    );
  }
}

Future<void> _showAllFromInstagram(BuildContext context, List<Episode> episodes) {
  return showKSheet<void>(
    context,
    builder: (context) {
      final s = S.of(context);
      final height = MediaQuery.sizeOf(context).height * 0.75;
      return SizedBox(
        height: height,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(0, 4, 0, 4),
              child: SectionHeader(title: s.fromInstagramRow, caption: s.rightWhereReelEnded),
            ),
            Expanded(
              child: GridView.builder(
                padding: const EdgeInsets.fromLTRB(KSpace.gutter, 4, KSpace.gutter, KSpace.gutter),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3,
                  mainAxisSpacing: 12,
                  crossAxisSpacing: 10,
                  childAspectRatio: 132 / 232,
                ),
                itemCount: episodes.length,
                itemBuilder: (context, i) => _PartTwoCard(episode: episodes[i]),
              ),
            ),
          ],
        ),
      );
    },
  );
}

// =============================================================================
// New tonight
// =============================================================================

/// Landscape cards (200×112, 20 dp corners, art-tinted shadow) with the
/// title and "Series ✦ Ep 2" on paper underneath.
class _NewTonightRow extends StatelessWidget {
  const _NewTonightRow({required this.episodes, required this.tags});

  final List<Episode> episodes;
  final _HeroTagBook tags;

  static const _w = 200.0;
  static const _artH = 112.0;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final catalog = context.read<Catalog>();
    final heroTags = [for (final e in episodes) tags.take(HeroTags.episode(e.id), 'latest')];
    final scaler = MediaQuery.textScalerOf(context);
    final hindi = episodes.any(
      (e) =>
          KText.hasDevanagari(e.titleFor(s.lang)) || KText.hasDevanagari(catalog.seriesOf(e)?.titleFor(s.lang) ?? ''),
    );
    final height = _artH + 10 + scaler.scale(hindi ? 15 * 1.5 : 20) + 2 + scaler.scale(hindi ? 13 * 1.4 : 18) + 4;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        SectionHeader(title: s.newTonight, caption: s.freshPartsEvening, gap: _rowGap),
        SizedBox(
          height: height,
          child: ListView.builder(
            scrollDirection: Axis.horizontal,
            clipBehavior: Clip.none,
            padding: const EdgeInsets.symmetric(horizontal: KSpace.gutter),
            itemExtent: _w + 14,
            itemCount: episodes.length,
            itemBuilder: (context, i) {
              final e = episodes[i];
              final series = catalog.seriesOf(e);
              return Padding(
                padding: const EdgeInsets.only(right: 14),
                child: _LandscapeCard(
                  image: e.poster,
                  seed: e.id,
                  title: e.titleFor(s.lang),
                  meta: [series?.titleFor(s.lang) ?? '', s.epShort(e.episodeNumber)],
                  duration: formatDuration(e.duration),
                  heroTag: heroTags[i],
                  onTap: () => AppNav.openPlayer(context, e.id),
                  onLongPress: () => _showPeek(context, e),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _LandscapeCard extends StatelessWidget {
  const _LandscapeCard({
    required this.image,
    required this.seed,
    required this.title,
    required this.meta,
    required this.onTap,
    this.duration,
    this.heroTag,
    this.onLongPress,
  });

  final String image;
  final String seed;
  final String title;
  final List<String> meta;
  final String? duration;
  final Object? heroTag;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    const radius = BorderRadius.all(Radius.circular(KRadius.lg));
    Widget art = KImage(
      image,
      seed: seed,
      alignment: const Alignment(0, -0.4),
      cacheWidth: KImage.cacheWidthFor(context, 200),
    );
    if (heroTag != null) {
      art = Hero(tag: heroTag!, transitionOnUserGestures: true, flightShuttleBuilder: thumbFlightShuttle, child: art);
    }
    return Pressable(
      onTap: onTap,
      onLongPress: onLongPress,
      scale: KMotion.cardPressScale,
      semanticLabel: [title, ...meta.where((m) => m.isNotEmpty)].join(', '),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ArtShadow(
            source: image,
            borderRadius: radius,
            depth: 0.8,
            child: RepaintBoundary(
              child: ClipRRect(
                borderRadius: radius,
                child: SizedBox(
                  width: 200,
                  height: _NewTonightRow._artH,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      art,
                      if (duration != null)
                        Positioned(right: 8, bottom: 8, child: KBadge(duration!, tone: KBadgeTone.dark)),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: KText.forText(KText.bodyStrong.copyWith(height: 20 / 15, color: c.ink), title),
          ),
          const SizedBox(height: 2),
          KStarLine(meta, style: KText.caption.copyWith(color: c.inkMuted)),
        ],
      ),
    );
  }
}

// =============================================================================
// Genre shelves
// =============================================================================

/// Tall poster cards (112×176, 20 dp corners, art-tinted shadow) with the
/// series name and episode count on paper underneath.
class _SeriesShelf extends StatelessWidget {
  const _SeriesShelf({required this.title, required this.series, this.onSeeAll});

  final String title;
  final List<Series> series;
  final VoidCallback? onSeeAll;

  static const _w = 112.0;
  static const _artH = 176.0;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final catalog = context.read<Catalog>();
    final scaler = MediaQuery.textScalerOf(context);
    final hindi = series.any((x) => KText.hasDevanagari(x.titleFor(s.lang)));
    final height = _artH + 8 + scaler.scale(hindi ? 14 * 1.5 : 20) * 2 + 2 + scaler.scale(18) + 4;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        SectionHeader(title: title, actionLabel: onSeeAll == null ? null : s.seeAll, onAction: onSeeAll, gap: _rowGap),
        SizedBox(
          height: height,
          child: ListView.builder(
            scrollDirection: Axis.horizontal,
            clipBehavior: Clip.none,
            padding: const EdgeInsets.symmetric(horizontal: KSpace.gutter),
            itemExtent: _w + 12,
            itemCount: series.length,
            itemBuilder: (context, i) {
              final x = series[i];
              return Padding(
                padding: const EdgeInsets.only(right: 12),
                child: _PosterCard(series: x, episodes: catalog.episodeCount(x)),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _PosterCard extends StatelessWidget {
  const _PosterCard({required this.series, required this.episodes});

  final Series series;
  final int episodes;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.colors;
    final title = series.titleFor(s.lang);
    const radius = BorderRadius.all(Radius.circular(KRadius.lg));
    return Pressable(
      onTap: () => AppNav.openSeries(context, series.id),
      scale: KMotion.cardPressScale,
      semanticLabel: s.dotJoin([title, s.episodesCount(episodes), if (series.exclusive) s.premiumBadge]),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ArtShadow(
            source: series.poster,
            borderRadius: radius,
            depth: 0.8,
            child: RepaintBoundary(
              child: ClipRRect(
                borderRadius: radius,
                child: SizedBox(
                  width: _SeriesShelf._w,
                  height: _SeriesShelf._artH,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Hero(
                        tag: HeroTags.series(series.id),
                        flightShuttleBuilder: thumbFlightShuttle,
                        child: KImage(
                          series.poster,
                          seed: series.id,
                          cacheWidth: KImage.cacheWidthFor(context, _SeriesShelf._w),
                        ),
                      ),
                      if (series.exclusive)
                        Positioned(
                          top: 8,
                          left: 8,
                          right: 8,
                          child: Align(alignment: Alignment.topLeft, child: ExclusiveBadge(s.premiumBadge)),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: KText.forText(KText.bodyStrong.copyWith(fontSize: 14, height: 20 / 14, color: c.ink), title),
          ),
          const SizedBox(height: 2),
          Text(
            s.episodesCount(episodes),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: KText.caption.copyWith(color: c.inkMuted),
          ),
        ],
      ),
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
          mainAxisSpacing: 12,
          crossAxisSpacing: 10,
          childAspectRatio: 112 / 196,
        ),
        itemCount: series.length,
        itemBuilder: (context, i) {
          final x = series[i];
          return Thumb(
            image: x.poster,
            seed: x.id,
            radius: KRadius.lg,
            title: x.titleFor(s.lang),
            titleStyle: KText.forText(
              KText.caption.copyWith(fontSize: 14, height: 19 / 14, fontWeight: FontWeight.w600, color: Colors.white),
              x.titleFor(s.lang),
            ),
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

// =============================================================================
// Long-press peek
// =============================================================================

/// Compact peek: poster, title, meta and three 64 dp actions (Play / My
/// List / Share), each the existing AppNav call.
Future<void> _showPeek(BuildContext context, Episode e) {
  return showKSheet<void>(
    context,
    builder: (sheet) {
      final s = S.of(sheet);
      final c = sheet.colors;
      final catalog = sheet.read<Catalog>();
      final series = catalog.seriesOf(e);
      final title = s.partTitle(e.partLabelFor(s.lang), e.titleFor(s.lang));
      final nav = Navigator.of(sheet);
      final root = Navigator.of(context, rootNavigator: true).context;

      Widget action(IconData icon, String label, VoidCallback onTap) => Expanded(
        child: Pressable(
          semanticLabel: label,
          onTap: () {
            nav.pop();
            onTap();
          },
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 64),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(color: c.isLight ? c.surface : c.surfaceRaised, shape: BoxShape.circle),
                  alignment: Alignment.center,
                  child: Icon(icon, size: 22, color: c.ink),
                ),
                const SizedBox(height: 4),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: KText.caption.copyWith(color: c.inkMuted, fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
        ),
      );

      return Padding(
        padding: const EdgeInsets.fromLTRB(KSpace.gutter, 4, KSpace.gutter, KSpace.s4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(KRadius.md),
                  child: SizedBox(
                    width: 72,
                    height: 128,
                    child: KImage(e.poster, seed: e.id, cacheWidth: KImage.cacheWidthFor(sheet, 72)),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        title,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: KText.forText(KText.heading.copyWith(color: c.ink), title),
                      ),
                      const SizedBox(height: 4),
                      KStarLine([
                        series?.titleFor(s.lang) ?? '',
                        formatDuration(e.duration),
                      ], style: KText.caption.copyWith(color: c.inkMuted)),
                      if (e.hasCode) ...[const SizedBox(height: 8), CodeTicket(e.appCode)],
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: KSpace.s4),
            Row(
              children: [
                action(Icons.play_arrow_rounded, s.play, () => AppNav.openPlayer(root, e.id)),
                action(Icons.bookmark_border_rounded, s.myList, () async {
                  final added = await root.read<UserPrefs>().toggleMyList(e.seriesId);
                  if (root.mounted) AppNav.toast(root, added ? s.addedToMyList : s.removedFromMyList);
                }),
                action(Icons.ios_share_rounded, s.share, () => AppNav.showShareSheet(root, e.id)),
              ],
            ),
          ],
        ),
      );
    },
  );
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
      padding: const EdgeInsets.fromLTRB(KSpace.gutter, _sectionGap, KSpace.gutter, 0),
      child: Container(
        padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: BorderRadius.circular(KRadius.lg),
          border: Border.all(color: c.border),
        ),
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
        decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(KRadius.lg)),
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
              minWidth: 72,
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
    return KEmptyState(
      icon: offline ? Icons.cloud_off_rounded : Icons.auto_stories_outlined,
      illustration: offline ? null : const KahaniLogo(height: 56),
      message: offline ? s.offlineBanner : s.emptyCatalog,
      actionLabel: s.retry,
      actionVariant: KButtonVariant.secondary,
      onAction: () => context.read<Catalog>().refresh(),
      padding: const EdgeInsets.fromLTRB(KSpace.gutter * 2, 48, KSpace.gutter * 2, 0),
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
            Skeleton(width: 84, height: KSize.chipHeight, radius: KRadius.full),
            SizedBox(width: 8),
            Skeleton(width: 104, height: KSize.chipHeight, radius: KRadius.full),
            SizedBox(width: 8),
            Skeleton(width: 96, height: KSize.chipHeight, radius: KRadius.full),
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

/// Loading: warm shimmer shaped exactly like the page (hero, resume card,
/// Part-2 cards), never a spinner, with one soft line of copy.
class _HomeSkeleton extends StatelessWidget {
  const _HomeSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    const header = Padding(
      padding: EdgeInsets.symmetric(horizontal: KSpace.gutter),
      child: Align(alignment: Alignment.centerLeft, child: Skeleton.line(width: 200, height: 20)),
    );
    return Shimmer(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: KSpace.gutter),
            child: Skeleton.card(height: _heroHeight(context), radius: 28),
          ),
          const SizedBox(height: 10),
          Text(
            S.of(context).gettingStories,
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: KText.captionSoft.copyWith(color: c.inkMuted),
          ),
          const SizedBox(height: 18),
          header,
          const SizedBox(height: 14),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: KSpace.gutter),
            child: Skeleton.card(height: 96, radius: KRadius.xl),
          ),
          const SizedBox(height: 26),
          header,
          const SizedBox(height: 14),
          SizedBox(
            height: _FromInstagramRow._h,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              physics: const NeverScrollableScrollPhysics(),
              padding: const EdgeInsets.symmetric(horizontal: KSpace.gutter),
              itemCount: 4,
              separatorBuilder: (_, _) => const SizedBox(width: 12),
              itemBuilder: (_, _) => const Skeleton.card(width: _FromInstagramRow._w, height: _FromInstagramRow._h),
            ),
          ),
        ],
      ),
    );
  }
}
