import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart' show ThemeMode;
import 'package:shared_preferences/shared_preferences.dart';

import 'rules.dart';

/// One watched episode in History.
class HistoryEntry {
  const HistoryEntry(this.episodeId, this.at);
  final String episodeId;
  final DateTime at;
}

/// Everything the viewer chose or did, saved on the phone.
///
/// Listen with `context.watch<UserPrefs>()` or, better, `context.select`
/// for just the field you need: progress updates notify often.
class UserPrefs extends ChangeNotifier {
  UserPrefs(this._p, {DateTime Function()? clock}) : _clock = clock ?? DateTime.now {
    _load();
  }

  static Future<UserPrefs> open() async => UserPrefs(await SharedPreferences.getInstance());

  final SharedPreferences _p;
  final DateTime Function() _clock;

  static const _kOnboarded = 'onboarding_done_v3';
  static const _kInterests = 'interests_v3';
  static const _kAutoplay = 'autoplay_v3';
  static const _kReminder = 'reminder_v3';
  static const _kTheme = 'theme_mode_v3';
  static const _kMyList = 'my_list_v3';
  static const _kLikes = 'likes_v3';
  static const _kHistory = 'history_v3';
  static const _kProgress = 'progress_v3';
  static const _kCompleted = 'completed_v3';
  static const _kDays = 'watch_days_v3';
  static const _kLastPlayed = 'last_played_v3';
  static const _kDemoPremium = 'demo_premium_v3';
  static const _kVideoHintSeen = 'video_hint_seen_v1';

  /// When the viewer explicitly accepted the Terms & Privacy notice
  /// (ISO-8601, UTC). Bump the version if the Terms change materially so
  /// everyone sees the notice again.
  // v1 counted dismissals. v2 used the previous audience and ad policy.
  // v3 covered advertising and subscriptions. Ask again for the free terms.
  static const kLegalAccepted = 'legal_accepted_v4';

  /// "Share usage data" (Profile): our analytics + Crashlytics. Explicit opt-in only.
  static const kShareUsage = 'share_usage_opt_in_v4';

  late bool _onboardingDone;
  late List<String> _interests;
  late bool _autoplay;
  late bool _reminder;
  late ThemeMode _themeMode;
  late Set<String> _myList;
  late Set<String> _likes;
  late List<HistoryEntry> _history;
  late Map<String, int> _progress;
  late Set<String> _completed;
  late Set<String> _days;
  String? _lastPlayed;
  String? _legalAcceptedAt;
  late bool _shareUsage;

  void _load() {
    _onboardingDone = _p.getBool(_kOnboarded) ?? false;
    _interests = _p.getStringList(_kInterests) ?? const [];
    _autoplay = _p.getBool(_kAutoplay) ?? true;
    _reminder = _p.getBool(_kReminder) ?? false;
    _themeMode = ThemeMode.values.firstWhere((m) => m.name == _p.getString(_kTheme), orElse: () => ThemeMode.light);
    _myList = (_p.getStringList(_kMyList) ?? const []).toSet();
    _likes = (_p.getStringList(_kLikes) ?? const []).toSet();
    _history = _decodeHistory(_p.getString(_kHistory));
    _progress = _decodeIntMap(_p.getString(_kProgress));
    _completed = (_p.getStringList(_kCompleted) ?? const []).toSet();
    _days = (_p.getStringList(_kDays) ?? const []).toSet();
    _lastPlayed = _p.getString(_kLastPlayed);
    _legalAcceptedAt = _p.getString(kLegalAccepted);
    _shareUsage = _p.getBool(kShareUsage) ?? false;
  }

  static Map<String, int> _decodeIntMap(String? raw) {
    if (raw == null) return {};
    try {
      return (jsonDecode(raw) as Map).map((k, v) => MapEntry(k.toString(), (v as num).toInt()));
    } catch (_) {
      return {};
    }
  }

