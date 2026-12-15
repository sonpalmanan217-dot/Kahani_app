import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../config.dart';
import '../models/models.dart';
import 'supabase_headers.dart';

enum MediaKind { episode, short }

/// Where a video plays from, as answered by the `video-token` function (or the
/// demo feed's direct URL).
///
/// Never log or persist [uri]: it carries a signed playback token.
@immutable
class PlaybackSource {
  const PlaybackSource({required this.uri, this.watermark = false, this.expiresAt, this.direct = false});

  final Uri uri;

  /// Server asked for the moving viewer watermark.
  final bool watermark;

  /// Token expiry (UTC); null for direct (demo / legacy public) URLs.
  final DateTime? expiresAt;

  /// Plain URL from the catalog (demo mp4), no token involved.
  final bool direct;

  bool get isHls => uri.path.endsWith('.m3u8');

  @override
  String toString() => 'PlaybackSource(${uri.host}, watermark: $watermark)'; // no path/token
}

/// The viewer may not play this (HTTP 401/403: locked, not entitled, rate limited).
class VideoAccessDenied implements Exception {
  const VideoAccessDenied(this.status, {this.reason});
  final int status;

  /// The server's `reason` (`needs_ad`, `needs_premium`, `offline_needs_premium`), when it gave one.
  final String? reason;

  /// A lock that Premium opens (403 `needs_ad` / `needs_premium`). When the
  /// store already says Premium, such a refusal means the server is still
  /// catching up on the purchase; a 401 or any other reason is a real refusal.
  bool get premiumWouldOpen => status == 403 && (reason == 'needs_ad' || reason == 'needs_premium');
  @override
  String toString() => 'VideoAccessDenied($status${reason == null ? '' : ', $reason'})';
}

/// Why a token request is still waiting after a 403 (the player shows it).
enum TokenWait {
  /// The store says Premium, the server has not heard yet (RevenueCat webhook).
  premium,

  /// A rewarded ad was watched for this part; AdMob's SSV callback is late.
  adUnlock,
}

/// The server is busy or rate limiting (HTTP 429 / 503): try again later.
/// Not a lock: the player shows its normal "couldn't load, retry" state.
class VideoServiceBusy implements Exception {
  const VideoServiceBusy(this.status, {this.retryAfter});
  final int status;
  final Duration? retryAfter;
  @override
  String toString() => 'VideoServiceBusy($status)';
}

/// Per-video token cache. A cached token is reused until [refreshBefore]
/// before it expires (contract: 10 minutes), so one episode start costs one
/// `video-token` call and replays/preloads cost none.
class TokenCache {
  TokenCache({DateTime Function()? clock, this.refreshBefore = const Duration(minutes: 10)})
    : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;
  final Duration refreshBefore;
  final Map<String, PlaybackSource> _items = {};

  static String keyFor(MediaKind kind, String id, {bool offline = false}) =>
      '${kind.name}:$id${offline ? ':offline' : ''}';

  /// A still-usable source, or null (missing, or expiring within [refreshBefore]).
  PlaybackSource? get(String key) {
    final s = _items[key];
    if (s == null) return null;
    final exp = s.expiresAt;
    if (exp != null && !exp.subtract(refreshBefore).isAfter(_clock().toUtc())) {
      _items.remove(key);
      return null;
    }
    return s;
  }

  void put(String key, PlaybackSource s) => _items[key] = s;
  void invalidate(String key) => _items.remove(key);
  void clear() => _items.clear();

  @visibleForTesting
  int get length => _items.length;
}

