import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'analytics.dart';
import 'crash_reporting.dart';
import 'video_pool.dart';
import 'video_token_service.dart';

/// Short codes for why a video could not play, shown small under "Couldn't
/// play" and logged, so a report from a real phone says which step failed:
///
/// * `E-TOKEN: <status>`: the playback token: a server answer (`403`,
///   `429`, `500`), `timeout` (no answer in 15 s) or `net` (no connection).
/// * `E-INIT-TIMEOUT`: the player was not ready in time ([VideoPool.initTimeout]).
/// * `E-PLAYER: <type>`: the player failed (ExoPlayer's error code name, e.g.
///   `IO_NETWORK_CONNECTION_FAILED`, plus the HTTP status when there is one).
/// * `E-STALL`: ready, but it neither played forward nor downloaded for
///   12 s twice (`videoFirstFrameTimeout`, once per player).
/// * `E-RELEASED`: its player was taken away while loading, again and again.
/// * `E-LOAD: <type>`: anything else.
///
/// Never a URL, a token or anything about the viewer.
String playbackErrorCode(Object error) {
  if (error is VideoAccessDenied) return 'E-TOKEN: ${error.status}';
  if (error is VideoServiceBusy) return 'E-TOKEN: ${error.status}';
  if (error is VideoTokenError) return 'E-TOKEN: ${_tokenCause(error.cause)}';
  if (error is VideoInitTimeout) return 'E-INIT-TIMEOUT';
  if (error is VideoReleased) return 'E-RELEASED';
  // A player error before it was ready (video_player's initialize()).
  if (error is PlatformException) return playerErrorCode(error.message ?? error.code);
  return 'E-LOAD: ${_short(error.runtimeType.toString())}';
}

String _tokenCause(Object e) {
  if (e is TimeoutException) return 'timeout';
  final status = RegExp(r'HTTP (\d{3})').firstMatch(e.toString())?.group(1);
  if (status != null) return status;
  final type = e.runtimeType.toString();
  if (type.contains('Socket') || type.contains('ClientException') || type.contains('Handshake')) return 'net';
  if (e is FormatException) return 'bad-answer';
  return _short(type);
}

/// `E-PLAYER: <type>` from a player error text (`VideoPlayerValue.errorDescription`).
String playerErrorCode(String? text) {
  final t = text ?? '';
  final name = RegExp(r'ERROR_CODE_([A-Z0-9_]+)').firstMatch(t)?.group(1);
  final status = RegExp(r'(?:Response code:?|HTTP)\s*(\d{3})').firstMatch(t)?.group(1);
  final type = name ?? RegExp(r'([A-Za-z]+(?:Exception|Error))\b').firstMatch(t)?.group(1) ?? 'unknown';
  return 'E-PLAYER: ${_short(type)}${status == null ? '' : ' $status'}';
}

String _short(String s) => s.length <= 32 ? s : s.substring(0, 32);

/// Logs a playback failure the viewer sees: always to the console
/// (`debugPrint`, also in release logcat), and, only when the viewer allows
/// usage data (Profile › "Share usage data"), as a `video_error` analytics
/// event and a non-fatal crash report.
abstract final class PlaybackDiagnostics {
  /// The last reports, newest last (tests).
  @visibleForTesting
  static final List<String> reported = [];

  static void report(String code, {required String screen, String? id}) {
    debugPrint('Playback failed [$screen${id == null ? '' : ' $id'}]: $code');
    if (kDebugMode || kProfileMode) {
      reported.add(code);
      if (reported.length > 20) reported.removeAt(0);
    }
    // Both check the opt-in themselves.
    Analytics.I.log('video_error', {'code': code, 'screen': screen});
    unawaited(CrashReporting.recordNonFatal(PlaybackFailure(code, screen)));
  }
}

/// A playback failure the viewer saw (non-fatal crash report).
class PlaybackFailure implements Exception {
  const PlaybackFailure(this.code, this.screen);
  final String code;
  final String screen;

  @override
  String toString() => 'PlaybackFailure($screen): $code';
}
