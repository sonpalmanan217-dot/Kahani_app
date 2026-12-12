import 'dart:async';

import 'package:material_ui/material_ui.dart' hide Thumb;
import 'package:provider/provider.dart';

import '../../app/routes.dart';
import '../../design/widgets/widgets.dart';
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../services/analytics.dart';
import '../../state/catalog.dart';
import '../../state/rules.dart';
import '../../state/user_prefs.dart';

/// Strings not in `lib/l10n/strings.dart` yet (en + hi).
/// Screen 13 · Explore / Search.
///
/// Live results (150 ms debounce), an APP CODE MATCH card when the query is
/// an app code ("K482", "k 482", "482"), trending searches, recent searches
/// and a Browse genres grid that filters by genre.
class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key, this.initialQuery, this.genreId});

  /// Pre-filled query (trending term or app code).
  final String? initialQuery;

  /// Genre filter (from Home genre chips / Browse genres).
  final String? genreId;

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  static const _recentKey = 'recent_searches_v3';
  static const _recentMax = 6;

  late final TextEditingController _text = TextEditingController(text: widget.initialQuery?.trim() ?? '');
  final _focus = FocusNode();
  Timer? _debounce;
  late String _query = _text.text.trim();
  late bool _wasEmpty = _text.text.isEmpty;
  late String? _genreId = widget.genreId;
  List<String> _recent = const [];
  late final UserPrefs _prefs = context.read<UserPrefs>();

  @override
  void initState() {
    super.initState();
    try {
      _recent = _prefs.raw.getStringList(_recentKey) ?? const [];
    } catch (_) {
      _recent = const [];
    }
    _focus.addListener(_onFocus);
    if (widget.genreId == null && (widget.initialQuery ?? '').isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focus.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _focus.removeListener(_onFocus);
    _focus.dispose();
    _text.dispose();
    super.dispose();
  }

  void _onFocus() => setState(() {});

  void _onChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 150), () {
      if (mounted) setState(() => _query = value.trim());
    });
    // Toggle the clear button immediately.
    if (value.isEmpty != _wasEmpty) setState(() => _wasEmpty = value.isEmpty);
  }

  void _setQuery(String value, {bool remember = true}) {
    _debounce?.cancel();
    _text.value = TextEditingValue(
      text: value,
      selection: TextSelection.collapsed(offset: value.length),
    );
    setState(() {
      _query = value.trim();
      _wasEmpty = value.isEmpty;
    });
    if (remember) _remember(value);
  }

  void _clear() {
    _setQuery('', remember: false);
    _focus.requestFocus();
  }

  void _remember(String value) {
    final v = value.trim();
    if (v.isEmpty) return;
    final next = [v, ..._recent.where((r) => r.toLowerCase() != v.toLowerCase())].take(_recentMax).toList();
    setState(() => _recent = next);
    unawaited(_prefs.raw.setStringList(_recentKey, next));
  }

  void _clearRecent() {
    setState(() => _recent = const []);
    unawaited(_prefs.raw.remove(_recentKey));
  }

  void _pickGenre(String? id) {
    FocusScope.of(context).unfocus();
    _debounce?.cancel();
    _text.clear();
    setState(() {
      _wasEmpty = true;
      _genreId = id;
      _query = '';
    });
  }

  /// Opening something counts as a finished search.
  void _rememberCurrent() => _remember(_query);

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final catalog = context.watch<Catalog>();
    final genre = catalog.genreById(_genreId);
    final code = _query.isEmpty ? null : normalizeAppCode(_query);

    var result = _query.isEmpty ? SearchResult.empty : catalog.search(_query);
    if (genre != null && !result.isEmpty) {
      final ids = {for (final x in catalog.byGenre(genre.id)) x.id};
      result = SearchResult(
        codeMatch: result.codeMatch,
        series: result.series.where((x) => ids.contains(x.id)).toList(),
        episodes: result.episodes.where((e) => ids.contains(e.seriesId)).toList(),
      );
    }

    final String mode;
    final List<Widget> children;
    if (code != null) {
      mode = 'code';
      children = _codeContent(context, code, result.codeMatch);
    } else if (_query.isNotEmpty) {
      mode = 'results';
      children = _resultsContent(context, result, genre);
    } else if (genre != null) {
      mode = 'genre-${genre.id}';
      children = _genreContent(context, genre);
    } else {
      mode = 'browse';
      children = _browseContent(context);
    }

    return Scaffold(
      backgroundColor: c.bg,
      resizeToAvoidBottomInset: true,
      body: SafeArea(
        bottom: false,
        // Tablets / foldables: a centred phone-width column.
        child: KContentWidth(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(KSpace.gutter, 8, KSpace.gutter, 0),
                child: _SearchBar(
                  controller: _text,
                  focus: _focus,
                  onChanged: _onChanged,
                  onSubmitted: (v) {
                    _setQuery(v);
                    AppNav.openByCode(context, v);
                  },
                  onClear: _clear,
                ),
              ),
              Expanded(
                child: AnimatedSwitcher(
                  duration: KMotion.base,
                  switchInCurve: KMotion.easeOut,
                  switchOutCurve: Curves.easeIn,
                  layoutBuilder: (current, previous) =>
                      Stack(alignment: Alignment.topCenter, children: [...previous, ?current]),
                  child: ListView(
                    key: ValueKey(mode),
                    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                    physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
                    padding: EdgeInsets.fromLTRB(
                      KSpace.gutter,
                      18,
                      KSpace.gutter,
                      24 + MediaQuery.paddingOf(context).bottom,
                    ),
                    children: children,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------- sections

  List<Widget> _codeContent(BuildContext context, String code, Episode? match) {
    final s = S.of(context);
    final c = context.colors;
    return [
      // The kicker only claims a match when there is one.
      if (match != null) ...[_Kicker(s.appCodeMatch), const SizedBox(height: 8)],
      if (match != null)
        // Someone who typed a code wants to watch now: the whole card plays.
        _CodeMatchCard(
          episode: match,
          onPlay: () {
            _rememberCurrent();
            Analytics.I.searchCodeUsed();
            AppNav.openPlayer(context, match.id);
          },
        )
      else
        _Message(icon: Icons.tag_rounded, text: s.codeNotFound(code)),
      const SizedBox(height: 8),
      Text(
        s.codeHelp,
        style: KText.caption.copyWith(fontSize: 12, fontWeight: FontWeight.w400, color: c.inkMuted),
      ),
      const SizedBox(height: 18),
      ..._trendingAndGenres(context),
    ];
  }

  List<Widget> _resultsContent(BuildContext context, SearchResult r, Genre? genre) {
    final s = S.of(context);
    final catalog = context.read<Catalog>();
    return [
      if (genre != null) ...[
        Align(
          alignment: Alignment.centerLeft,
          child: _GenreFilterChip(genre: genre, onClear: () => _pickGenre(null)),
        ),
        const SizedBox(height: 12),
      ],
      if (r.isEmpty) ...[
        _Message(icon: Icons.search_off_rounded, text: s.noResults(_query)),
        const SizedBox(height: 18),
        ..._trendingAndGenres(context),
      ] else ...[
        if (r.series.isNotEmpty) ...[
          _SectionTitle(s.seriesHeader),
          const SizedBox(height: 4),
          for (final x in r.series)
            _ResultRow(
              image: x.poster,
              seed: x.id,
              title: x.titleFor(s.lang),
              subtitle: s.dotJoin([
                catalog.genreOfSeries(x)?.titleFor(s.lang) ?? '',
                s.episodesCount(catalog.episodeCount(x)),
                if (x.exclusive) s.premiumExclusive,
                if (x.appOnly) s.appOnly,
              ]),
              onTap: () {
                _rememberCurrent();
                AppNav.openSeries(context, x.id);
              },
            ),
          const SizedBox(height: 14),
        ],
        if (r.episodes.isNotEmpty) ...[
          _SectionTitle(s.episodes),
          const SizedBox(height: 4),
          for (final e in r.episodes) _episodeRow(context, e),
        ],
      ],
    ];
  }

  List<Widget> _genreContent(BuildContext context, Genre genre) {
    final s = S.of(context);
    final c = context.colors;
    final catalog = context.read<Catalog>();
    final series = catalog.byGenre(genre.id);
    final ids = {for (final x in series) x.id};
    final eps = catalog.latest.where((e) => ids.contains(e.seriesId)).take(20).toList();
    return [
      Row(
        children: [
          Expanded(
            child: Text(
              genre.titleFor(s.lang),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: KText.title.copyWith(color: c.ink),
            ),
          ),
          const SizedBox(width: 8),
          _GenreFilterChip(genre: genre, onClear: () => _pickGenre(null)),
        ],
      ),
      const SizedBox(height: 14),
      if (series.isEmpty)
        _Message(icon: Icons.auto_stories_outlined, text: s.emptyCatalog)
      else ...[
        _SectionTitle(s.seriesHeader),
        const SizedBox(height: 4),
        for (final x in series)
          _ResultRow(
            image: x.poster,
            seed: x.id,
            title: x.titleFor(s.lang),
            subtitle: s.dotJoin([
              s.episodesCount(catalog.episodeCount(x)),
              if (x.exclusive) s.premiumExclusive,
              if (x.appOnly) s.appOnly,
            ]),
            onTap: () => AppNav.openSeries(context, x.id),
          ),
      ],
      if (eps.isNotEmpty) ...[
        const SizedBox(height: 14),
        _SectionTitle(s.newEpisodes),
        const SizedBox(height: 4),
        for (final e in eps) _episodeRow(context, e, remember: false),
      ],
    ];
  }

  List<Widget> _browseContent(BuildContext context) {
    final s = S.of(context);
    final c = context.colors;
    return [
      if (_recent.isNotEmpty) ...[
        Row(
          children: [
            Expanded(child: _SectionTitle(s.recentSearches)),
            Pressable(
              onTap: _clearRecent,
              semanticLabel: s.clear,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: KSize.tapTarget, minWidth: KSize.tapTarget),
                child: Center(
                  child: Text(
                    s.clear,
                    style: KText.caption.copyWith(fontWeight: FontWeight.w600, color: c.primary),
                  ),
                ),
              ),
            ),
          ],
        ),
        // KChip pads its 36 high pill to 48 (6 above and below): subtract it.
        const SizedBox(height: 10 - 6),
        Wrap(
          spacing: 8,
          runSpacing: 0,
          children: [
            for (final r in _recent)
              IntrinsicWidth(
                child: KChip(label: r, icon: Icons.history_rounded, onTap: () => _setQuery(r)),
              ),
          ],
        ),
        const SizedBox(height: 18 - 6),
      ],
      Text(
        s.codeHelp,
        style: KText.caption.copyWith(fontSize: 12, fontWeight: FontWeight.w400, color: c.inkMuted),
      ),
      const SizedBox(height: 18),
      ..._trendingAndGenres(context),
    ];
  }

  List<Widget> _trendingAndGenres(BuildContext context) {
    final s = S.of(context);
    final genres = context.read<Catalog>().genres;
    return [
      _SectionTitle(s.trendingSearches),
      // KChip pads its 36 high pill to 48 (6 above and below): subtract it so
      // both sections keep the same heading-to-content spacing.
      const SizedBox(height: 10 - 6),
      Wrap(
        spacing: 8,
        // KChip already pads its 36 high pill to a 48 dp hit area (12 visible gap).
        runSpacing: 0,
        children: [
          for (final t in s.trendingTerms)
            IntrinsicWidth(
              child: KChip(label: t, onTap: () => _setQuery(t)),
            ),
        ],
      ),
      if (genres.isNotEmpty) ...[
        const SizedBox(height: 18 - 6),
        _SectionTitle(s.browseGenres),
        const SizedBox(height: 10),
        GridView.builder(
          shrinkWrap: true,
          primary: false,
          physics: const NeverScrollableScrollPhysics(),
          padding: EdgeInsets.zero,
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 3,
            mainAxisSpacing: 8,
            crossAxisSpacing: 8,
            mainAxisExtent: 120,
          ),
          itemCount: genres.length,
          itemBuilder: (context, i) => _GenreTile(genre: genres[i], onTap: () => _pickGenre(genres[i].id)),
        ),
      ],
    ];
  }

  Widget _episodeRow(BuildContext context, Episode e, {bool remember = true}) {
    final s = S.of(context);
    final catalog = context.read<Catalog>();
    final series = catalog.seriesOf(e);
    final part = e.partLabelFor(s.lang);
    return _ResultRow(
      image: e.poster,
      seed: e.id,
      title: s.titleWithPart(e.titleFor(s.lang), part),
      subtitle: s.dotJoin([
        series?.titleFor(s.lang) ?? '',
        s.epShort(e.episodeNumber),
        formatDuration(e.duration),
        if (e.hasCode) e.appCode,
      ]),
      heroTag: HeroTags.episode(e.id),
      onTap: () {
        if (remember) _rememberCurrent();
        AppNav.openPlayer(context, e.id);
      },
    );
  }
}

// =============================================================================
// Widgets
// =============================================================================

class _SearchBar extends StatelessWidget {
  const _SearchBar({
    required this.controller,
    required this.focus,
    required this.onChanged,
    required this.onSubmitted,
    required this.onClear,
  });

  final TextEditingController controller;
  final FocusNode focus;
  final ValueChanged<String> onChanged;
  final ValueChanged<String> onSubmitted;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.colors;
    final focused = focus.hasFocus;
    final hasText = controller.text.isNotEmpty;
    return Row(
      children: [
        KIconButton(
          icon: Icons.chevron_left_rounded,
          iconSize: 28,
          filled: true,
          leading: true,
          semanticLabel: s.back,
          onTap: () => Navigator.of(context).maybePop(),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: focus.requestFocus,
            child: AnimatedContainer(
              duration: KMotion.base,
              curve: KMotion.easeOut,
              height: KSize.searchHeight,
              padding: const EdgeInsets.only(left: 14, right: 4),
              decoration: BoxDecoration(
                color: focused || hasText ? c.bg : c.surface,
                borderRadius: BorderRadius.circular(KRadius.md),
                border: Border.all(color: focused || hasText ? c.primary : c.surface, width: 1.5),
              ),
              child: Row(
                children: [
                  Icon(Icons.search_rounded, size: 22, color: c.inkMuted),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: controller,
                      focusNode: focus,
                      onChanged: onChanged,
                      onSubmitted: onSubmitted,
                      textInputAction: TextInputAction.search,
                      textCapitalization: TextCapitalization.none,
                      autocorrect: false,
                      cursorColor: c.primary,
                      maxLines: 1,
                      style: KText.body.copyWith(fontSize: 16, fontWeight: FontWeight.w600, color: c.ink),
                      decoration: InputDecoration(
                        isCollapsed: true,
                        filled: false,
                        contentPadding: EdgeInsets.zero,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        hintText: s.searchFieldHint,
                        hintMaxLines: 1,
                        hintStyle: KText.body.copyWith(fontSize: 16, color: c.inkMuted),
                      ),
                    ),
                  ),
                  AnimatedSwitcher(
                    duration: KMotion.fast,
                    child: hasText
                        ? KIconButton(
                            key: const ValueKey('clear'),
                            icon: Icons.close_rounded,
                            iconSize: 20,
                            size: 40,
                            semanticLabel: s.clear,
                            onTap: onClear,
                          )
                        : const SizedBox(key: ValueKey('none'), width: 10),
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

/// "APP CODE MATCH" — 12/600 muted, letter-spaced.
class _Kicker extends StatelessWidget {
  const _Kicker(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: KText.caption.copyWith(
      fontSize: 12,
      fontWeight: FontWeight.w600,
      letterSpacing: 0.72,
      color: context.colors.inkMuted,
    ),
  );
}

/// 15/600 section title ("Trending searches", "Browse genres").
class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: KText.bodyStrong.copyWith(color: context.colors.ink),
  );
}

class _CodeMatchCard extends StatelessWidget {
  const _CodeMatchCard({required this.episode, required this.onPlay});

  final Episode episode;
  final VoidCallback onPlay;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.colors;
    final catalog = context.read<Catalog>();
    final series = catalog.seriesOf(episode);
    final part = episode.partLabelFor(s.lang);
    final title = s.titleWithPart(episode.titleFor(s.lang), part);
    final meta = s.dotJoin([series?.titleFor(s.lang) ?? '', formatDuration(episode.duration)]);
    return Pressable(
      scale: 0.98,
      onTap: onPlay,
      semanticLabel: s.dotJoin([s.play, title, meta]),
      // The label already carries title and meta; don't read them twice.
      child: ExcludeSemantics(
        child: Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: c.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: c.primary, width: 1.5),
          ),
          child: Row(
            children: [
              SizedBox(
                width: 76,
                height: 112,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Hero(
                        tag: HeroTags.episode(episode.id),
                        transitionOnUserGestures: true,
                        child: KImage(episode.poster, seed: episode.id, cacheWidth: 240),
                      ),
                      if (part.isNotEmpty)
                        Positioned(
                          left: 6,
                          top: 6,
                          right: 6,
                          child: Align(
                            alignment: Alignment.topLeft,
                            child: KBadge(part, tone: KBadgeTone.primary, uppercase: true),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: KText.bodyStrong.copyWith(fontSize: 16, color: c.ink),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      meta,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: KText.caption.copyWith(fontWeight: FontWeight.w400, color: c.inkMuted),
                    ),
                    if (series?.appOnly ?? false) ...[
                      const SizedBox(height: 6),
                      KBadge(s.appOnlyBadge, tone: KBadgeTone.accent),
                    ],
                    const SizedBox(height: 10),
                    // Visual affordance only: the whole card (a 132 dp target) plays.
                    Container(
                      height: 40,
                      padding: const EdgeInsets.only(left: 10, right: 16),
                      decoration: BoxDecoration(color: c.primary, borderRadius: BorderRadius.circular(KRadius.sm)),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.play_arrow_rounded, size: 20, color: c.onPrimary),
                          const SizedBox(width: 6),
                          Text(
                            s.play,
                            style: KText.caption.copyWith(fontWeight: FontWeight.w600, color: c.onPrimary),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _GenreTile extends StatelessWidget {
  const _GenreTile({required this.genre, required this.onTap});

  final Genre genre;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final title = genre.titleFor(s.lang);
    final cacheW = (140 * MediaQuery.devicePixelRatioOf(context)).round();
    return Pressable(
      scale: 0.96,
      onTap: onTap,
      semanticLabel: title,
      child: RepaintBoundary(
        child: ClipRRect(
          borderRadius: BorderRadius.circular(KRadius.md),
          child: Stack(
            fit: StackFit.expand,
            children: [
              KImage(genre.art, seed: genre.id, alignment: const Alignment(0, 0.4), cacheWidth: cacheW),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: Container(
                  decoration: const BoxDecoration(gradient: KScrim.bottom),
                  padding: const EdgeInsets.fromLTRB(8, 28, 8, 6),
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: KText.caption.copyWith(fontWeight: FontWeight.w600, color: Colors.white),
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

class _GenreFilterChip extends StatelessWidget {
  const _GenreFilterChip({required this.genre, required this.onClear});

  final Genre genre;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.colors;
    return Pressable(
      onTap: onClear,
      semanticLabel: '${genre.titleFor(s.lang)}, ${s.clear}',
      child: Container(
        // 36 high pill in a 48 dp hit area.
        margin: const EdgeInsets.symmetric(vertical: (KSize.tapTarget - KSize.chipHeight) / 2),
        height: KSize.chipHeight,
        padding: const EdgeInsets.only(left: 14, right: 10),
        decoration: BoxDecoration(color: c.ink, borderRadius: BorderRadius.circular(KRadius.full)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                genre.titleFor(s.lang),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: KText.caption.copyWith(fontWeight: FontWeight.w600, color: c.bg),
              ),
            ),
            const SizedBox(width: 6),
            Icon(Icons.close_rounded, size: 16, color: c.bg),
          ],
        ),
      ),
    );
  }
}

class _ResultRow extends StatelessWidget {
  const _ResultRow({
    required this.image,
    required this.seed,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.heroTag,
  });

  final String image;
  final String seed;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final Object? heroTag;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    Widget art = KImage(image, seed: seed, cacheWidth: 160);
    if (heroTag != null) art = Hero(tag: heroTag!, transitionOnUserGestures: true, child: art);
    return Pressable(
      scale: 0.98,
      onTap: onTap,
      semanticLabel: title,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            SizedBox(
              width: 52,
              height: 72,
              child: ClipRRect(borderRadius: BorderRadius.circular(10), child: art),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: KText.bodyStrong.copyWith(color: c.ink),
                  ),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: KText.caption.copyWith(fontWeight: FontWeight.w400, color: c.inkMuted),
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

class _Message extends StatelessWidget {
  const _Message({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(16)),
      child: Row(
        children: [
          Icon(icon, size: 22, color: c.inkMuted),
          const SizedBox(width: 12),
          Expanded(
            child: Text(text, style: KText.body.copyWith(color: c.ink)),
          ),
        ],
      ),
    );
  }
}
