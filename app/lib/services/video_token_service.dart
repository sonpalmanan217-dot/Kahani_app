import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../config.dart';
import '../models/models.dart';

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
  const VideoAccessDenied(this.status);
  final int status;
  @override
  String toString() => 'VideoAccessDenied($status)';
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
///   have the AdMob SSV callback yet, so an ad-unlocked episode retries a
///   couple of times. The ad claim goes out at once only for the episode the
///   ad was watched for; the rest of its batch sends it only on a retry, so
///   one ad never costs two claims (the first claim records the whole batch).
/// * Network / 5xx / missing function with a legacy public `video_url` in the
///   catalog: falls back to that URL (never for 401/403).
class VideoTokenService {
  VideoTokenService({
    required Future<String?> Function({bool forceRefresh}) accessToken,
    http.Client? client,
    String? functionsUrl,
    bool? enabled,
    DateTime Function()? clock,
    bool Function(String episodeId)? adUnlocked,
    bool Function(String episodeId)? adWatchedFor,
    Duration adRetryDelay = const Duration(milliseconds: 1500),
    Duration busyRetryCap = const Duration(seconds: 3),
  }) : _accessToken = accessToken, // ignore: prefer_initializing_formals
       _client = client ?? http.Client(),
       _functionsUrl = functionsUrl ?? AppConfig.functionsUrl,
       _enabled = enabled ?? AppConfig.securePlayback,
       _clock = clock ?? DateTime.now,
       _adUnlocked = adUnlocked, // ignore: prefer_initializing_formals
       _adWatchedFor = adWatchedFor, // ignore: prefer_initializing_formals
       _adRetryDelay = adRetryDelay, // ignore: prefer_initializing_formals
       _busyRetryCap = busyRetryCap, // ignore: prefer_initializing_formals
       cache = TokenCache(clock: clock);

  final Future<String?> Function({bool forceRefresh}) _accessToken;
  final http.Client _client;
  final String _functionsUrl;
  final bool _enabled;
  final DateTime Function() _clock;
  final bool Function(String episodeId)? _adUnlocked;
  final bool Function(String episodeId)? _adWatchedFor;
  final Duration _adRetryDelay;
  final Duration _busyRetryCap;
  final TokenCache cache;
  final Map<String, Future<PlaybackSource>> _inflight = {};

  /// Playback goes through signed tokens (false in the demo).
  bool get enabled => _enabled;

  /// Set later by main.dart once AccessController exists.
  bool Function(String episodeId)? adUnlockedLookup;

  /// Set later by main.dart: the episode the ad was watched for (null: every
  /// ad-unlocked episode counts).
  bool Function(String episodeId)? adWatchedForLookup;

  Future<PlaybackSource> episode(Episode e, {bool offline = false}) =>
      resolve(MediaKind.episode, e.id, fallbackUrl: e.videoUrl, offline: offline);

  Future<PlaybackSource> short(Short s) => resolve(MediaKind.short, s.id, fallbackUrl: s.videoUrl);

  /// Drops the cached token (call after a 403 / expired stream, or when the
  /// viewer's access changed, e.g. after a rewarded ad or Premium).
  void invalidate(MediaKind kind, String id) {
    cache.invalidate(TokenCache.keyFor(kind, id));
    cache.invalidate(TokenCache.keyFor(kind, id, offline: true));
  }

  /// Premium / sign-in changed: every token may now carry other rights.
  void invalidateAll() => cache.clear();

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
    return _inflight[key] ??= _fetch(kind, id, fallbackUrl, offline)
        .then((s) {
          if (!offline) cache.put(key, s);
          return s;
        })
        .whenComplete(() {
          // Block body: returning the removed future would make it wait on itself.
          _inflight.remove(key);
        });
  }

  Future<PlaybackSource> _fetch(MediaKind kind, String id, String fallbackUrl, bool offline) async {
    final adClaim = kind == MediaKind.episode && ((adUnlockedLookup ?? _adUnlocked)?.call(id) ?? false);
    final watched = adWatchedForLookup ?? _adWatchedFor;
    var sendClaim = adClaim && (watched == null || watched(id));
    var attempt = 0;
    var forceRefresh = false;
    var busyRetried = false;
    while (true) {
      attempt++;
      http.Response res;
      try {
        final jwt = await _accessToken(forceRefresh: forceRefresh);
        res = await _client
            .post(
              Uri.parse('$_functionsUrl/video-token'),
              headers: {
                'Content-Type': 'application/json',
                'apikey': AppConfig.supabaseAnonKey,
                if (jwt != null) 'Authorization': 'Bearer $jwt',
              },
              body: jsonEncode({
                'kind': kind.name,
                'id': id,
                if (offline) 'offline': true,
                // Client claim; the server trusts AdMob SSV first (ad_unlocks).
                if (sendClaim) 'ad_unlocked': true,
              }),
            )
            .timeout(const Duration(seconds: 15));
      } catch (e) {
        debugPrint('video-token unreachable (${e.runtimeType})');
        return _fallback(fallbackUrl, offline, e);
      }
      if (res.statusCode == 200) return parseResponse(res.body, now: _clock().toUtc());
      if (res.statusCode == 401 && !forceRefresh) {
        forceRefresh = true;
        continue;
      }
      if (res.statusCode == 403 && adClaim && attempt < 3) {
        // AdMob's SSV callback (or the claim for the watched part) can
        // arrive a moment after the reward.
        await Future<void>.delayed(_adRetryDelay);
        sendClaim = true;
        continue;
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
        throw VideoAccessDenied(res.statusCode);
      }
      return _fallback(fallbackUrl, offline, Exception('video-token HTTP ${res.statusCode}'));
    }
  }

  PlaybackSource _fallback(String url, bool offline, Object error) {
    // Legacy public mp4 rows only; never an HLS stream (needs a token).
    if (!offline && url.startsWith('http') && !url.contains('.m3u8')) {
      return PlaybackSource(uri: Uri.parse(url), direct: true);
    }
    throw error;
  }

  /// Parses `{url, expires_at, watermark}`. `expires_at` may be unix seconds
  /// or an ISO-8601 string; missing → 4 h (the contract default).
  static PlaybackSource parseResponse(String body, {required DateTime now}) {
    final j = jsonDecode(body);
    if (j is! Map) throw const FormatException('video-token: not an object');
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
