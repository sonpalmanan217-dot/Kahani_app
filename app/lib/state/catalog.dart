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
/// Episodes more than 24h in the future are never exposed.
class Catalog extends ChangeNotifier {
  Catalog({required this.repository, this.cache, DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  final ContentRepository repository;
  final CatalogCache? cache;
  final DateTime Function() _clock;

  CatalogData _data = CatalogData.empty;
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

  DateTime get now => _clock().toUtc();
  bool get loading => _loading;

  /// True once any data (cache or network) is available.
  bool get isReady => _loadedOnce;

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
  Future<void> refreshIfStale({Duration maxAge = const Duration(minutes: 15)}) async {
    if (isStale(maxAge)) await refresh();
  }

  String? get error => _error;

  /// Shows the cached catalog at once, then refreshes from the network.
  ///
  /// The cache (a file) is read in parallel with the network: whichever comes
  /// first is shown, and fresh network data always wins.
  Future<void> load() async {
    final cached = cache?.read().catchError((Object _) => null);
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
      _set(data);
      _lastFetch = _clock();
      _offline = false;
      _error = null;
      // Saved in the background (file IO); a failed save only costs the offline copy.
      unawaited(cache?.write(data).catchError((Object _) {}));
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
    final limit = now.add(earlyAccessWindow);
    final visible = data.episodes.where((e) => !e.publishAt.isAfter(limit)).toList();
    _genres = List.unmodifiable(List.of(data.genres)..sort((a, b) => a.sortOrder.compareTo(b.sortOrder)));
    _series = List.unmodifiable(List.of(data.series)..sort((a, b) => a.sortOrder.compareTo(b.sortOrder)));
    _seriesById = {for (final s in data.series) s.id: s};
    _episodeById = {for (final e in visible) e.id: e};
    _episodeByCode = {for (final e in visible.where((e) => e.hasCode)) e.appCode: e};
    _genreById = {for (final g in data.genres) g.id: g};
    _episodesBySeries = {};
    for (final e in visible) {
      (_episodesBySeries[e.seriesId] ??= []).add(e);
    }
    for (final list in _episodesBySeries.values) {
      list.sort((a, b) => a.episodeNumber.compareTo(b.episodeNumber));
    }
  }

  // ---- Lists ----

  List<Genre> get genres => _genres;
  List<Series> get series => _series;

  /// All visible episodes (published or within the 24h early window).
  List<Episode> get episodes => _episodeById.values.toList();
  List<Short> get shorts => List.unmodifiable(_data.shorts);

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

  /// Episodes of a series in order (visible ones only).
  List<Episode> episodesOf(String seriesId) => List.unmodifiable(_episodesBySeries[seriesId] ?? const []);

  /// Planned total ("40 episodes"), or the published count.
  int episodeCount(Series s) {
    final n = _episodesBySeries[s.id]?.length ?? 0;
    return s.totalEpisodes > n ? s.totalEpisodes : n;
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

  List<Series> byGenre(String genreId) => series.where((s) => s.genre == genreId).toList();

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
    final released = episodes.where((e) => !e.publishAt.isAfter(now)).toList()
      ..sort((a, b) => b.publishAt.compareTo(a.publishAt));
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

  /// "From Instagram · Part 2s": episodes continuing a reel, newest first.
  List<Episode> get fromInstagram =>
      episodes.where((e) => e.fromInstagram && !e.publishAt.isAfter(now)).toList()
        ..sort((a, b) => b.publishAt.compareTo(a.publishAt));

  /// Newest released episodes across all series.
  List<Episode> get latest =>
      episodes.where((e) => !e.publishAt.isAfter(now)).toList()..sort((a, b) => b.publishAt.compareTo(a.publishAt));

  /// Coming within 24h (Premium watches a day early).
  List<Episode> get comingEarly =>
      episodes.where((e) => e.publishAt.isAfter(now)).toList()..sort((a, b) => a.publishAt.compareTo(b.publishAt));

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
    for (final s in _data.shorts) {
      if (s.id == id) return s;
    }
    return null;
  }

  // ---- Search ----

  /// Hinglish-friendly search over series and episodes (titles in both
  /// languages, descriptions, tags, genre names). An app code ("K482")
  /// jumps straight to its episode via [SearchResult.codeMatch].
  SearchResult search(String query) {
    final q = normalizeForSearch(query);
    if (q.isEmpty) return SearchResult.empty;
    final code = byCode(query);

    final seriesHits = series.where((s) {
      final g = _genreById[s.genre];
      return normalizeForSearch(
        [s.title, s.titleEn, s.description, s.descriptionEn, ...s.tags, g?.title ?? '', g?.titleEn ?? ''].join(' '),
      ).contains(q);
    }).toList();

    final epHits = episodes.where((e) {
      if (code != null && e.id == code.id) return false;
      return normalizeForSearch([e.title, e.titleEn, e.summary, e.summaryEn, e.appCode, ...e.tags].join(' '))
          .contains(q);
    }).toList()..sort((a, b) => b.publishAt.compareTo(a.publishAt));

    return SearchResult(codeMatch: code, series: seriesHits, episodes: epHits.take(50).toList());
  }
}
