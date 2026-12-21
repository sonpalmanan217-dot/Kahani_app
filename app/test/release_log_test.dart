import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kahani/services/release_log.dart';

void main() {
  group('redactLogLine', () {
    test('removes signed URLs, JWTs, e-mails, ids, phone numbers and long tokens', () {
      const jwt = 'eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjMifQ.c2lnbmF0dXJl';
      final line = redactLogLine(
        'Playback failed [player ep_12]: https://media.example.org/v/ep/master.m3u8?t=abc.def '
        '$jwt a@b.co 123e4567-e89b-12d3-a456-426614174000 +91 98765 43210 '
        'AbCdEfGhIjKlMnOpQrStUvWxYz0123456789',
      );
      expect(line, contains('Playback failed [player ep_12]'));
      for (final leaked in ['https://', 'master.m3u8', 'eyJ', 'a@b.co', '123e4567', '98765', 'AbCdEfGh']) {
        expect(line, isNot(contains(leaked)), reason: leaked);
      }
    });

    test('caps the length', () {
      expect(redactLogLine('Kahani: ${'x ' * 400}').length, lessThanOrEqualTo(releaseLogMaxLength + 1));
    });
  });

  test('release keeps only allow-listed lines', () {
    expect(releaseLogLine('video-token batch: bad answer (FormatException)'), isNull);
    expect(releaseLogLine('Deep link error: kahani://episode/x'), isNull);
    expect(releaseLogLine(null), isNull);
    expect(releaseLogLine('Kahani: TERMS_URL not set'), 'Kahani: TERMS_URL not set');
    expect(releaseLogLine('Playback failed [shorts s1]: source'), 'Playback failed [shorts s1]: source');
  });

  test('installReleaseLogging filters debugPrint only in release', () {
    final original = debugPrint;
    final seen = <String?>[];
    debugPrint = (String? m, {int? wrapWidth}) => seen.add(m);
    try {
      installReleaseLogging(release: false);
      debugPrint('Auth session load failed: X');
      expect(seen, ['Auth session load failed: X']);

      seen.clear();
      installReleaseLogging(release: true);
      debugPrint('Auth session load failed: X');
      debugPrint('Kahani: see https://x.example/a?t=secret');
      expect(seen, ['Kahani: see <url>']);
    } finally {
      debugPrint = original;
    }
  });
}
