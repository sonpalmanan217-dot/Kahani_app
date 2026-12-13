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

Episode part(int n, {EpisodeAccess access = EpisodeAccess.ad, String series = 's', DateTime? publishAt}) => Episode(
  id: '$series-$n',
  seriesId: series,
  episodeNumber: n,
  title: 't',
  videoUrl: 'https://x/v.mp4',
  durationSec: 100,
  publishAt: publishAt ?? DateTime.utc(2026, 1, 1),
  access: access,
);

void main() {
  final now = DateTime.utc(2026, 12, 5, 12);

  group('adUnlockBatch', () {
    // 1-2 free, 3-5 ad, 6 free, 7 ad, 8 premium, 9 ad (out tomorrow); plus another series.
    final eps = [
      part(1, access: EpisodeAccess.free),
      part(2, access: EpisodeAccess.free),
      part(3),
      part(4),
      part(5),
      part(6, access: EpisodeAccess.free),
      part(7),
      part(8, access: EpisodeAccess.premium),
      part(9, publishAt: now.add(const Duration(hours: 5))),
      part(4, series: 'other'),
    ];
    List<String> batch(int from, {int count = 3}) => adUnlockBatch(
      eps.firstWhere((e) => e.id == 's-$from'),
      eps.reversed, // order comes from the episode number
      count: count,
      now: now,
    ).map((e) => e.id).toList();

    test('the tapped part plus the next ad parts of the same series', () {
      expect(batch(3), ['s-3', 's-4', 's-5']);
      expect(batch(4), ['s-4', 's-5', 's-7'], reason: 'free part 6 is skipped and does not count');
    });

    test('never Premium parts or parts not out yet; fewer near the end', () {
      expect(batch(5, count: 10), ['s-5', 's-7']);
      expect(batch(7), ['s-7']);
    });

    test('count 1 (or less) unlocks only the tapped part', () {
      expect(batch(3, count: 1), ['s-3']);
      expect(batch(3, count: 0), ['s-3']);
    });
  });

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

    test('premium unavailable: a Premium part is hidden, never offered for an ad the server refuses', () {
      expect(g(ep(access: EpisodeAccess.premium, publishAt: past), avail: false), Gate.hidden);
      expect(g(ep(access: EpisodeAccess.premium, publishAt: past), avail: false), isNot(Gate.adOrPremium));
      // Ad parts still take an ad; Premium still opens everything that is out.
      expect(g(ep(access: EpisodeAccess.ad, publishAt: past), avail: false), Gate.adOrPremium);
      expect(g(ep(access: EpisodeAccess.premium, publishAt: past), avail: false, premium: true), Gate.open);
      expect(g(ep(publishAt: soon), avail: false), Gate.hidden);
    });

    group('exclusive series', () {
      Gate x(Episode e, {bool premium = false, bool ad = false, bool avail = true}) =>
          gateFor(e, now: now, isPremium: premium, unlockedByAd: ad, premiumAvailable: avail, exclusive: true);

      test('every part is Premium-only, whatever its access', () {
        for (final a in EpisodeAccess.values) {
          expect(
            x(ep(access: a, publishAt: past)),
            Gate.premiumOnly,
            reason: a.name,
          );
          expect(
            x(ep(access: a, publishAt: past), premium: true),
            Gate.open,
            reason: a.name,
          );
        }
      });

      test('an ad unlock never opens it', () {
        for (final a in EpisodeAccess.values) {
          expect(
            x(ep(access: a, publishAt: past), ad: true),
            Gate.premiumOnly,
            reason: a.name,
          );
        }
      });

      test('Premium switched off: hidden (the server never opens them without Premium)', () {
        for (final a in EpisodeAccess.values) {
          expect(
            x(ep(access: a, publishAt: past), avail: false),
            Gate.hidden,
            reason: a.name,
          );
          expect(
            x(ep(access: a, publishAt: past), avail: false, ad: true),
            Gate.hidden,
            reason: a.name,
          );
        }
      });

      test('not out yet: hidden, Premium included', () {
        expect(x(ep(publishAt: soon)), Gate.hidden);
        expect(x(ep(publishAt: soon), premium: true), Gate.hidden);
        expect(x(ep(publishAt: soon), avail: false), Gate.hidden);
        expect(x(ep(publishAt: far), premium: true), Gate.hidden);
      });

      test('not exclusive: unchanged (free stays free)', () {
        expect(
          gateFor(ep(publishAt: past), now: now, isPremium: false, unlockedByAd: false, premiumAvailable: true),
          Gate.open,
        );
      });

      test('effectiveAccess', () {
        expect(effectiveAccess(ep(publishAt: past), exclusive: true), EpisodeAccess.premium);
        expect(effectiveAccess(ep(access: EpisodeAccess.ad, publishAt: past), exclusive: false), EpisodeAccess.ad);
      });
    });

    test('not out yet: hidden for everyone, Premium included (no early access)', () {
      for (final a in EpisodeAccess.values) {
        expect(
          g(ep(access: a, publishAt: soon)),
          Gate.hidden,
          reason: a.name,
        );
        expect(
          g(ep(access: a, publishAt: soon), ad: true),
          Gate.hidden,
          reason: a.name,
        );
        expect(
          g(ep(access: a, publishAt: soon), premium: true),
          Gate.hidden,
          reason: a.name,
        );
        expect(
          g(ep(access: a, publishAt: far), premium: true),
          Gate.hidden,
          reason: a.name,
        );
      }
      final oneSecond = now.add(const Duration(seconds: 1));
      expect(g(ep(publishAt: oneSecond), premium: true), Gate.hidden);
      expect(isScheduled(ep(publishAt: oneSecond), now), isTrue);
      // Out exactly now: plays.
      expect(g(ep(publishAt: now)), Gate.open);
      expect(isScheduled(ep(publishAt: now), now), isFalse);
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
