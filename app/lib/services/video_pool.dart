import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:video_player/video_player.dart';

import '../models/models.dart';
import 'download_service.dart';
import 'video_token_service.dart';

/// The controller was released (swiped away, evicted) before it was ready.
/// Not an error to show: the caller simply asks again if it still needs it.
class VideoReleased implements Exception {
  const VideoReleased();
  @override
  String toString() => 'VideoReleased';
}

/// A player that was not ready within [VideoPool.initTimeout] (×2 while
/// its download still grew).
class VideoInitTimeout extends TimeoutException {
  VideoInitTimeout(Duration duration) : super('video not ready', duration);
}

/// The playback token could not be fetched (no answer, a network error, a
/// server error). [cause] is the original error; a refusal stays a
/// [VideoAccessDenied] and a rate limit a [VideoServiceBusy].
class VideoTokenError implements Exception {
  const VideoTokenError(this.cause);
  final Object cause;

  @override
  String toString() => 'VideoTokenError(${cause.runtimeType})';
}

/// Owns every [VideoPlayerController] in the app so at most [maxAlive]
/// (3: previous / current / next; 2 on low-RAM phones) exist at once.
///
/// ```dart
/// final pool = context.read<VideoPool>();
/// final c = await pool.episode(ep, startAt: prefs.positionOf(ep.id));
/// pool.prefetchEpisode(next);          // token only, no media traffic
/// pool.prefetchShorts(upcoming);       // Shorts: ~10 tokens per call
/// pool.preloadEpisode(next);           // once the current one is ready (readyForNext)
/// pool.pin(ep.id);                     // never evicted while on screen
/// ```
///
/// Keys are episode ids for episodes and `short:<id>` for shorts.
/// Never dispose a controller you got from the pool yourself; call [release].
///
/// Sources: a downloaded copy first ([DownloadService.localMedia]); else a
/// signed HLS URL from [VideoTokenService] (cached per video until shortly
/// before it expires); in the demo the catalog's own mp4 URL. A stream that
/// failed with 401/403 (or near its token expiry, or twice in a row) drops
/// its cached token when released, so the retry gets a fresh one. Plain
/// network errors keep the token. URLs are never logged.
class VideoPool {
  VideoPool({
    this.downloads,
    this.tokens,
    int maxAlive = 3,
    this.initTimeout = const Duration(seconds: 45),
    TargetPlatform? platform,
  }) : _maxAlive = maxAlive, // ignore: prefer_initializing_formals
       _platform = platform; // ignore: prefer_initializing_formals

  final DownloadService? downloads;
  final VideoTokenService? tokens;

  /// A stream that is not ready by then fails (and can be retried), unless
  /// it is still downloading: then it gets up to [initTimeout] × 2. (Android
  /// reports download progress only after the start, so mostly iPhone.)
  final Duration initTimeout;
  final TargetPlatform? _platform;

  int _maxAlive;
  int get maxAlive => _maxAlive;

  /// 2 on low-RAM phones (fewer decoders and buffers alive).
  set maxAlive(int v) {
    _maxAlive = v < 1 ? 1 : v;
    _evict(except: '');
  }

  /// Low-RAM mode: screens keep only current + next.
  bool get lowMemory => _maxAlive < 3;

  final Map<String, _Slot> _slots = {};
  final List<String> _lru = [];

  /// Bumped on every [release]: a creation that was still waiting for its
  /// token / local file sees the change and gives up.
  final Map<String, int> _gen = {};
  int _nextGen = 0;
  int _baseGen = 0;
  final Set<String> _pinned = {};
  final Map<String, int> _failStreak = {};

  static String shortKey(String shortId) => 'short:$shortId';

  bool get _android => (_platform ?? defaultTargetPlatform) == TargetPlatform.android && !kIsWeb;

  /// The controller if it already exists (initialised or not).
  VideoPlayerController? peek(String key) => _slots[key]?.controller;

  bool isInitialized(String key) => _slots[key]?.controller.value.isInitialized ?? false;

  /// Whether the video under [key] must show the moving viewer watermark
  /// (server flag from video-token, or stored with the download).
  bool watermarkOf(String key) => _slots[key]?.watermark ?? false;

  /// The pooled controller once it is ready, without creating one. Null when
  /// there is no slot, it failed, or it was released meanwhile.
  Future<VideoPlayerController?> whenReady(String key) async {
    final s = _slots[key];
    if (s == null) return null;
    try {
      await s.ready;
    } catch (_) {
      return null;
    }
    return identical(_slots[key], s) && s.controller.value.isInitialized ? s.controller : null;
  }

