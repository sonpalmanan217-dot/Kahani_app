import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config.dart';
import '../models/models.dart';
import '../state/catalog.dart';
import '../state/rules.dart';
import 'offline_hls.dart';
import 'platform_extras.dart';
import 'video_token_service.dart';

/// `locked`: the server refused an offline token for this episode (not unlocked
/// for this viewer, or downloads are Premium-only on this backend).
enum DownloadResult { done, limitReached, notSupported, locked, failed }

/// A downloaded episode ready to play: an mp4 [file] (demo / legacy) or a
/// loopback HLS [uri] served by [OfflineHlsServer].
class LocalMedia {
  const LocalMedia.file(File this.file, {this.watermark = false}) : uri = null;
  const LocalMedia.hls(Uri this.uri, {this.watermark = false}) : file = null;
  final File? file;
  final Uri? uri;
  final bool watermark;
}

/// Saves episodes on the phone for offline watching.
///
/// * **Backend mode** (`video-token` configured): asks for a (24 h) offline
///   token, downloads the 480p rendition of the AES-128 encrypted HLS stream
///   (playlist + segments stay encrypted on disk), stores the segment key
///   sealed by [OfflineKeyVault], and plays it back through the loopback
///   [OfflineHlsServer]. Episodes that are not free are re-checked on every
///   open against the viewer's entitlement, with a 7-day offline grace.
/// * **Demo mode**: plain mp4 files (HLS cannot be saved without a token).
/// * Files live in `<app support dir>/downloads/` (excluded from iCloud and
///   Android backups); the index stores RELATIVE names only (absolute paths
///   change on iOS between installs/updates).
/// * Free viewers keep at most [AppConfig.freeDownloadLimit] episodes at once,
///   counting downloads still in progress. Premium is unlimited.
/// * Starting the same episode twice returns the running download.
/// * Media URLs are never logged.
class DownloadService extends ChangeNotifier {
  DownloadService(
    this._prefs, {
    required this.isPremium,
    this.freeOnly = false,
    http.Client? client,
    Future<Directory> Function()? baseDir,
    this.tokens,
    bool Function(String episodeId)? unlockedByAd,
    bool Function(Episode e)? exclusiveOf,
    DateTime Function()? clock,
    OfflineKeyVault? vault,
    OfflineHlsServer? server,
  }) : _client = client ?? http.Client(),
       _baseDir = baseDir ?? getApplicationSupportDirectory,
       _unlockedByAd = unlockedByAd, // ignore: prefer_initializing_formals
       _exclusiveOf = exclusiveOf, // ignore: prefer_initializing_formals
       _clock = clock ?? DateTime.now {
    _index = _readIndex();
    _vault = vault ?? OfflineKeyVault(_baseDir);
    _server = server ?? OfflineHlsServer(root: _downloadsDir, vault: _vault);
    if (freeOnly) {
      // Saved by an earlier build as ad / Premium: never playable here, so
      // free the space instead of keeping hidden files.
      final restricted = [
        for (final e in _index.entries)
          if (!_readable(e.value)) e.key,
      ];
      if (restricted.isNotEmpty) unawaited(_removeAll(restricted));
    }
  }

  static const _key = 'downloads_v3';

  final SharedPreferences _prefs;
  final bool Function() isPremium;

  /// The free release must ignore old grants and restricted offline files.
  final bool freeOnly;
  bool _allowed(Episode e) => !freeOnly || (_accessOf(e) == EpisodeAccess.free && !isScheduled(e, _clock().toUtc()));
  bool _readable(_Entry e) => !freeOnly || e.access == EpisodeAccess.free;

  final http.Client _client;
  final Future<Directory> Function() _baseDir;

  /// Signed playback tokens; null or disabled = demo mp4 downloads only.
  final VideoTokenService? tokens;
  bool Function(String episodeId)? _unlockedByAd;

  /// Exclusive (Premium-only) series: saved as `premium`, so it stops playing
  /// offline when Premium ends.
  final bool Function(Episode e)? _exclusiveOf;
  EpisodeAccess _accessOf(Episode e) => effectiveAccess(e, exclusive: _exclusiveOf?.call(e) ?? false);
  final DateTime Function() _clock;
  late final OfflineKeyVault _vault;
  late final OfflineHlsServer _server;

