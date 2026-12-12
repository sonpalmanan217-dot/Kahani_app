import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kahani/data/content_repository.dart';
import 'package:kahani/models/models.dart';
import 'package:kahani/state/catalog.dart';

void main() {
  final raw = File('assets/demo_feed.json').readAsStringSync();
  final now = DateTime.utc(2027, 1, 10, 9);
  final data = DemoContentRepository.parseDemoFeed(raw, now);

  test('demo feed parses with genres, series, episodes and shorts', () {
    expect(data.genres.length, greaterThanOrEqualTo(9));
    expect(data.series.length, greaterThanOrEqualTo(8));
    expect(data.episodes.length, greaterThanOrEqualTo(30));
    expect(data.shorts.length, greaterThanOrEqualTo(8));
    final genreIds = data.genres.map((g) => g.id).toSet();
    for (final s in data.series) {
      expect(genreIds, contains(s.genre), reason: s.id);
      expect(s.poster, startsWith('asset:assets/art/'));
    }
    final seriesIds = data.series.map((s) => s.id).toSet();
    for (final e in data.episodes) {
      expect(seriesIds, contains(e.seriesId), reason: e.id);
      expect(e.videoUrl, startsWith('https://'));
    }
    for (final s in data.shorts) {
      expect(seriesIds, contains(s.seriesId), reason: s.id);
    }
  });

  test('art referenced by the demo feed exists', () {
    final paths = {
      ...data.genres.map((g) => g.art),
      ...data.series.map((s) => s.poster),
      ...data.episodes.map((e) => e.poster),
      ...data.shorts.map((s) => s.poster),
    };
    for (final p in paths) {
      expect(File(p.substring('asset:'.length)).existsSync(), isTrue, reason: p);
    }
  });

  test('dates are shifted so the newest episode is around now', () {
    final latest = data.episodes.map((e) => e.publishAt).reduce((a, b) => a.isAfter(b) ? a : b);
    expect(latest.isAfter(now), isTrue, reason: 'one scheduled episode (hidden until then)');
    expect(latest.difference(now).inHours, lessThan(24));
  });

  test('episode JSON round-trips', () {
    final e = data.episodes.firstWhere((e) => e.appCode == 'K482');
    final back = Episode.fromJson(e.toJson());
    expect(back.titleEn, "Shakuni's Dice");
    expect(back.partLabelFor('en'), 'Part 2');
    expect(back.partLabelFor('hi'), 'भाग 2');
    expect(back.access, EpisodeAccess.free);
    expect(back.fromInstagram, isTrue);
    expect(back.publishAt, e.publishAt);
  });

  test('series exclusive flag parses (missing = false) and round-trips', () {
    final s = Series.fromJson({'id': 'x', 'genre': 'g', 'title': 't', 'exclusive': true});
    expect(s.exclusive, isTrue);
    expect(Series.fromJson(s.toJson()).exclusive, isTrue);
    expect(Series.fromJson({'id': 'y', 'genre': 'g', 'title': 't'}).exclusive, isFalse);
  });

  test('language pick falls back to the other language', () {
    const g = Genre(id: 'x', title: 'पौराणिक', titleEn: '');
    expect(g.titleFor('en'), 'पौराणिक');
    expect(g.labelFor('hi'), 'पौराणिक');
  });

  group('catalog', () {
    final catalog = Catalog(repository: DemoContentRepository(), clock: () => now)..setData(data);

    test('app code lookup is forgiving', () {
      expect(catalog.byCode('K482')?.titleEn, "Shakuni's Dice");
      expect(catalog.byCode(' k 482 ')?.id, 'mahabharat-untold-02');
      expect(catalog.byCode('482')?.id, 'mahabharat-untold-02');
      expect(catalog.byCode('K999'), isNull);
    });

    test('search finds code match, series and Hinglish spellings', () {
      final r = catalog.search('K479');
      expect(r.codeMatch?.titleEn, 'The Missing Passenger');
      expect(catalog.search('karna').episodes.map((e) => e.titleEn), contains("Karna's Last Gift"));
      expect(catalog.search('mahabharata').series.map((s) => s.id), contains('mahabharat-untold'));
      expect(catalog.search('रावण').episodes, isNotEmpty);
      expect(catalog.search('  ').isEmpty, isTrue);
    });

    test('series order, next episode and counts', () {
      final eps = catalog.episodesOf('mahabharat-untold');
      expect(eps.first.episodeNumber, 1);
      expect(eps.length, 11, reason: 'part 12 is scheduled, so hidden');
      expect(catalog.nextAfter(eps[8])?.titleEn, "Bhishma's Bed of Arrows");
      expect(catalog.episodeCount(catalog.seriesById('mahabharat-untold')!), 40);
    });

    test('episodes not out yet are hidden from everyone (no early access)', () {
      final scheduled = data.episodes.where((e) => e.publishAt.isAfter(now)).toList();
      expect(scheduled.map((e) => e.id), ['mahabharat-untold-12']);
      expect(catalog.episodeById('mahabharat-untold-12'), isNull);
      expect(catalog.episodes.every((e) => !e.publishAt.isAfter(now)), isTrue);
    });

    test('from-instagram row only has released part 2s with codes', () {
      final row = catalog.fromInstagram;
      expect(row, isNotEmpty);
      expect(row.every((e) => e.hasCode && e.fromInstagram), isTrue);
      expect(row.map((e) => e.appCode), containsAll(['K482', 'K479', 'K475']));
    });

    test('for-you puts picked genres first', () {
      final list = catalog.forYou(['horror', 'facts']);
      expect(list.first.genre, 'horror');
      expect(list[1].genre, 'facts');
      expect(catalog.todaysPick(['romance'])?.seriesId, 'monsoon-letters');
    });
  });
}
