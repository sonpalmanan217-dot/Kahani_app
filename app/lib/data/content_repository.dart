import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show FlutterError, FlutterErrorDetails, compute, debugPrint, kReleaseMode;
import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config.dart';
import '../models/models.dart';
import '../services/supabase_headers.dart';
import 'shared_http.dart';

/// Where stories come from.
abstract class ContentRepository {
  Future<CatalogData> fetch();
}

/// Builds the catalog source chain from config:
///
/// 1. `MEDIA_BASE_URL/catalog/v1.json` (Cloudflare CDN, ETag / 304) when set,
/// 2. Supabase REST when keys are set,
/// 3. the bundled demo feed when nothing is configured.
///
/// The last good catalog on the phone ([CatalogCache], used by `Catalog`) is
/// the final fallback when every source fails.
///
/// Release builds never fall back to the demo feed (a misbuilt store app
/// would show sample clips) unless `--dart-define=ALLOW_DEMO_FEED=true`.
ContentRepository createRepository({SharedPreferences? prefs}) {
  final sources = <ContentRepository>[
    if (AppConfig.hasMediaCdn)
      CdnCatalogRepository(baseUrl: AppConfig.mediaBaseUrl, store: prefs == null ? null : CatalogEtagStore(prefs)),
    if (AppConfig.hasBackend) SupabaseContentRepository(),
  ];
  final demoOk = demoFeedAllowed(release: kReleaseMode, allowDemoFeed: AppConfig.allowDemoFeed);
  if (sources.isEmpty) {
    if (demoOk) return DemoContentRepository();
    FlutterError.reportError(
      FlutterErrorDetails(
        exception: StateError(
          'Release build has no SUPABASE_URL or MEDIA_BASE_URL (config/prod.json). '
          'The demo feed is off; pass --dart-define=ALLOW_DEMO_FEED=true to allow it.',
        ),
        library: 'catalog',
      ),
    );
    return const UnconfiguredContentRepository();
  }
  if (!AppConfig.hasBackend && demoOk) sources.add(DemoContentRepository());
  return sources.length == 1 ? sources.single : FallbackContentRepository(sources);
}

/// Debug/profile builds may use the bundled demo feed; release builds only
/// with ALLOW_DEMO_FEED.
bool demoFeedAllowed({required bool release, required bool allowDemoFeed}) => !release || allowDemoFeed;

/// Release build with no content source: every fetch fails, so the app shows
/// its cache or error state instead of sample clips.
class UnconfiguredContentRepository implements ContentRepository {
  const UnconfiguredContentRepository();

  @override
  Future<CatalogData> fetch() async => throw StateError('No content source configured');
}

/// Tries each source in order; the first one that answers wins.
/// Throws the last error when all fail (the caller then shows its cache).
class FallbackContentRepository implements ContentRepository {
  FallbackContentRepository(this.sources) : assert(sources.isNotEmpty);

  final List<ContentRepository> sources;

  @override
  Future<CatalogData> fetch() async {
    Object? lastError;
    CatalogData? empty;
    StackTrace? lastStack;
    for (final source in sources) {
      try {
        final data = await source.fetch();
        if (!data.isEmpty) return data;
        empty = data;
      } catch (e, st) {
        lastError = e;
        lastStack = st;
        debugPrint('Catalog source ${source.runtimeType} failed: ${e.runtimeType}');
      }
    }
    // Two successful empty responses mean "no stories", not an outage.
    // Keep the error path for a failed source so a stale cache can still help.
    if (lastError == null && empty != null) return empty;
    Error.throwWithStackTrace(lastError ?? StateError('no catalog source'), lastStack ?? StackTrace.current);
  }
}

/// Big text blobs (the catalog JSON) as files in the app support folder, NOT in
/// SharedPreferences: prefs are loaded and parsed in one go at startup and the
/// catalog grows with the library. Every error is swallowed (no folder in
/// tests / web): the blob is then simply missing.
class BlobStore {
  BlobStore({Future<Directory> Function()? dir}) : _dir = dir ?? getApplicationSupportDirectory;
  final Future<Directory> Function() _dir;

