import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:video_player/video_player.dart';

import '../models/models.dart';
import 'download_service.dart';
import 'video_token_service.dart';

/// Owns every [VideoPlayerController] in the app so at most [maxAlive]
/// (default 3: previous / current / next) exist at once.
///
/// ```dart
/// final pool = context.read<VideoPool>();
/// final c = await pool.episode(ep, startAt: prefs.positionOf(ep.id));
/// pool.preloadEpisode(next);            // warms up the next one
/// pool.keepOnly({ep.id, next.id});     // frees the rest
/// ```
///
/// Keys are episode ids for episodes and `short:<id>` for shorts.
/// Never dispose a controller you got from the pool yourself; call [release].
///
/// Sources: a downloaded copy first ([DownloadService.localMedia]); else a
/// signed HLS URL from [VideoTokenService] (fetched right before play or
/// preload, cached per video until shortly before it expires); in the demo
/// the catalog's own mp4 URL. A controller that failed (e.g. 403 after the
/// token expired) drops its cached token when released, so the retry gets a
/// fresh one. URLs are never logged.
class VideoPool {
  VideoPool({this.downloads, this.tokens, this.maxAlive = 3});

  final DownloadService? downloads;
  final VideoTokenService? tokens;
  final int maxAlive;

  final Map<String, _Slot> _slots = {};
  final List<String> _lru = [];

  static String shortKey(String shortId) => 'short:$shortId';

  /// The controller if it already exists (initialised or not).
  VideoPlayerController? peek(String key) => _slots[key]?.controller;

  bool isInitialized(String key) => _slots[key]?.controller.value.isInitialized ?? false;

  /// Whether the video under [key] must show the moving viewer watermark
  /// (server flag from video-token, or stored with the download).
  bool watermarkOf(String key) => _slots[key]?.watermark ?? false;

  /// Initialised controller for an episode (offline copy when downloaded).
  /// [startAt] seeks once after initialising (resume position).
  /// Throws [VideoAccessDenied] when the server refuses the episode.
  Future<VideoPlayerController> episode(Episode e, {Duration startAt = Duration.zero}) async {
    if (_slots.containsKey(e.id)) return _get(e.id, null, startAt: startAt);
    final local = await downloads?.localMedia(e.id);
    if (local != null) {
      return _get(e.id, () => (_createLocal(local), local.watermark), startAt: startAt, kind: null);
    }
    final src = await _source(MediaKind.episode, e.id, e.videoUrl);
    return _get(e.id, () => (_create(src), src.watermark), startAt: startAt, kind: MediaKind.episode);
  }

  /// Initialised, looping controller for a Shorts clip.
  Future<VideoPlayerController> short(Short s) async {
    final key = shortKey(s.id);
    final VideoPlayerController c;
    if (_slots.containsKey(key)) {
      c = await _get(key, null);
    } else {
      final src = await _source(MediaKind.short, s.id, s.videoUrl);
      c = await _get(key, () => (_create(src), src.watermark), kind: MediaKind.short);
    }
    await c.setLooping(true);
    return c;
  }

  Future<PlaybackSource> _source(MediaKind kind, String id, String url) {
    final t = tokens;
    if (t != null) return t.resolve(kind, id, fallbackUrl: url);
    if (url.isEmpty) return Future.error(StateError('no video'));
    return Future.value(PlaybackSource(uri: Uri.parse(url), direct: true));
  }

  /// Starts loading without waiting (next episode while the current plays).
  /// [startAt] is its saved resume position, applied once it is ready.
  void preloadEpisode(Episode? e, {Duration startAt = Duration.zero}) {
    if (e == null || _slots.containsKey(e.id)) return;
    unawaited(episode(e, startAt: startAt).then<void>((_) {}, onError: (_) {}));
  }

  void preloadShort(Short? s) {
    if (s == null || _slots.containsKey(shortKey(s.id))) return;
    unawaited(short(s).then<void>((_) {}, onError: (_) {}));
  }