/// Asks the `video-token` Edge Function for a short-lived signed playback URL
/// right before a video plays or preloads.
///
/// `POST <FUNCTIONS_URL>/video-token {kind, id, offline?, ad_unlocked?}` with
/// the user's JWT → `{url, expires_at, watermark}`.
///
/// * Demo mode (no backend): the catalog's own URL is returned as is.
/// * 401: the JWT is refreshed once and the call retried.
/// * 429 / 503: retried once after a short wait (Retry-After, capped), then
///   [VideoServiceBusy] — never shown as "locked".
/// * 403: [VideoAccessDenied]. Right after a rewarded ad the server may not
///   have the AdMob SSV callback yet, so an ad-unlocked episode retries: the
///   part the ad was watched for for about 15 s ([adWatchedRetryDelays], 1-5 s
///   apart), the rest of its batch twice. The ad claim goes out at once only
///   for the episode the ad was watched for; the rest of its batch sends it
///   only on a retry, so one ad never costs two claims (the first claim
///   records the whole batch).
/// * 403 while the store already says Premium (just bought: the RevenueCat
///   webhook may reach the server seconds later): retried after 1, 2, 4 and
///   8 s ([premiumRetryDelays]) with `refresh_premium: true`, which asks the
///   server to look the subscription up itself instead of waiting for the
///   webhook (servers without that ignore the field).
/// * While either wait runs, [waits] names the episode, so the player shows
///   "Activating Premium…" / "Confirming your unlock…" instead of a lock.
/// * Network / 5xx / missing function with a legacy public `video_url` in the
///   catalog: falls back to that URL (never for 401/403).
/// * Shorts: [prefetchShorts] asks for the next [shortBatchMax] (10) clips'
///   tokens in ONE call (`{kind: "short", ids: [...]}`), and only when fewer
///   than [shortLowWater] clips ahead are covered, so swiping costs about one
///   call per 7–10 Shorts instead of one per Short. A clip whose batch is on
///   its way waits for it; a failed batch falls back to the single request.
///   An older server without batches (400) switches the session back to
///   one-by-one tokens.
class VideoTokenService {
  VideoTokenService({
    required Future<String?> Function({bool forceRefresh}) accessToken,
    http.Client? client,
    String? functionsUrl,
    bool? enabled,
    DateTime Function()? clock,
    bool Function(String episodeId)? adUnlocked,
    bool Function(String episodeId)? adWatchedFor,
    bool Function()? isPremium,
    Duration adRetryDelay = const Duration(milliseconds: 1500),
    List<Duration>? adWatchedRetryDelays,
    List<Duration>? premiumRetryDelays,
    Duration busyRetryCap = const Duration(seconds: 3),
  }) : _accessToken = accessToken, // ignore: prefer_initializing_formals
       _client = client ?? http.Client(),
       _functionsUrl = functionsUrl ?? AppConfig.functionsUrl,
       _enabled = enabled ?? AppConfig.securePlayback,
       _clock = clock ?? DateTime.now,
       _adUnlocked = adUnlocked, // ignore: prefer_initializing_formals
       _adWatchedFor = adWatchedFor, // ignore: prefer_initializing_formals
       _isPremium = isPremium, // ignore: prefer_initializing_formals
       _adRetryDelay = adRetryDelay, // ignore: prefer_initializing_formals
       adWatchedRetryDelays = adWatchedRetryDelays ?? defaultAdWatchedRetryDelays,
       premiumRetryDelays = premiumRetryDelays ?? defaultPremiumRetryDelays,
       _busyRetryCap = busyRetryCap, // ignore: prefer_initializing_formals
       cache = TokenCache(clock: clock);

  final Future<String?> Function({bool forceRefresh}) _accessToken;
  final http.Client _client;
  final String _functionsUrl;
  final bool _enabled;
  final DateTime Function() _clock;
  final bool Function(String episodeId)? _adUnlocked;
  final bool Function(String episodeId)? _adWatchedFor;
  final bool Function()? _isPremium;
  final Duration _adRetryDelay;
  final Duration _busyRetryCap;

  /// Waits between tries for the part a rewarded ad was just watched for
  /// (about 15 s in all: AdMob's SSV callback can be slow).
  final List<Duration> adWatchedRetryDelays;

  /// Waits between tries when the store says Premium but the server does not
  /// know yet (about 15 s in all).
  final List<Duration> premiumRetryDelays;

  static const defaultAdWatchedRetryDelays = [
    Duration(seconds: 1),
    Duration(seconds: 2),
    Duration(seconds: 3),
    Duration(seconds: 4),
    Duration(seconds: 5),
  ];
  static const defaultPremiumRetryDelays = [
    Duration(seconds: 1),
    Duration(seconds: 2),
    Duration(seconds: 4),
    Duration(seconds: 8),
  ];

  /// Episodes whose token is waiting on the server after a 403 (see
  /// [TokenWait]); empty most of the time.
  final ValueNotifier<Map<String, TokenWait>> waits = ValueNotifier(const {});

  void _setWait(String id, TokenWait? w) {
    final cur = waits.value;
    if (cur[id] == w) return;
    final next = Map<String, TokenWait>.of(cur);
    if (w == null) {
      next.remove(id);
    } else {
      next[id] = w;
    }
    waits.value = Map.unmodifiable(next);
  }

  final TokenCache cache;
  final Map<String, Future<PlaybackSource>> _inflight = {};

  /// Most Shorts in one batch call (the server's MAX_BATCH_IDS).
  static const shortBatchMax = 10;

