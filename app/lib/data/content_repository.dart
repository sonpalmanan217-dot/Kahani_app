import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;

import '../config.dart';
import '../models/models.dart';
import '../state/rules.dart';

/// Where stories come from.
abstract class ContentRepository {
  Future<Catalog> fetchCatalog();
}

/// Picks Supabase when keys are set, otherwise the bundled demo feed.
ContentRepository createRepository() => AppConfig.hasBackend ? SupabaseContentRepository() : DemoContentRepository();

/// Bundled sample stories (assets/demo_feed.json) so the app runs with no backend.
///
/// The demo file stores dates relative to `demo_anchor`; they are shifted so
/// the newest story is always "today" and one is always in the early window.
class DemoContentRepository implements ContentRepository {
  DemoContentRepository({this.assetPath = 'assets/demo_feed.json', DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final String assetPath;
  final DateTime Function() _clock;

  @override
  Future<Catalog> fetchCatalog() async {
    final raw = await rootBundle.loadString(assetPath);
    return parseDemoFeed(raw, _clock().toUtc());
  }

  static Catalog parseDemoFeed(String raw, DateTime nowUtc) {
    final j = jsonDecode(raw) as Map<String, dynamic>;
    final catalog = Catalog.fromJson(j);
    final anchor = DateTime.parse(j['demo_anchor'] as String).toUtc();
    final shift = nowUtc.difference(anchor);
    return Catalog(
      series: catalog.series,
      episodes: catalog.episodes.map((e) => e.copyWith(publishAt: e.publishAt.add(shift))).toList(),
    );
  }
}

/// Reads the `series` and `episodes` tables through Supabase's REST API
/// using the public anon key (read-only thanks to row level security).
class SupabaseContentRepository implements ContentRepository {
  SupabaseContentRepository({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  Map<String, String> get _headers => {
    'apikey': AppConfig.supabaseAnonKey,
    'Authorization': 'Bearer ${AppConfig.supabaseAnonKey}',
    'Accept': 'application/json',
  };

  Uri _uri(String table, Map<String, String> query) =>
      Uri.parse('${AppConfig.supabaseUrl}/rest/v1/$table').replace(queryParameters: query);

  @override
  Future<Catalog> fetchCatalog() async {
    final until = DateTime.now().toUtc().add(earlyAccessWindow).toIso8601String();
    final seriesRes = await _client.get(_uri('series', {'select': '*', 'order': 'sort_order.asc'}), headers: _headers);
    final epRes = await _client.get(
      _uri('episodes', {
        'select': '*',
        'status': 'eq.published',
        'publish_at': 'lte.$until',
        'order': 'publish_at.desc',
        'limit': '1000',
      }),
      headers: _headers,
    );
    if (seriesRes.statusCode != 200 || epRes.statusCode != 200) {
      throw Exception('Content fetch failed: ${seriesRes.statusCode}/${epRes.statusCode}');
    }
    return Catalog.fromJson({
      'series': jsonDecode(utf8.decode(seriesRes.bodyBytes)),
      'episodes': jsonDecode(utf8.decode(epRes.bodyBytes)),
    });
  }
}
