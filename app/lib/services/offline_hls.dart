import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import 'platform_extras.dart';

// ---------------------------------------------------------------------------
// Playlists
// ---------------------------------------------------------------------------

/// One variant of a master playlist.
class HlsVariant {
  const HlsVariant({required this.uri, required this.bandwidth, this.width, this.height});
  final Uri uri;
  final int bandwidth;
  final int? width;
  final int? height;
}

/// A media playlist rewritten for local playback: remote URIs (with their
/// `?t=` tokens) become local file names; the key becomes `key.bin`.
class OfflinePlaylist {
  const OfflinePlaylist({required this.localText, required this.segments, this.keyUri, this.initUri});

  /// Playlist text referring only to local names.
  final String localText;

  /// (remote uri, local file name) in order.
  final List<(Uri, String)> segments;
  final Uri? keyUri;

  /// fMP4 init segment (`#EXT-X-MAP`), saved as `init.mp4`.
  final Uri? initUri;
}

class Hls {
  Hls._();

  static bool isMaster(String text) => text.contains('#EXT-X-STREAM-INF');

  static List<HlsVariant> variants(String master, Uri base) {
    final lines = const LineSplitter().convert(master);
    final out = <HlsVariant>[];
    for (var i = 0; i < lines.length; i++) {
      final l = lines[i].trim();
      if (!l.startsWith('#EXT-X-STREAM-INF:')) continue;
      final attrs = l.substring('#EXT-X-STREAM-INF:'.length);
      final bw = int.tryParse(RegExp(r'(?:^|,)BANDWIDTH=(\d+)').firstMatch(attrs)?.group(1) ?? '') ?? 0;
      final res = RegExp(r'RESOLUTION=(\d+)x(\d+)').firstMatch(attrs);
      for (var j = i + 1; j < lines.length; j++) {
        final u = lines[j].trim();
        if (u.isEmpty || u.startsWith('#')) continue;
        out.add(
          HlsVariant(
            uri: base.resolve(u),
            bandwidth: bw,
            width: res == null ? null : int.parse(res.group(1)!),
            height: res == null ? null : int.parse(res.group(2)!),
          ),
        );
        i = j;
        break;
      }
    }
    return out;
  }

  /// The download rendition: the best one whose short side is ≤ [maxShortSide]
  /// (480p), else the lowest bandwidth.
  static HlsVariant? pickOffline(List<HlsVariant> variants, {int maxShortSide = 480}) {
    if (variants.isEmpty) return null;
    final sorted = List.of(variants)..sort((a, b) => a.bandwidth.compareTo(b.bandwidth));
    HlsVariant? best;
    for (final v in sorted) {
      final w = v.width, h = v.height;
      if (w != null && h != null && min(w, h) <= maxShortSide) best = v;
    }
    return best ?? sorted.first;
  }

  /// Rewrites a media playlist for offline playback.
  static OfflinePlaylist rewriteMedia(String text, Uri base) {
    final out = StringBuffer();
    final segments = <(Uri, String)>[];
    Uri? keyUri;
    Uri? initUri;
    final uriAttr = RegExp(r'URI="([^"]*)"');
    for (final raw in const LineSplitter().convert(text)) {
      final l = raw.trim();
      if (l.isEmpty) continue;
      if (l.startsWith('#EXT-X-KEY:')) {
        final m = uriAttr.firstMatch(l);
        if (m != null) {
          keyUri = base.resolve(m.group(1)!);
          out.writeln(l.replaceFirst(uriAttr, 'URI="key.bin"'));
        } else {
          out.writeln(l);
        }
      } else if (l.startsWith('#EXT-X-MAP:')) {
        final m = uriAttr.firstMatch(l);
        if (m != null) {
          initUri = base.resolve(m.group(1)!);
          out.writeln(l.replaceFirst(uriAttr, 'URI="init.mp4"'));
        } else {
          out.writeln(l);
        }
      } else if (l.startsWith('#')) {
        out.writeln(l);
      } else {
        final remote = base.resolve(l);
        final ext = remote.path.endsWith('.m4s') ? 'm4s' : 'ts';
        final name = 'seg_${(segments.length + 1).toString().padLeft(5, '0')}.$ext';
        segments.add((remote, name));
        out.writeln(name);
      }
    }
    return OfflinePlaylist(localText: out.toString(), segments: segments, keyUri: keyUri, initUri: initUri);
  }
}

