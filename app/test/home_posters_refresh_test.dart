/// Home with the live launch catalog's shape (series without posters, every
/// part with one), pull-to-refresh, and the hero picture's ambient drift.
library;

import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kahani/data/content_repository.dart';
import 'package:kahani/design/widgets/widgets.dart';
import 'package:kahani/l10n/strings.dart';
import 'package:kahani/models/models.dart';
import 'package:kahani/screens/home/story_reel.dart';
import 'package:kahani/state/catalog.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'test_app.dart';

const _art = 'asset:assets/art/';

Episode _ep(String series, int n, String poster, {String? id}) => Episode(
  id: id ?? '$series-0$n',
  seriesId: series,
  episodeNumber: n,
  title: '$series part $n',
  titleEn: '$series part $n',
  videoUrl: 'https://media.example/hls/$series-$n/master.m3u8',
  durationSec: 90,
  publishAt: DateTime.utc(2026, 12, 1, n),
  poster: poster,
);

/// Two mythology series with `poster_url: ""`; every part has a poster,
/// listed out of order (part 2 before part 1).
CatalogData _launchCatalog({String firstPoster = '${_art}ep_mahabharat_untold_a.webp'}) => CatalogData(
  genres: const [Genre(id: 'mythology', title: 'पौराणिक', titleEn: 'Mythology')],
  series: const [
    Series(id: 'sahasrakavach', genre: 'mythology', title: 'सहस्रकवच', titleEn: 'Sahasrakavach'),
    Series(id: 'maihar-sharda', genre: 'mythology', title: 'मैहर शारदा', titleEn: 'Maihar Sharda', sortOrder: 1),
  ],
  episodes: [
    _ep('sahasrakavach', 2, '${_art}ep_mahabharat_untold_b.webp'),
    _ep('sahasrakavach', 1, firstPoster),
    _ep('sahasrakavach', 3, '${_art}ep_ramayan_setu_a.webp'),
    _ep('maihar-sharda', 1, '${_art}ep_bhakti_kathayein_a.webp'),
    _ep('maihar-sharda', 2, '${_art}ep_bhakti_kathayein_b.webp'),
    _ep('maihar-sharda', 3, '${_art}ep_itihas_ke_panne_a.webp'),
  ],
  shorts: const [],
);

class _Repo implements ContentRepository {
  _Repo(this.data);
  final CatalogData data;
  Completer<void>? hold;
  int calls = 0;

  @override
  Future<CatalogData> fetch() async {
    calls++;
    final gate = hold;
    if (gate != null) await gate.future;
    return data;
  }
}