  static List<HistoryEntry> _decodeHistory(String? raw) {
    if (raw == null) return [];
    try {
      return (jsonDecode(raw) as List)
          .whereType<Map>()
          .map((m) => HistoryEntry(m['id'].toString(), DateTime.parse(m['at'].toString())))
          .toList();
    } catch (_) {
      return [];
    }
  }

  // ---- Onboarding & settings ----

  bool get onboardingDone => _onboardingDone;

  /// The app is English only for now. Hindi copy is kept in strings.dart
  /// so it can be switched back on later.
  String get language => 'en';
  bool get isHindi => false;

  /// Favourite genre ids, in the order picked.
  List<String> get interests => List.unmodifiable(_interests);
  bool get autoplay => _autoplay;

  /// The player / Stories "Tap to pause · like, save, share" hint was shown
  /// (once per install).
  bool get videoHintSeen => _p.getBool(_kVideoHintSeen) ?? false;

  /// Marks the hint as shown. No rebuild: nothing listens for it.
  Future<void> markVideoHintSeen() async {
    if (videoHintSeen) return;
    await _p.setBool(_kVideoHintSeen, true);
  }

  /// Reminders are not sent yet (no push): Profile hides the toggle until
  /// this is true. Turn on only together with real notifications.
  static const remindersAvailable = false;

  /// Daily story reminder (stored only; push comes later). Off by default.
  /// Fixed at 8:00 PM for now.
  bool get reminder => _reminder;
  ThemeMode get themeMode => _themeMode;

  Future<void> setInterests(List<String> genreIds) async {
    _interests = List.of(genreIds);
    notifyListeners();
    await _p.setStringList(_kInterests, _interests);
  }

  Future<void> setAutoplay(bool v) async {
    _autoplay = v;
    notifyListeners();
    await _p.setBool(_kAutoplay, v);
  }

  Future<void> setReminder(bool v) async {
    _reminder = v;
    notifyListeners();
    await _p.setBool(_kReminder, v);
  }

  Future<void> setThemeMode(ThemeMode m) async {
    _themeMode = m;
    notifyListeners();
    await _p.setString(_kTheme, m.name);
  }

  /// The viewer explicitly agreed to the age and terms notice.
  bool get legalAccepted => _legalAcceptedAt != null;

  /// When [legalAccepted] was recorded (null if not yet).
  DateTime? get legalAcceptedAt => _legalAcceptedAt == null ? null : DateTime.tryParse(_legalAcceptedAt!);

  /// Records acceptance once; later calls keep the first time.
  Future<void> acceptLegal() async {
    if (_legalAcceptedAt != null) return;
    _legalAcceptedAt = _clock().toUtc().toIso8601String();
    notifyListeners();
    await _p.setString(kLegalAccepted, _legalAcceptedAt!);
  }

  /// Tests: show the first-run notice again.
  @visibleForTesting
  Future<void> debugForgetLegal() async {
    _legalAcceptedAt = null;
    notifyListeners();
    await _p.remove(kLegalAccepted);
  }

  /// Usage stats (analytics.dart) and crash reports
  /// (crash_reporting.dart). Read at start-up before anything is sent.
  bool get shareUsageData => _shareUsage;

  Future<void> setShareUsageData(bool v) async {
    if (v == _shareUsage) return;
    _shareUsage = v;
    notifyListeners();
    await _p.setBool(kShareUsage, v);
  }

  Future<void> completeOnboarding() async {
    _onboardingDone = true;
    notifyListeners();
    await _p.setBool(_kOnboarded, true);
  }

  // ---- My List (series ids) ----

  Set<String> get myList => Set.unmodifiable(_myList);
  bool inMyList(String seriesId) => _myList.contains(seriesId);

  /// Returns the new state (true = now in My List).
  Future<bool> toggleMyList(String seriesId) async {
    final added = _myList.add(seriesId);
    if (!added) _myList.remove(seriesId);
    notifyListeners();
    await _p.setStringList(_kMyList, _myList.toList());
    return added;
  }

