import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../config.dart';
import '../state/user_prefs.dart';
import 'auth_service.dart';

/// Keeps My List, likes and watch progress in the viewer's account, and
/// reports views.
///
/// * Only when signed in (Google, Apple or phone; not anonymous, not demo).
///   A sign-in that switches to an existing account (new user id) pulls that
///   account and merges it with what is on this phone.
/// * On sign-in: pulls `user_list`, `user_likes`, `user_progress` and merges
///   them into [UserPrefs] (never deletes local data), then uploads whatever
///   the server is missing.
/// * Afterwards changes are batched: at most one upload every [interval]
///   (30 s) while things change, plus [flushNow] when the app goes to the
///   background. Failed uploads are retried with the next batch.
/// * Likes go through the `toggle_like(p_episode_id, p_kind)` RPC (keeps the
///   public counters right; it answers `{liked}`, so a like is never flipped
///   the wrong way); My List and progress are plain REST upserts/deletes on
///   the viewer's own rows (RLS).
/// * [reportView]: `bump_view(p_episode_id, p_kind)` once per item per app
///   session, after 5 s watched, for every viewer with a session (anonymous
///   users are `authenticated` too).
class UserSyncService {
  UserSyncService({
    required this.prefs,
    required this.auth,
    http.Client? client,
    bool? enabled,
    this.interval = const Duration(seconds: 30),
    String? Function(String id)? kindOf,
  }) : _client = client ?? http.Client(),
       _enabled = enabled ?? AppConfig.hasBackend,
       _kindOf = kindOf ?? ((_) => 'episode');

  final UserPrefs prefs;
  final AuthService auth;
  final http.Client _client;
  final bool _enabled;
  final Duration interval;

  /// 'episode', 'short' or null (unknown id: not synced). Likes hold both kinds.
  String? Function(String id) _kindOf;
  set kindOf(String? Function(String id) f) => _kindOf = f;

  bool _started = false;
  Timer? _timer;
  String? _syncedUser;
  Future<void>? _running;

  // What the server is known to have.
  Set<String> _list = {};
  Set<String> _likes = {};
  Map<String, int> _progress = {};
  Set<String> _completed = {};

  final Set<String> _viewed = {};

  bool get active => _enabled && auth.isSignedIn && !auth.isAnonymous && auth.hasSession && auth.userId != null;

  void start() {
    if (_started || !_enabled) return;
    _started = true;
    auth.addListener(_onAuth);
    prefs.addListener(_onPrefs);
    _onAuth();
  }

  void _onAuth() {
    if (!active) {
      _syncedUser = null;
      _timer?.cancel();
      _timer = null;
      return;
    }
    final uid = auth.userId;
    if (uid == _syncedUser) return;
    _syncedUser = uid;
    unawaited(_serial(_pullAndMerge));
  }

  void _onPrefs() {
    if (!active || _syncedUser == null) return;
    _timer ??= Timer(interval, () {
      _timer = null;
      unawaited(_serial(_push));
    });
  }

  /// Uploads pending changes now (app paused).
  Future<void> flushNow() async {
    _timer?.cancel();
    _timer = null;
    if (!active || _syncedUser == null) return;
    await _serial(_push);
  }

  Future<void> _serial(Future<void> Function() job) {
    final prev = _running ?? Future<void>.value();
    final next = prev.then((_) => job()).catchError((Object e) => debugPrint('Sync failed: ${e.runtimeType}'));
    _running = next;
    return next;
  }

  // ---------------------------------------------------------------- REST

