/// Pure business rules (no Flutter, no plugins) so they are easy to test.
library;

import '../models/models.dart';

/// Premium listeners get new episodes this long before everyone else.
const earlyAccessWindow = Duration(hours: 24);

enum EpisodeAccess {
  /// Free to play.
  open,

  /// Premium member, or a free viewer who unlocked it with a rewarded ad.
  openEarly,

  /// Comes out within 24 hours: Premium now, or watch an ad to unlock.
  lockedEarly,

  /// Premium-only series.
  lockedPremium,

  /// Not out yet and not in the early window: hide it.
  hidden,
}

EpisodeAccess accessFor(
  Episode e, {
  required DateTime now,
  required bool isPremium,
  required bool adUnlocked,
  bool premiumEnabled = true,
}) {
  final released = !e.publishAt.isAfter(now);
  final inEarlyWindow = !released && !e.publishAt.isAfter(now.add(earlyAccessWindow));

  if (!released && !inEarlyWindow) return EpisodeAccess.hidden;

  // With Premium switched off, premium-only stories are simply free.
  if (premiumEnabled && e.premiumOnly && !isPremium) return EpisodeAccess.lockedPremium;

  if (released) return EpisodeAccess.open;

  // In the early window.
  if (isPremium || adUnlocked) return EpisodeAccess.openEarly;
  return EpisodeAccess.lockedEarly;
}

bool isPlayable(EpisodeAccess a) => a == EpisodeAccess.open || a == EpisodeAccess.openEarly;

/// "Today's story": the newest released, non-premium-only episode.
Episode? todaysStory(List<Episode> episodes, DateTime now, {bool premiumEnabled = true}) {
  final released = episodes.where((e) => !e.publishAt.isAfter(now) && !(premiumEnabled && e.premiumOnly)).toList()
    ..sort((a, b) => b.publishAt.compareTo(a.publishAt));
  return released.isEmpty ? null : released.first;
}

/// Episodes of a series in watching order.
List<Episode> seriesEpisodes(List<Episode> episodes, String seriesId) {
  final list = episodes.where((e) => e.seriesId == seriesId).toList()
    ..sort((a, b) => (a.episodeNumber ?? 0).compareTo(b.episodeNumber ?? 0));
  return list;
}

/// The next episode in the same series, if any.
Episode? nextInSeries(List<Episode> episodes, Episode current) {
  if (current.seriesId == null) return null;
  final list = seriesEpisodes(episodes, current.seriesId!);
  final i = list.indexWhere((e) => e.id == current.id);
  return (i >= 0 && i + 1 < list.length) ? list[i + 1] : null;
}

/// Hinglish-friendly search: matches Hindi title, Latin title and tags,
/// ignoring case, spaces and common spelling swaps (aa/a, ee/i, oo/u, w/v).
List<Episode> searchEpisodes(List<Episode> episodes, List<Series> series, String query) {
  final q = normalizeForSearch(query);
  if (q.isEmpty) return const [];
  final seriesText = {for (final s in series) s.id: '${s.title} ${s.titleLatin}'};
  return episodes.where((e) {
    final hay = normalizeForSearch(
      [e.title, e.titleLatin, e.summary, ...e.tags, seriesText[e.seriesId] ?? ''].join(' '),
    );
    return hay.contains(q);
  }).toList();
}

String normalizeForSearch(String s) {
  var t = s.toLowerCase().trim();
  t = t.replaceAll(RegExp(r'\s+'), '');
  t = t
      .replaceAll('aa', 'a')
      .replaceAll('ee', 'i')
      .replaceAll('oo', 'u')
      .replaceAll('w', 'v')
      .replaceAll('sh', 's')
      .replaceAll('z', 'j');
  return t;
}

/// When to show an interstitial: only on the switch to the next story,
/// after the viewer has watched [every] stories (a story counts once watched
/// for 30 seconds or to the end), and never more often than [minGap].
/// Never in the middle of a video.
class InterstitialPolicy {
  InterstitialPolicy({required this.minGap, this.every = 2});

  final Duration minGap;
  final int every;
  DateTime? _lastShown;
  int _watchedSinceLast = 0;

  /// Seconds of a story that count as "watched".
  static const watchedAfter = Duration(seconds: 30);

  void onStoryWatched() => _watchedSinceLast++;

  bool shouldShow({required DateTime now, required bool isPremium}) {
    if (isPremium) return false;
    if (_watchedSinceLast < every) return false;
    if (_lastShown != null && now.difference(_lastShown!) < minGap) return false;
    return true;
  }

  void onShown(DateTime now) {
    _lastShown = now;
    _watchedSinceLast = 0;
  }
}