  // ---- Likes (episode or short ids) ----

  bool isLiked(String id) => _likes.contains(id);

  Future<bool> toggleLike(String id) async {
    final added = _likes.add(id);
    if (!added) _likes.remove(id);
    notifyListeners();
    await _p.setStringList(_kLikes, _likes.toList());
    return added;
  }

  /// Double-tap like: only ever adds.
  Future<void> like(String id) async {
    if (_likes.add(id)) {
      notifyListeners();
      await _p.setStringList(_kLikes, _likes.toList());
    }
  }

  // ---- Progress & history ----

  /// Saved position of an episode (zero if none or completed).
  Duration positionOf(String episodeId) => Duration(seconds: _progress[episodeId] ?? 0);
  bool isCompleted(String episodeId) => _completed.contains(episodeId);
  String? get lastPlayedId => _lastPlayed;

  /// 0..1 watched, given the episode length.
  double progressFraction(String episodeId, int durationSec) {
    if (_completed.contains(episodeId)) return 1;
    if (durationSec <= 0) return 0;
    return ((_progress[episodeId] ?? 0) / durationSec).clamp(0.0, 1.0);
  }

  /// Episode ids started but not finished, most recently played first.
  /// Cached until history, completions or the set of started episodes change
  /// (Home and My List read it on every progress notify).
  List<String> get inProgressIds => _inProgress ??= _buildInProgress();
  List<String>? _inProgress;

  List<String> _buildInProgress() {
    final started = <String>{
      for (final e in _progress.entries)
        if (e.value > 0 && !_completed.contains(e.key)) e.key,
    };
    final out = <String>[];
    final seen = <String>{};
    for (final h in _history) {
      if (started.contains(h.episodeId) && seen.add(h.episodeId)) out.add(h.episodeId);
    }
    for (final id in started) {
      if (seen.add(id)) out.add(id);
    }
    return List.unmodifiable(out);
  }

  /// Newest first.
  List<HistoryEntry> get history => List.unmodifiable(_history);

  /// Cheaper than `history.isEmpty` (no copy) for selectors.
  bool get hasHistory => _history.isNotEmpty;

  Timer? _flush;

  /// Called by the player every second or so. Writes to disk at most every 5s.
  ///
  /// Listeners hear about it only when something on screen can change: a new
  /// episode in history, an episode starting, a streak day, or every 5 s of
  /// position. The exact position is always saved ([positionOf]).
  void saveProgress(String episodeId, Duration position) {
    final sec = position.inSeconds;
    final old = _progress[episodeId];
    if (old == sec) return;
    _progress[episodeId] = sec;
    var visible = old == null || old ~/ 5 != sec ~/ 5;
    if ((old ?? 0) > 0 != sec > 0) _inProgress = null;
    if (_lastPlayed != episodeId) {
      _lastPlayed = episodeId;
      _touchHistory(episodeId);
      visible = true;
    }
    if (sec >= 30 && _recordDay()) visible = true;
    if (visible) notifyListeners();
    _flush ??= Timer(const Duration(seconds: 5), flush);
  }

  /// Marks an episode finished (clears its position, counts for the streak).
  Future<void> markCompleted(String episodeId) async {
    _completed.add(episodeId);
    _progress.remove(episodeId);
    _inProgress = null;
    _lastPlayed = episodeId;
    _touchHistory(episodeId);
    _recordDay();
    notifyListeners();
    await _p.setStringList(_kCompleted, _completed.toList());
    await flush();
  }

  Future<void> clearHistory() async {
    _history.clear();
    _inProgress = null;
    notifyListeners();
    await flush();
  }

  void _touchHistory(String episodeId) {
    _inProgress = null;
    _history.removeWhere((h) => h.episodeId == episodeId);
    _history.insert(0, HistoryEntry(episodeId, _clock()));
    if (_history.length > 200) _history.removeRange(200, _history.length);
  }

