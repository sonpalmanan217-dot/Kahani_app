import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Small native helpers (iOS: ios/Runner/AppDelegate.swift, channel
/// `kahani/platform`) plus a low-RAM check for Android. Every call is a safe
/// no-op in tests and when the native side is missing.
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

  /// The Google Sign-In **iOS** client id from Info.plist (`GIDClientID`,
  /// set in ios/Flutter/Google.xcconfig), or null when it is still the
  /// placeholder or when the matching reversed-id URL scheme is not
  /// registered (the Google SDK would raise an uncatchable exception and
  /// crash the app). Always null off iOS.
  static Future<String?> googleIosClientId() async {
    if (!_isIos) return null;
    try {
      final id = await _channel.invokeMethod<String>('googleClientId');
      return (id == null || id.isEmpty) ? null : id;
    } catch (e) {
      debugPrint('googleClientId failed: $e');
      return null;
    }
  }

  /// Android phone with little memory (about 3 GB or less, or 4 cores or
  /// fewer): the player keeps 2 videos alive instead of 3. Reads
  /// /proc/meminfo (no permission needed). Always false off Android.
  static Future<bool> isLowRamDevice() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return false;
    try {
      final info = await File('/proc/meminfo').readAsString();
      return lowRamFrom(meminfo: info, cores: Platform.numberOfProcessors);
    } catch (_) {
      return lowRamFrom(meminfo: '', cores: Platform.numberOfProcessors);
    }
  }

  /// "3 GB" phones report about 2.7-2.9 GB, "4 GB" ones about 3.6-3.8 GB.
  @visibleForTesting
  static bool lowRamFrom({required String meminfo, required int cores}) {
    final m = RegExp(r'MemTotal:\s+(\d+)\s*kB').firstMatch(meminfo);
    final kb = m == null ? null : int.tryParse(m.group(1)!);
    if (kb != null && kb < 3300 * 1024) return true;
    return cores <= 4;
  }
}
