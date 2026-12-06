import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Small iOS-only native helpers (ios/Runner/AppDelegate.swift, channel
/// `kahani/platform`). Every call is a safe no-op on Android, in tests and
/// when the native side is missing.
class PlatformExtras {
  PlatformExtras._();

  static const _channel = MethodChannel('kahani/platform');

  static bool get _isIos => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  /// Shows Apple's App Tracking Transparency prompt once (no-op if already
  /// answered). Call after the consent (UMP) form and before ads initialise.
  static Future<void> requestTracking() async {
    if (!_isIos) return;
    try {
      await _channel.invokeMethod<int>('requestTracking');
    } catch (e) {
      debugPrint('ATT request failed: $e');
    }
  }

  /// Marks a file or folder as "do not back up" (iCloud). Use for content that
  /// can be downloaded again and for private session files.
  static Future<void> excludeFromBackup(String path) async {
    if (!_isIos) return;
    try {
      await _channel.invokeMethod<bool>('excludeFromBackup', path);
    } catch (e) {
      debugPrint('excludeFromBackup failed: $e');
    }
  }
}