  /// True when today was new.
  bool _recordDay() {
    if (!_days.add(dayKey(_clock()))) return false;
    _streak = null;
    _p.setStringList(_kDays, _days.toList());
    return true;
  }

  /// Writes pending progress and history now (also called on app pause).
  Future<void> flush() async {
    _flush?.cancel();
    _flush = null;
    await _p.setString(_kProgress, jsonEncode(_progress));
    await _p.setString(
      _kHistory,
      jsonEncode(_history.map((h) => {'id': h.episodeId, 'at': h.at.toIso8601String()}).toList()),
    );
    if (_lastPlayed != null) await _p.setString(_kLastPlayed, _lastPlayed!);
  }

  // ---- Streak ----

  /// Cached per day (it only changes when a day is added or the date moves).
  Streak get streak {
    final now = _clock();
    final day = dayKey(now);
    final cached = _streak;
    if (cached != null && cached.$1 == day) return cached.$2;
    final st = computeStreak(_days, now);
    _streak = (day, st);
    return st;
  }

  (String, Streak)? _streak;

  // ---- Demo Premium (debug builds without RevenueCat only) ----

  bool get demoPremium => _p.getBool(_kDemoPremium) ?? false;
  Future<void> setDemoPremium(bool v) => _p.setBool(_kDemoPremium, v);

  /// A previous viewer's choices must never seed a different person's
  /// account. Drop the in-memory values and cancel any delayed flush before
  /// notifying other listeners. Device preferences and setup stay in place.
  void clearViewer() {
    _flush?.cancel();
    _flush = null;
    _myList = {};
    _likes = {};
    _history = [];
    _progress = {};
    _completed = {};
    _days = {};
    _lastPlayed = null;
    _interests = [];
    _shareUsage = false;
    _inProgress = null;
    _streak = null;
    for (final key in [
      _kMyList,
      _kLikes,
      _kHistory,
      _kProgress,
      _kCompleted,
      _kDays,
      _kLastPlayed,
      _kInterests,
      _kDemoPremium,
      'recent_searches_v3',
      kShareUsage,
      'share_usage_v1',
    ]) {
      unawaited(_p.remove(key));
    }
    notifyListeners();
  }

  // ---- Account sync (lib/services/user_sync.dart) ----

  /// Liked episode/short ids.
  Set<String> get likedIds => Set.unmodifiable(_likes);

  /// Saved positions in seconds (in-progress episodes only).
  Map<String, int> get progressSeconds => Map.unmodifiable(_progress);

  Set<String> get completedIds => Set.unmodifiable(_completed);

  /// Merges what the account has on the server (another phone, reinstall):
  /// lists are united, a finished episode stays finished, otherwise the
  /// furthest position wins. Never removes anything local.
  Future<void> mergeRemote({
    Set<String> myList = const {},
    Set<String> likes = const {},
    Map<String, int> progress = const {},
    Set<String> completed = const {},
  }) async {
    var changed = false;
    changed |= _addAll(_myList, myList);
    changed |= _addAll(_likes, likes);
    for (final id in completed) {
      if (_completed.add(id)) {
        _progress.remove(id);
        changed = true;
      }
    }
    progress.forEach((id, sec) {
      if (_completed.contains(id) || sec <= 0) return;
      if ((_progress[id] ?? 0) < sec) {
        _progress[id] = sec;
        changed = true;
      }
    });
    if (!changed) return;
    _inProgress = null;
    notifyListeners();
    await _p.setStringList(_kMyList, _myList.toList());
    await _p.setStringList(_kLikes, _likes.toList());
    await _p.setStringList(_kCompleted, _completed.toList());
    await flush();
  }

  static bool _addAll(Set<String> into, Set<String> from) {
    final before = into.length;
    into.addAll(from);
    return into.length != before;
  }

  /// Raw access for other on-device stores (downloads index, ad unlocks, auth session).
  SharedPreferences get raw => _p;

  @override
  void dispose() {
    _flush?.cancel();
    super.dispose();
  }
}
