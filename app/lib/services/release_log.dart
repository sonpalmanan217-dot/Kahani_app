import 'package:flutter/foundation.dart';

/// Release-build logging policy for `debugPrint`.
///
/// `debugPrint` writes to the system log (Android logcat, iOS unified log)
/// in release builds too. Anyone with the phone and a cable can read it, so a
/// release build keeps only the few lines that help support (they start with
/// one of [releaseLogPrefixes]) and runs them through [redactLogLine]. Every
/// other line, including Flutter's own error dumps and plugin messages, is
/// dropped. Debug and profile builds log everything as before.
///
/// Crash reports are not affected: Crashlytics records errors directly
/// (CrashReporting), not through the log.
const releaseLogPrefixes = <String>['Kahani:', 'Playback failed'];

/// Longest line a release build writes.
const releaseLogMaxLength = 300;

final _url = RegExp(r'\b[a-zA-Z][a-zA-Z0-9+.-]*://\S+');
final _jwt = RegExp(r'\beyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+(?:\.[A-Za-z0-9_-]*)?');
final _email = RegExp(r'[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}');
final _uuid = RegExp(r'\b[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\b');
final _phone = RegExp(r'\+?\d[\d -]{8,}\d');
final _longToken = RegExp(r'[A-Za-z0-9_\-+/=]{32,}');

/// Removes values that must never reach a log: URLs (signed media URLs carry
/// tokens), JWTs, e-mail addresses, user ids, phone numbers and any long
/// token-like string. Caps the line at [releaseLogMaxLength] characters.
String redactLogLine(String line) {
  var out = line
      .replaceAll(_url, '<url>')
      .replaceAll(_jwt, '<jwt>')
      .replaceAll(_email, '<email>')
      .replaceAll(_uuid, '<id>')
      .replaceAll(_longToken, '<redacted>')
      .replaceAll(_phone, '<number>');
  if (out.length > releaseLogMaxLength) out = '${out.substring(0, releaseLogMaxLength)}…';
  return out;
}

/// The line a release build writes for [message], or null to drop it.
String? releaseLogLine(String? message) {
  if (message == null) return null;
  if (!releaseLogPrefixes.any(message.startsWith)) return null;
  return redactLogLine(message);
}

/// Call first in `main()`. In release builds (or when [release] is true, for
/// tests) replaces [debugPrint] with the filtered version; otherwise does
/// nothing. Returns the previous callback so tests can restore it.
DebugPrintCallback installReleaseLogging({bool release = kReleaseMode}) {
  final previous = debugPrint;
  if (!release) return previous;
  debugPrint = (String? message, {int? wrapWidth}) {
    final line = releaseLogLine(message);
    if (line != null) previous(line, wrapWidth: wrapWidth);
  };
  return previous;
}
