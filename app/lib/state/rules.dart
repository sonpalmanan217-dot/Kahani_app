/// Pure business rules (no Flutter widgets, no plugins) so they are easy to test.
library;

import '../models/models.dart';

// ---------------------------------------------------------------------------
// Access
// ---------------------------------------------------------------------------

/// What the viewer can do with an episode right now.
enum Gate {
  /// Plays.
  open,

  /// Locked: one rewarded ad unlocks it, or Premium.
  adOrPremium,

  /// Locked: Premium only (premium episodes and exclusive series).
  premiumOnly,

  /// Not visible yet.
  hidden,
}

/// The single source of truth for locks.
///
/// - not out yet (publish_at in the future): hidden for everyone, Premium
///   included (no early access)
/// - Premium members: everything else is open
/// - [exclusive] series: Premium only, whatever `access` says; an ad unlock
///   doesn't count (hidden when Premium is unavailable: the server never
///   opens them without Premium)
/// - unlocked by a rewarded ad: open
/// - `access: ad`: ad or Premium
/// - `access: premium`: Premium only; hidden when Premium is unavailable (the
///   server never accepts an ad for it, so an ad must never be offered; the
///   catalog drops these parts in such a build anyway)
Gate gateFor(
  Episode e, {
  required DateTime now,
  required bool isPremium,
  required bool unlockedByAd,
  required bool premiumAvailable,
  bool exclusive = false,
}) {
  if (isScheduled(e, now)) return Gate.hidden;
  if (isPremium) return Gate.open;
  if (exclusive) return premiumAvailable ? Gate.premiumOnly : Gate.hidden;
  if (unlockedByAd) return Gate.open;
  switch (e.access) {
    case EpisodeAccess.free:
      return Gate.open;
    case EpisodeAccess.ad:
      return Gate.adOrPremium;
    case EpisodeAccess.premium:
      return premiumAvailable ? Gate.premiumOnly : Gate.hidden;
  }
}

/// Not out yet: hidden from everyone until publish_at.
bool isScheduled(Episode e, DateTime now) => e.publishAt.isAfter(now);

/// The access that really applies: every episode of an exclusive series is
/// Premium-only (same rule as the server's video-token).
EpisodeAccess effectiveAccess(Episode e, {required bool exclusive}) => exclusive ? EpisodeAccess.premium : e.access;

/// Episodes one rewarded ad unlocks: [tapped] first, then the next `ad`
/// episodes of its series that are out now, in episode order, up to [count]
/// in total. Free and Premium episodes are skipped and don't count; earlier
/// unlocks are not looked at. Same rule as the server
/// (backend/supabase/functions/_shared/ad_unlocks.ts), so both agree.
List<Episode> adUnlockBatch(Episode tapped, Iterable<Episode> episodes, {required int count, required DateTime now}) {
  final out = [tapped];
  final following =
      episodes
          .where(
            (e) =>
                e.seriesId == tapped.seriesId &&
                e.episodeNumber > tapped.episodeNumber &&
                e.access == EpisodeAccess.ad &&
                !e.publishAt.isAfter(now),
          )
          .toList()
        ..sort((a, b) => a.episodeNumber.compareTo(b.episodeNumber));
  for (final e in following) {
    if (out.length >= count) break;
    if (!out.any((x) => x.id == e.id)) out.add(e);
  }
  return out;
}

// ---------------------------------------------------------------------------
// Catalog helpers
// ---------------------------------------------------------------------------

/// Episodes of a series in watching order.
List<Episode> seriesEpisodes(Iterable<Episode> episodes, String seriesId) =>
    episodes.where((e) => e.seriesId == seriesId).toList()..sort((a, b) => a.episodeNumber.compareTo(b.episodeNumber));

/// Normalises an app code typed by a viewer: " k 482 " -> "K482".
/// Returns null if it does not look like a code (letter K + 2-5 digits).
String? normalizeAppCode(String input) {
  final t = input.toUpperCase().replaceAll(RegExp(r'[\s\-#]'), '');
  final m = RegExp(r'^K?(\d{2,5})$').firstMatch(t);
  if (m == null) return null;
  return 'K${m.group(1)}';
}