  /// [key] is on screen: never evicted to make room for another.
  void pin(String key) => _pinned.add(key);
  void unpin(String key) => _pinned.remove(key);

  /// Initialised controller for an episode (offline copy when downloaded).
  /// [startAt] is the resume position: the stream is asked to start there
  /// (no buffering from 0:00) and a seek covers players that ignore that.
  /// Throws [VideoAccessDenied] when the server refuses the episode, and
  /// [VideoReleased] when it was released before it was ready.
  ///
  /// [fresh]: a retry after an error or a stalled start. A slot that is not
  /// playing well is dropped, the cached token is thrown away (a new one is
  /// asked for) and this video stops using the inline key (`ik=1`, see
  /// [withInlineKey]) for the rest of the session: its players read the key
  /// file like any HLS player.
  /// [stalled]: the retry is for a player that was ready but never played
  /// forward. Only those count towards switching the inline key off for
  /// every video ([inlineKeyFor]); network errors (which look the same as
  /// any other player error) never do.
  Future<VideoPlayerController> episode(
    Episode e, {
    Duration startAt = Duration.zero,
    bool fresh = false,
    bool stalled = false,
  }) async {
    final key = e.id;
    if (fresh) _freshStart(key, MediaKind.episode, e.id, stalled: stalled);
    _dropBroken(key);
    if (_slots.containsKey(key)) return _get(key, null, startAt: startAt);
    final gen = _genOf(key);
    final local = await downloads?.localMedia(e.id);
    _checkGen(key, gen);
    if (local != null) {
      return _get(key, () => (_createLocal(local), local.watermark), startAt: startAt);
    }
    final src = await _tokenStep(_source(MediaKind.episode, e.id, e.videoUrl));
    _checkGen(key, gen);
    final uri = src.direct ? src.uri : withStartOffset(src.uri, startAt, length: e.duration);
    return _get(
      key,
      () => (_create(uri, inlineKey: inlineKeyFor(key)), src.watermark),
      startAt: startAt,
      kind: MediaKind.episode,
      expiresAt: src.expiresAt,
    );
  }

  /// Initialised, looping controller for a Shorts clip.
  Future<VideoPlayerController> short(Short s) async {
    final key = shortKey(s.id);
    _dropBroken(key);
    if (_slots.containsKey(key)) return _get(key, null);
    final gen = _genOf(key);
    final src = await _source(MediaKind.short, s.id, s.videoUrl);
    _checkGen(key, gen);
    return _get(
      key,
      () => (_create(src.uri, short: true, inlineKey: inlineKeyFor(key)), src.watermark),
      kind: MediaKind.short,
      expiresAt: src.expiresAt,
      loop: true,
    );
  }

  /// Keys whose players must not use the inline key (they failed or
  /// stalled with it once).
  final Set<String> _plainKey = {};

  /// Keys whose players stalled (ready, "playing", no progress) and were
  /// retried.
  final Set<String> _stalled = {};

  /// Two different videos stalled with the inline key: this phone's player
  /// may not take `data:` keys at all, so no video uses them for the session.
  bool _inlineKeyOff = false;

  /// Whether a new player for [key] asks for the inline key.
  bool inlineKeyFor(String key) => !_inlineKeyOff && !_plainKey.contains(key);

  void _freshStart(String key, MediaKind kind, String id, {bool stalled = false}) {
    final s = _slots[key];
    if (s != null && (!s.done || s.failed || s.controller.value.hasError || !s.controller.value.isInitialized)) {
      s.failed = true;
      release(key);
    }
    tokens?.invalidate(kind, id);
    _plainKey.add(key);
    if (stalled && _stalled.add(key) && _stalled.length >= 2) _inlineKeyOff = true;
  }

  /// Token failures other than a refusal, a rate limit or a release come
  /// out as [VideoTokenError], so the screen can tell them from player
  /// errors (see `playbackErrorCode`).
  static Future<PlaybackSource> _tokenStep(Future<PlaybackSource> f) => f.catchError(
    (Object e) => throw VideoTokenError(e),
    test: (e) => e is! VideoAccessDenied && e is! VideoServiceBusy && e is! VideoReleased,
  );

  Future<PlaybackSource> _source(MediaKind kind, String id, String url) {
    final t = tokens;
    if (t != null) return t.resolve(kind, id, fallbackUrl: url);
    if (url.isEmpty) return Future.error(StateError('no video'));
    return Future.value(PlaybackSource(uri: Uri.parse(url), direct: true));
  }