  /// A new batch is fetched when one of the next this-many clips (current
  /// first) has no token yet.
  static const shortLowWater = 3;

  /// Shorts whose token is coming in a batch call (null result: not in it).
  final Map<String, Future<PlaybackSource?>> _batched = {};
  bool _batchUnsupported = false;
  int _generation = 0;
  int _viewer = 0;

  /// A viewer change also cancels in-progress downloads, claims and retries.
  /// A routine change to this viewer's rights only invalidates the cache.
  void clearViewer() {
    _viewer++;
    invalidateAll();
  }

  void _checkViewer(int viewer) {
    if (_viewer != viewer) throw StateError('Playback viewer changed');
  }

  @visibleForTesting
  bool get batchUnsupported => _batchUnsupported;

  /// Playback goes through signed tokens (false in the demo).
  bool get enabled => _enabled;

  /// Set later by main.dart once AccessController exists.
  bool Function(String episodeId)? adUnlockedLookup;

  /// Set later by main.dart: the episode the ad was watched for (null: every
  /// ad-unlocked episode counts).
  bool Function(String episodeId)? adWatchedForLookup;

  /// Set later by main.dart: the store (RevenueCat) says this viewer has Premium.
  bool Function()? isPremiumLookup;

  Future<PlaybackSource> episode(Episode e, {bool offline = false}) =>
      resolve(MediaKind.episode, e.id, fallbackUrl: e.videoUrl, offline: offline);

  Future<PlaybackSource> short(Short s) => resolve(MediaKind.short, s.id, fallbackUrl: s.videoUrl);

  /// Drops the cached token (call after a 403 / expired stream, or when the
  /// viewer's access changed, e.g. after a rewarded ad or Premium).
  void invalidate(MediaKind kind, String id) {
    cache.invalidate(TokenCache.keyFor(kind, id));
    cache.invalidate(TokenCache.keyFor(kind, id, offline: true));
    _batched.remove(TokenCache.keyFor(kind, id));
    _inflight.remove(TokenCache.keyFor(kind, id));
    _inflight.remove(TokenCache.keyFor(kind, id, offline: true));
  }

  /// Premium / sign-in changed: every token may now carry other rights.
  void invalidateAll() {
    _generation++; // a batch still on its way is not cached
    _batched.clear();
    _inflight.clear();
    cache.clear();
    if (waits.value.isNotEmpty) waits.value = const {};
  }

  bool _covered(String key) => cache.get(key) != null || _inflight.containsKey(key) || _batched.containsKey(key);

  /// Fetches the tokens of the Shorts the viewer will see next ([upcoming],
  /// in order, the current clip first) in one call, when one of the first
  /// [shortLowWater] has none yet. Up to [shortBatchMax] uncovered clips go
  /// in that call. Never throws; [short] / [resolve] pick the tokens up.
  Future<void> prefetchShorts(List<Short> upcoming) async {
    if (!_enabled || upcoming.isEmpty) return;
    String keyOf(Short s) => TokenCache.keyFor(MediaKind.short, s.id);
    if (upcoming.take(shortLowWater).every((s) => _covered(keyOf(s)))) return;
    if (_batchUnsupported) {
      // Older server: the next uncovered clip only, one call (as before batches).
      final next = upcoming.firstWhere((s) => !_covered(keyOf(s)));
      await short(next).then<void>((_) {}, onError: (_) {});
      return;
    }
    final want = <String>[];
    for (final s in upcoming) {
      if (want.length >= shortBatchMax) break;
      if (!_covered(keyOf(s)) && !want.contains(s.id)) want.add(s.id);
    }
    if (want.isEmpty) return;
    final gen = _generation;
    final batch = _fetchShortBatch(want);
    for (final id in want) {
      final key = TokenCache.keyFor(MediaKind.short, id);
      late final Future<PlaybackSource?> pending;
      pending = batch
          .then((found) {
            final src = found?[id];
            if (src != null && gen == _generation && identical(_batched[key], pending)) cache.put(key, src);
            return src;
          })
          .whenComplete(() {
            if (identical(_batched[key], pending)) _batched.remove(key);
          });
      _batched[key] = pending;
    }
    await batch;
  }