/// Hinglish-friendly search key: lower case, no spaces or apostrophes, a
/// trailing "a" dropped per word, common spelling swaps merged
/// (aa/a, ee/i, oo/u, w/v, sh/s, z/j).
String normalizeForSearch(String s) {
  var t = s.toLowerCase().trim().replaceAll(RegExp(r"['’]"), '');
  // Hinglish words often end in an extra "a" (Mahabharata/Mahabharat, Ramayana).
  t = t
      .split(RegExp(r'[\s.,:!?\-]+'))
      .map((w) => w.length > 3 && w.endsWith('a') ? w.substring(0, w.length - 1) : w)
      .join();
  t = t
      .replaceAll('aa', 'a')
      .replaceAll('ee', 'i')
      .replaceAll('oo', 'u')
      .replaceAll('w', 'v')
      .replaceAll('sh', 's')
      .replaceAll('z', 'j');
  return t;
}

// ---------------------------------------------------------------------------
// Streak
// ---------------------------------------------------------------------------

/// `yyyy-mm-dd` in local time.
String dayKey(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

DateTime _dayOf(DateTime d) => DateTime(d.year, d.month, d.day);

class Streak {
  const Streak({required this.current, required this.best, required this.week, required this.todayIndex});

  /// Days in a row up to today (or up to yesterday if today isn't watched yet).
  final int current;

  /// Longest run ever.
  final int best;

  /// Monday..Sunday of the current week: true = watched that day.
  final List<bool> week;

  /// 0 = Monday .. 6 = Sunday.
  final int todayIndex;

  static const zero = Streak(
    current: 0,
    best: 0,
    week: [false, false, false, false, false, false, false],
    todayIndex: 0,
  );
}

Streak computeStreak(Set<String> watchedDays, DateTime now) {
  final today = _dayOf(now);
  var current = 0;
  var cursor = watchedDays.contains(dayKey(today)) ? today : today.subtract(const Duration(days: 1));
  while (watchedDays.contains(dayKey(cursor))) {
    current++;
    cursor = DateTime(cursor.year, cursor.month, cursor.day - 1);
  }

  final sorted = watchedDays.map(DateTime.tryParse).whereType<DateTime>().map(_dayOf).toSet().toList()..sort();
  var best = 0;
  var run = 0;
  DateTime? prev;
  for (final d in sorted) {
    run = (prev != null && DateTime(prev.year, prev.month, prev.day + 1) == d) ? run + 1 : 1;
    if (run > best) best = run;
    prev = d;
  }
  if (current > best) best = current;

  final todayIndex = today.weekday - 1;
  final monday = DateTime(today.year, today.month, today.day - todayIndex);
  final week = List<bool>.generate(
    7,
    (i) => watchedDays.contains(dayKey(DateTime(monday.year, monday.month, monday.day + i))),
  );
  return Streak(current: current, best: best, week: week, todayIndex: todayIndex);
}

// ---------------------------------------------------------------------------
// Ads
// ---------------------------------------------------------------------------

/// When to show an ad break: only between episodes, after [every] completed
/// episodes, never more often than [minGap]. Never for Premium.
class AdBreakPolicy {
  AdBreakPolicy({required this.every, required this.minGap});

  final int every;
  final Duration minGap;
  DateTime? _lastShown;
  int _completedSinceLast = 0;

  int get completedSinceLast => _completedSinceLast;

  void onEpisodeCompleted() => _completedSinceLast++;

  bool isDue({required DateTime now, required bool isPremium}) {
    if (isPremium || every <= 0) return false;
    if (_completedSinceLast < every) return false;
    if (_lastShown != null && now.difference(_lastShown!) < minGap) return false;
    return true;
  }

  void onShown(DateTime now) {
    _lastShown = now;
    _completedSinceLast = 0;
  }
}

/// True when the item at [index] of the Shorts feed (ads included) should be
/// a native ad: positions every, 2*every+1, ... i.e. after each [every] clips.
bool isShortsAdSlot(int index, int every) => every > 0 && (index + 1) % (every + 1) == 0;

/// Maps a feed index (with ads) to the clip index (without ads).
int shortsClipIndex(int index, int every) => every > 0 ? index - (index + 1) ~/ (every + 1) : index;

/// Exponential backoff for ad reloads: 5s, 10s, 20s ... capped at 5 min.
Duration adRetryDelay(int attempt) {
  final secs = 5 * (1 << attempt.clamp(0, 6));
  return Duration(seconds: secs > 300 ? 300 : secs);
}

// ---------------------------------------------------------------------------
// Deep links
// ---------------------------------------------------------------------------

/// Where a link should take the viewer.
class LinkTarget {
  const LinkTarget({this.episodeId, this.code, this.seriesId});

  final String? episodeId;
  final String? code;
  final String? seriesId;

  @override
  String toString() => 'LinkTarget(episode: $episodeId, code: $code, series: $seriesId)';
}

/// Understands:
/// - `kahani://episode/<id>`, `kahani://code/K482`, `kahani://series/<id>`
/// - `https://<host>/e/<id>`, `https://<host>/s/<id>`, `https://<host>/<code-or-id>` (e.g. `/k482`)
LinkTarget? parseLink(Uri uri) {
  if (uri.scheme == 'kahani') {
    final value = uri.pathSegments.isNotEmpty ? Uri.decodeComponent(uri.pathSegments.first) : '';
    if (value.isEmpty) return null;
    return switch (uri.host) {
      'episode' => LinkTarget(episodeId: value),
      'code' => normalizeAppCode(value) == null ? null : LinkTarget(code: normalizeAppCode(value)),
      'series' => LinkTarget(seriesId: value),
      _ => null,
    };
  }
  if (uri.scheme == 'https' || uri.scheme == 'http') {
    final seg = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    if (seg.isEmpty) return null;
    if (seg.length >= 2 && seg.first == 'e') return LinkTarget(episodeId: seg[1]);
    if (seg.length >= 2 && seg.first == 's') return LinkTarget(seriesId: seg[1]);
    if (seg.length >= 2 && seg.first == 'code') {
      final c = normalizeAppCode(seg[1]);
      return c == null ? null : LinkTarget(code: c);
    }
    final code = normalizeAppCode(seg.first);
    if (code != null && seg.first.toUpperCase().startsWith('K')) return LinkTarget(code: code);
    return LinkTarget(episodeId: seg.first);
  }
  return null;
}

// ---------------------------------------------------------------------------
// Formatting
// ---------------------------------------------------------------------------

/// 108 -> "1:48".
String formatDuration(Duration d) {
  final h = d.inHours;
  final m = d.inMinutes.remainder(60);
  final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$s' : '$m:$s';
}

// ---------------------------------------------------------------------------
// Anti-piracy
// ---------------------------------------------------------------------------

/// The moving watermark shows only when the server asked for it
/// (`watermark: true` in the video-token answer, or stored with an offline
/// download) AND there is a viewer id to print. Demo playback never has one.
bool watermarkVisible({required bool watermarkFlag, required String? userId, bool locked = false}) =>
    watermarkFlag && !locked && userId != null && userId.trim().isNotEmpty;

/// Short, non-personal viewer tag printed in the watermark: the first 8
/// hex characters of the user id, upper-case ("3F9A2C1B").
String watermarkLabel(String userId) {
  final hex = userId.replaceAll(RegExp(r'[^0-9a-fA-F]'), '');
  final base = hex.isNotEmpty ? hex : userId.replaceAll(RegExp(r'\s'), '');
  return (base.length > 8 ? base.substring(0, 8) : base).toUpperCase();
}

/// Can a downloaded episode be played right now?
///
/// * free episodes: always
/// * Premium (as the store reports it, cached offline by RevenueCat): yes
/// * ad episodes unlocked on this phone with a rewarded ad: yes
/// * otherwise only within [grace] of the last time the entitlement was
///   confirmed (download time, or the last play while it was confirmed);
///   a clock set more than a day before that time fails closed.
bool offlinePlayable({
  required EpisodeAccess access,
  required bool isPremium,
  required bool unlockedByAd,
  required DateTime verifiedAt,
  required DateTime now,
  Duration grace = const Duration(days: 7),
}) {
  if (access == EpisodeAccess.free || isPremium) return true;
  if (access == EpisodeAccess.ad && unlockedByAd) return true;
  // A clock wound far back (to stretch the grace) does not count.
  final age = now.difference(verifiedAt);
  return age >= const Duration(days: -1) && age <= grace;
}