  /// Fetches only the playback token (cheap, cached, no media traffic), so
  /// the next part starts faster without competing with the current one.
  void prefetchEpisode(Episode? e) {
    final t = tokens;
    if (e == null || t == null || !t.enabled || _slots.containsKey(e.id)) return;
    unawaited(t.episode(e).then<void>((_) {}, onError: (_) {}));
  }

  void prefetchShort(Short? s) {
    final t = tokens;
    if (s == null || t == null || !t.enabled || _slots.containsKey(shortKey(s.id))) return;
    unawaited(t.short(s).then<void>((_) {}, onError: (_) {}));
  }

  /// Tokens for the clips coming up in the Shorts feed ([upcoming], in
  /// order, current first): about 10 per `video-token` call, fetched only
  /// when the next few have none (VideoTokenService.prefetchShorts).
  void prefetchShorts(List<Short> upcoming) {
    final t = tokens;
    if (t == null || !t.enabled || upcoming.isEmpty) return;
    unawaited(t.prefetchShorts(upcoming));
  }

  /// Starts loading without waiting. Call once the current video plays
  /// smoothly (it shares the viewer's bandwidth). [startAt] = saved resume.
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
    for (final s in _slots.values.toList()) {
      s.holdLoop();
      if (s.controller.value.isPlaying) await s.controller.pause();
    }
  }

  /// The screen paused (or left) a Shorts clip: a loop restart under way
  /// must not play it again. During the restart `isPlaying` is already false.
  void holdLoop(String key) => _slots[key]?.holdLoop();

  void release(String key) {
    _gen[key] = ++_nextGen;
    _pinned.remove(key);
    final s = _slots.remove(key);
    _lru.remove(key);
    if (s == null) return;
    final kind = s.kind;
    if (kind != null && (s.failed || s.controller.value.hasError) && _shouldDropToken(key, s)) {
      tokens?.invalidate(kind, key.startsWith('short:') ? key.substring(6) : key);
    }
    s.abort();
    s.stopLoop();
    unawaited(s.controller.dispose().catchError((Object _) {}));
  }

  void dispose() {
    for (final k in _slots.keys.toList()) {
      release(k);
    }
    // Pending local lookups may not have a slot yet.
    _baseGen = ++_nextGen;
    _gen.clear();
    _pinned.clear();
    _failStreak.clear();
  }

  /// A refused / expired token must not be reused; a plain network drop
  /// keeps it (the retry costs no extra video-token call). Two failures in a
  /// row drop it anyway, in case the error text hid the status.
  bool _shouldDropToken(String key, _Slot s) {
    final streak = (_failStreak[key] ?? 0) + 1;
    _failStreak[key] = streak;
    if (streak >= 2) return true;
    final exp = s.expiresAt;
    if (exp != null && exp.difference(DateTime.now().toUtc()) < const Duration(minutes: 10)) return true;
    return isAuthError('${s.error ?? ''} ${s.controller.value.errorDescription ?? ''}');
  }

  /// HTTP 401 / 403 in a player error text (ExoPlayer "Response code: 403",
  /// AVPlayer "HTTP 403: Forbidden").
  static bool isAuthError(String text) => RegExp(r'(^|\D)40[13](\D|$)').hasMatch(text);

  int _genOf(String key) => _gen[key] ?? _baseGen;

  void _checkGen(String key, int gen) {
    if (_genOf(key) != gen) throw const VideoReleased();
  }

  /// A slot whose player died after it was ready (network, expired token)
  /// is replaced on the next request instead of handed out again.
  void _dropBroken(String key) {
    final s = _slots[key];
    if (s != null && s.done && s.controller.value.hasError) {
      s.failed = true;
      release(key);
    }
  }

  Future<VideoPlayerController> _get(
    String key,
    (VideoPlayerController, bool) Function()? create, {
    Duration startAt = Duration.zero,
    MediaKind? kind,
    DateTime? expiresAt,
    bool loop = false,
  }) async {
    var slot = _slots[key];
    if (slot == null) {
      if (create == null) throw const VideoReleased();
      final (c, watermark) = create();
      slot = _Slot(c, watermark: watermark, kind: kind, expiresAt: expiresAt);
      _slots[key] = slot;
      _touch(key);
      slot.start(initTimeout, onReady: loop ? () => _setUpLoop(slot!) : null);
      _evict(except: key);
    } else {
      _touch(key);
    }
    try {
      await slot.ready;
    } catch (e) {
      // Drop the broken controller so a retry creates a fresh one.
      if (e is VideoReleased) rethrow;
      slot.failed = true;
      slot.error ??= e;
      if (identical(_slots[key], slot)) release(key);
      rethrow;
    }
    if (!identical(_slots[key], slot)) throw const VideoReleased();
    _failStreak.remove(key);
    await _resume(slot, startAt);
    if (!identical(_slots[key], slot)) throw const VideoReleased();
    return slot.controller;
  }

  /// Shorts loop. Android: a manual seek back to 0 inside the kept back
  /// buffer (ExoPlayer's repeat mode downloads the clip again on every
  /// loop). Elsewhere the player's own looping.
  Future<void> _setUpLoop(_Slot slot) async {
    final c = slot.controller;
    if (!_android) {
      await c.setLooping(true);
      return;
    }
    void onTick() {
      if (!c.value.isCompleted || slot.looping) return;
      slot.looping = true;
      slot.loopHeld = false;
      // After "completed" the plugin pauses and seeks to the end itself;
      // queue behind that, then restart (unless paused meanwhile).
      unawaited(
        c
            .pause()
            .then((_) => c.seekTo(Duration.zero))
            .then((_) async {
              if (!slot.loopHeld) await c.play();
            })
            .catchError((Object _) {})
            .whenComplete(() => slot.looping = false),
      );
    }

    c.addListener(onTick);
    slot.loopListener = onTick;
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
    // The stream may already start there (EXT-X-START): no second seek.
    if ((c.value.position - startAt).abs() < const Duration(milliseconds: 1500)) return;
    // Resume unless almost finished.
    if (dur == Duration.zero || startAt < dur - const Duration(seconds: 3)) await c.seekTo(startAt);
  }

  /// How far past the position the video is already downloaded.
  static Duration bufferedAhead(VideoPlayerValue v) {
    for (final r in v.buffered) {
      if (r.start <= v.position + const Duration(milliseconds: 500) && r.end > v.position) {
        return r.end - v.position;
      }
    }
    return Duration.zero;
  }

  /// Downloaded ahead of the position before the next part / reel starts
  /// loading ([readyForNext]).
  static const preloadAhead = Duration(seconds: 6);

  /// The current video is ready (initialised, not stalled) with
  /// [preloadAhead] downloaded past the position, or all of the rest: the
  /// next part / reel may start loading now. The same rule on every phone;
  /// low-RAM ones only keep fewer players alive ([maxAlive] 2).
  static bool readyForNext(VideoPlayerValue v) =>
      v.isInitialized && !v.isBuffering && !v.hasError && hasBufferedAhead(v, preloadAhead);

  /// The current video has [ahead] downloaded past the position (or all of
  /// the rest), so loading the next one will not starve it on weak 4G.
  static bool hasBufferedAhead(VideoPlayerValue v, Duration ahead) {
    final a = bufferedAhead(v);
    if (a >= ahead) return true;
    return v.duration > Duration.zero && v.position + a >= v.duration - const Duration(seconds: 1);
  }

  /// Adds `start=<seconds>` to a signed master playlist URL so the media
  /// Worker can mark the resume point (EXT-X-START) and the player buffers
  /// there instead of at 0:00. Unchanged for MP4, tiny offsets, or when
  /// the part is almost finished (that restarts from 0).
  @visibleForTesting
  static Uri withStartOffset(Uri uri, Duration startAt, {Duration length = Duration.zero}) {
    if (startAt < const Duration(seconds: 3) || !uri.path.endsWith('.m3u8')) return uri;
    if (length > Duration.zero && startAt >= length - const Duration(seconds: 3)) return uri;
    final q = Map<String, String>.of(uri.queryParameters)..['start'] = '${startAt.inSeconds}';
    return uri.replace(queryParameters: q);
  }

  static final _opts = VideoPlayerOptions(mixWithOthers: false);

  /// Shorts keep what they played (Android) so a loop restarts from memory.
  static final _shortOpts = VideoPlayerOptions(mixWithOthers: false, backBufferDurationMs: 60000);

  VideoPlayerController _createLocal(LocalMedia m) {
    final f = m.file;
    if (f != null) return VideoPlayerController.file(f, videoPlayerOptions: _opts);
    return VideoPlayerController.networkUrl(m.uri!, formatHint: VideoFormat.hls, videoPlayerOptions: _opts);
  }

  VideoPlayerController _create(Uri u, {bool short = false, bool inlineKey = true}) {
    final opts = short ? _shortOpts : _opts;
    if (u.scheme == 'asset') {
      return VideoPlayerController.asset(u.toString().substring(6), videoPlayerOptions: opts);
    }
    return VideoPlayerController.networkUrl(
      withInlineKey(u, android: _android && inlineKey),
      formatHint: u.path.endsWith('.m3u8') ? VideoFormat.hls : null,
      videoPlayerOptions: opts,
    );
  }

  /// Android streams ask the media Worker to put the AES key inline in the
  /// variant playlist (`ik=1`, a `data:` key URI ExoPlayer reads without a
  /// key.bin round trip). Only signed HLS playlists (`t=` token) get it;
  /// iOS never does (AVPlayer does not take `data:` keys), and offline or
  /// local playback ([_createLocal]) never comes through here.
  @visibleForTesting
  static Uri withInlineKey(Uri u, {required bool android}) {
    if (!android || !u.path.endsWith('.m3u8') || !u.queryParameters.containsKey('t')) return u;
    return u.replace(queryParameters: {...u.queryParameters, 'ik': '1'});
  }

  void _touch(String key) {
    _lru.remove(key);
    _lru.add(key);
  }

  /// Frees the least recently used slots above [maxAlive]. Pinned (on
  /// screen) keys are never taken; ready ones go before ones still loading.
  void _evict({required String except}) {
    while (_slots.length > _maxAlive) {
      bool free(String k) => k != except && !_pinned.contains(k);
      final victim = _lru.where((k) => free(k) && _slots[k]!.done).firstOrNull ?? _lru.where(free).firstOrNull;
      if (victim == null) break;
      release(victim);
    }
  }

  @visibleForTesting
  int get aliveCount => _slots.length;
}

