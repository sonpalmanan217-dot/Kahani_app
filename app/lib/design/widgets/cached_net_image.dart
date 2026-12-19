import 'dart:async';
import 'dart:convert';
import 'dart:io' hide BytesBuilder;
import 'dart:typed_data' show BytesBuilder;
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../../data/shared_http.dart';

/// A network image that is kept on disk (app cache folder), so a poster is
/// downloaded once instead of on every launch or after the memory cache
/// dropped it. Weak 4G makes this matter more than anything else on Home.
///
/// [fallbackUrl]: tried once when [url] is missing on the server (404/403/
/// 410), e.g. a `_w240.webp` poster variant that was not generated yet falls
/// back to the original upload.
///
/// [background]: a precache, queued behind images on screen.
///
/// Use through `KImage` / `KImage.provider`; wrap in [ResizeImage] for small
/// decodes as usual.
@immutable
class CachedNetImage extends ImageProvider<CachedNetImage> {
  const CachedNetImage(this.url, {ImageDiskCache? cache, this.fallbackUrl, this.background = false})
    : _cache = cache; // ignore: prefer_initializing_formals

  final String url;
  final String? fallbackUrl;

  /// Queue priority only: not part of the cache key (a precache and the
  /// widget that draws the same image share one entry).
  final bool background;
  final ImageDiskCache? _cache;

  @override
  Future<CachedNetImage> obtainKey(ImageConfiguration configuration) => SynchronousFuture<CachedNetImage>(this);

  @override
  ImageStreamCompleter loadImage(CachedNetImage key, ImageDecoderCallback decode) =>
      MultiFrameImageStreamCompleter(codec: _load(key, decode), scale: 1, debugLabel: url);

  Future<ui.Codec> _load(CachedNetImage key, ImageDecoderCallback decode) async {
    final cache = _cache ?? ImageDiskCache.instance;
    try {
      final bytes = await cache.bytesWithFallback(url, fallbackUrl, background: background);
      try {
        return await decode(await ui.ImmutableBuffer.fromUint8List(bytes));
      } catch (_) {
        // The bytes are not an image (a corrupt file on disk, or a bad body
        // that was saved): delete the saved copy and download once more.
        await cache.forget(url);
        if (fallbackUrl != null) await cache.forget(fallbackUrl!);
        final fresh = await cache.bytesWithFallback(url, fallbackUrl, background: background);
        try {
          return await decode(await ui.ImmutableBuffer.fromUint8List(fresh));
        } catch (_) {
          // Still bad: do not keep it on disk either.
          await cache.forget(url);
          if (fallbackUrl != null) await cache.forget(fallbackUrl!);
          rethrow;
        }
      }
    } catch (_) {
      // Failed: drop it from the memory cache so a later build tries again.
      // (Inside a ResizeImage the outer key stays: KImage evicts that one.)
      scheduleMicrotask(() => PaintingBinding.instance.imageCache.evict(key));
      rethrow;
    }
  }

  @override
  bool operator ==(Object other) => other is CachedNetImage && other.url == url && other.fallbackUrl == fallbackUrl;

  @override
  int get hashCode => Object.hash(url, fallbackUrl);

  @override
  String toString() => 'CachedNetImage("$url")';
}

/// An image download that got an HTTP error status.
class ImageHttpException extends HttpException {
  const ImageHttpException(this.statusCode, {super.uri}) : super('image HTTP $statusCode');

  final int statusCode;

  /// The file is not there (or not allowed): retrying will not help.
  bool get permanent => statusCode >= 400 && statusCode < 500 && statusCode != 408 && statusCode != 429;
}

/// No bytes arrived for [ImageDiskCache.stallTimeout]; the request was aborted.
class ImageStallException extends TimeoutException {
  ImageStallException(this.uri, Duration d) : super('image download stalled', d);
  final Uri uri;
}

/// True when [error] means the image will never load by retrying (a 4xx).
bool isPermanentImageError(Object? error) => error is ImageHttpException && error.permanent;

