import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/models.dart';
import 'rules.dart';

export 'rules.dart' show Gate;

/// Answers "can this viewer play this episode now?" and remembers episodes
/// unlocked with a rewarded ad (one ad unlocks a batch, see [adUnlockBatch]).
///
/// Rebuilds (notifies) when Premium changes or an episode is unlocked.
class AccessController extends ChangeNotifier {
  AccessController(
    this._prefs, {
    required bool Function() isPremium,
    required bool Function() premiumAvailable,
    Listenable? premiumChanges,
    DateTime Function()? clock,
    List<Episode> Function(String episodeId)? seriesEpisodesOf,
    bool Function(Episode e)? exclusiveOf,
    this.adUnlockCount = 1,
    this.freeOnly = false,
  }) : _isPremium = isPremium, // ignore: prefer_initializing_formals
       _seriesEpisodesOf = seriesEpisodesOf, // ignore: prefer_initializing_formals
       _exclusiveOf = exclusiveOf, // ignore: prefer_initializing_formals
       _premiumAvailable = premiumAvailable, // ignore: prefer_initializing_formals
       _premiumChanges = premiumChanges, // ignore: prefer_initializing_formals
       _clock = clock ?? DateTime.now {
    // Ignore stale unlocks saved by earlier QA builds on this device.
    _unlocked = freeOnly ? <String>{} : (_prefs.getStringList(_key) ?? const []).toSet();
    _watchedFor = freeOnly ? <String>{} : (_prefs.getStringList(_watchedKey) ?? const []).toSet();
    _premiumChanges?.addListener(notifyListeners);
  }

  static const _key = 'ad_unlocked_v3';
  static const _watchedKey = 'ad_watched_for_v1';

  final SharedPreferences _prefs;
  final bool Function() _isPremium;
  final bool Function() _premiumAvailable;
  final Listenable? _premiumChanges;
  final DateTime Function() _clock;

  /// All episodes of the series an episode belongs to (from the catalog).
  final List<Episode> Function(String episodeId)? _seriesEpisodesOf;

  /// True when the episode's series is exclusive (Premium-only).
  final bool Function(Episode e)? _exclusiveOf;

  final bool freeOnly;
  final int adUnlockCount;
  late Set<String> _unlocked;
  late Set<String> _watchedFor;

  bool get isPremium => !freeOnly && _isPremium();
  bool get premiumAvailable => !freeOnly && _premiumAvailable();

  /// Episode ids unlocked by watching a rewarded ad.
  Set<String> get unlockedByAd => Set.unmodifiable(_unlocked);

  /// True for the episode the ad was actually watched for (the first of its
  /// batch). Only these send the ad claim to video-token right away; the rest
  /// of the batch is recorded on the server by that one claim.
  bool adWatchedFor(String episodeId) => _watchedFor.contains(episodeId);

  /// Part of an exclusive (Premium-only) series.
  bool isExclusive(Episode e) => _exclusiveOf?.call(e) ?? false;

  Gate gate(Episode e) {
    if (freeOnly && (e.access != EpisodeAccess.free || isExclusive(e))) return Gate.hidden;
    return gateFor(
      e,
      now: _clock().toUtc(),
      isPremium: isPremium,
      unlockedByAd: _unlocked.contains(e.id),
      premiumAvailable: premiumAvailable,
      exclusive: isExclusive(e),
    );
  }

  bool canPlay(Episode e) => gate(e) == Gate.open;
  bool isLocked(Episode e) => gate(e) == Gate.adOrPremium || gate(e) == Gate.premiumOnly;

  /// Episodes one rewarded ad would unlock, starting with [e].
  /// Empty for an exclusive series (an ad never opens it).
  List<Episode> adBatch(Episode e) => freeOnly || isExclusive(e)
      ? const []
      : adUnlockBatch(
          e,
          _seriesEpisodesOf?.call(e.id) ?? const [],
          count: adUnlockCount.clamp(1, 50), // the server caps it at 50 too
          now: _clock().toUtc(),
        );

  Future<void> clearViewer() async {
    _unlocked.clear();
    _watchedFor.clear();
    notifyListeners();
    await Future.wait([_prefs.remove(_key), _prefs.remove(_watchedKey)]);
  }

  /// Call after the viewer earned the reward of a rewarded ad: unlocks
  /// [episodeId] and the next ad-locked parts of its series. Returns the ids.
  Future<List<String>> unlockWithAd(String episodeId) async {
    if (freeOnly) return const [];
    final ep = _seriesEpisodesOf?.call(episodeId).where((e) => e.id == episodeId).firstOrNull;
    final ids = ep == null ? [episodeId] : adBatch(ep).map((e) => e.id).toList();
    if (ids.isEmpty) return ids;
    var changed = _watchedFor.add(episodeId);
    for (final id in ids) {
      changed = _unlocked.add(id) || changed;
    }
    if (changed) {
      notifyListeners();
      await _prefs.setStringList(_key, _unlocked.toList());
      await _prefs.setStringList(_watchedKey, _watchedFor.toList());
    }
    return ids;
  }

  @override
  void dispose() {
    _premiumChanges?.removeListener(notifyListeners);
    super.dispose();
  }
}