  /// Disposes every controller whose key is not in [keys].
  void keepOnly(Set<String> keys) {
    for (final k in _slots.keys.where((k) => !keys.contains(k)).toList()) {
      release(k);
    }
  }

  /// Pauses everything (tab switch, app paused).
  Future<void> pauseAll() async {
    for (final s in _slots.values) {
      if (s.controller.value.isPlaying) await s.controller.pause();
    }
  }

  void release(String key) {
    final s = _slots.remove(key);
    _lru.remove(key);
    if (s == null) return;
    // A failed stream (expired / refused token) must not reuse its token.
    final kind = s.kind;
    if (kind != null && (s.failed || s.controller.value.hasError)) {
      tokens?.invalidate(kind, key.startsWith('short:') ? key.substring(6) : key);
    }
    unawaited(s.controller.dispose());
  }

  void dispose() {
    for (final k in _slots.keys.toList()) {
      release(k);
    }
  }

  Future<VideoPlayerController> _get(
    String key,
    (VideoPlayerController, bool) Function()? create, {
    Duration startAt = Duration.zero,
    MediaKind? kind,
  }) async {
    var slot = _slots[key];
    if (slot == null) {
      // Created meanwhile by a concurrent call (the token fetch is async).
      if (create == null) throw StateError('video slot vanished');
      final (c, watermark) = create();
      slot = _Slot(c, c.initialize(), watermark: watermark, kind: kind);
      _slots[key] = slot;
      _evict(except: key);
    }
    _touch(key);
    try {
      await slot.ready;
    } catch (e) {
      // Drop the broken controller so a retry creates a fresh one.
      slot.failed = true;
      if (identical(_slots[key], slot)) release(key);
      rethrow;
    }
    await _resume(slot, startAt);
    return slot.controller;
  }

  /// Seeks an already initialised slot to [startAt] if no resume seek was
  /// applied yet (e.g. it was preloaded before the viewer reached it).
  /// Returns null when there is nothing to do.
  Future<void>? applyResume(String key, Duration startAt) {
    final slot = _slots[key];
    if (slot == null || slot.seeked || startAt <= Duration.zero || !slot.controller.value.isInitialized) return null;
    return _resume(slot, startAt);
  }

  Future<void> _resume(_Slot slot, Duration startAt) async {
    if (startAt <= Duration.zero || slot.seeked) return;
    slot.seeked = true;
    final c = slot.controller;
    final dur = c.value.duration;
    // Resume unless almost finished.
    if (dur == Duration.zero || startAt < dur - const Duration(seconds: 3)) await c.seekTo(startAt);
  }

  static final _opts = VideoPlayerOptions(mixWithOthers: false);

  VideoPlayerController _createLocal(LocalMedia m) {
    final f = m.file;
    if (f != null) return VideoPlayerController.file(f, videoPlayerOptions: _opts);
    return VideoPlayerController.networkUrl(m.uri!, formatHint: VideoFormat.hls, videoPlayerOptions: _opts);
  }

  VideoPlayerController _create(PlaybackSource src) {
    final u = src.uri;
    if (u.scheme == 'asset') {
      return VideoPlayerController.asset(src.uri.toString().substring(6), videoPlayerOptions: _opts);
    }
    return VideoPlayerController.networkUrl(
      u,
      formatHint: u.path.endsWith('.m3u8') ? VideoFormat.hls : null,
      videoPlayerOptions: _opts,
    );
  }

  void _touch(String key) {
    _lru.remove(key);
    _lru.add(key);
  }

  void _evict({required String except}) {
    while (_slots.length > maxAlive) {
      final victim = _lru.firstWhere((k) => k != except, orElse: () => '');
      if (victim.isEmpty) break;
      release(victim);
    }
  }

  @visibleForTesting
  int get aliveCount => _slots.length;
}

class _Slot {
  _Slot(this.controller, this.ready, {this.watermark = false, this.kind});
  final VideoPlayerController controller;
  final Future<void> ready;
  final bool watermark;

  /// Token-backed source (null for downloads / no token).
  final MediaKind? kind;
  bool seeked = false;
  bool failed = false;
}