  Future<http.Response> _rest(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
    String? prefer,
  }) async {
    final jwt = await auth.validAccessToken();
    if (jwt == null) throw StateError('no session');
    final uri = Uri.parse('${AppConfig.supabaseUrl}/rest/v1/$path').replace(queryParameters: query);
    final req = http.Request(method, uri)
      ..headers.addAll({
        'apikey': AppConfig.supabaseAnonKey,
        'Authorization': 'Bearer $jwt',
        'Content-Type': 'application/json',
        'Accept': 'application/json',
        'Prefer': ?prefer,
      });
    if (body != null) req.body = jsonEncode(body);
    final res = await http.Response.fromStream(await _client.send(req).timeout(const Duration(seconds: 20)));
    if (res.statusCode >= 300) throw http.ClientException('$method $path: HTTP ${res.statusCode}');
    return res;
  }

  Future<List<Map<String, dynamic>>> _select(String table, String columns) async {
    final res = await _rest('GET', table, query: {'select': columns, 'user_id': 'eq.${auth.userId}'});
    final j = jsonDecode(utf8.decode(res.bodyBytes));
    return j is List ? j.whereType<Map>().map(Map<String, dynamic>.from).toList() : const [];
  }

  // ---------------------------------------------------------------- pull

  Future<void> _pullAndMerge() async {
    final list = await _select('user_list', 'series_id');
    final likes = await _select('user_likes', 'episode_id,kind');
    final progress = await _select('user_progress', 'episode_id,position_sec,completed');
    _list = {for (final r in list) '${r['series_id']}'};
    _likes = {for (final r in likes) '${r['episode_id']}'};
    _progress = {};
    _completed = {};
    for (final r in progress) {
      final id = '${r['episode_id']}';
      if (r['completed'] == true) {
        _completed.add(id);
      } else {
        _progress[id] = (r['position_sec'] as num?)?.toInt() ?? 0;
      }
    }
    await prefs.mergeRemote(myList: _list, likes: _likes, progress: _progress, completed: _completed);
    await _push();
  }

  // ---------------------------------------------------------------- push

  Future<void> _push() async {
    final uid = auth.userId;
    if (uid == null || !active) return;

    // My List.
    final list = prefs.myList;
    final addList = list.difference(_list);
    final delList = _list.difference(list);
    if (addList.isNotEmpty) {
      await _rest(
        'POST',
        'user_list',
        query: {'on_conflict': 'user_id,series_id'},
        prefer: 'resolution=ignore-duplicates,return=minimal',
        body: [
          for (final id in addList) {'user_id': uid, 'series_id': id},
        ],
      );
      _list.addAll(addList);
    }
    if (delList.isNotEmpty) {
      await _rest(
        'DELETE',
        'user_list',
        query: {'user_id': 'eq.$uid', 'series_id': 'in.(${delList.map(_quote).join(',')})'},
        prefer: 'return=minimal',
      );
      _list.removeAll(delList);
    }

    // Progress + completion, one batched upsert.
    final now = DateTime.now().toUtc().toIso8601String();
    final rows = <Map<String, Object>>[];
    final completed = prefs.completedIds;
    final progress = prefs.progressSeconds;
    for (final id in completed.difference(_completed)) {
      rows.add({'user_id': uid, 'episode_id': id, 'position_sec': 0, 'completed': true, 'updated_at': now});
    }
    progress.forEach((id, sec) {
      if (completed.contains(id) || _progress[id] == sec) return;
      rows.add({'user_id': uid, 'episode_id': id, 'position_sec': sec, 'completed': false, 'updated_at': now});
    });
    if (rows.isNotEmpty) {
      await _rest(
        'POST',
        'user_progress',
        query: {'on_conflict': 'user_id,episode_id'},
        prefer: 'resolution=merge-duplicates,return=minimal',
        body: rows,
      );
      for (final r in rows) {
        final id = r['episode_id']! as String;
        if (r['completed'] == true) {
          _completed.add(id);
          _progress.remove(id);
        } else {
          _progress[id] = r['position_sec']! as int;
        }
      }
    }

    // Likes (episodes and shorts), one RPC per change. Last, and failure-tolerant:
    // toggle_like is rate limited (120/h), so a big first sync must not block
    // My List / progress; whatever is left goes out on the next push.
    final likes = prefs.likedIds.where((id) => _kindOf(id) != null).toSet();
    final known = _likes.where((id) => _kindOf(id) != null).toSet();
    var failures = 0;
    for (final id in likes.difference(known).followedBy(known.difference(likes)).toList()) {
      final want = likes.contains(id);
      try {
        var liked = await _toggleLike(id);
        // Server state differed (another phone): toggle once more.
        if (liked != null && liked != want) liked = await _toggleLike(id);
      } catch (e) {
        // One bad id (deleted episode) is skipped; repeated failures = rate limit: stop for now.
        debugPrint('like sync skipped (${e.runtimeType})');
        if (++failures >= 3) break;
        continue;
      }
      if (want) {
        _likes.add(id);
      } else {
        _likes.remove(id);
      }
    }
  }

  Future<bool?> _toggleLike(String id) async {
    final res = await _rest('POST', 'rpc/toggle_like', body: {'p_episode_id': id, 'p_kind': _kindOf(id)});
    try {
      final j = jsonDecode(utf8.decode(res.bodyBytes));
      return j is Map && j['liked'] is bool ? j['liked'] as bool : null;
    } catch (_) {
      return null;
    }
  }

  static String _quote(String v) => '"${v.replaceAll('"', '')}"';

  // ---------------------------------------------------------------- views

  /// Counts a view once per item per app session (call after 5 s watched).
  /// [kind] is 'episode' or 'short'.
  void reportView(String episodeId, {String kind = 'episode'}) {
    if (!_enabled || !_viewed.add(episodeId)) return;
    unawaited(
      _rest(
        'POST',
        'rpc/bump_view',
        body: {'p_episode_id': episodeId, 'p_kind': kind},
        prefer: 'return=minimal',
      ).then<void>(
        (_) {},
        onError: (Object e) {
          _viewed.remove(episodeId); // try again on the next play
          debugPrint('bump_view failed: ${e.runtimeType}');
        },
      ),
    );
  }

  @visibleForTesting
  bool viewedThisSession(String episodeId) => _viewed.contains(episodeId);

  void dispose() {
    _timer?.cancel();
    if (_started) {
      auth.removeListener(_onAuth);
      prefs.removeListener(_onPrefs);
    }
  }
}