  /// One batch call: id -> source, or null when the call failed (the clips
  /// then fall back to single requests when they play). Never throws.
  Future<Map<String, PlaybackSource>?> _fetchShortBatch(List<String> ids) async {
    final viewer = _viewer;
    var forceRefresh = false;
    while (true) {
      http.Response res;
      try {
        final jwt = await _accessToken(forceRefresh: forceRefresh);
        if (viewer != _viewer) return null;
        res = await _client
            .post(
              Uri.parse('$_functionsUrl/video-token'),
              headers: supabaseHeaders(accessToken: jwt, json: true),
              body: jsonEncode({'kind': MediaKind.short.name, 'ids': ids}),
            )
            .timeout(const Duration(seconds: 15));
      } catch (e) {
        debugPrint('video-token batch unreachable (${e.runtimeType})');
        return null;
      }
      if (viewer != _viewer) return null;
      if (res.statusCode == 200) {
        try {
          return parseBatchResponse(res.body, now: _clock().toUtc());
        } catch (e) {
          debugPrint('video-token batch: bad answer ($e)');
          return null;
        }
      }
      if (res.statusCode == 401 && !forceRefresh) {
        forceRefresh = true;
        continue;
      }
      // A video-token from before batches wants an "id": one by one from now on.
      if (res.statusCode == 400) _batchUnsupported = true;
      debugPrint('video-token batch: HTTP ${res.statusCode}');
      return null;
    }
  }

  Future<PlaybackSource> resolve(MediaKind kind, String id, {String fallbackUrl = '', bool offline = false}) {
    if (!_enabled) {
      if (fallbackUrl.isEmpty) return Future.error(StateError('no video for $id'));
      return Future.value(PlaybackSource(uri: Uri.parse(fallbackUrl), direct: true));
    }
    final key = TokenCache.keyFor(kind, id, offline: offline);
    // Offline tokens are single-use (download starts once): never cached.
    if (!offline) {
      final hit = cache.get(key);
      if (hit != null) return Future.value(hit);
    }
    final running = _inflight[key];
    if (running != null) return running;
    // Coming in a Shorts batch: wait for it; not in it (or it failed): ask alone.
    final batched = offline ? null : _batched[key];
    final viewer = _viewer;
    late final Future<PlaybackSource> pending;
    Future<PlaybackSource> load() async {
      if (batched != null) {
        final source = await batched;
        _checkViewer(viewer);
        if (source != null) return source;
      }
      return _fetchOnce(kind, id, fallbackUrl, offline, viewer);
    }

    pending = load()
        .then((source) {
          _checkViewer(viewer);
          if (!offline && identical(_inflight[key], pending)) cache.put(key, source);
          return source;
        })
        .whenComplete(() {
          // A late response must never remove the next viewer's request.
          if (!identical(_inflight[key], pending)) return;
          _inflight.remove(key);
          if (kind == MediaKind.episode) _setWait(id, null);
        });
    return _inflight[key] = pending;
  }

