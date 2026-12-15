import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/content_repository.dart';
import '../models/models.dart';
import 'rules.dart';
import 'user_prefs.dart';

/// Result of [Catalog.search].
class SearchResult {
  const SearchResult({this.codeMatch, this.series = const [], this.episodes = const []});

  /// Set when the query is an app code (e.g. "K482") that matches an episode.
  final Episode? codeMatch;
  final List<Series> series;
  final List<Episode> episodes;

  bool get isEmpty => codeMatch == null && series.isEmpty && episodes.isEmpty;
  static const empty = SearchResult();
}

/// The story catalog: genres, series, episodes and shorts.
///
/// Loads the cached copy first (instant, offline), then refreshes.
/// Episodes not out yet (publish_at in the future) are never exposed.
/// With [hideExclusive], Premium-only (exclusive) series, their episodes and
/// shorts are not exposed either, nor Premium-access parts of normal series
/// (a build where Premium cannot be bought).
class Catalog extends ChangeNotifier {
  Catalog({
    required this.repository,
    this.cache,
    DateTime Function()? clock,
    this.hideExclusive = false,
    this.freeOnly = false,
  }) : _clock = clock ?? DateTime.now;

  final ContentRepository repository;
  final CatalogCache? cache;

  /// Drop exclusive series everywhere: lists, search, codes, links, shorts;
  /// and drop `access: premium` parts of normal series (the server opens them
  /// only with Premium, never with an ad). Set when Premium is unavailable on
  /// this platform (e.g. Android v1), so there is no Premium-only story or
  /// part the viewer could never watch, and no rewarded ad is offered for a
  /// part the server would refuse.
  final bool hideExclusive;

  /// The free client never recategorizes a restricted episode. Apply the
  /// same filter to fresh data, offline caches, codes, search and links.
  final bool freeOnly;
  final DateTime Function() _clock;

  CatalogData _data = CatalogData.empty;
  List<Short> _shorts = const [];
  bool _loading = false;
  bool _offline = false;
  String? _error;
  bool _loadedOnce = false;
  final Completer<void> _firstLoad = Completer<void>();
  DateTime? _lastFetch;

  // Indexes, rebuilt on every load.
  Map<String, Series> _seriesById = {};
  Map<String, Episode> _episodeById = {};
  Map<String, Episode> _episodeByCode = {};
  Map<String, List<Episode>> _episodesBySeries = {};
  Map<String, Genre> _genreById = {};
  List<Genre> _genres = const [];
  List<Series> _series = const [];
  // Derived lists, built once per load (Home reads them on every build).
  List<Episode> _episodes = const [];
  List<Episode> _latest = const [];
  List<Episode> _fromInstagram = const [];
  Map<String, List<Series>> _seriesByGenre = {};
  // Normalized search text per series / episode id, built on the first search.
  Map<String, String>? _seriesHay;
  Map<String, String>? _episodeHay;
  (int, String, SearchResult)? _lastSearch;
  int _version = 0;
  // Earliest publish_at of an episode hidden as not out yet (by this phone's clock).
  DateTime? _nextReveal;

  /// Bumped each time new catalog data is applied (not for loading/offline
  /// flags). Select this to rebuild only when the content changed.
  int get version => _version;

  DateTime get now => _clock().toUtc();
  bool get loading => _loading;

  /// True once any data (cache or network) is available.
  bool get isReady => _loadedOnce;

  /// The data came from the bundled sample feed, not the real catalog.
  bool get fromDemo => _data.fromDemo;

  /// [id] is offered but not out yet by this device's clock (scheduled):
  /// hidden from lists, yet still a real episode (keep its download).
  bool isUpcoming(String id) => _upcomingIds.contains(id);
  Set<String> _upcomingIds = const {};

  /// When the last successful network refresh finished (null: never, e.g.
  /// an offline start showing the cached copy).
  DateTime? get lastFetch => _lastFetch;

  /// Completes when [isReady] first becomes true (or after [timeout]).
  Future<void> whenReady({Duration timeout = const Duration(seconds: 6)}) =>
      _firstLoad.future.timeout(timeout, onTimeout: () {});

  /// Last refresh failed; showing cached data (or nothing).
  bool get offline => _offline;

  /// True when the catalog never came from the network, the last refresh
  /// failed, or the last successful fetch is older than [maxAge].
  bool isStale(Duration maxAge) {
    final last = _lastFetch;
    return _offline || last == null || _clock().difference(last) > maxAge;
  }

