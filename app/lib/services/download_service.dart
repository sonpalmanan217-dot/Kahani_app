import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../config.dart';
import '../models/models.dart';
import 'local_store.dart';

enum DownloadResult { done, limitReached, failed }

/// Saves story videos on the phone for offline watching (mp4 only; HLS
/// streams can't be saved as one file).
/// Free viewers can keep [AppConfig.freeDownloadLimit] at a time; Premium is unlimited.
class DownloadService extends ChangeNotifier {
  DownloadService(this._store, {required this.isPremium, http.Client? client}) : _client = client ?? http.Client();

  final LocalStore _store;
  final bool Function() isPremium;
  final http.Client _client;

  /// episodeId -> 0..1 while downloading.
  final Map<String, double> progress = {};

  Map<String, String> get _index => _store.downloads;

  bool isDownloaded(String id) {
    final path = _index[id];
    return path != null && File(path).existsSync();
  }

  String? localPath(String id) => isDownloaded(id) ? _index[id] : null;

  List<String> get downloadedIds => _index.keys.where(isDownloaded).toList();

  int get freeSlotsLeft => (AppConfig.freeDownloadLimit - downloadedIds.length).clamp(0, 999);

  bool get canDownloadMore => isPremium() || freeSlotsLeft > 0;

  Future<DownloadResult> download(Episode e) async {
    if (isDownloaded(e.id)) return DownloadResult.done;
    if (!canDownloadMore) return DownloadResult.limitReached;
    if (e.videoUrl.contains('.m3u8')) return DownloadResult.failed;

    final dir = Directory('${(await getApplicationDocumentsDirectory()).path}/downloads');
    await dir.create(recursive: true);
    final file = File('${dir.path}/${e.id}.mp4');
    final tmp = File('${file.path}.part');

    progress[e.id] = 0;
    notifyListeners();
    try {
      final res = await _client.send(http.Request('GET', Uri.parse(e.videoUrl)));
      if (res.statusCode != 200) throw HttpException('HTTP ${res.statusCode}');
      final total = res.contentLength ?? 0;
      var received = 0;
      final sink = tmp.openWrite();
      await for (final chunk in res.stream) {
        sink.add(chunk);
        received += chunk.length;
        if (total > 0) {
          progress[e.id] = received / total;
          notifyListeners();
        }
      }
      await sink.close();
      await tmp.rename(file.path);
      await _store.setDownloads({..._index, e.id: file.path});
      return DownloadResult.done;
    } catch (err) {
      debugPrint('Download failed for ${e.id}: $err');
      if (await tmp.exists()) await tmp.delete();
      return DownloadResult.failed;
    } finally {
      progress.remove(e.id);
      notifyListeners();
    }
  }

  Future<void> remove(String id) async {
    final path = _index[id];
    if (path != null) {
      final f = File(path);
      if (await f.exists()) await f.delete();
    }
    await _store.setDownloads(Map.of(_index)..remove(id));
    notifyListeners();
  }
}