  Future<File> _file(String name) async => File('${(await _dir()).path}/$name');

  Future<String?> read(String name) async {
    try {
      final f = await _file(name);
      return await f.exists() ? await f.readAsString() : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> write(String name, String text) async {
    try {
      final f = await _file(name);
      await f.parent.create(recursive: true);
      final tmp = File('${f.path}.tmp');
      await tmp.writeAsString(text, flush: true);
      await tmp.rename(f.path);
    } catch (e) {
      debugPrint('BlobStore write failed: ${e.runtimeType}');
    }
  }

  Future<void> delete(String name) async {
    try {
      final f = await _file(name);
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }
}

/// Decodes a catalog JSON string; large ones off the UI thread.
Future<Map<String, dynamic>> decodeCatalogJson(String body) async =>
    body.length > _backgroundMin ? compute(_decodeTop, body) : _decodeTop(body);

/// Bodies bigger than this are handled in a background isolate (a few
/// hundred episodes); smaller ones are quicker than starting one.
const _backgroundMin = 48 * 1024;

/// JSON body → models in one step: decode, image paths ([resolveMediaPaths])
/// and parsing all run in one background isolate for big catalogs, so a
/// low-end phone keeps scrolling while a refresh lands. The parsed result
/// comes back without a copy.
Future<CatalogData> parseCatalogBody(String body, {String mediaBaseUrl = ''}) async =>
    body.length > _backgroundMin ? compute(_parseJob, (body, mediaBaseUrl)) : _parseJob((body, mediaBaseUrl));

CatalogData _parseJob((String, String) job) => CatalogData.fromJson(resolveMediaPaths(_decodeTop(job.$1), job.$2));

/// Models → JSON body; big catalogs in a background isolate.
Future<String> encodeCatalog(CatalogData c) async => c.episodes.length > 300 ? compute(_encodeJob, c) : _encodeJob(c);

String _encodeJob(CatalogData c) => jsonEncode(c.toJson());

Map<String, dynamic> _decodeTop(String body) {
  final j = jsonDecode(body);
  if (j is! Map<String, dynamic>) throw const FormatException('catalog is not an object');
  return j;
}

/// Remembers the CDN catalog's ETag (prefs) and body (one file) so a refresh
/// that answers `304 Not Modified` costs a few bytes.
class CatalogEtagStore {
  CatalogEtagStore(this._prefs, {BlobStore? blobs}) : _blobs = blobs ?? BlobStore();
  final SharedPreferences _prefs;
  final BlobStore _blobs;
  static const _kEtag = 'catalog_cdn_etag_v1';
  static const _kLegacyBody = 'catalog_cdn_body_v1'; // pre-1.0.1: body in prefs
  static const _file = 'catalog_cdn_v1.json';

  Future<(String etag, String body)?> read() async {
    final etag = _prefs.getString(_kEtag);
    if (etag == null || etag.isEmpty) return null;
    final body = await _blobs.read(_file);
    if (body == null || body.isEmpty) return null;
    return (etag, body);
  }

  Future<void> write(String etag, String body) async {
    await _blobs.write(_file, body);
    await _prefs.setString(_kEtag, etag);
    if (_prefs.containsKey(_kLegacyBody)) await _prefs.remove(_kLegacyBody);
  }

  Future<void> clear() async {
    await _prefs.remove(_kEtag);
    await _prefs.remove(_kLegacyBody);
    await _blobs.delete(_file);
  }
}

/// The public catalog snapshot published by the `publish-catalog` function to
/// R2 and served (cached 60 s) by the media Worker: `GET /catalog/v1.json`.
///
/// Shape: `{version, generated_at, genres, series, episodes, shorts}`; it never
/// contains playable media URLs (playback asks `video-token`).
class CdnCatalogRepository implements ContentRepository {
  CdnCatalogRepository({required String baseUrl, http.Client? client, this.store})
    : _base = baseUrl.endsWith('/') ? baseUrl.substring(0, baseUrl.length - 1) : baseUrl,
      // The image cache's pool: posters come from the same host.
      _client = client ?? SharedHttp.client;

  final String _base;
  final http.Client _client;
  final CatalogEtagStore? store;

  /// In-memory copy for 304s when there is no [store].
  (String, String)? _memory;

  /// Parsed data for an ETag: a 304 returns the same object without decoding
  /// the JSON again (so callers can skip work with `identical`).
  (String, CatalogData)? _parsed;

  Uri get uri => Uri.parse('$_base/catalog/v1.json');

  @override
  Future<CatalogData> fetch() async {
    final saved = await store?.read() ?? _memory;
    final res = await _client
        .get(uri, headers: {'Accept': 'application/json', if (saved != null) 'If-None-Match': saved.$1})
        .timeout(const Duration(seconds: 12));
    if (res.statusCode == 304 && saved != null) {
      final p = _parsed;
      if (p != null && p.$1 == saved.$1) return p.$2;
      final data = await _parse(saved.$2);
      _parsed = (saved.$1, data);
      return data;
    }
    if (res.statusCode != 200) throw Exception('CDN catalog: HTTP ${res.statusCode}');
    final body = utf8.decode(res.bodyBytes);
    final data = await _parse(body); // throws on a broken file: never store it
    final etag = res.headers['etag'];
    if (etag != null && etag.isNotEmpty) {
      _memory = (etag, body);
      _parsed = (etag, data);
      await store?.write(etag, body);
    }
    return data;
  }

  Future<CatalogData> _parse(String body) => parseCatalogBody(body, mediaBaseUrl: _base);
}

/// Image fields in the catalog may be R2 paths (`p/series/x/ab12.webp`) served
/// publicly by the media Worker; turns them into full URLs. Full URLs and
/// `asset:` images are left alone. Video fields are never touched (playback
/// always asks `video-token`).
Map<String, dynamic> resolveMediaPaths(Map<String, dynamic> catalog, String mediaBaseUrl) {
  if (mediaBaseUrl.isEmpty) return catalog;
  final base = mediaBaseUrl.endsWith('/') ? mediaBaseUrl.substring(0, mediaBaseUrl.length - 1) : mediaBaseUrl;
  const keys = ['poster_url', 'poster', 'art'];
  Object? fix(Object? v) {
    if (v is! String || v.isEmpty) return v;
    final path = v.startsWith('/') ? v.substring(1) : v;
    return path.startsWith('p/') ? '$base/$path' : v;
  }

  List<dynamic> rows(Object? list) => list is List
      ? [
          for (final r in list)
            if (r is Map) {for (final e in r.entries) '${e.key}': keys.contains(e.key) ? fix(e.value) : e.value} else r,
        ]
      : const [];
  return {
    ...catalog,
    for (final table in const ['genres', 'series', 'episodes', 'shorts']) table: rows(catalog[table]),
  };
}

/// Bundled sample stories (assets/demo_feed.json) so the app runs with no backend.
///
/// The demo file stores dates relative to `demo_anchor`; they are shifted so
/// the newest episode is always "today" and one is always scheduled (hidden).
class DemoContentRepository implements ContentRepository {
  DemoContentRepository({this.assetPath = 'assets/demo_feed.json', DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final String assetPath;
  final DateTime Function() _clock;

  @override
  Future<CatalogData> fetch() async {
    final raw = await rootBundle.loadString(assetPath);
    return parseDemoFeed(raw, _clock().toUtc());
  }

  static CatalogData parseDemoFeed(String raw, DateTime nowUtc) {
    final j = jsonDecode(raw) as Map<String, dynamic>;
    final data = CatalogData.fromJson(j);
    final anchor = DateTime.tryParse('${j['demo_anchor']}')?.toUtc();
    final shift = anchor == null ? Duration.zero : nowUtc.difference(anchor);
    return CatalogData(
      genres: data.genres,
      series: data.series,
      episodes: anchor == null
          ? data.episodes
          : data.episodes.map((e) => e.copyWith(publishAt: e.publishAt.add(shift))).toList(),
      shorts: data.shorts,
      fromDemo: true,
    );
  }
}

/// Reads the `genres`, `series`, `episodes` and `shorts` tables through
/// Supabase's REST API with the public publishable key (read-only thanks to
/// RLS). No user token: the key goes in `apikey` only, never as a Bearer.
class SupabaseContentRepository implements ContentRepository {
  SupabaseContentRepository({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  Map<String, String> get _headers => {...supabaseHeaders(), 'Accept': 'application/json'};

  Uri _uri(String table, Map<String, String> query) =>
      Uri.parse('${AppConfig.supabaseUrl}/rest/v1/$table').replace(queryParameters: query);

  Future<List<dynamic>> _get(String table, Map<String, String> query) async {
    final res = await _client.get(_uri(table, query), headers: _headers).timeout(const Duration(seconds: 15));
    if (res.statusCode != 200) throw Exception('GET $table failed: HTTP ${res.statusCode}');
    final bytes = res.bodyBytes;
    return bytes.length > _backgroundMin ? compute(_decodeRows, bytes) : _decodeRows(bytes);
  }

  static List<dynamic> _decodeRows(List<int> bytes) => jsonDecode(utf8.decode(bytes)) as List<dynamic>;

  static CatalogData _parseTables((Map<String, dynamic>, String) job) =>
      CatalogData.fromJson(resolveMediaPaths(job.$1, job.$2));

  /// Supabase answers at most 1000 rows per request (max_rows) without saying
  /// so: page until a short page comes back.
  static const pageSize = 1000;

  Future<List<dynamic>> _getAll(String table, Map<String, String> query) async {
    final out = <dynamic>[];
    for (var offset = 0; offset < 50 * pageSize; offset += pageSize) {
      final page = await _get(table, {...query, 'limit': '$pageSize', 'offset': '$offset'});
      out.addAll(page);
      if (page.length < pageSize) break;
    }
    return out;
  }

  @override
  Future<CatalogData> fetch() async {
    final until = DateTime.now().toUtc().toIso8601String();
    final results = await Future.wait([
      _get('genres', {'select': '*', 'order': 'sort_order.asc'}),
      _getAll('series', {'select': '*', 'order': 'sort_order.asc,id.asc'}),
      _getAll('episodes', {
        'select': '*',
        'status': 'eq.published',
        'publish_at': 'lte.$until',
        'order': 'publish_at.desc,id.asc',
      }),
      _get('shorts', {'select': '*', 'status': 'eq.published', 'order': 'publish_at.desc', 'limit': '300'}),
    ]);
    final tables = {'genres': results[0], 'series': results[1], 'episodes': results[2], 'shorts': results[3]};
    // Big catalogs: path rewrite + parsing in a background isolate.
    return results[2].length > 300
        ? compute(_parseTables, (tables, AppConfig.mediaBaseUrl))
        : _parseTables((tables, AppConfig.mediaBaseUrl));
  }
}

/// Keeps the last good catalog on the phone (one file, not prefs) so the app
/// opens offline.
class CatalogCache {
  CatalogCache({SharedPreferences? prefs, BlobStore? blobs})
    : _prefs = prefs, // ignore: prefer_initializing_formals
      _blobs = blobs ?? BlobStore();
  final SharedPreferences? _prefs;
  final BlobStore _blobs;
  static const _file = 'catalog_cache_v3.json';
  static const _legacyKey = 'catalog_cache_v3'; // pre-1.0.1: kept in prefs

  /// [skip] is asked after the file is read and before it is parsed: true
  /// (fresh data already arrived) saves parsing a copy nobody will show.
  Future<CatalogData?> read({bool Function()? skip}) async {
    var raw = await _blobs.read(_file);
    raw ??= _prefs?.getString(_legacyKey);
    if (raw == null || (skip?.call() ?? false)) return null;
    try {
      return await parseCatalogBody(raw);
    } catch (_) {
      return null;
    }
  }

  Future<void> write(CatalogData c) async {
    await _blobs.write(_file, await encodeCatalog(c));
    if (_prefs?.containsKey(_legacyKey) ?? false) await _prefs!.remove(_legacyKey);
  }
}