  /// Refreshes when [isStale]; used on app resume so links to episodes
  /// published since the last session resolve.
  Future<void> refreshIfStale({Duration maxAge = const Duration(minutes: 3)}) async {
    if (isStale(maxAge)) await refresh();
  }

  String? get error => _error;

  /// Shows the cached catalog at once, then refreshes from the network.
  ///
  /// The cache (a file) is read in parallel with the network: whichever comes
  /// first is shown, and fresh network data always wins.
  Future<void> load() async {
    // Not parsed at all when the network already answered.
    final cached = cache?.read(skip: () => _lastFetch != null).catchError((Object _) => null);
    void useCache(CatalogData? c) {
      if (c != null && !c.isEmpty && _lastFetch == null && _data.isEmpty) {
        _set(c);
        notifyListeners();
      }
    }

    unawaited(cached?.then(useCache));
    await refresh();
    // Offline start: wait for the cached copy before reporting "loaded".
    if (_lastFetch == null && cached != null) useCache(await cached);
  }

  /// Fetches from the network. A call while a fetch is running joins it.
  Future<void> refresh() => _inflight ??= _refresh().whenComplete(() => _inflight = null);

  Future<void>? _inflight;

  Future<void> _refresh() async {
    _loading = true;
    notifyListeners();
    try {
      final data = await repository.fetch();
      // The initial placeholder is CatalogData.empty too. The first
      // successful empty response must still finish loading and notify Home.
      final unchanged = _loadedOnce && identical(data, _data);
      // A 304 re-applies too once a hidden part is due (slow phone clock),
      // so it shows without waiting for a content change.
      final due = _nextReveal != null && !_nextReveal!.isAfter(now);
      if (!unchanged || due) _set(data);
      _lastFetch = _clock();
      _offline = false;
      _error = null;
      // Saved in the background (file IO); a failed save only costs the offline copy.
      if (!unchanged) unawaited(cache?.write(data).catchError((Object _) {}));
    } catch (e) {
      _offline = true;
      _error = '$e';
      _loadedOnce = true; // let the UI show its empty/offline state
      if (!_firstLoad.isCompleted) _firstLoad.complete();
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  /// For tests and previews.
  @visibleForTesting
  void setData(CatalogData data) {
    _set(data);
    notifyListeners();
  }

  void _set(CatalogData data) {
    _data = data;
    _loadedOnce = true;
    if (!_firstLoad.isCompleted) _firstLoad.complete();
    final at = now;
    final eligibleSeries = {
      for (final s in data.series)
        if (!(hideExclusive || freeOnly) || !s.exclusive) s.id,
    };
    final visible = <Episode>[];
    final upcoming = <String>{};
    DateTime? nextReveal;
    for (final e in data.episodes) {
      if ((freeOnly || hideExclusive) && !eligibleSeries.contains(e.seriesId)) continue;
      if (freeOnly && e.access != EpisodeAccess.free) continue;
      if (hideExclusive && e.access == EpisodeAccess.premium) continue;
      if (!isScheduled(e, at)) {
        visible.add(e);
      } else {
        upcoming.add(e.id);
        if (nextReveal == null || e.publishAt.isBefore(nextReveal)) nextReveal = e.publishAt;
      }
    }
    _nextReveal = nextReveal;
    _upcomingIds = upcoming;
    if (freeOnly) {
      // No empty shelves or Shorts pointing to an unplayable series.
      eligibleSeries.retainAll(visible.map((e) => e.seriesId));
    }
    // No blank cards: a series without its own poster shows the poster of
    // its first visible part (lowest part number that has one), and a part
    // or clip without one shows its series' poster. The data (and the
    // offline cache) keep the publisher's values.
    final firstPoster = <String, (int, String)>{};
    for (final e in visible) {
      if (e.poster.isEmpty) continue;
      final best = firstPoster[e.seriesId];
      if (best == null || e.episodeNumber < best.$1) firstPoster[e.seriesId] = (e.episodeNumber, e.poster);
    }
    final allSeries = [
      for (final s in data.series)
        if (eligibleSeries.contains(s.id))
          s.poster.isEmpty && firstPoster.containsKey(s.id) ? s.copyWith(poster: firstPoster[s.id]!.$2) : s,
    ];
    final seriesPoster = {for (final s in allSeries) s.id: s.poster};
    for (var i = 0; i < visible.length; i++) {
      final e = visible[i];
      final poster = seriesPoster[e.seriesId] ?? '';
      if (e.poster.isEmpty && poster.isNotEmpty) visible[i] = e.copyWith(poster: poster);
    }
    final partPoster = {for (final e in visible) e.id: e.poster};
    String clipPoster(Short clip) {
      final part = partPoster[clip.episodeId] ?? '';
      return part.isNotEmpty ? part : seriesPoster[clip.seriesId] ?? '';
    }

    final publicParts = {for (final e in visible) e.id: e.seriesId};
    _shorts = List.unmodifiable([
      for (final clip in data.shorts)
        if (eligibleSeries.contains(clip.seriesId) &&
            (!freeOnly || clip.episodeId.isEmpty || publicParts[clip.episodeId] == clip.seriesId))
          clip.poster.isEmpty ? clip.copyWith(poster: clipPoster(clip)) : clip,
    ]);
    _series = List.unmodifiable(List.of(allSeries)..sort((a, b) => a.sortOrder.compareTo(b.sortOrder)));
    _seriesById = {for (final s in allSeries) s.id: s};
    _episodeById = {for (final e in visible) e.id: e};
    _episodeByCode = {for (final e in visible.where((e) => e.hasCode)) e.appCode: e};
    _genreById = {for (final g in data.genres) g.id: g};
    _episodesBySeries = {};
    for (final e in visible) {
      (_episodesBySeries[e.seriesId] ??= []).add(e);
    }
    for (final e in _episodesBySeries.entries) {
      _episodesBySeries[e.key] = List.unmodifiable(e.value..sort((a, b) => a.episodeNumber.compareTo(b.episodeNumber)));
    }
    _episodes = List.unmodifiable(visible);
    // Visible = already out, so "latest" needs no time filter.
    _latest = List.unmodifiable(List.of(visible)..sort((a, b) => b.publishAt.compareTo(a.publishAt)));
    _fromInstagram = List.unmodifiable(_latest.where((e) => e.fromInstagram));
    final byGenre = <String, List<Series>>{};
    for (final x in _series) {
      (byGenre[x.genre] ??= []).add(x);
    }
    _seriesByGenre = {for (final e in byGenre.entries) e.key: List.unmodifiable(e.value)};
    // A filtered build lists only genres with a story to watch (onboarding
    // interests, Search › Browse genres), never an empty genre.
    final filtered = freeOnly || hideExclusive;
    _genres = List.unmodifiable(
      data.genres.where((g) => !filtered || byGenre.containsKey(g.id)).toList()
        ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder)),
    );
    _seriesHay = null;
    _episodeHay = null;
    _lastSearch = null;
    _version++;
  }

