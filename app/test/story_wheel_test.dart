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