// ---------------------------------------------------------------------------
// Key vault
// ---------------------------------------------------------------------------

/// Keeps downloaded HLS keys encrypted at rest.
///
/// A random 32-byte per-install secret lives in `<support>/secure/offline.key`
/// (app-private, excluded from Android backup / device transfer and iCloud).
/// Each episode key is XOR-ed with HMAC-SHA256(secret, `kahani-offline|<id>`),
/// so the `downloads/` folder alone never holds a usable key; copying the
/// files to another phone does not play.
class OfflineKeyVault {
  OfflineKeyVault(this._baseDir);

  final Future<Directory> Function() _baseDir;
  Uint8List? _secret;

  Future<void> erase() async {
    _secret = null;
    final file = File('${(await _baseDir()).path}/secure/offline.key');
    if (await file.exists()) await file.delete();
  }

  Future<Uint8List> _loadSecret() async {
    final cached = _secret;
    if (cached != null) return cached;
    final dir = Directory('${(await _baseDir()).path}/secure');
    if (!await dir.exists()) await dir.create(recursive: true);
    await PlatformExtras.excludeFromBackup(dir.path);
    final f = File('${dir.path}/offline.key');
    if (await f.exists()) {
      final b = await f.readAsBytes();
      if (b.length == 32) return _secret = b;
    }
    final rnd = Random.secure();
    final b = Uint8List.fromList(List.generate(32, (_) => rnd.nextInt(256)));
    await f.writeAsBytes(b, flush: true);
    return _secret = b;
  }

  Future<Uint8List> _pad(String context, int length) async {
    final secret = await _loadSecret();
    final out = BytesBuilder();
    var counter = 0;
    while (out.length < length) {
      out.add(Hmac(sha256, secret).convert(utf8.encode('kahani-offline|$context|${counter++}')).bytes);
    }
    return Uint8List.sublistView(out.toBytes(), 0, length);
  }

  Future<Uint8List> seal(List<int> plain, String context) async {
    final pad = await _pad(context, plain.length);
    return Uint8List.fromList([for (var i = 0; i < plain.length; i++) plain[i] ^ pad[i]]);
  }

  Future<Uint8List> open(List<int> sealed, String context) => seal(sealed, context);
}

// ---------------------------------------------------------------------------
// Local server
// ---------------------------------------------------------------------------

/// Serves downloaded HLS episodes to the video player from
/// `http://127.0.0.1:<random port>/<session token>/<episode dir>/index.m3u8`.
///
/// * Bound to the loopback interface only; a new random port and a new
///   128-bit path token every app session. Requests with another token get 403.
/// * Only `index.m3u8`, `key.bin`, `init.mp4` and `seg_NNNNN.ts|m4s` inside an
///   episode folder are served; anything else (`..`, other files) is 404.
/// * `key.bin` is decrypted in memory from `key.sealed` ([OfflineKeyVault]).
class OfflineHlsServer {
  OfflineHlsServer({required this.root, required this.vault, String? token}) : _token = token ?? _newToken();

  /// Folder holding one sub-folder per downloaded episode.
  final Future<Directory> Function() root;
  final OfflineKeyVault vault;

  /// Per-session secret path segment.
  String _token;
  String get token => _token;

  HttpServer? _server;
  Future<HttpServer>? _starting;

