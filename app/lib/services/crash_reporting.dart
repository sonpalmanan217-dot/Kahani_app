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
/// turns it off. The viewer can turn it off too (Profile › "Share usage
/// data", UserPrefs.shareUsageData): [init] gets that choice before anything
/// is collected and [setCollectionEnabled] follows later changes. Crashlytics
/// keeps the setting natively, so it also holds for native crashes at the
/// next start-up.
class CrashReporting {
  CrashReporting._();

  static const enabledByConfig = bool.fromEnvironment('CRASH_REPORTING', defaultValue: true);

  static bool _enabled = false;

  /// The viewer allows crash reports (UserPrefs.shareUsageData).
  static bool _collect = true;
  static bool get collecting => _collect;

  /// Firebase is set up and errors are being reported.
  static bool get enabled => _enabled;

  static const _channel = MethodChannel('kahani/platform');

  /// Call once, without awaiting, right after runApp (never delays the first frame).
  static Future<void> init({bool collect = true}) async {
    _collect = collect;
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
      // Reads _collect now: the viewer may have switched it while Firebase started.
      await crashlytics.setCrashlyticsCollectionEnabled(kReleaseMode && _collect);
      if (!_collect) await crashlytics.deleteUnsentReports();
      _enabled = true;
      final previous = FlutterError.onError;
      FlutterError.onError = (details) {
        previous?.call(details);
        if (_collect) unawaited(crashlytics.recordFlutterFatalError(details));
      };
      final previousPlatform = PlatformDispatcher.instance.onError;
      PlatformDispatcher.instance.onError = (error, stack) {
        if (_collect) unawaited(crashlytics.recordError(error, stack, fatal: true));
        return previousPlatform?.call(error, stack) ?? true;
      };
    } catch (e) {
      // No Firebase files (or no Google Play services): stay off.
      debugPrint('Crash reporting off: ${e.runtimeType}');
    }
  }

  /// Profile › "Share usage data". Off: no collection, unsent reports deleted.
  static Future<void> setCollectionEnabled(bool v) async {
    _collect = v;
    if (!_enabled) return;
    try {
      final crashlytics = FirebaseCrashlytics.instance;
      await crashlytics.setCrashlyticsCollectionEnabled(kReleaseMode && v);
      if (!v) await crashlytics.deleteUnsentReports();
    } catch (e) {
      debugPrint('Crash reporting: could not change collection (${e.runtimeType})');
    }
  }

  /// Pseudonymous Supabase user id (no name, phone or e-mail).
  static void setUser(String? userId) {
    if (!_enabled || !_collect) return;
    unawaited(FirebaseCrashlytics.instance.setUserIdentifier(userId ?? '').catchError((_) {}));
  }
}
