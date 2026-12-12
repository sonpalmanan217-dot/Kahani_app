import 'package:flutter_test/flutter_test.dart';
import 'package:kahani/app/shell.dart';
import 'package:kahani/design/widgets/widgets.dart';
import 'package:kahani/l10n/strings.dart';
import 'package:kahani/models/models.dart';
import 'package:kahani/screens/home/story_wheel.dart';
import 'package:kahani/screens/player/player_screen.dart';
import 'package:kahani/screens/series/series_screen.dart';
import 'package:kahani/state/catalog.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'test_app.dart';

void main() {
  const s = S.en;

  String title(WidgetTester tester) => tester.widget<KDisplayText>(find.byType(KDisplayText)).text;

  testWidgets('saving confirms in place and leaves the next spin available', (tester) async {
    await bootApp(tester, storage: returningViewer);
    await passSplash(tester);
    await tester.ensureVisible(find.byType(SurpriseMe));
    await tester.pump();
    await tester.tap(find.byType(SurpriseMe));
    await advance(tester);
    final wheel = find.byType(PageView);
    final initialPosition = tester.getRect(wheel);
    await tester.tap(find.byIcon(Icons.bookmark_border_rounded));
    await tester.pump();
    expect(find.text(s.addedToMyList), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
    expect(tester.getRect(wheel), initialPosition);
    await tester.tap(find.byIcon(Icons.bookmark_rounded));
    await tester.pump();
    expect(find.text(s.removedFromMyList), findsOneWidget);
    expect(tester.getRect(wheel), initialPosition);
    final before = title(tester);
    await tester.tap(find.text(s.spinAgain));
    await tester.pump();
    expect(find.text(s.removedFromMyList), findsNothing);
    await advance(tester);
    expect(title(tester), isNot(before));
    expectNoErrors(tester);
    await shutDown(tester);
  });

  testWidgets('a spin commits one title and cannot save or play a passing poster', (tester) async {
    await bootApp(tester, storage: returningViewer);
    await passSplash(tester);
    await tester.ensureVisible(find.byType(SurpriseMe));
    await tester.pump();
    await tester.tap(find.byType(SurpriseMe));
    await advance(tester);
    final before = title(tester);
    final changes = [before];
    final save = find.byIcon(Icons.bookmark_border_rounded);
    final play = find.byType(KButton).first;
    expect(save.hitTestable(), findsOneWidget);
    expect(play.hitTestable(), findsOneWidget);
    await tester.tap(find.text(s.spinAgain));
    await tester.pump();
    expect(save.hitTestable(), findsNothing);
    expect(play.hitTestable(), findsNothing);
    for (var i = 0; i < 45; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      final selected = title(tester);
      if (changes.last != selected) changes.add(selected);
    }
    expect(changes, hasLength(2));
    expect(changes.last, isNot(before));
    expect(save.hitTestable(), findsOneWidget);
    expect(play.hitTestable(), findsOneWidget);
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    expectNoErrors(tester);
    await shutDown(tester);
  });

  testWidgets('a drag can interrupt a spin and the landing poster opens the matching story', (tester) async {
    await bootApp(tester, storage: returningViewer);
    await passSplash(tester);
    final catalog = tester.element(find.byType(AppShell)).read<Catalog>();
    await tester.ensureVisible(find.byType(SurpriseMe));
    await tester.pump();
    await tester.tap(find.byType(SurpriseMe));
    await advance(tester);
    await tester.tap(find.text(s.spinAgain));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 190));
    await tester.drag(find.byType(PageView), const Offset(145, 0));
    await advance(tester);
    final selectedTitle = title(tester);
    final story = catalog.series.singleWhere((item) => item.titleFor('en') == selectedTitle);
    final poster = find.ancestor(of: find.text(s.fullSeries), matching: find.byType(Pressable));
    expect(tester.getCenter(poster).dx, closeTo(tester.getCenter(find.byType(PageView)).dx, 1));
    await tester.tap(poster);
    await advance(tester);
    expect(tester.widget<SeriesScreen>(find.byType(SeriesScreen)).seriesId, story.id);
    expectNoErrors(tester);
    await shutDown(tester);
  });

  testWidgets('the wheel continues a partially watched episode, even after a catalog refresh', (tester) async {
    final prefs = await bootApp(tester, storage: returningViewer);
    await passSplash(tester);
    final ctx = tester.element(find.byType(AppShell));
    final catalog = ctx.read<Catalog>();
    final episode = catalog.episodeById('mahabharat-untold-02')!;
    await tester.ensureVisible(find.byType(SurpriseMe));
    await tester.pump();
    await tester.tap(find.byType(SurpriseMe));
    await advance(tester);
    final series = catalog.seriesOf(episode)!;
    catalog.setData(
      CatalogData(genres: catalog.genres, series: [series], episodes: catalog.episodesOf(series.id), shorts: const []),
    );
    await advance(tester);
    expect(find.text(s.playEpisode(1)), findsOneWidget);
    prefs.saveProgress(episode.id, const Duration(seconds: 15));
    await advance(tester);
    await tester.tap(find.text(s.continueEpisode(2)));
    await advance(tester);
    expect(tester.widget<PlayerScreen>(find.byType(PlayerScreen)).episodeId, episode.id);
    expectNoErrors(tester);
    await shutDown(tester);
  });

  testWidgets('spin, swipe back, save and open the right series', (tester) async {
    final prefs = await bootApp(tester, storage: returningViewer);
    await passSplash(tester);
    final catalog = tester.element(find.byType(AppShell)).read<Catalog>();
    await tester.ensureVisible(find.byType(SurpriseMe));
    await tester.pump();
    await tester.tap(find.byType(SurpriseMe));
    await advance(tester);
    final first = title(tester);
    await tester.tap(find.text(s.spinAgain));
    await advance(tester);
    final second = title(tester);
    expect(second, isNot(first));
    await tester.drag(find.byType(PageView), const Offset(154, 0));
    await advance(tester);
    final chosen = title(tester);
    expect(chosen, isNot(second));
    final id = catalog.series.singleWhere((x) => x.titleFor('en') == chosen).id;
    await tester.tap(find.byIcon(Icons.bookmark_border_rounded));
    await advance(tester);
    expect(prefs.inMyList(id), isTrue);
    await tester.tap(find.text(s.fullSeries));
    await advance(tester);
    expect(tester.widget<SeriesScreen>(find.byType(SeriesScreen)).seriesId, id);
    await shutDown(tester);
  });

  testWidgets('narrow screen, big type, reduced motion; withdrawal while browsing', (tester) async {
    await bootApp(tester, storage: returningViewer);
    tester.view.physicalSize = const Size(900, 1860);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await passSplash(tester);
    final catalog = tester.element(find.byType(AppShell)).read<Catalog>();
    await tester.ensureVisible(find.byType(SurpriseMe));
    await tester.pump();
    await tester.tap(find.byType(SurpriseMe));
    await advance(tester);
    expect(find.text(s.spinAgain).hitTestable(), findsOneWidget);
    final wheel = find.byType(PageView);
    final frame = tester.getRect(wheel);
    await tester.tap(find.byIcon(Icons.bookmark_border_rounded));
    await tester.pump();
    expect(tester.getRect(wheel), frame);
    await advance(tester, const Duration(milliseconds: 2100));
    expect(find.text(s.addedToMyList), findsNothing);
    expect(tester.getRect(wheel), frame);
    final original = title(tester);
    await tester.tap(find.text(s.spinAgain));
    await tester.pump();
    expect(title(tester), isNot(original));
    final keep = catalog.series.last;
    catalog.setData(
      CatalogData(genres: catalog.genres, series: [keep], episodes: catalog.episodesOf(keep.id), shorts: const []),
    );
    await advance(tester);
    expect(title(tester), keep.titleFor('en'));
    expect(find.text(s.spinAgain), findsNothing);
    catalog.setData(CatalogData.empty);
    await advance(tester);
    expect(find.text(s.seriesNotFound), findsOneWidget);
    expectNoErrors(tester);
    await shutDown(tester);
  });
}
