import 'package:flutter/foundation.dart';

import '../config.dart';
import '../data/content_repository.dart';
import '../models/models.dart';
import '../services/local_store.dart';
import 'rules.dart';

/// Holds the story catalog and answers "what can this viewer watch?".
class CatalogController extends ChangeNotifier {
  CatalogController({
    required this.repository,
    required this.store,
    required this.isPremium,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final ContentRepository repository;
  final LocalStore store;
  final bool Function() isPremium;
  final DateTime Function() _clock;

  Catalog _catalog = Catalog.empty;
  bool loading = false;
  bool offline = false;
  String? error;

  DateTime get now => _clock().toUtc();

  /// Shows the cached catalog at once, then refreshes from the network.
  Future<void> load() async {
    final cached = store.cachedCatalog;
    if (cached != null && _catalog.episodes.isEmpty) {
      _catalog = cached;
      notifyListeners();
    }
    await refresh();
  }

  Future<void> refresh() async {
    loading = true;
    notifyListeners();
    try {
      _catalog = await repository.fetchCatalog();
      offline = false;
      error = null;
      await store.cacheCatalog(_catalog);
    } catch (e) {
      offline = true;
      error = '$e';
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  List<Series> get series => _catalog.series;

  /// Every episode this viewer may see (hidden future episodes removed).
  List<Episode> get episodes => _catalog.episodes.where((e) => access(e) != EpisodeAccess.hidden).toList();

  EpisodeAccess access(Episode e) => accessFor(
    e,
    now: now,
    isPremium: isPremium(),
    adUnlocked: store.adUnlocked.contains(e.id),
    premiumEnabled: AppConfig.premiumEnabled,
  );

  Episode? episodeById(String id) {
    for (final e in _catalog.episodes) {
      if (e.id == id) return e;
    }
    return null;
  }

  Series? seriesById(String? id) {
    if (id == null) return null;
    for (final s in _catalog.series) {
      if (s.id == id) return s;
    }
    return null;
  }

  Episode? get today => todaysStory(episodes, now, premiumEnabled: AppConfig.premiumEnabled);

  /// Episodes coming out within 24 hours (Premium gets them early).
  List<Episode> get comingEarly =>
      episodes.where((e) => e.publishAt.isAfter(now)).toList()..sort((a, b) => a.publishAt.compareTo(b.publishAt));

  List<Series> seriesForPage(String pageId) =>
      series.where((s) => s.page == pageId).toList()..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));

  /// Single stories of a page that are not part of a series, newest first.
  List<Episode> singlesForPage(String pageId) =>
      episodes.where((e) => e.page == pageId && e.seriesId == null).toList()
        ..sort((a, b) => b.publishAt.compareTo(a.publishAt));

  List<Episode> latestForPage(String pageId) =>
      episodes.where((e) => e.page == pageId).toList()..sort((a, b) => b.publishAt.compareTo(a.publishAt));

  List<Episode> episodesOf(String seriesId) => seriesEpisodes(episodes, seriesId);

  Episode? nextAfter(Episode e) => nextInSeries(episodes, e);

  List<Episode> search(String q) => searchEpisodes(episodes, series, q);

  /// Order of the swipeable "कथाएँ" feed: today's story, then tomorrow's
  /// early story, then everything else newest first.
  List<Episode> get feed {
    final t = today;
    final early = comingEarly;
    final rest = episodes.where((e) => e.id != t?.id && !early.contains(e)).toList()
      ..sort((a, b) => b.publishAt.compareTo(a.publishAt));
    return [?t, ...early, ...rest];
  }

  /// 0..1 of the story already watched.
  double progressOf(Episode e) {
    if (isCompleted(e.id)) return 1;
    final sec = store.positionOf(e.id).inSeconds;
    return e.durationSec <= 0 ? 0 : (sec / e.durationSec).clamp(0, 1).toDouble();
  }

  /// Started but not finished, most recent first.
  List<Episode> get continueWatching {
    final pos = store.positions;
    final done = store.completed;
    final last = store.lastPlayedId;
    final list = episodes.where((e) => (pos[e.id] ?? 0) > 0 && !done.contains(e.id)).toList();
    list.sort((a, b) => a.id == last ? -1 : (b.id == last ? 1 : 0));
    return list;
  }

  bool isCompleted(String id) => store.completed.contains(id);

  Future<void> savePosition(Episode e, Duration pos) async {
    await store.savePosition(e.id, pos);
    notifyListeners();
  }

  Future<void> markCompleted(Episode e) async {
    await store.markCompleted(e.id);
    notifyListeners();
  }

  Future<void> unlockWithAd(Episode e) async {
    await store.addAdUnlocked(e.id);
    notifyListeners();
  }

  /// Call when Premium changes so locks update.
  void premiumChanged() => notifyListeners();
}