  /// episodeId -> entry
  late Map<String, _Entry> _index;
  final Map<String, double> _progress = {};
  final Map<String, Future<DownloadResult>> _running = {};
  Directory? _dir;

  bool get _secure => tokens?.enabled ?? false;

  /// Wired by main.dart once the AccessController exists.
  set unlockedByAdLookup(bool Function(String episodeId) f) => _unlockedByAd = f;

  Map<String, _Entry> _readIndex() {
    final raw = _prefs.getString(_key);
    if (raw == null) return {};
    try {
      final data = jsonDecode(raw);
      if (data is! Map<String, dynamic>) return {};
      final index = <String, _Entry>{};
      for (final item in data.entries) {
        final entry = item.value;
        if (entry is! Map<String, dynamic>) continue;
        try {
          final parsed = _Entry.fromJson(entry);
          // Never use a saved filename to read or remove a different episode.
          final stem = _safe(item.key);
          if (stem.isEmpty || parsed.file != (parsed.isHls ? stem : '$stem.mp4')) continue;
          index[item.key] = parsed;
        } on FormatException {
          // Unrecognized access cannot be used to play a saved file.
          continue;
        }
      }
      return index;
    } on FormatException {
      return {};
    }
  }

  Future<void> _writeIndex() => _prefs.setString(_key, jsonEncode(_index.map((k, v) => MapEntry(k, v.toJson()))));

  Future<Directory> _downloadsDir() async {
    final cached = _dir;
    if (cached != null && await cached.exists()) return cached;
    final d = _dir = Directory('${(await _baseDir()).path}/downloads');
    if (!await d.exists()) await d.create(recursive: true);
    // Re-downloadable video: keep it out of iCloud backup (App Store 2.23).
    // Android excludes files/downloads/ in res/xml/backup_rules.xml.
    await PlatformExtras.excludeFromBackup(d.path);
    return d;
  }

  /// The saved mp4 file (null if not downloaded or saved as HLS).
  Future<File?> localFile(String episodeId) async {
    final e = _index[episodeId];
    if (e == null || !_readable(e) || e.isHls) return null;
    final f = File('${(await _downloadsDir()).path}/${e.file}');
    if (await f.exists()) return identical(_index[episodeId], e) ? f : null;
    await _drop(episodeId);
    return null;
  }

  /// What to play for a downloaded episode, or null (not downloaded, files
  /// gone, or the offline entitlement grace ran out → stream online instead,
  /// where the server decides).
  Future<LocalMedia?> localMedia(String episodeId) async {
    if (kIsWeb) return null;
    final e = _index[episodeId];
    if (e == null || !_readable(e)) return null;
    if (!e.isHls) {
      final f = await localFile(episodeId);
      return f == null ? null : LocalMedia.file(f, watermark: e.watermark);
    }
    final dir = Directory('${(await _downloadsDir()).path}/${e.file}');
    if (!await File('${dir.path}/index.m3u8').exists()) {
      await _drop(episodeId);
      return null;
    }
    final now = _clock().toUtc();
    final premium = !freeOnly && isPremium();
    if (!identical(_index[episodeId], e)) return null;
    final ok = offlinePlayable(
      access: e.access,
      isPremium: premium,
      unlockedByAd: _unlockedByAd?.call(episodeId) ?? false,
      verifiedAt: e.verifiedAt,
      now: now,
      grace: const Duration(days: AppConfig.offlineGraceDays),
    );
    if (!ok) return null;
    if (premium && now.isAfter(e.verifiedAt)) {
      _index[episodeId] = e.copyWith(verifiedAt: now);
      unawaited(_writeIndex());
    }
    final current = _index[episodeId];
    final url = await _server.urlFor(e.file);
    if (current == null || !identical(current, _index[episodeId])) return null;
    return LocalMedia.hls(url, watermark: e.watermark);
  }

  Future<void> _drop(String episodeId) async {
    _index.remove(episodeId);
    await _writeIndex();
    notifyListeners();
  }

  bool isDownloaded(String episodeId) {
    final entry = _index[episodeId];
    return entry != null && _readable(entry);
  }

  bool isDownloading(String episodeId) => _running.containsKey(episodeId);

