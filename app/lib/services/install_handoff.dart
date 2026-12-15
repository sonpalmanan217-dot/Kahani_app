import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../state/rules.dart';

/// Instagram → share page → store → first open: lands on the part the viewer
/// came for, even though the link itself was lost by the install.
///
/// Runs once per install, only for new viewers (setup not done yet):
/// * Android: the Play Install Referrer (`kahani_code=K482` / `kahani_ep=<id>`,
///   added by the share page, backend/cloudflare-links). Native side:
///   `InstallReferrer.kt`, channel `kahani/install`.
/// * iPhone: no automatic clipboard check. The viewer can paste a story
///   link in the reel code field or open the original shared link again.
///
/// [run] returns a `kahani://` link for `DeepLinkController.handle`, or null.
class InstallHandoff {
  InstallHandoff(this._prefs, {MethodChannel? channel, TargetPlatform? platform, this.enabled = true})
    : _channel = channel ?? const MethodChannel('kahani/install'),
      _platform = platform ?? defaultTargetPlatform;

  static const doneKey = 'install_handoff_done_v1';

  final SharedPreferences _prefs;
  final MethodChannel _channel;
  final TargetPlatform _platform;
  final bool enabled;

  /// Returning viewers skip the check, including after app updates.
  Future<Uri?> run({required bool newViewer}) async {
    if (!enabled || kIsWeb || _platform != TargetPlatform.android) return null;
    try {
      if (_prefs.getBool(doneKey) ?? false) return null;
      // Mark first: a crash in here must never repeat on every start.
      await _prefs.setBool(doneKey, true);
      if (!newViewer) return null;
      return await _fromReferrer();
    } catch (e) {
      debugPrint('Install handoff: ${e.runtimeType}');
      return null;
    }
  }

  Future<Uri?> _fromReferrer() async {
    final referrer = await _channel
        .invokeMethod<String>('installReferrer')
        .timeout(const Duration(seconds: 4), onTimeout: () => null);
    return linkFromInstallReferrer(referrer);
  }
}

/// Play Install Referrer → `kahani://code/K482` or `kahani://episode/<id>`.
/// Organic installs ("utm_source=google-play&utm_medium=organic") → null.
Uri? linkFromInstallReferrer(String? referrer) {
  var r = referrer?.trim() ?? '';
  if (r.isEmpty || r.length > 1000) return null;
  // Some sources pass the value still encoded ("kahani_code%3DK482").
  if (!r.contains('=') && r.contains('%3D')) {
    try {
      r = Uri.decodeComponent(r);
    } catch (_) {
      return null;
    }
  }
  final Map<String, String> q;
  try {
    q = Uri.splitQueryString(r);
  } catch (_) {
    return null;
  }
  final ep = q['kahani_ep']?.trim();
  if (ep != null && _isEpisodeId(ep)) return Uri.parse('kahani://episode/${Uri.encodeComponent(ep)}');
  final code = normalizeAppCode(q['kahani_code'] ?? '');
  if (code != null) return Uri.parse('kahani://code/$code');
  return null;
}

/// Parse text the viewer explicitly typed or pasted in the code field: a
/// share link on [shareBaseUrl]'s host (`<SHARE_BASE_URL>/k482`,
/// `/code/K482`, `/e/<id>`), or the older `kahani:K482` / `kahani:e/<id>`
/// marker. Anything else → null.
Uri? linkFromClipboard(String? text, {required String shareBaseUrl}) {
  final t = text?.trim() ?? '';
  if (t.isEmpty || t.length > 300) return null;
  final marker = RegExp(r'^kahani:(?!//)(.+)$', caseSensitive: false).firstMatch(t);
  if (marker != null) {
    final v = marker.group(1)!;
    if (v.startsWith('e/')) {
      final id = v.substring(2);
      return _isEpisodeId(id) ? Uri.parse('kahani://episode/${Uri.encodeComponent(id)}') : null;
    }
    final code = normalizeAppCode(v);
    return code == null ? null : Uri.parse('kahani://code/$code');
  }
  final uri = Uri.tryParse(t);
  final host = Uri.tryParse(shareBaseUrl)?.host.toLowerCase() ?? '';
  if (uri == null || host.isEmpty || uri.scheme != 'https' || uri.userInfo.isNotEmpty || uri.port != 443) return null;
  final h = uri.host.toLowerCase();
  if (h != host && h != 'www.$host') return null;
  final seg = uri.pathSegments.where((s) => s.isNotEmpty).toList();
  if (seg.length == 2 && seg.first == 'e' && _isEpisodeId(seg[1])) {
    return Uri.parse('kahani://episode/${Uri.encodeComponent(seg[1])}');
  }
  if (seg.length == 2 && seg.first == 'code') {
    final code = normalizeAppCode(seg[1]);
    if (code != null) return Uri.parse('kahani://code/$code');
  }
  if (seg.length == 1 && seg.first.toUpperCase().startsWith('K')) {
    final code = normalizeAppCode(seg.first);
    if (code != null) return Uri.parse('kahani://code/$code');
  }
  return null;
}

bool _isEpisodeId(String id) => RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$').hasMatch(id);
