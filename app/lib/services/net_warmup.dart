import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../config.dart';

/// Keeps a warm TLS socket to the media host so the first `master.m3u8` of a
/// play skips the TCP + TLS handshake (about 0.6 to 0.9 s on Jio 4G).
///
/// Android only. The native side (`MainActivity.kt`, channel `kahani/net`,
/// method `warm`) GETs `<MEDIA_BASE_URL>/healthz` with HttpURLConnection and
/// drains it, which leaves the socket in the same process-wide pool that
/// ExoPlayer's `DefaultHttpDataSource` uses.
///
/// Socket freshness: Android's HttpURLConnection pool keeps an idle socket for
/// about 5 minutes, but a mobile carrier's NAT (Jio) may drop an idle mapping
/// much sooner and silently. A pooled socket that is dead makes the next
/// request hang until its read timeout. So warm-ups run often enough to keep
/// the socket recently used: [warm] at most once per [interval] (45 s), and
/// [warmNow] on a card's tap-down, which skips the throttle when the last
/// warm-up is older than [tapMinGap] (20 s). The native GET has short
/// timeouts (3 s), and a failed one disconnects, so a dead socket is dropped
/// from the pool by the warm-up rather than by the player's first request.
///
/// Call sites:
/// * at launch and on resume (`main.dart` calls [warm]; [watchLifecycle] is
///   the same for apps without such a hook, do not use both),
/// * [warmNow] ([warmTapDown]) on the tap-down of a card (Home, Series) and
///   of a play CTA (Series and wheel Play, Stories Continue, the player's
///   Next pill, the end card's Play now),
/// * [warm] on a timer while a player screen or Stories is visible
///   ([NetWarmupTicker]).
///
/// No-op on iOS, web, in tests (no native handler), and when
/// `MEDIA_BASE_URL` is not set. Never throws.
class NetWarmup {
  NetWarmup._();

  static const MethodChannel _channel = MethodChannel('kahani/net');

  /// Minimum time between two [warm] calls reaching the network. Well under
  /// the ~5 min keep-alive, so a pooled socket is used often enough to stay
  /// fresh; the GET is tiny.
  static const Duration interval = Duration(seconds: 45);

  /// [warmNow] (a tap-down) skips [interval] once the last warm-up is at
  /// least this old: a play is about to start, so a fresh socket matters.
  static const Duration tapMinGap = Duration(seconds: 20);

  /// After a failed warm-up (offline, 5xx), the next try is allowed this soon.
  static const Duration retryAfterFailure = Duration(seconds: 30);

  static DateTime? _last;
  static Future<void>? _inflight;
  static _LifecycleWarmer? _observer;

  @visibleForTesting
  static TargetPlatform? debugPlatform;
  @visibleForTesting
  static String? debugBaseUrl;
  @visibleForTesting
  static DateTime Function()? debugNow;

  /// Number of native warm-ups started (for tests and the debug overlay).
  static int get warmCount => _warmCount;
  static int _warmCount = 0;

  @visibleForTesting
  static void debugReset() {
    _last = null;
    _inflight = null;
    _warmCount = 0;
    debugPlatform = null;
    debugBaseUrl = null;
    debugNow = null;
    if (_observer != null) {
      WidgetsBinding.instance.removeObserver(_observer!);
      _observer = null;
    }
  }

  static DateTime _now() => (debugNow ?? DateTime.now)();

  /// Warms the media host's socket, at most once per [interval]. Completes
  /// when the native GET is done (or right away when throttled / unsupported);
  /// callers normally do not await it.
  static Future<void> warm() => _warm(interval);

  /// For a card's tap-down (a play is likely next): warms unless the last
  /// warm-up is under [tapMinGap] old (or one is running). Never throws.
  static Future<void> warmNow() => _warm(tapMinGap);

  /// [warmNow] as a `VoidCallback`, for `Pressable.onTapDown` on cards.
  static void warmTapDown() => unawaited(warmNow());

  /// Warm-ups can reach the network here (Android with a media host).
  static bool get supported =>
      !kIsWeb &&
      (debugPlatform ?? defaultTargetPlatform) == TargetPlatform.android &&
      (debugBaseUrl ?? AppConfig.mediaBaseUrl).isNotEmpty;

  static Future<void> _warm(Duration minGap) {
    if (!supported) return Future<void>.value();
    final base = debugBaseUrl ?? AppConfig.mediaBaseUrl;
    final inflight = _inflight;
    if (inflight != null) return inflight;
    final last = _last;
    final now = _now();
    if (last != null && now.difference(last) < minGap) return Future<void>.value();
    _last = now;
    _warmCount++;
    final f = _run(base);
    _inflight = f;
    return f;
  }

  static Future<void> _run(String base) async {
    try {
      final ok = await _channel.invokeMethod<bool>('warm', base);
      // A failed warm-up leaves no pooled socket: allow a retry after
      // [retryAfterFailure] instead of waiting out the whole interval.
      if (ok != true) _failed();
    } catch (_) {
      // MissingPluginException (tests, old builds) or a platform error.
      _failed();
    } finally {
      _inflight = null;
    }
  }

  static void _failed() => _last = _now().subtract(interval - retryAfterFailure);

  /// Warms now and again whenever the app returns to the foreground. Call
  /// once at start-up; later calls do nothing.
  static void watchLifecycle() {
    if (_observer != null) return;
    final o = _LifecycleWarmer();
    _observer = o;
    WidgetsBinding.instance.addObserver(o);
    unawaited(warm());
  }
}

/// [NetWarmup.warm] every [NetWarmup.interval] while a player screen or
/// Stories is visible: `ticker.visible = …` on every visibility change and
/// [dispose] with the screen. Turning on warms at once (throttled). No timer
/// at all where warm-ups do nothing (iOS, web, tests without a media host).
class NetWarmupTicker {
  Timer? _timer;

  /// Whether the periodic warm-up runs (for tests).
  bool get running => _timer != null;

  set visible(bool on) {
    if (on && NetWarmup.supported) {
      if (_timer != null) return;
      unawaited(NetWarmup.warm());
      _timer = Timer.periodic(NetWarmup.interval, (_) => unawaited(NetWarmup.warm()));
    } else {
      _timer?.cancel();
      _timer = null;
    }
  }

  void dispose() => visible = false;
}

class _LifecycleWarmer with WidgetsBindingObserver {
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(NetWarmup.warm());
  }
}