  /// 0..1 while downloading, null otherwise.
  double? progressOf(String episodeId) => _progress[episodeId];

  List<String> get downloadedIds => _index.keys.where(isDownloaded).toList();

  /// Total size on disk, for "86 MB".
  int get totalBytes => _index.values.fold(0, (a, e) => a + e.bytes);
  int bytesOf(String episodeId) => _index[episodeId]?.bytes ?? 0;

  /// Downloaded + in progress.
  int get usedSlots => downloadedIds.length + _running.keys.where((id) => !isDownloaded(id)).length;
  int get freeSlotsLeft => (AppConfig.freeDownloadLimit - usedSlots).clamp(0, AppConfig.freeDownloadLimit);
  bool get canDownloadMore => (!freeOnly && isPremium()) || freeSlotsLeft > 0;

  /// With the backend every episode can be saved (the server decides access);
  /// the demo can only save plain mp4 files.
  /// Never on web (design QA build): there is no app-private storage.
  bool canDownload(Episode e) => !kIsWeb && _allowed(e) && (_secure || (!e.isHls && e.videoUrl.startsWith('http')));

  Future<void>? _clearing;

  /// Close the old playback URLs and remove the index immediately. A write
  /// already in progress must drain before deleting its temporary files.
  Future<void> clearViewer() => _clearing ??= _eraseViewer().whenComplete(() => _clearing = null);

  Future<void> _eraseViewer() async {
    _index.clear();
    _progress.clear();
    unawaited(_prefs.remove(_key));
    final pending = _running.values.toList();
    notifyListeners();
    if (kIsWeb) return;
    try {
      await _server.close();
      await Future.wait(
        pending.map((job) async {
          try {
            await job;
          } catch (_) {}
        }),
      );
      final dir = Directory('${(await _baseDir()).path}/downloads');
      if (await dir.exists()) await dir.delete(recursive: true);
      _dir = null;
      await _vault.erase();
    } catch (e) {
      debugPrint('Offline cleanup failed: ${e.runtimeType}');
    }
  }

  Future<DownloadResult> download(Episode e) {
    if (_clearing != null) return Future.value(DownloadResult.failed);
    if (!_allowed(e)) return Future.value(DownloadResult.locked);
    if (isDownloaded(e.id)) return Future.value(DownloadResult.done);
    final running = _running[e.id];
    if (running != null) return running;
    if (!canDownload(e)) return Future.value(DownloadResult.notSupported);
    if (!canDownloadMore) return Future.value(DownloadResult.limitReached);
    final f = (_secure ? _downloadSecure(e) : _downloadMp4(e, Uri.parse(e.videoUrl))).whenComplete(() {
      _running.remove(e.id);
      _progress.remove(e.id);
      notifyListeners();
    });
    _running[e.id] = f;
    _progress[e.id] = 0;
    notifyListeners();
    return f;
  }

  void _report(String id, double p) {
    if (_clearing != null) return;
    _progress[id] = p.clamp(0.0, 1.0);
    notifyListeners();
  }

  Future<DownloadResult> _downloadMp4(Episode e, Uri uri, {bool watermark = false}) async {
    final dir = await _downloadsDir();
    final name = '${_safe(e.id)}.mp4';
    final file = File('${dir.path}/$name');
    final tmp = File('${file.path}.part');
    try {
      final res = await _client.send(http.Request('GET', uri));
      if (res.statusCode != 200) throw HttpException('HTTP ${res.statusCode}');
      final total = res.contentLength ?? 0;
      var received = 0;
      var lastNotify = DateTime.now();
      final sink = tmp.openWrite();
      try {
        await for (final chunk in res.stream) {
          if (_clearing != null) return DownloadResult.failed;
          sink.add(chunk);
          received += chunk.length;
          if (total > 0 && DateTime.now().difference(lastNotify).inMilliseconds > 150) {
            lastNotify = DateTime.now();
            _report(e.id, received / total);
          }
        }
      } finally {
        await sink.close();
      }
      await tmp.rename(file.path);
      if (_clearing != null) return DownloadResult.failed;
      _index[e.id] = _Entry(name, received, access: _accessOf(e), verifiedAt: _clock().toUtc(), watermark: watermark);
      await _writeIndex();
      return DownloadResult.done;
    } catch (err) {
      debugPrint('Download failed for ${e.id}: ${err is HttpException ? err.message : err.runtimeType}');
      if (await tmp.exists()) await tmp.delete();
      return DownloadResult.failed;
    }
  }