  static String _newToken() {
    final rnd = Random.secure();
    return List.generate(16, (_) => rnd.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
  }

  static final _dirName = RegExp(r'^[A-Za-z0-9_-]{1,128}$');
  static final _fileName = RegExp(r'^(index\.m3u8|key\.bin|init\.mp4|seg_\d{5}\.(ts|m4s))$');

  int? get port => _server?.port;
  bool get running => _server != null;

  Future<HttpServer> start() => _starting ??= () async {
    final s = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    s.listen(_handle, onError: (Object e) => debugPrint('Offline server error: ${e.runtimeType}'));
    return _server = s;
  }();

  /// Local playlist URL for an episode folder (starts the server if needed).
  Future<Uri> urlFor(String episodeDir) async {
    final s = await start();
    return Uri.parse('http://127.0.0.1:${s.port}/$token/$episodeDir/index.m3u8');
  }

  Future<void> close() async {
    // A URL request can be waiting for bind(). Drain it before removing
    // the previous viewer's files and use a fresh capability on restart.
    final starting = _starting;
    if (starting != null) {
      try {
        await starting;
      } catch (_) {
        // A failed bind has no server to close.
      }
    }
    final s = _server;
    _server = null;
    _starting = null;
    _token = _newToken();
    await s?.close(force: true);
  }

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    try {
      final parts = req.uri.pathSegments;
      if (req.method != 'GET' && req.method != 'HEAD') {
        return await _status(res, HttpStatus.methodNotAllowed);
      }
      if (parts.length != 3 || !_constantTimeEquals(parts[0], token)) {
        return await _status(res, HttpStatus.forbidden);
      }
      final dirName = parts[1];
      final file = parts[2];
      if (!_dirName.hasMatch(dirName) || !_fileName.hasMatch(file)) {
        return await _status(res, HttpStatus.notFound);
      }
      final dir = '${(await root()).path}/$dirName';
      res.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
      if (file == 'key.bin') {
        final sealed = File('$dir/key.sealed');
        if (!await sealed.exists()) return await _status(res, HttpStatus.notFound);
        final key = await vault.open(await sealed.readAsBytes(), dirName);
        res.headers.contentType = ContentType.binary;
        res.contentLength = key.length;
        if (req.method == 'GET') res.add(key);
        return await res.close();
      }
      final f = File('$dir/$file');
      if (!await f.exists()) return await _status(res, HttpStatus.notFound);
      res.headers.contentType = file.endsWith('.m3u8')
          ? ContentType('application', 'vnd.apple.mpegurl')
          : file.endsWith('.ts')
          ? ContentType('video', 'mp2t')
          : ContentType('video', 'mp4');
      final length = await f.length();
      res.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
      final range = _parseRange(req.headers.value(HttpHeaders.rangeHeader), length);
      if (range != null) {
        res.statusCode = HttpStatus.partialContent;
        res.headers.set(HttpHeaders.contentRangeHeader, 'bytes ${range.$1}-${range.$2}/$length');
        res.contentLength = range.$2 - range.$1 + 1;
        if (req.method == 'GET') await res.addStream(f.openRead(range.$1, range.$2 + 1));
      } else {
        res.contentLength = length;
        if (req.method == 'GET') await res.addStream(f.openRead());
      }
      await res.close();
    } catch (e) {
      debugPrint('Offline server request failed: ${e.runtimeType}');
      try {
        await _status(res, HttpStatus.internalServerError);
      } catch (_) {}
    }
  }

  static (int, int)? _parseRange(String? header, int length) {
    if (header == null || length == 0) return null;
    final m = RegExp(r'^bytes=(\d*)-(\d*)$').firstMatch(header.trim());
    if (m == null) return null;
    final a = m.group(1)!, b = m.group(2)!;
    if (a.isEmpty && b.isEmpty) return null;
    int start, end;
    if (a.isEmpty) {
      start = max(0, length - int.parse(b));
      end = length - 1;
    } else {
      start = int.parse(a);
      end = b.isEmpty ? length - 1 : min(int.parse(b), length - 1);
    }
    if (start > end || start >= length) return null;
    return (start, end);
  }

  static Future<void> _status(HttpResponse res, int code) async {
    res.statusCode = code;
    res.contentLength = 0;
    await res.close();
  }

  static bool _constantTimeEquals(String a, String b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }
}