void main() {
  group('posters', () {
    test('a series without a poster shows its first visible part\'s poster', () async {
      final data = _launchCatalog();
      final catalog = Catalog(repository: _Repo(data), freeOnly: true);
      addTearDown(catalog.dispose);
      await catalog.load();
      expect(catalog.seriesById('sahasrakavach')!.poster, '${_art}ep_mahabharat_untold_a.webp');
      expect(catalog.seriesById('maihar-sharda')!.poster, '${_art}ep_bhakti_kathayein_a.webp');
      expect(catalog.byGenre('mythology').map((s) => s.poster), everyElement(isNotEmpty));
      expect(catalog.forYou(['mythology']).map((s) => s.poster), everyElement(isNotEmpty));
      // Everything else about the series is unchanged, and the publisher's
      // data (what the offline cache saves) keeps its empty poster.
      expect(catalog.seriesById('maihar-sharda')!.titleEn, 'Maihar Sharda');
      expect(catalog.seriesById('maihar-sharda')!.sortOrder, 1);
      expect(data.series.map((s) => s.poster), everyElement(isEmpty));
    });

    test(
      'skips parts without a poster and parts that are not out; a part without one uses the series poster',
      () async {
        final base = _launchCatalog(firstPoster: '');
        final data = CatalogData(
          genres: base.genres,
          series: base.series,
          episodes: [
            ...base.episodes,
            // Not out yet: never the series' face.
            _ep(
              'maihar-sharda',
              0,
              '${_art}horror_house.webp',
              id: 'maihar-sharda-00',
            ).copyWith(publishAt: DateTime.utc(2099)),
          ],
          shorts: const [
            Short(id: 'clip-1', seriesId: 'sahasrakavach', episodeId: 'sahasrakavach-01', title: 'c', videoUrl: 'x'),
            Short(id: 'clip-2', seriesId: 'maihar-sharda', title: 'c', videoUrl: 'x'),
          ],
        );
        final catalog = Catalog(repository: _Repo(data), freeOnly: true);
        addTearDown(catalog.dispose);
        await catalog.load();
        expect(catalog.seriesById('sahasrakavach')!.poster, '${_art}ep_mahabharat_untold_b.webp');
        expect(catalog.seriesById('maihar-sharda')!.poster, '${_art}ep_bhakti_kathayein_a.webp');
        final first = catalog.episodeById('sahasrakavach-01')!;
        expect(first.poster, '${_art}ep_mahabharat_untold_b.webp');
        expect(first.access, EpisodeAccess.free);
        expect(first.titleEn, 'sahasrakavach part 1');
        expect(catalog.firstEpisode('sahasrakavach')!.id, 'sahasrakavach-01');
        expect(catalog.shortById('clip-1')!.poster, '${_art}ep_mahabharat_untold_b.webp');
        expect(catalog.shortById('clip-2')!.poster, '${_art}ep_bhakti_kathayein_a.webp');
      },
    );

    test('a series with no art anywhere stays empty (the placeholder), and own posters always win', () async {
      final catalog = Catalog(
        repository: _Repo(
          CatalogData(
            genres: const [Genre(id: 'mythology', title: 'm', titleEn: 'M')],
            series: const [
              Series(id: 'bare', genre: 'mythology', title: 'Bare'),
              Series(id: 'own', genre: 'mythology', title: 'Own', poster: '${_art}series_space_60.webp'),
            ],
            episodes: [_ep('bare', 1, ''), _ep('own', 1, '${_art}ep_space_60_a.webp'), _ep('own', 2, '')],
            shorts: const [],
          ),
        ),
      );
      addTearDown(catalog.dispose);
      await catalog.load();
      expect(catalog.seriesById('bare')!.poster, isEmpty);
      expect(catalog.episodeById('bare-01')!.poster, isEmpty);
      expect(catalog.seriesById('own')!.poster, '${_art}series_space_60.webp');
      expect(catalog.episodeById('own-01')!.poster, '${_art}ep_space_60_a.webp');
      expect(catalog.episodeById('own-02')!.poster, '${_art}series_space_60.webp');
    });

    testWidgets('Home: "Mythology for you" and every other card show art', (tester) async {
      await bootApp(tester, storage: returningViewer, repository: _Repo(_launchCatalog()));
      await passSplash(tester);
      expect(find.text(S.en.genreForYou('Mythology')), findsOneWidget);
      final shelf = find.ancestor(of: find.text('Sahasrakavach').last, matching: find.byType(ListView)).first;
      await tester.ensureVisible(shelf);
      await advance(tester);
      final images = find.byType(KImage);
      expect(images, findsWidgets);
      for (final image in tester.widgetList<KImage>(images)) {
        expect(image.source, isNotEmpty);
      }
      expectNoErrors(tester);
      await shutDown(tester);
    });
  });

  group('pull to refresh', () {
    testWidgets('one indicator, in a gap above the header, and the page settles back', (tester) async {
      final repo = _Repo(_launchCatalog());
      await bootApp(tester, storage: returningViewer, repository: repo);
      await passSplash(tester);
      final logo = find.byType(KahaniLogo).first;
      final top = tester.getRect(logo).top;
      final before = repo.calls;
      repo.hold = Completer<void>();

      final pull = await tester.startGesture(tester.getCenter(find.byType(StoryReel)));
      for (var i = 0; i < 12; i++) {
        await pull.moveBy(const Offset(0, 20));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await pull.up();
      await advance(tester, const Duration(milliseconds: 600));

      expect(repo.calls, before + 1);
      final indicator = find.byKey(const ValueKey('k-refresh'));
      expect(indicator, findsOneWidget);
      expect(find.byType(RefreshIndicator), findsNothing);
      expect(find.byType(EmberSweep), findsNothing, reason: 'no second loader');
      final disc = tester.getRect(indicator);
      final header = tester.getRect(logo);
      expect(disc.bottom, lessThanOrEqualTo(header.top), reason: 'never over the header');
      expect(disc.top, greaterThanOrEqualTo(tester.getTopLeft(find.byType(CustomScrollView).first).dy - 1));
      expect(header.top - top, closeTo(KRefreshSliver.extent, 1), reason: 'the content waits below the gap');

      repo.hold!.complete();
      repo.hold = null;
      await advance(tester, const Duration(seconds: 2));
      expect(indicator, findsNothing);
      expect(tester.getRect(logo).top, closeTo(top, 0.5), reason: 'back in place, no jump');
      expectNoErrors(tester);
      await shutDown(tester);
    });

    testWidgets('offline: a pull does not also spin the banner\'s Retry', (tester) async {
      final repo = _Repo(_launchCatalog());
      await bootApp(tester, storage: returningViewer, repository: repo);
      await passSplash(tester);
      final catalog = tester.element(find.byType(StoryReel)).read<Catalog>();
      final failing = Completer<void>();
      repo.hold = failing;
      unawaited(catalog.refresh());
      failing.completeError(StateError('offline'));
      await advance(tester);
      expect(catalog.offline, isTrue);
      expect(find.text(S.en.offlineBanner), findsOneWidget);

      repo.hold = Completer<void>();
      unawaited(catalog.refresh());
      await advance(tester, const Duration(milliseconds: 300));
      expect(catalog.loading, isTrue);
      expect(find.byType(EmberSweep), findsNothing);
      repo.hold!.complete();
      repo.hold = null;
      await advance(tester);
      expectNoErrors(tester);
      await shutDown(tester);
    });

    testWidgets('no pull-to-refresh while the first load shows the skeleton', (tester) async {
      final repo = _Repo(_launchCatalog())..hold = Completer<void>();
      await bootApp(tester, storage: returningViewer, repository: repo);
      await passSplash(tester);
      await advance(tester, const Duration(seconds: 4));
      expect(find.byType(Shimmer), findsWidgets, reason: 'the skeleton is the loader');
      expect(find.byType(KRefreshSliver, skipOffstage: false), findsNothing);
      repo.hold!.complete();
      repo.hold = null;
      await advance(tester, const Duration(seconds: 2));
      expect(find.byType(StoryReel), findsOneWidget);
      expect(find.byType(KRefreshSliver, skipOffstage: false), findsOneWidget);
      expectNoErrors(tester);
      await shutDown(tester);
    });
  });

  group('hero drift', () {
    Matrix4? driftOf(WidgetTester tester, Finder drift) {
      final inner = tester.renderObject(find.descendant(of: drift, matching: find.byType(RepaintBoundary)).first);
      final layer = inner.parent!.debugLayer;
      final clip = layer?.firstChild;
      return clip is ClipRectLayer ? (clip.firstChild! as TransformLayer).transform : null;
    }

    testWidgets('the reel picture drifts slowly; caption, play and Save stay put', (tester) async {
      await bootApp(tester, storage: returningViewer, repository: _Repo(_launchCatalog()));
      await passSplash(tester);
      final reel = find.byType(StoryReel);
      final drift = find.descendant(of: reel, matching: find.byType(AmbientDrift));
      expect(drift, findsOneWidget);
      // Only the picture is inside it.
      expect(find.descendant(of: drift, matching: find.byType(KPlayButton)), findsNothing);
      expect(find.descendant(of: drift, matching: find.byType(Text)), findsNothing);
      final play = tester.getRect(find.descendant(of: reel, matching: find.byType(KPlayButton)));
      final a = driftOf(tester, drift);
      await advance(tester, const Duration(seconds: 3));
      final b = driftOf(tester, drift);
      expect(a, isNotNull);
      expect(b, isNotNull);
      expect(a, isNot(equals(b)));
      expect(tester.getRect(find.descendant(of: reel, matching: find.byType(KPlayButton))), play);
      expectNoErrors(tester);
      await shutDown(tester);
    });

    testWidgets('reduce motion: the picture holds still', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
        disableAnimations: true,
      );
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      await bootApp(tester, storage: returningViewer, repository: _Repo(_launchCatalog()));
      await passSplash(tester);
      final drift = find.descendant(of: find.byType(StoryReel), matching: find.byType(AmbientDrift));
      expect(drift, findsOneWidget);
      expect(driftOf(tester, drift), isNull);
      expectNoErrors(tester);
      await shutDown(tester);
    });

    test('never shows an edge: the drifted picture always covers its box', () {
      const size = Size(358, 265);
      for (var ms = 0; ms < 28000; ms += 250) {
        final m = AmbientDrift.transformAt(Duration(milliseconds: ms), AmbientDrift.defaultPeriod, 0.05, size);
        final r = MatrixUtils.transformRect(m, Offset.zero & size);
        expect(r.left, lessThanOrEqualTo(0), reason: '$ms');
        expect(r.top, lessThanOrEqualTo(0), reason: '$ms');
        expect(r.right, greaterThanOrEqualTo(size.width), reason: '$ms');
        expect(r.bottom, greaterThanOrEqualTo(size.height), reason: '$ms');
        expect(r.width / size.width, inInclusiveRange(1.0, 1.051), reason: '$ms');
      }
    });

    Widget lone({bool offstage = false}) => Directionality(
      textDirection: TextDirection.ltr,
      child: Offstage(
        offstage: offstage,
        child: const Center(
          child: SizedBox(
            width: 200,
            height: 120,
            child: AmbientDrift(child: ColoredBox(color: Color(0xFF884422))),
          ),
        ),
      ),
    );

    /// Lets the throttle's timer run without drawing a frame, then reports
    /// whether anything asked for one.
    Future<bool> asksForFrameWithin(WidgetTester tester, Duration d) async {
      expect(tester.binding.hasScheduledFrame, isFalse);
      await tester.binding.delayed(d);
      return tester.binding.hasScheduledFrame;
    }

    testWidgets('rests when not painted (offstage), so a hidden Home costs no frames', (tester) async {
      await tester.pumpWidget(lone());
      await tester.pump(const Duration(milliseconds: 16));
      expect(await asksForFrameWithin(tester, AmbientDrift.tickEvery), isTrue);
      await tester.pumpWidget(lone(offstage: true));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 50));
      expect(await asksForFrameWithin(tester, const Duration(milliseconds: 200)), isFalse);
      await tester.pumpWidget(lone());
      await tester.pump(const Duration(milliseconds: 16));
      expect(await asksForFrameWithin(tester, AmbientDrift.tickEvery), isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(tester.binding.transientCallbackCount, 0);
    });

    testWidgets('throttled: about 24 paints a second, not one per frame', (tester) async {
      await tester.pumpWidget(lone());
      final drift = find.byType(AmbientDrift);
      // Right after a paint nothing is asked for; the next paint comes
      // [tickEvery] later.
      expect(await asksForFrameWithin(tester, AmbientDrift.tickEvery - const Duration(milliseconds: 2)), isFalse);
      expect(await asksForFrameWithin(tester, const Duration(milliseconds: 2)), isTrue);
      await tester.pump();

      // A 60 Hz display for one second: one paint every third frame.
      var last = driftOf(tester, drift);
      var paints = 0;
      for (var i = 0; i < 60; i++) {
        await tester.pump(const Duration(microseconds: 16667));
        final now = driftOf(tester, drift);
        if (now != last) paints++;
        last = now;
      }
      expect(paints, inInclusiveRange(18, 25));
      // The phase follows the frame clock, not the paint count: a shuttle
      // painted at the same moment agrees exactly.
      expect(
        last,
        AmbientDrift.transformAt(
          SchedulerBinding.instance.currentSystemFrameTimeStamp,
          AmbientDrift.defaultPeriod,
          0.05,
          const Size(200, 120),
        ),
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });

    testWidgets('scrolled off screen on Home: no frames until it scrolls back', (tester) async {
      await bootApp(tester, storage: returningViewer);
      await passSplash(tester);
      final drift = find.descendant(of: find.byType(StoryReel), matching: find.byType(AmbientDrift));
      expect(drift, findsOneWidget);
      final position = Scrollable.of(tester.element(drift)).position;
      final before = driftOf(tester, drift);

      position.jumpTo(position.maxScrollExtent);
      await advance(tester, const Duration(milliseconds: 500));
      expect(find.byType(StoryReel), findsOneWidget, reason: 'still built and painted inside its sliver');
      final viewport = tester.getRect(find.byType(CustomScrollView).first);
      expect(tester.getRect(drift).bottom, lessThan(viewport.top));
      final resting = driftOf(tester, drift);
      expect(resting, isNot(equals(before)));
      expect(await asksForFrameWithin(tester, const Duration(milliseconds: 100)), isFalse);
      await advance(tester, const Duration(milliseconds: 300));
      expect(driftOf(tester, drift), resting, reason: 'not repainted while out of view');

      // Back in view: the scroll wakes it, and it drifts again.
      position.jumpTo(0);
      await tester.pump();
      expect(tester.binding.hasScheduledFrame, isTrue);
      await advance(tester, const Duration(milliseconds: 200));
      expect(driftOf(tester, drift), isNot(equals(resting)));
      expect(await asksForFrameWithin(tester, AmbientDrift.tickEvery), isTrue);
      expectNoErrors(tester);
      await shutDown(tester);
    });
  });
}
