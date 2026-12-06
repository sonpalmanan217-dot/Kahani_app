import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/models.dart';
import 'rules.dart';

export 'rules.dart' show Gate;

/// Answers "can this viewer play this episode now?" and remembers episodes
/// unlocked with a rewarded ad.
///
/// Rebuilds (notifies) when Premium changes or an episode is unlocked.
class AccessController extends ChangeNotifier {
  AccessController(
    this._prefs, {
    required bool Function() isPremium,
    required bool Function() premiumAvailable,
    Listenable? premiumChanges,
    DateTime Function()? clock,
  }) : _isPremium = isPremium, // ignore: prefer_initializing_formals
       _premiumAvailable = premiumAvailable, // ignore: prefer_initializing_formals
       _premiumChanges = premiumChanges, // ignore: prefer_initializing_formals
       _clock = clock ?? DateTime.now {
    _unlocked = (_prefs.getStringList(_key) ?? const []).toSet();
    _premiumChanges?.addListener(notifyListeners);
  }

  static const _key = 'ad_unlocked_v3';

  final SharedPreferences _prefs;
  final bool Function() _isPremium;
  final bool Function() _premiumAvailable;
  final Listenable? _premiumChanges;
  final DateTime Function() _clock;
  late Set<String> _unlocked;

  bool get isPremium => _isPremium();
  bool get premiumAvailable => _premiumAvailable();

  /// Episode ids unlocked by watching a rewarded ad.
  Set<String> get unlockedByAd => Set.unmodifiable(_unlocked);

  Gate gate(Episode e) => gateFor(
    e,
    now: _clock().toUtc(),
    isPremium: _isPremium(),
    unlockedByAd: _unlocked.contains(e.id),
    premiumAvailable: _premiumAvailable(),
  );

  bool canPlay(Episode e) => gate(e) == Gate.open;
  bool isLocked(Episode e) => gate(e) == Gate.adOrPremium || gate(e) == Gate.premiumOnly;

  /// New episode that Premium can watch a day early.
  bool isEarly(Episode e) => e.publishAt.isAfter(_clock().toUtc());

  /// Call after the viewer earned the reward of a rewarded ad.
  Future<void> unlockWithAd(String episodeId) async {
    if (_unlocked.add(episodeId)) {
      notifyListeners();
      await _prefs.setStringList(_key, _unlocked.toList());
    }
  }

  @override
  void dispose() {
    _premiumChanges?.removeListener(notifyListeners);
    super.dispose();
  }
}
