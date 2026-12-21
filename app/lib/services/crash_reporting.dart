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

  static CrashSettingsWriter? _settings;
  static String? _viewer;

  /// The viewer allows crash reports (UserPrefs.shareUsageData).
  static bool _collect = false;
  static bool get collecting => _collect;

  /// Firebase is set up and errors are being reported.
  static bool get enabled => _settings != null;

  static const _channel = MethodChannel('kahani/platform');

  /// Call once, without awaiting, right after runApp (never delays the first frame).
  static Future<void> init({bool collect = false}) async {
    _collect = collect;
    if (!enabledByConfig || kIsWeb || enabled) return;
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
      // Install the writer before the first asynchronous SDK update. A
      // preference change during that update must reach the native setting.
      _settings = CrashSettingsWriter(
        setCollection: crashlytics.setCrashlyticsCollectionEnabled,
        identify: crashlytics.setUserIdentifier,
        deletePending: crashlytics.deleteUnsentReports,
      );
      await _apply();
      final previous = FlutterError.onError;
      FlutterError.onError = (details) {
        previous?.call(details);
        if (kReleaseMode && _collect) unawaited(crashlytics.recordFlutterFatalError(details));
      };
      final previousPlatform = PlatformDispatcher.instance.onError;
      PlatformDispatcher.instance.onError = (error, stack) {
        if (kReleaseMode && _collect) unawaited(crashlytics.recordError(error, stack, fatal: true));
        return previousPlatform?.call(error, stack) ?? true;
      };
    } catch (e) {
      // No Firebase files (or no Google Play services): stay off.
      debugPrint('Crash reporting off: ${e.runtimeType}');
    }
  }

  static Future<void> _apply() =>
      _settings?.write(enabled: kReleaseMode && _collect, viewer: _viewer) ?? Future.value();

  /// Profile › "Share usage data". Off: no collection, unsent reports deleted.
  static Future<void> setCollectionEnabled(bool v) {
    _collect = v;
    if (!v) _viewer = null;
    return _apply();
  }

  /// A handled problem the viewer saw (e.g. a video that could not play),
  /// as a non-fatal report. Only in release builds with Firebase set up and
  /// only when the viewer allows it ([collecting]).
  static Future<void> recordNonFatal(Object error, {String? reason}) async {
    if (!enabled || !kReleaseMode || !_collect) return;
    try {
      await FirebaseCrashlytics.instance.recordError(error, null, reason: reason, fatal: false);
    } catch (e) {
      debugPrint('Crash report failed: ${e.runtimeType}');
    }
  }

  /// Pseudonymous Supabase user id (no name, phone or e-mail).
  static void setUser(String? userId) {
    if (!_collect || _viewer == userId) return;
    _viewer = userId;
    unawaited(_apply());
  }
}

/// Serialize consent and identity changes across the native boundary. Even a
/// brief opt-out must clear pending reports before a later viewer opts in.
class CrashSettingsWriter {
  CrashSettingsWriter({required this.setCollection, required this.identify, required this.deletePending});

  final Future<void> Function(bool) setCollection;
  final Future<void> Function(String) identify;
  final Future<void> Function() deletePending;
  Future<void> _tail = Future.value();
  int _version = 0;

  Future<void> write({required bool enabled, String? viewer}) {
    final version = ++_version;
    return _tail = _tail.then((_) async {
      if (!enabled) {
        // A failure of one cleanup operation must not skip the others.
        await _try(() => setCollection(false));
        await _try(() => identify(''));
        await _try(deletePending);
      } else if (version == _version) {
        try {
          await identify(viewer ?? '');
          if (version == _version) await setCollection(true);
        } catch (e) {
          await _try(() => setCollection(false));
          debugPrint('Crash reporting unavailable: ${e.runtimeType}');
        }
      }
    });
  }

  Future<void> _try(Future<void> Function() operation) async {
    try {
      await operation();
    } catch (e) {
      debugPrint('Crash reporting settings: ${e.runtimeType}');
    }
  }
}
