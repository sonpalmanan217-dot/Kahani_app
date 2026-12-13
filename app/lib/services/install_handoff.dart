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
/// * iOS: the share page copied the story's share link
///   (`<SHARE_BASE_URL>/k482`, `/code/K482` or `/e/<id>`; older pages:
///   `kahani:K482`) to the clipboard before opening the App Store. The
///   clipboard is read only when iOS says it holds a web link
///   (`UIPasteboard.detectPatterns`, which never shows the "Allow Paste"
///   prompt), so a new viewer with other text copied never sees the prompt.
///   The link is cleared afterwards; anything else is ignored.
///
/// [run] returns a `kahani://` link for `DeepLinkController.handle`, or null.
class InstallHandoff {
  InstallHandoff(
    this._prefs, {
    MethodChannel? channel,
    TargetPlatform? platform,
    ClipboardAccess? clipboard,
    this.shareBaseUrl = '',
    this.enabled = true,
  }) : _channel = channel ?? const MethodChannel('kahani/install'),
       _platform = platform ?? defaultTargetPlatform,
       _clipboard = clipboard ?? const ClipboardAccess();

  static const doneKey = 'install_handoff_done_v1';

  final SharedPreferences _prefs;
  final MethodChannel _channel;
  final TargetPlatform _platform;
  final ClipboardAccess _clipboard;
  final String shareBaseUrl;
  final bool enabled;

  /// [newViewer]: setup not done yet. Returning viewers (app updates) never
  /// get the clipboard read; the check is just marked done.
  Future<Uri?> run({required bool newViewer}) async {
    if (!enabled || kIsWeb) return null;
    try {
      if (_prefs.getBool(doneKey) ?? false) return null;
      // Mark first: a crash in here must never repeat on every start.
      await _prefs.setBool(doneKey, true);
      if (!newViewer) return null;
      return switch (_platform) {
        TargetPlatform.android => await _fromReferrer(),
        TargetPlatform.iOS => await _fromClipboard(),
        _ => null,
      };
    } catch (e) {
      debugPrint('Install handoff: $e');
      return null;
    }
  }

  Future<Uri?> _fromReferrer() async {
    final referrer = await _channel
        .invokeMethod<String>('installReferrer')
        .timeout(const Duration(seconds: 4), onTimeout: () => null);
    return linkFromInstallReferrer(referrer);
  }

  Future<Uri?> _fromClipboard() async {
    if (!await _clipboard.hasLink()) return null;
    final text = await _clipboard.read();
    final link = linkFromClipboard(text, shareBaseUrl: shareBaseUrl);
    if (link != null) await _clipboard.clear();
    return link;
  }
}

/// Clipboard calls, swappable in tests.
class ClipboardAccess {
  const ClipboardAccess();

  static const _platform = MethodChannel('kahani/platform');

  /// The clipboard probably holds a web link (iOS `detectPatterns`, through
  /// AppDelegate.swift). Never shows the iOS paste prompt; false when unsure.
  Future<bool> hasLink() async {
    try {
      return await _platform.invokeMethod<bool>('clipboardHasWebUrl').timeout(const Duration(seconds: 1)) ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<String?> read() async => (await Clipboard.getData(Clipboard.kTextPlain))?.text;

  Future<void> clear() => Clipboard.setData(const ClipboardData(text: ''));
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

/// The clipboard text the share page leaves for a new iPhone install: a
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
  if (uri == null || host.isEmpty || uri.scheme != 'https') return null;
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