  Future<DownloadResult> _downloadSecure(Episode e) async {
    final PlaybackSource source;
    try {
      source = await tokens!.episode(e, offline: true);
    } catch (err) {
      debugPrint('Offline token refused for ${e.id}: ${err.runtimeType}');
      return err is VideoAccessDenied && err.status == 403 ? DownloadResult.locked : DownloadResult.failed;
    }
    if (_clearing != null) return DownloadResult.failed;
    if (!source.isHls) return _downloadMp4(e, source.uri, watermark: source.watermark);

    final root = await _downloadsDir();
    final dirName = _safe(e.id);
    final tmp = Directory('${root.path}/$dirName.part');
    try {
      if (await tmp.exists()) await tmp.delete(recursive: true);
      await tmp.create(recursive: true);

      var base = source.uri;
      var text = await _getText(base);
      if (Hls.isMaster(text)) {
        final v = Hls.pickOffline(Hls.variants(text, base));
        if (v == null) throw const FormatException('no renditions');
        base = _withToken(v.uri, source.uri);
        text = await _getText(base);
      }
      final pl = Hls.rewriteMedia(text, base);
      if (pl.segments.isEmpty) throw const FormatException('empty playlist');
      var bytes = 0;
      final keyUri = pl.keyUri;
      if (keyUri != null) {
        final key = await _getBytes(_withToken(keyUri, source.uri));
        await File('${tmp.path}/key.sealed').writeAsBytes(await _vault.seal(key, dirName), flush: true);
      }
      final initUri = pl.initUri;
      if (initUri != null) bytes += await _save(_withToken(initUri, source.uri), File('${tmp.path}/init.mp4'));
      for (var i = 0; i < pl.segments.length; i++) {
        if (_clearing != null) return DownloadResult.failed;
        final (remote, name) = pl.segments[i];
        bytes += await _save(_withToken(remote, source.uri), File('${tmp.path}/$name'));
        _report(e.id, (i + 1) / pl.segments.length);
      }
      await File('${tmp.path}/index.m3u8').writeAsString(pl.localText, flush: true);

      final dest = Directory('${root.path}/$dirName');
      if (await dest.exists()) await dest.delete(recursive: true);
      await tmp.rename(dest.path);
      if (_clearing != null) return DownloadResult.failed;
      _index[e.id] = _Entry(
        dirName,
        bytes,
        kind: _Kind.hls,
        access: _accessOf(e),
        verifiedAt: _clock().toUtc(),
        watermark: source.watermark,
      );
      await _writeIndex();
      return DownloadResult.done;
    } catch (err) {
      debugPrint('Download failed for ${e.id}: ${err is HttpException ? err.message : err.runtimeType}');
      if (await tmp.exists()) await tmp.delete(recursive: true);
      return DownloadResult.failed;
    }
  }

  /// Keeps the playback token on child URIs (the media Worker already adds
  /// `?t=` to every playlist line; this covers playlists that were not rewritten).
  static Uri _withToken(Uri u, Uri source) {
    final t = source.queryParameters['t'];
    if (t == null || u.queryParameters.containsKey('t') || u.host != source.host) return u;
    return u.replace(queryParameters: {...u.queryParameters, 't': t});
  }

  Future<String> _getText(Uri u) async => utf8.decode(await _getBytes(u));

  Future<List<int>> _getBytes(Uri u) async {
    final res = await _client.get(u).timeout(const Duration(seconds: 30));
    if (res.statusCode != 200) throw HttpException('HTTP ${res.statusCode}');
    return res.bodyBytes;
  }

  Future<int> _save(Uri u, File f) async {
    final res = await _client.send(http.Request('GET', u)).timeout(const Duration(seconds: 30));
    if (res.statusCode != 200) throw HttpException('HTTP ${res.statusCode}');
    final sink = f.openWrite();
    var n = 0;
    try {
      await for (final chunk in res.stream) {
        sink.add(chunk);
        n += chunk.length;
      }
    } finally {
      await sink.close();
    }
    return n;
  }

