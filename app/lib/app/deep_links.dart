import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart';

import '../state/rules.dart';

export '../state/rules.dart' show LinkTarget, parseLink;

/// Receives deep links (`kahani://episode/<id>`, `kahani://code/K482`,
/// `<SHARE_BASE_URL>/k482`) and holds the latest one until the app can
/// open it (after the splash screen and the first catalog load).
///
/// Splash consumes the pending link via `AppNav.afterSplash`; links that
/// arrive later are opened at once by main.dart.
class DeepLinkController extends ChangeNotifier {
  DeepLinkController({AppLinks? appLinks, this.enabled = true}) : _appLinks = enabled ? (appLinks ?? AppLinks()) : null;

  final AppLinks? _appLinks;
  final bool enabled;
  StreamSubscription<Uri>? _sub;
  LinkTarget? _pending;

  /// Set by `AppNav.afterSplash`; from then on links open immediately.
  bool splashDone = false;

  /// The link waiting to be opened, if any.
  LinkTarget? get pending => _pending;

  Future<void> _startupChecks = Future<void>.value();

  /// Completes when first-launch link checks (install referrer / clipboard,
  /// see InstallHandoff) are done. `AppNav.afterSplash` waits for it.
  Future<void> get startupChecks => _startupChecks;

  /// Makes the splash wait (at most [limit]) for [check] before routing.
  void waitFor(Future<void> check, {Duration limit = const Duration(seconds: 5)}) {
    final prev = _startupChecks;
    final bounded = check.timeout(limit, onTimeout: () {}).catchError((Object _) {});
    _startupChecks = Future.wait([prev, bounded]).then((_) {});
  }

  /// Starts listening. `uriLinkStream` also delivers the link that launched the app.
  void start() {
    final links = _appLinks;
    if (links == null || _sub != null) return;
    _sub = links.uriLinkStream.listen(handle, onError: (Object e) => debugPrint('Deep link error: ${e.runtimeType}'));
  }

  /// Also usable for links from inside the app (e.g. tapped in a caption).
  void handle(Uri uri) {
    final t = parseLink(uri);
    if (t == null) return;
    _pending = t;
    notifyListeners();
  }

  /// Returns and clears the pending link.
  LinkTarget? take() {
    final t = _pending;
    _pending = null;
    return t;
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }
}
