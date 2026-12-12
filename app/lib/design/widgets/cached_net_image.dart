import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

/// A network image that is kept on disk (app cache folder), so a poster is
/// downloaded once instead of on every launch or after the memory cache
/// dropped it. Weak 4G makes this matter more than anything else on Home.
///
/// Use through `KImage` / `KImage.provider`; wrap in [ResizeImage] for small
/// decodes as usual.
@immutable
class CachedNetImage extends ImageProvider<CachedNetImage> {
  const CachedNetImage(this.url, {ImageDiskCache? cache}) : _cache = cache; // ignore: prefer_initializing_formals

  final String url;
  final ImageDiskCache? _cache;

  @override
  Future<CachedNetImage> obtainKey(ImageConfiguration configuration) => SynchronousFuture<CachedNetImage>(this);

  @override
  ImageStreamCompleter loadImage(CachedNetImage key, ImageDecoderCallback decode) =>
      MultiFrameImageStreamCompleter(codec: _load(key, decode), scale: 1, debugLabel: url);

  Future<ui.Codec> _load(CachedNetImage key, ImageDecoderCallback decode) async {
    try {
      final bytes = await (_cache ?? ImageDiskCache.instance).bytes(url);
      return await decode(await ui.ImmutableBuffer.fromUint8List(bytes));
    } catch (_) {
      // Failed: drop it from the memory cache so a later build tries again.
      scheduleMicrotask(() => PaintingBinding.instance.imageCache.evict(key));
      rethrow;
    }
  }

  @override
  bool operator ==(Object other) => other is CachedNetImage && other.url == url;

  @override
  int get hashCode => url.hashCode;

  @override
  String toString() => 'CachedNetImage("$url")';
}

/// Image bytes on disk, one file per URL (sha1 name). Downloads of the same
/// URL that overlap share one request. The folder is trimmed to [maxBytes]
/// (oldest first) once per session, after the first new download.
///
/// Without a cache folder (tests, web) it simply downloads every time.
class ImageDiskCache {
  ImageDiskCache({http.Client? client, Future<Directory> Function()? dir, this.maxBytes = 80 * 1024 * 1024})
    : _client = client ?? http.Client(),
      _dirFn = dir ?? getApplicationCacheDirectory;

  static ImageDiskCache instance = ImageDiskCache();

  final http.Client _client;
  final Future<Directory> Function() _dirFn;
  final int maxBytes;

  final _inflight = <String, Future<Uint8List>>{};
  Future<Directory?>? _dir;
  bool _pruneScheduled = false;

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

  /// The image bytes: from disk when saved before, else downloaded (and saved).
  Future<Uint8List> bytes(String url) {
    final running = _inflight[url];
    if (running != null) return running;
    final f = _get(url);
    _inflight[url] = f;
    return f.whenComplete(() => _inflight.remove(url));
  }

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
    final res = await _client.get(uri).timeout(const Duration(seconds: 20));
    if (res.statusCode != 200 || res.bodyBytes.isEmpty) {
      throw HttpException('image HTTP ${res.statusCode}', uri: uri);
    }
    if (file != null) unawaited(_save(file, res.bodyBytes));
    return res.bodyBytes;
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