  Future<void> remove(String episodeId) async {
    final e = _index.remove(episodeId);
    if (e != null) {
      await _deleteFiles(e);
      await _writeIndex();
    }
    notifyListeners();
  }

  Future<void> _deleteFiles(_Entry e) async {
    final path = '${(await _downloadsDir()).path}/${e.file}';
    if (e.isHls) {
      final d = Directory(path);
      if (await d.exists()) await d.delete(recursive: true);
    } else {
      final f = File(path);
      if (await f.exists()) await f.delete();
    }
  }

  /// Removes downloads the catalog no longer offers (unpublished, no longer
  /// Free, or the series became exclusive): the Downloads tab cannot show
  /// them, so they must not hold download slots or space. Only after a
  /// successful network refresh that returned episodes; an offline start
  /// (cached copy), a failed refresh, an empty answer or the bundled sample
  /// feed keeps every download, and so does a part that is only scheduled by
  /// this device's clock (a clock set back must not delete it).
  /// Returns how many were removed.
  Future<int> pruneMissing(Catalog catalog) {
    if (catalog.offline || catalog.lastFetch == null || catalog.episodes.isEmpty || catalog.fromDemo) {
      return Future.value(0);
    }
    return _removeAll([
      for (final id in _index.keys)
        if (catalog.episodeById(id) == null && !catalog.isUpcoming(id)) id,
    ]);
  }

  /// Drops [ids] from the index (saved at once), then deletes their files.
  Future<int> _removeAll(List<String> ids) async {
    if (_clearing != null) return 0;
    final gone = <String, _Entry>{};
    for (final id in ids) {
      final e = _index.remove(id);
      if (e != null) gone[id] = e;
    }
    if (gone.isEmpty) return 0;
    await _writeIndex();
    notifyListeners();
    if (kIsWeb) return gone.length;
    for (final MapEntry(key: id, value: e) in gone.entries) {
      // Downloaded again meanwhile: the files belong to the new download.
      if (_index.containsKey(id) || _running.containsKey(id)) continue;
      try {
        await _deleteFiles(e);
      } catch (err) {
        debugPrint('Offline cleanup failed: ${err.runtimeType}');
      }
    }
    return gone.length;
  }

  @override
  void dispose() {
    unawaited(_server.close());
    super.dispose();
  }

  static String _safe(String id) => id.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
}

enum _Kind { mp4, hls }

class _Entry {
  _Entry(
    this.file,
    this.bytes, {
    this.kind = _Kind.mp4,
    this.access = EpisodeAccess.free,
    DateTime? verifiedAt,
    this.watermark = false,
  }) : verifiedAt = verifiedAt ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);

  /// mp4 file name, or the episode folder name for HLS.
  final String file;
  final int bytes;
  final _Kind kind;
  final EpisodeAccess access;

  /// Last time the viewer's right to this episode was confirmed.
  final DateTime verifiedAt;
  final bool watermark;

  bool get isHls => kind == _Kind.hls;

  _Entry copyWith({DateTime? verifiedAt}) =>
      _Entry(file, bytes, kind: kind, access: access, verifiedAt: verifiedAt ?? this.verifiedAt, watermark: watermark);

  factory _Entry.fromJson(Map<String, dynamic> j) {
    final bytes = j['bytes'] ?? 0;
    final verified = j['verified_at'] ?? 0;
    if (bytes is! int || bytes < 0 || verified is! int || verified < 0 || verified > 8640000000000000) {
      throw const FormatException('Invalid download metadata');
    }
    return _Entry(
      '${j['file']}',
      bytes,
      kind: switch (j['kind']) {
        'hls' => _Kind.hls,
        'mp4' || null => _Kind.mp4,
        _ => throw const FormatException('Unknown download format'),
      },
      access: EpisodeAccess.parse(j['access']),
      verifiedAt: DateTime.fromMillisecondsSinceEpoch(verified, isUtc: true),
      watermark: j['watermark'] == true,
    );
  }

  Map<String, dynamic> toJson() => {
    'file': file,
    'bytes': bytes,
    'kind': kind.name,
    'access': access.name,
    'verified_at': verifiedAt.millisecondsSinceEpoch,
    'watermark': watermark,
  };
}
