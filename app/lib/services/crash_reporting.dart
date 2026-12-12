import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Firebase Crashlytics, only when the Firebase files are in the build:
/// android/app/google-services.json and ios/Runner/GoogleService-Info.plist
/// (docs/LAUNCH_CHECKLIST.md). Without them this does nothing and the app
/// builds and runs as before.
///
/// iPhone: Firebase would crash at start-up without its plist, so the app
/// first asks the native side whether the file is in the bundle
/// (`kahani/platform` › `hasFirebaseConfig`, AppDelegate.swift). Android:
/// initialising without google-services.json just throws, which is caught.
///
/// Debug builds never send reports. `--dart-define=CRASH_REPORTING=false`
/// turns it off.
class CrashReporting {
  CrashReporting._();

  static const enabledByConfig = bool.fromEnvironment('CRASH_REPORTING', defaultValue: true);

  static bool _enabled = false;

  /// Firebase is set up and errors are being reported.
  static bool get enabled => _enabled;

  static const _channel = MethodChannel('kahani/platform');

  /// Call once, without awaiting, right after runApp (never delays the first frame).
  static Future<void> init() async {
    if (!enabledByConfig || kIsWeb || _enabled) return;
    try {
      switch (defaultTargetPlatform) {
        case TargetPlatform.iOS:
          final has = await _channel.invokeMethod<bool>('hasFirebaseConfig') ?? false;
          if (!has) return;
        case TargetPlatform.android:
          break;
        default:
          return;
      }
      await Firebase.initializeApp().timeout(const Duration(seconds: 10));
      final crashlytics = FirebaseCrashlytics.instance;
      await crashlytics.setCrashlyticsCollectionEnabled(kReleaseMode);
      _enabled = true;
      final previous = FlutterError.onError;
      FlutterError.onError = (details) {
        previous?.call(details);
        unawaited(crashlytics.recordFlutterFatalError(details));
      };
      final previousPlatform = PlatformDispatcher.instance.onError;
      PlatformDispatcher.instance.onError = (error, stack) {
        unawaited(crashlytics.recordError(error, stack, fatal: true));
        return previousPlatform?.call(error, stack) ?? true;
      };
    } catch (e) {
      // No Firebase files (or no Google Play services): stay off.
      debugPrint('Crash reporting off: ${e.runtimeType}');
    }
  }

  /// Pseudonymous Supabase user id (no name, phone or e-mail).
  static void setUser(String? userId) {
    if (!_enabled) return;
    unawaited(FirebaseCrashlytics.instance.setUserIdentifier(userId ?? '').catchError((_) {}));
  }
}
