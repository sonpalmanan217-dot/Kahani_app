import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Screen-capture protection while story video is on screen.
///
/// * Android: `FLAG_SECURE` on MainActivity's window (screenshots, screen
///   recording and the recents thumbnail show black), switched on only while
///   at least one video surface holds it ([acquire] / [release]): Player and
///   Shorts. Native side: `MainActivity.kt`, channel `kahani/secure`.
/// * iOS: screenshots cannot be blocked; screen recording / AirPlay mirroring
///   is detected (`UIScreen.isCaptured` + `capturedDidChangeNotification` in
///   `AppDelegate.swift`) and [captured] turns true so the video is blurred
///   with a message ([SecureVideoGuard]).
///
/// Safe no-op in tests, on other platforms, and when the native side is missing.
class ScreenSecurity extends ChangeNotifier {
  ScreenSecurity({MethodChannel? channel, TargetPlatform? platform, bool enabled = true})
    : _channel = channel ?? const MethodChannel('kahani/secure'),
      _platform = platform ?? defaultTargetPlatform,
      _enabled = enabled && !kIsWeb;

  final MethodChannel _channel;
  final TargetPlatform _platform;
  final bool _enabled;

  int _holds = 0;
  bool _secureOn = false;
  bool _captured = false;
  bool _started = false;
  bool _flushQueued = false;

  /// iOS: the screen is being recorded or mirrored right now.
  bool get captured => _captured;

  /// Android: FLAG_SECURE is currently requested (settles in a microtask).
  bool get secure => _secureOn;

  @visibleForTesting
  int get holds => _holds;

  bool get _android => _platform == TargetPlatform.android;
  bool get _ios => _platform == TargetPlatform.iOS;

  /// Starts listening for capture changes (iOS). Call once at start-up.
  void start() {
    if (!_enabled || _started) return;
    _started = true;
    if (!_ios) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'capturedChanged') _setCaptured(call.arguments == true);
      return null;
    });
    unawaited(_channel.invokeMethod<bool>('isCaptured').then((v) => _setCaptured(v == true), onError: (Object _) {}));
  }

  void _setCaptured(bool v) {
    if (v == _captured) return;
    _captured = v;
    notifyListeners();
  }

  /// A video surface became visible.
  void acquire() {
    _holds++;
    _apply();
  }

  /// That surface is hidden or gone.
  void release() {
    if (_holds > 0) _holds--;
    _apply();
  }

  /// Coalesced: a swipe releases the outgoing page and acquires the
  /// incoming one in the same frame, so the window flag is not cleared and
  /// set again (two relayouts, a black flash on some phones).
  void _apply() {
    final want = _holds > 0;
    if (want == _secureOn || _flushQueued) return;
    _flushQueued = true;
    scheduleMicrotask(_flush);
  }

  void _flush() {
    _flushQueued = false;
    final want = _holds > 0;
    if (want == _secureOn) return;
    // No notifyListeners: holds change during build (SecureVideoGuard);
    // listeners only care about [captured].
    _secureOn = want;
    if (!_enabled || !_android) return;
    unawaited(
      _channel
          .invokeMethod<bool>('setSecure', want)
          .then(
            (_) {},
            onError: (Object e) {
              debugPrint('FLAG_SECURE toggle failed: ${e.runtimeType}');
            },
          ),
    );
  }
}
