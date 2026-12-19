import 'dart:async';

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kahani/design/widgets/cached_net_image.dart';
import 'package:kahani/services/net_warmup.dart';

/// Wraps every test file (flutter_test picks this file up on its own).
///
/// * No real network: the test binding is set up for every file, so each
///   `HttpClient` (including the app-wide `SharedHttp` pool, created lazily
///   and kept for the whole file) is the binding's offline mock that answers
///   400. A file that needs a real loopback server lifts it for that test only
///   (phase2 "offline HLS").
/// * No state carried between tests through app-wide singletons: a download
///   queued by an earlier test waits on timers of that test's fake clock,
///   which never run again, and would hold one of the 4 download slots (and
///   its URL) forever. So every test gets a fresh [ImageDiskCache.instance],
///   a reset [NetWarmup], and an image cache without the earlier test's
///   pending loads.
/// * A stuck widget test fails after [_widgetTestTimeout] with its name,
///   instead of holding the whole run for the binding's default 10 minutes.
///   (The slowest widget test takes about 20 s on a laptop.)
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  if (binding is AutomatedTestWidgetsFlutterBinding) {
    binding.defaultTestTimeout = const Timeout(_widgetTestTimeout);
  }
  setUp(() {
    NetWarmup.debugReset();
    ImageDiskCache.instance = ImageDiskCache();
    PaintingBinding.instance.imageCache.clear();
  });
  tearDown(() {
    NetWarmup.debugReset();
    PaintingBinding.instance.imageCache.clear();
  });
  await testMain();
}

const _widgetTestTimeout = Duration(minutes: 3);