  // ---- Lists ----

  List<Genre> get genres => _genres;
  List<Series> get series => _series;

  /// All visible episodes (already out). Read-only.
  List<Episode> get episodes => _episodes;
  List<Short> get shorts => _shorts;

  // ---- Lookups ----

  Genre? genreById(String? id) => id == null ? null : _genreById[id];
  Series? seriesById(String? id) => id == null ? null : _seriesById[id];
  Episode? episodeById(String? id) => id == null ? null : _episodeById[id];

  /// Episode for an app code like "K482" (also accepts "k482", "482").
  Episode? byCode(String code) {
    final c = normalizeAppCode(code);
    return c == null ? null : _episodeByCode[c];
  }

  /// Series of an episode.
  Series? seriesOf(Episode e) => _seriesById[e.seriesId];
  Genre? genreOfSeries(Series s) => _genreById[s.genre];

  /// Episodes of a series in order (visible ones only). Read-only.
  List<Episode> episodesOf(String seriesId) => _episodesBySeries[seriesId] ?? const [];

  /// Planned total ("40 episodes"), or the published count.
  int episodeCount(Series s) {
    final n = _episodesBySeries[s.id]?.length ?? 0;
    return s.totalEpisodes > n ? s.totalEpisodes : n;
  }

  /// [e] is the last visible part, but the series plans more parts than
  /// are visible here (not out yet, or not Free in this build): NextUp says
  /// more parts are coming instead of only "all caught up".
  bool morePartsComing(Episode e) {
    final s = _seriesById[e.seriesId];
    if (s == null || nextAfter(e) != null) return false;
    final total = episodeCount(s);
    return total > episodesOf(s.id).length && e.episodeNumber < total;
  }

  Episode? firstEpisode(String seriesId) {
    final list = _episodesBySeries[seriesId];
    return (list == null || list.isEmpty) ? null : list.first;
  }

  Episode? nextAfter(Episode e) {
    final list = _episodesBySeries[e.seriesId] ?? const [];
    final i = list.indexWhere((x) => x.id == e.id);
    return (i >= 0 && i + 1 < list.length) ? list[i + 1] : null;
  }

