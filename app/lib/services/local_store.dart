import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/models.dart';

/// Small on-device store: watching progress, downloads index,
/// ad-unlocked episodes and the last catalog (so the app opens offline).
class LocalStore {
  LocalStore(this._prefs);

  final SharedPreferences _prefs;

  static Future<LocalStore> open() async => LocalStore(await SharedPreferences.getInstance());

  static const _kPositions = 'positions_v1';
  static const _kCompleted = 'completed_v1';
  static const _kLastPlayed = 'last_played_v1';
  static const _kDownloads = 'downloads_v1';
  static const _kAdUnlocked = 'ad_unlocked_v1';
  static const _kCatalog = 'catalog_cache_v1';
  static const _kDemoPremium = 'demo_premium_v1';

  // ---- Progress ----
  Map<String, int> get positions {
    final raw = _prefs.getString(_kPositions);
    if (raw == null) return {};
    return Map<String, int>.from(jsonDecode(raw) as Map);
  }

  Duration positionOf(String episodeId) => Duration(seconds: positions[episodeId] ?? 0);

  Future<void> savePosition(String episodeId, Duration position) async {
    final map = positions..[episodeId] = position.inSeconds;
    await _prefs.setString(_kPositions, jsonEncode(map));
    await _prefs.setString(_kLastPlayed, episodeId);
  }

  Set<String> get completed => (_prefs.getStringList(_kCompleted) ?? const []).toSet();

  Future<void> markCompleted(String episodeId) async {
    await _prefs.setStringList(_kCompleted, (completed..add(episodeId)).toList());
    final map = positions..remove(episodeId);
    await _prefs.setString(_kPositions, jsonEncode(map));
  }

  String? get lastPlayedId => _prefs.getString(_kLastPlayed);

  // ---- Downloads: episodeId -> local file path ----
  Map<String, String> get downloads {
    final raw = _prefs.getString(_kDownloads);
    if (raw == null) return {};
    return Map<String, String>.from(jsonDecode(raw) as Map);
  }

  Future<void> setDownloads(Map<String, String> value) => _prefs.setString(_kDownloads, jsonEncode(value));

  // ---- Early episodes unlocked by a rewarded ad ----
  Set<String> get adUnlocked => (_prefs.getStringList(_kAdUnlocked) ?? const []).toSet();

  Future<void> addAdUnlocked(String episodeId) =>
      _prefs.setStringList(_kAdUnlocked, (adUnlocked..add(episodeId)).toList());

  // ---- Catalog cache ----
  Catalog? get cachedCatalog {
    final raw = _prefs.getString(_kCatalog);
    if (raw == null) return null;
    try {
      return Catalog.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  Future<void> cacheCatalog(Catalog c) => _prefs.setString(_kCatalog, jsonEncode(c.toJson()));

  // ---- Demo Premium (only used when RevenueCat keys are not set) ----
  bool get demoPremium => _prefs.getBool(_kDemoPremium) ?? false;
  Future<void> setDemoPremium(bool v) => _prefs.setBool(_kDemoPremium, v);
}