class _Slot {
  _Slot(this.controller, {this.watermark = false, this.kind, this.expiresAt}) {
    // Awaited by whoever created the slot; this keeps an unwatched release
    // from surfacing as an uncaught error.
    _ready.future.ignore();
  }

  final VideoPlayerController controller;
  final bool watermark;

  /// Token-backed source (null for downloads / no token).
  final MediaKind? kind;
  final DateTime? expiresAt;

  /// Owned by the pool, so a release can fail waiters at once (a disposed
  /// controller's own initialize() never completes).
  final Completer<void> _ready = Completer<void>();
  Future<void> get ready => _ready.future;
  bool get done => _ready.isCompleted;

  bool seeked = false;
  bool failed = false;
  Object? error;
  bool looping = false;
  bool loopHeld = false;
  VoidCallback? loopListener;

  void holdLoop() {
    if (looping) loopHeld = true;
  }

  Timer? _watchdog;

  void start(Duration timeout, {Future<void> Function()? onReady}) {
    _watch(timeout, 1, Duration.zero);
    controller
        .initialize()
        .then(
          (_) async {
            _watchdog?.cancel();
            if (_ready.isCompleted) return;
            try {
              if (onReady != null) await onReady();
            } catch (_) {
              // Looping is a nicety; the video still plays.
            }
            if (!_ready.isCompleted) _ready.complete();
          },
          onError: (Object e, StackTrace st) {
            _watchdog?.cancel();
            error ??= e;
            if (!_ready.isCompleted) _ready.completeError(e, st);
          },
        )
        .catchError((Object _) {});
  }

  /// Fails a load not ready after [timeout]. A slow but moving download
  /// (buffered grew since the last check) gets one more period, so weak 4G
  /// does not throw away what it already fetched.
  void _watch(Duration timeout, int round, Duration lastBuffered) {
    _watchdog = Timer(timeout, () {
      if (_ready.isCompleted) return;
      final b = bufferedEnd(controller.value);
      if (round < 2 && b > lastBuffered) return _watch(timeout, round + 1, b);
      final e = VideoInitTimeout(timeout * round);
      error ??= e;
      _ready.completeError(e);
    });
  }

  static Duration bufferedEnd(VideoPlayerValue v) {
    var end = Duration.zero;
    for (final r in v.buffered) {
      if (r.end > end) end = r.end;
    }
    return end;
  }

  /// Released before it was ready: waiters fail fast with [VideoReleased].
  void abort() {
    _watchdog?.cancel();
    if (!_ready.isCompleted) _ready.completeError(const VideoReleased());
  }

  void stopLoop() {
    final l = loopListener;
    if (l != null) controller.removeListener(l);
    loopListener = null;
  }
}