/// Image bytes on disk, one file per URL (sha1 name). Downloads of the same
/// URL that overlap share one request. The folder is trimmed to [maxBytes]
/// (oldest first) once per session, after the first new download.
///
/// Downloads (not disk reads) are limited to [maxConcurrent] at once:
/// images on screen first, then precaches ([bytes] `background`), each group
/// in request order. A download aborts when no bytes arrive for
/// [stallTimeout] (instead of a total timeout that a slow but moving 1 MB
/// poster would hit), and transient failures are retried after each of
/// [retryDelays] (the slot is freed while waiting). 4xx answers are not
/// retried.
///
/// Without a cache folder (tests, web) it simply downloads every time.
class ImageDiskCache {
  ImageDiskCache({
    http.Client? client,
    Future<Directory> Function()? dir,
    this.maxBytes = 80 * 1024 * 1024,
    this.maxConcurrent = 4,
    this.stallTimeout = const Duration(seconds: 8),
    this.retryDelays = const [Duration(seconds: 1), Duration(seconds: 3)],
  }) : _client = client ?? SharedHttp.client,
       _dirFn = dir ?? getApplicationCacheDirectory;

  static ImageDiskCache instance = ImageDiskCache();

  final http.Client _client;
  final Future<Directory> Function() _dirFn;
  final int maxBytes;
  final int maxConcurrent;
  final Duration stallTimeout;
  final List<Duration> retryDelays;

  final _inflight = <String, Future<Uint8List>>{};

  /// Disk writes still running, per file path ([forget] waits for them).
  final _saves = <String, Future<void>>{};
  Future<Directory?>? _dir;
  bool _pruneScheduled = false;

  // Download queue.
  int _active = 0;
  int _seq = 0;
  final _waiting = <_Waiter>[];

  /// Priority per in-flight URL: 0 on screen, 1 background.
  final _priority = <String, int>{};

  /// URLs that answered 404 this session (their fallback is used directly).
  final _missing = <String>{};

  /// Ticks when a download succeeds after downloads had failed for network
  /// reasons (at most every 5 s): images that gave up try again.
  final networkBack = ValueNotifier<int>(0);
  bool _hadNetworkFailure = false;
  DateTime? _lastBackSignal;

  Future<Directory?> _folder() => _dir ??= _open();

  Future<Directory?> _open() async {
    try {
      final d = Directory('${(await _dirFn()).path}/img_v1');
      await d.create(recursive: true);
      return d;
    } catch (_) {
      return null;
    }
  }

  /// File for [url] (it may not exist yet).
  @visibleForTesting
  Future<File?> fileFor(String url) async {
    final d = await _folder();
    return d == null ? null : File('${d.path}/${sha1.convert(utf8.encode(url))}');
  }

  /// Downloads running now (for tests).
  @visibleForTesting
  int get activeDownloads => _active;

  /// The image bytes: from disk when saved before, else downloaded (and saved).
  Future<Uint8List> bytes(String url, {bool background = false}) {
    final p = background ? 1 : 0;
    final running = _inflight[url];
    if (running != null) {
      if (p < (_priority[url] ?? 1)) _priority[url] = p;
      return running;
    }
    _priority[url] = p;
    final f = _get(url);
    _inflight[url] = f;
    return f.whenComplete(() {
      _inflight.remove(url);
      _priority.remove(url);
    });
  }

  /// [bytes] of [url]; when the server says it is not there (404/403/410)
  /// and [fallback] is given, the bytes of [fallback] instead. A missing
  /// [url] is remembered for the session, so later loads skip the 404.
  Future<Uint8List> bytesWithFallback(String url, String? fallback, {bool background = false}) async {
    if (fallback == null || fallback == url) return bytes(url, background: background);
    if (!_missing.contains(url)) {
      try {
        return await bytes(url, background: background);
      } on ImageHttpException catch (e) {
        if (!e.permanent) rethrow;
        _missing.add(url);
      }
    }
    return bytes(fallback, background: background);
  }

