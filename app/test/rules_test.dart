import 'package:flutter_test/flutter_test.dart';
import 'package:kahani/models/models.dart';
import 'package:kahani/state/rules.dart';

Episode ep(String id, DateTime at, {bool premium = false, String? series, int? n, List<String> tags = const []}) =>
    Episode(
      id: id,
      page: 'katha_untold',
      title: id,
      videoUrl: 'https://example.com/$id.mp4',
      durationSec: 60,
      publishAt: at,
      premiumOnly: premium,
      seriesId: series,
      episodeNumber: n,
      tags: tags,
    );

void main() {
  final now = DateTime.utc(2026, 12, 5, 12);

  group('accessFor', () {
    test('released free episode is open', () {
      expect(
        accessFor(ep('a', now.subtract(const Duration(hours: 1))), now: now, isPremium: false, adUnlocked: false),
        EpisodeAccess.open,
      );
    });
    test('episode in the next 24h is locked for free, open early for premium or ad unlock', () {
      final e = ep('b', now.add(const Duration(hours: 10)));
      expect(accessFor(e, now: now, isPremium: false, adUnlocked: false), EpisodeAccess.lockedEarly);
      expect(accessFor(e, now: now, isPremium: true, adUnlocked: false), EpisodeAccess.openEarly);
      expect(accessFor(e, now: now, isPremium: false, adUnlocked: true), EpisodeAccess.openEarly);
    });
    test('episode beyond 24h is hidden', () {
      expect(
        accessFor(ep('c', now.add(const Duration(hours: 30))), now: now, isPremium: true, adUnlocked: true),
        EpisodeAccess.hidden,
      );
    });
    test('premium-only is locked unless premium, and free when Premium is switched off', () {
      final e = ep('d', now.subtract(const Duration(days: 1)), premium: true);
      expect(accessFor(e, now: now, isPremium: false, adUnlocked: false), EpisodeAccess.lockedPremium);
      expect(accessFor(e, now: now, isPremium: true, adUnlocked: false), EpisodeAccess.open);
      expect(accessFor(e, now: now, isPremium: false, adUnlocked: false, premiumEnabled: false), EpisodeAccess.open);
    });
  });

  test('todaysStory picks the newest released episode', () {
    final list = [
      ep('old', now.subtract(const Duration(days: 2))),
      ep('new', now.subtract(const Duration(hours: 2))),
      ep('future', now.add(const Duration(hours: 2))),
    ];
    expect(todaysStory(list, now)!.id, 'new');
  });

  test('series order and next episode', () {
    final list = [ep('s2', now, series: 'x', n: 2), ep('s1', now, series: 'x', n: 1), ep('s3', now, series: 'x', n: 3)];
    expect(seriesEpisodes(list, 'x').map((e) => e.id), ['s1', 's2', 's3']);
    expect(nextInSeries(list, list[1])!.id, 's2');
    expect(nextInSeries(list, list[2]), isNull);
  });

  test('Hinglish search tolerates spelling', () {
    final list = [
      ep('k', now, tags: ['kumbhkaran']),
      ep('s', now, tags: ['shiv']),
    ];
    expect(searchEpisodes(list, const [], 'Kumbhkaaran').map((e) => e.id), ['k']);
    expect(searchEpisodes(list, const [], 'SHIV').map((e) => e.id), ['s']);
    expect(searchEpisodes(list, const [], ''), isEmpty);
  });

  test('interstitial only between stories, after every 2 watched, not too often', () {
    final p = InterstitialPolicy(minGap: const Duration(minutes: 3), every: 2);
    expect(p.shouldShow(now: now, isPremium: false), isFalse, reason: 'nothing watched yet');
    p.onStoryWatched();
    expect(p.shouldShow(now: now, isPremium: false), isFalse, reason: 'only one watched');
    p.onStoryWatched();
    expect(p.shouldShow(now: now, isPremium: true), isFalse, reason: 'premium never sees ads');
    expect(p.shouldShow(now: now, isPremium: false), isTrue);
    p.onShown(now);
    p.onStoryWatched();
    p.onStoryWatched();
    expect(p.shouldShow(now: now.add(const Duration(minutes: 1)), isPremium: false), isFalse);
    expect(p.shouldShow(now: now.add(const Duration(minutes: 4)), isPremium: false), isTrue);
  });
}
