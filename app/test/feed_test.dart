import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kahani/data/content_repository.dart';
import 'package:kahani/models/models.dart';
import 'package:kahani/state/rules.dart';
import 'package:kahani/ui/actions.dart';

void main() {
  test('demo feed parses and is shifted so a story is out today and one is early', () {
    final now = DateTime.utc(2027, 3, 1, 9);
    final c = DemoContentRepository.parseDemoFeed(File('assets/demo_feed.json').readAsStringSync(), now);
    expect(c.series, isNotEmpty);
    expect(c.episodes.length, greaterThan(5));
    expect(c.episodes.every((e) => PageInfo.all.any((p) => p.id == e.page)), isTrue);
    final today = todaysStory(c.episodes, now)!;
    expect(now.difference(today.publishAt).inHours, lessThan(24));
    expect(
      c.episodes.any((e) => accessFor(e, now: now, isPremium: false, adUnlocked: false) == EpisodeAccess.lockedEarly),
      isTrue,
    );
  });

  test('catalog json round trip', () {
    final c = DemoContentRepository.parseDemoFeed(
      File('assets/demo_feed.json').readAsStringSync(),
      DateTime.now().toUtc(),
    );
    final again = Catalog.fromJson(c.toJson());
    expect(again.episodes.first.title, c.episodes.first.title);
    expect(again.episodes.first.publishAt, c.episodes.first.publishAt);
    expect(again.episodes.first.videoUrl, startsWith('https://'));
    expect(again.episodes.first.aspectRatio, closeTo(9 / 16, 0.01));
  });

  test('deep links resolve to an episode id', () {
    expect(episodeIdFromLink(Uri.parse('kahani://episode/ramayan-01')), 'ramayan-01');
    expect(episodeIdFromLink(Uri.parse('https://kahani.app.link/e/devi-02')), 'devi-02');
    expect(episodeIdFromLink(Uri.parse('https://example.com/?episode=shiv-01')), 'shiv-01');
    expect(episodeIdFromLink(Uri.parse('https://example.com/about')), isNull);
  });
}
