import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

/// One HTTP connection pool for the media host, shared by the catalog fetch
/// and the image disk cache. Posters and `catalog/v1.json` come from the same
/// Worker, so a warm TLS connection opened by one is reused by the other
/// (each new connection costs 0.6-0.9 s on Indian 4G to the current edge).
///
/// Idle connections stay open for 120 s (Dart's default is 15 s, which drops
/// the pool between two scrolls). Never close [client]: it lives for the app.
class SharedHttp {
  SharedHttp._();

  /// The underlying `dart:io` client (null on web).
  static final HttpClient? io = kIsWeb
      ? null
      : (HttpClient()
          ..idleTimeout = const Duration(seconds: 120)
          ..connectionTimeout = const Duration(seconds: 10));

  /// The shared `package:http` client (a browser client on web).
  static final http.Client client = kIsWeb ? http.Client() : IOClient(io!);
}