  /// Deletes the saved copy of [url] (after any write of it still running),
  /// e.g. bytes that do not decode. The next [bytes] downloads it again.
  /// Never throws.
  Future<void> forget(String url) async {
    try {
      final file = await fileFor(url);
      if (file == null) return;
      await _saves[file.path];
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }

  /// Moves a queued download of [url] ahead of the background ones (an image
  /// that was precached is now on screen). No-op when it is not queued.
  void promote(String url) {
    if (_priority.containsKey(url)) _priority[url] = 0;
  }

  /// Asks images that gave up to try again (e.g. the app came back online or
  /// to the foreground).
  void signalNetworkBack() => networkBack.value++;

  Future<Uint8List> _get(String url) async {
    final file = await fileFor(url);
    if (file != null) {
      try {
        if (await file.exists()) {
          final b = await file.readAsBytes();
          if (b.isNotEmpty) {
            // Recently used files survive trimming.
            unawaited(file.setLastModified(DateTime.now()).catchError((Object _) {}));
            return b;
          }
        }
      } catch (_) {}
    }
    final uri = Uri.parse(url);
    for (var attempt = 0; ; attempt++) {
      try {
        await _acquire(url);
        final Uint8List body;
        try {
          body = await _download(uri);
        } finally {
          _release();
        }
        _onSuccess();
        if (file != null) {
          final path = file.path;
          final save = _save(file, body);
          _saves[path] = save;
          unawaited(
            save.whenComplete(() {
              if (identical(_saves[path], save)) _saves.remove(path);
            }),
          );
        }
        return body;
      } catch (e) {
        if (e is ImageHttpException && e.permanent) rethrow;
        if (attempt >= retryDelays.length) {
          _hadNetworkFailure = true;
          rethrow;
        }
        await Future<void>.delayed(retryDelays[attempt]);
      }
    }
  }

  /// One GET, streamed; aborted when no headers or no bytes arrive for
  /// [stallTimeout].
  Future<Uint8List> _download(Uri uri) async {
    final abort = Completer<void>();
    void stop() {
      if (!abort.isCompleted) abort.complete();
    }

    try {
      final req = http.AbortableRequest('GET', uri, abortTrigger: abort.future);
      final res = await _client.send(req).timeout(stallTimeout);
      if (res.statusCode != 200) {
        // Small error body: read it so the connection can be reused.
        unawaited(res.stream.drain<void>().timeout(stallTimeout).catchError((Object _) => stop()));
        throw ImageHttpException(res.statusCode, uri: uri);
      }
      final out = BytesBuilder(copy: false);
      await for (final chunk in res.stream.timeout(stallTimeout)) {
        out.add(chunk);
      }
      if (out.isEmpty) throw ImageHttpException(204, uri: uri);
      return out.takeBytes();
    } on TimeoutException {
      stop();
      throw ImageStallException(uri, stallTimeout);
    } on ImageHttpException {
      rethrow;
    } catch (_) {
      stop();
      rethrow;
    }
  }

  void _onSuccess() {
    if (!_hadNetworkFailure) return;
    _hadNetworkFailure = false;
    final now = DateTime.now();
    final last = _lastBackSignal;
    if (last != null && now.difference(last) < const Duration(seconds: 5)) return;
    _lastBackSignal = now;
    signalNetworkBack();
  }

  Future<void> _acquire(String url) {
    if (_active < maxConcurrent) {
      _active++;
      return Future.value();
    }
    final w = _Waiter(url, _seq++);
    _waiting.add(w);
    return w.ready.future;
  }

  void _release() {
    _active--;
    if (_waiting.isEmpty || _active >= maxConcurrent) return;
    var best = _waiting.first;
    var bestP = _priority[best.url] ?? 1;
    for (final w in _waiting.skip(1)) {
      final p = _priority[w.url] ?? 1;
      if (p < bestP || (p == bestP && w.seq < best.seq)) {
        best = w;
        bestP = p;
      }
    }
    _waiting.remove(best);
    _active++;
    best.ready.complete();
  }

  Future<void> _save(File file, Uint8List bytes) async {
    try {
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsBytes(bytes);
      await tmp.rename(file.path);
    } catch (_) {
      return;
    }
    if (!_pruneScheduled) {
      _pruneScheduled = true;
      Timer(const Duration(seconds: 20), () => unawaited(prune()));
    }
  }

  /// Deletes the oldest files until the folder is under 3/4 of [maxBytes]
  /// (only when it is over [maxBytes]).
  Future<void> prune() async {
    final d = await _folder();
    if (d == null) return;
    try {
      final files = <(File, int, DateTime)>[];
      var total = 0;
      await for (final e in d.list()) {
        if (e is! File) continue;
        final st = await e.stat();
        files.add((e, st.size, st.modified));
        total += st.size;
      }
      if (total <= maxBytes) return;
      files.sort((a, b) => a.$3.compareTo(b.$3));
      for (final (f, size, _) in files) {
        if (total <= maxBytes * 3 ~/ 4) break;
        try {
          await f.delete();
          total -= size;
        } catch (_) {}
      }
    } catch (_) {}
  }
}

class _Waiter {
  _Waiter(this.url, this.seq);
  final String url;
  final int seq;
  final ready = Completer<void>();
}