  Episode? previousBefore(Episode e) {
    final list = _episodesBySeries[e.seriesId] ?? const [];
    final i = list.indexWhere((x) => x.id == e.id);
    return i > 0 ? list[i - 1] : null;
  }

  // ---- Home rows ----

  /// Series of a genre in catalog order. Read-only.
  List<Series> byGenre(String genreId) => _seriesByGenre[genreId] ?? const [];

  /// Series ordered for the viewer: picked genres first (in pick order), then the rest.
  List<Series> forYou(List<String> interests) {
    final all = series;
    if (interests.isEmpty) return all;
    int rank(Series s) {
      final i = interests.indexOf(s.genre);
      return i < 0 ? interests.length : i;
    }

    final list = List.of(all);
    mergeSort(list, compare: (a, b) => rank(a).compareTo(rank(b)));
    return list;
  }

  /// "Today's pick": the episode an admin picked for today's IST date
  /// (`todays_pick_date`), else the newest released episode from the viewer's
  /// genres (any genre if none match).
  Episode? todaysPick(List<String> interests) {
    final released = _latest;
    if (released.isEmpty) return null;
    final ist = now.toUtc().add(const Duration(hours: 5, minutes: 30));
    final today =
        '${ist.year.toString().padLeft(4, '0')}-${ist.month.toString().padLeft(2, '0')}-${ist.day.toString().padLeft(2, '0')}';
    for (final e in released) {
      if (e.todaysPickDate == today) return e;
    }
    for (final e in released) {
      final s = _seriesById[e.seriesId];
      if (s != null && interests.contains(s.genre)) return e;
    }
    return released.first;
  }

  /// "From Instagram · Part 2s": episodes continuing a reel, newest first. Read-only.
  List<Episode> get fromInstagram => _fromInstagram;

  /// Newest released episodes across all series. Read-only.
  List<Episode> get latest => _latest;

  /// Started but not finished, most recently played first.
  List<Episode> continueWatching(UserPrefs prefs) =>
      prefs.inProgressIds.map((id) => _episodeById[id]).whereType<Episode>().toList();

  /// Where to resume a series: first unfinished episode after the last one watched.
  Episode? resumeEpisode(String seriesId, UserPrefs prefs) {
    final list = episodesOf(seriesId);
    if (list.isEmpty) return null;
    for (final id in prefs.inProgressIds) {
      final e = _episodeById[id];
      if (e != null && e.seriesId == seriesId) return e;
    }
    for (final e in list) {
      if (!prefs.isCompleted(e.id)) return e;
    }
    return list.first;
  }

  Short? shortById(String id) {
    for (final s in _shorts) {
      if (s.id == id) return s;
    }
    return null;
  }

  // ---- Search ----

  /// Hinglish-friendly search over series and episodes (titles in both
  /// languages, descriptions, tags, genre names). An app code ("K482")
  /// jumps straight to its episode via [SearchResult.codeMatch].
  ///
  /// The normalized text of every item is built once per catalog version, and
  /// the last answer is reused (rebuilds of the search screen cost nothing).
  SearchResult search(String query) {
    final last = _lastSearch;
    if (last != null && last.$1 == _version && last.$2 == query) return last.$3;
    final result = _search(query);
    _lastSearch = (_version, query, result);
    return result;
  }

  SearchResult _search(String query) {
    final q = normalizeForSearch(query);
    if (q.isEmpty) return SearchResult.empty;
    final code = byCode(query);

    final seriesHay = _seriesHay ??= {
      for (final s in _series)
        s.id: normalizeForSearch(
          [
            s.title,
            s.titleEn,
            s.description,
            s.descriptionEn,
            ...s.tags,
            _genreById[s.genre]?.title ?? '',
            _genreById[s.genre]?.titleEn ?? '',
          ].join(' '),
        ),
    };
    final episodeHay = _episodeHay ??= {
      for (final e in _episodes)
        e.id: normalizeForSearch([e.title, e.titleEn, e.summary, e.summaryEn, e.appCode, ...e.tags].join(' ')),
    };

    final seriesHits = _series.where((s) => seriesHay[s.id]?.contains(q) ?? false).toList();
    // _latest is newest first already.
    final epHits = _latest
        .where((e) => !(code != null && e.id == code.id) && (episodeHay[e.id]?.contains(q) ?? false))
        .take(50)
        .toList();

    return SearchResult(codeMatch: code, series: seriesHits, episodes: epHits);
  }
}