  Future<PlaybackSource> _fetchOnce(MediaKind kind, String id, String fallbackUrl, bool offline, int viewer) async {
    final adClaim = kind == MediaKind.episode && ((adUnlockedLookup ?? _adUnlocked)?.call(id) ?? false);
    final watched = adWatchedForLookup ?? _adWatchedFor;
    final watchedHere = adClaim && (watched == null || watched(id));
    var sendClaim = watchedHere;
    var adRetries = 0;
    var premiumRetries = 0;
    var refreshPremium = false;
    var forceRefresh = false;
    var busyRetried = false;
    while (true) {
      _checkViewer(viewer);
      http.Response res;
      try {
        final jwt = await _accessToken(forceRefresh: forceRefresh);
        _checkViewer(viewer);
        res = await _client
            .post(
              Uri.parse('$_functionsUrl/video-token'),
              headers: supabaseHeaders(accessToken: jwt, json: true),
              body: jsonEncode({
                'kind': kind.name,
                'id': id,
                if (offline) 'offline': true,
                // Client claim; the server trusts AdMob SSV first (ad_unlocks).
                if (sendClaim) 'ad_unlocked': true,
                // The store says Premium but the last answer did not: ask
                // the server to check RevenueCat now (ignored by older servers).
                if (refreshPremium) 'refresh_premium': true,
              }),
            )
            .timeout(const Duration(seconds: 15));
      } catch (e) {
        _checkViewer(viewer);
        debugPrint('video-token unreachable (${e.runtimeType})');
        return _fallback(fallbackUrl, offline, e);
      }
      _checkViewer(viewer);
      if (res.statusCode == 200) return parseResponse(res.body, now: _clock().toUtc());
      if (res.statusCode == 401 && !forceRefresh) {
        forceRefresh = true;
        continue;
      }
      if (res.statusCode == 403) {
        final premiumNow = (isPremiumLookup ?? _isPremium)?.call() ?? false;
        if (premiumNow && premiumRetries < premiumRetryDelays.length) {
          // Just bought: the RevenueCat webhook can reach the server seconds
          // (sometimes a minute) after the store said yes.
          if (kind == MediaKind.episode) _setWait(id, TokenWait.premium);
          await Future<void>.delayed(premiumRetryDelays[premiumRetries++]);
          refreshPremium = true;
          continue;
        }
        if (adClaim && !premiumNow) {
          // AdMob's SSV callback (or the claim for the watched part) can
          // arrive a moment after the reward: the watched part waits longer.
          final delays = watchedHere ? adWatchedRetryDelays : [_adRetryDelay, _adRetryDelay];
          if (adRetries < delays.length) {
            if (watchedHere) _setWait(id, TokenWait.adUnlock);
            await Future<void>.delayed(delays[adRetries++]);
            sendClaim = true;
            continue;
          }
        }
      }
      if (res.statusCode == 429 || res.statusCode == 503) {
        final secs = int.tryParse(res.headers['retry-after'] ?? '');
        final retryAfter = secs == null ? null : Duration(seconds: secs);
        final wait = retryAfter == null || retryAfter > _busyRetryCap ? _busyRetryCap : retryAfter;
        // Retry once when the wait is short (Auth hiccup); a long rate-limit window is not worth blocking on.
        if (!busyRetried && (retryAfter == null || retryAfter <= _busyRetryCap)) {
          busyRetried = true;
          await Future<void>.delayed(wait);
          continue;
        }
        debugPrint('video-token busy: HTTP ${res.statusCode}');
        throw VideoServiceBusy(res.statusCode, retryAfter: retryAfter);
      }
      debugPrint('video-token refused: HTTP ${res.statusCode}');
      if (res.statusCode == 401 || res.statusCode == 403) {
        throw VideoAccessDenied(res.statusCode, reason: _reasonOf(res.body));
      }
      return _fallback(fallbackUrl, offline, Exception('video-token HTTP ${res.statusCode}'));
    }
  }

  static String? _reasonOf(String body) {
    try {
      final j = jsonDecode(body);
      final r = j is Map ? j['reason'] : null;
      return r is String && r.isNotEmpty ? r : null;
    } catch (_) {
      return null;
    }
  }

  PlaybackSource _fallback(String url, bool offline, Object error) {
    // Legacy public mp4 rows only; never an HLS stream (needs a token).
    if (!offline && url.startsWith('http') && !url.contains('.m3u8')) {
      return PlaybackSource(uri: Uri.parse(url), direct: true);
    }
    throw error;
  }

  /// Parses a batch answer `{items: [{id, url, expires_at, watermark}, ...],
  /// missing: [...]}` into id -> source. Items without an id or url are skipped.
  static Map<String, PlaybackSource> parseBatchResponse(String body, {required DateTime now}) {
    final j = jsonDecode(body);
    if (j is! Map || j['items'] is! List) throw const FormatException('video-token: no items');
    final out = <String, PlaybackSource>{};
    for (final item in j['items'] as List) {
      if (item is! Map) continue;
      final id = item['id'];
      if (id is! String || id.isEmpty) continue;
      try {
        out[id] = _sourceFrom(item, now: now);
      } on FormatException {
        // one bad item never spoils the rest
      }
    }
    return out;
  }

  /// Parses `{url, expires_at, watermark}`. `expires_at` may be unix seconds
  /// or an ISO-8601 string; missing → 4 h (the contract default).
  static PlaybackSource parseResponse(String body, {required DateTime now}) {
    final j = jsonDecode(body);
    if (j is! Map) throw const FormatException('video-token: not an object');
    return _sourceFrom(j, now: now);
  }

  static PlaybackSource _sourceFrom(Map<dynamic, dynamic> j, {required DateTime now}) {
    final url = j['url'];
    if (url is! String || url.isEmpty) throw const FormatException('video-token: no url');
    final exp = j['expires_at'];
    DateTime? expiresAt;
    if (exp is num) {
      // Accept seconds or milliseconds.
      final ms = exp > 100000000000 ? exp.toInt() : exp.toInt() * 1000;
      expiresAt = DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
    } else if (exp is String) {
      expiresAt = DateTime.tryParse(exp)?.toUtc();
    }
    return PlaybackSource(
      uri: Uri.parse(url),
      watermark: j['watermark'] == true || j['watermark'] == 1,
      expiresAt: expiresAt ?? now.add(const Duration(hours: 4)),
    );
  }
}
