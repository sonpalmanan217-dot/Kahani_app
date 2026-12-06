import 'package:flutter_test/flutter_test.dart';
import 'package:kahani/models/models.dart';
import 'package:kahani/state/rules.dart';

Episode ep({EpisodeAccess access = EpisodeAccess.free, required DateTime publishAt}) => Episode(
  id: 'e1',
  seriesId: 's',
  episodeNumber: 1,
  title: 't',
  videoUrl: 'https://x/v.mp4',
  durationSec: 100,
  publishAt: publishAt,
  access: access,
);

void main() {
  final now = DateTime.utc(2026, 12, 5, 12);

  group('gate', () {
    Gate g(Episode e, {bool premium = false, bool ad = false, bool avail = true}) =>
        gateFor(e, now: now, isPremium: premium, unlockedByAd: ad, premiumAvailable: avail);
    final past = now.subtract(const Duration(hours: 2));
    final soon = now.add(const Duration(hours: 5));
    final far = now.add(const Duration(days: 3));

    test('free / ad / premium episodes', () {
      expect(g(ep(publishAt: past)), Gate.open);
      expect(g(ep(access: EpisodeAccess.ad, publishAt: past)), Gate.adOrPremium);
      expect(g(ep(access: EpisodeAccess.premium, publishAt: past)), Gate.premiumOnly);
    });

    test('ad unlock and premium open locks', () {
      expect(g(ep(access: EpisodeAccess.ad, publishAt: past), ad: true), Gate.open);
      expect(g(ep(access: EpisodeAccess.premium, publishAt: past), premium: true), Gate.open);
    });

    test('premium unavailable never strands an episode', () {
      expect(g(ep(access: EpisodeAccess.premium, publishAt: past), avail: false), Gate.adOrPremium);
      expect(g(ep(publishAt: soon), avail: false), Gate.hidden);
    });

    test('early window: premium a day early, otherwise hidden', () {
      expect(g(ep(publishAt: soon)), Gate.premiumOnly);
      expect(g(ep(publishAt: soon), ad: true), Gate.premiumOnly);
      expect(g(ep(publishAt: soon), premium: true), Gate.open);
      expect(g(ep(publishAt: far), premium: true), Gate.hidden);
    });
  });

  group('streak', () {
    test('counts days in a row up to today or yesterday', () {
      final days = {'2026-12-01', '2026-12-02', '2026-12-03', '2026-12-04'};
      expect(computeStreak(days, DateTime(2026, 12, 4, 20)).current, 4);
      expect(computeStreak(days, DateTime(2026, 12, 5, 9)).current, 4, reason: 'today not watched yet');
      expect(computeStreak(days, DateTime(2026, 12, 6, 9)).current, 0);
    });

    test('best run and week dots', () {
      final days = {'2026-11-01', '2026-11-02', '2026-11-03', '2026-11-04', '2026-11-05', '2026-11-30', '2026-12-01'};
      final s = computeStreak(days, DateTime(2026, 12, 1, 10)); // Tuesday
      expect(s.current, 2);
      expect(s.best, 5);
      expect(s.todayIndex, 1);
      expect(s.week, [true, true, false, false, false, false, false]);
    });

    test('crosses month and year boundaries', () {
      final s = computeStreak({'2026-12-31', '2027-01-01'}, DateTime(2027, 1, 1));
      expect(s.current, 2);
    });
  });

  group('ad policy', () {
    test('break after every 3 completed episodes, respecting the gap', () {
      final p = AdBreakPolicy(every: 3, minGap: const Duration(minutes: 3));
      p.onEpisodeCompleted();
      p.onEpisodeCompleted();
      expect(p.isDue(now: now, isPremium: false), isFalse);
      p.onEpisodeCompleted();
      expect(p.isDue(now: now, isPremium: false), isTrue);
      expect(p.isDue(now: now, isPremium: true), isFalse);
      p.onShown(now);
      for (var i = 0; i < 3; i++) {
        p.onEpisodeCompleted();
      }
      expect(p.isDue(now: now.add(const Duration(minutes: 1)), isPremium: false), isFalse);
      expect(p.isDue(now: now.add(const Duration(minutes: 4)), isPremium: false), isTrue);
    });

    test('shorts native ad slots every 6 clips', () {
      final slots = [
        for (var i = 0; i < 21; i++)
          if (isShortsAdSlot(i, 6)) i,
      ];
      expect(slots, [6, 13, 20]);
      expect(shortsClipIndex(7, 6), 6);
      expect(shortsClipIndex(5, 6), 5);
    });

    test('retry backoff grows and caps', () {
      expect(adRetryDelay(0), const Duration(seconds: 5));
      expect(adRetryDelay(2), const Duration(seconds: 20));
      expect(adRetryDelay(20), const Duration(minutes: 5));
    });
  });

  group('links', () {
    test('custom scheme', () {
      expect(parseLink(Uri.parse('kahani://episode/mahabharat-untold-09'))?.episodeId, 'mahabharat-untold-09');
      expect(parseLink(Uri.parse('kahani://code/K482'))?.code, 'K482');
      expect(parseLink(Uri.parse('kahani://code/k482'))?.code, 'K482');
      expect(parseLink(Uri.parse('kahani://series/last-train'))?.seriesId, 'last-train');
      expect(parseLink(Uri.parse('kahani://nope/x')), isNull);
    });

    test('https share links', () {
      expect(parseLink(Uri.parse('https://kahani.app/k482'))?.code, 'K482');
      expect(parseLink(Uri.parse('https://kahani.app/e/last-train-02'))?.episodeId, 'last-train-02');
      expect(parseLink(Uri.parse('https://kahani.app/last-train-02'))?.episodeId, 'last-train-02');
      expect(parseLink(Uri.parse('https://kahani.app/')), isNull);
    });

    test('app code normalisation', () {
      expect(normalizeAppCode('k-482'), 'K482');
      expect(normalizeAppCode('482'), 'K482');
      expect(normalizeAppCode('karna'), isNull);
    });
  });

  test('duration format', () {
    expect(formatDuration(const Duration(seconds: 108)), '1:48');
    expect(formatDuration(const Duration(seconds: 45)), '0:45');
    expect(formatDuration(const Duration(hours: 1, seconds: 5)), '1:00:05');
  });
}
