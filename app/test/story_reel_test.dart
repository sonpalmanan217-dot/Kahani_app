import 'package:flutter_test/flutter_test.dart';
import 'package:kahani/app/shell.dart';
import 'package:kahani/design/widgets/widgets.dart';
import 'package:kahani/l10n/strings.dart';
import 'package:kahani/models/models.dart';
import 'package:kahani/screens/home/story_reel.dart';
import 'package:kahani/screens/insta/from_insta_screen.dart';
import 'package:kahani/screens/player/player_screen.dart';
import 'package:kahani/screens/search/search_screen.dart';
import 'package:kahani/state/catalog.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'test_app.dart';

void main() {
  testWidgets('rapid picks keep one stable play target and settle on the last selection', (tester) async {
    await bootApp(tester, storage: returningViewer);
    await passSplash(tester);
    final reel = find.byType(StoryReel);
    final frames = tester.widget<StoryReel>(reel).frames;
    final card = tester.getRect(reel);
    final play = find.descendant(of: reel, matching: find.byType(KPlayButton));
    final target = tester.getRect(play);
    final art = find.descendant(of: reel, matching: find.byType(KImage));
    expect(find.descendant(of: reel, matching: find.byType(KenBurns)), findsNothing);
    const gutter = KSpace.gutter + 14;
    final width = (card.width - 2 * gutter) / frames.length;
    for (final index in [2, 4, 1, 3]) {
      await tester.tapAt(Offset(card.left + gutter + (index + 0.5) * width, card.bottom - 42));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 48));
      expect(tester.getRect(play), target);
      expect(art.evaluate().length, lessThanOrEqualTo(frames.length + 2));
    }
    await advance(tester, const Duration(milliseconds: 200));
    expect(art, findsNWidgets(frames.length + 1));
    expect(find.descendant(of: reel, matching: find.text(frames[3].titleFor('en'))), findsOneWidget);
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    expectNoErrors(tester);
    await shutDown(tester);
  });

  testWidgets('the two halves of the search pill open search and the matching reel independently', (tester) async {
    await bootApp(tester, storage: returningViewer);
    await passSplash(tester);
    await tester.tap(find.text(S.en.searchHint));
    await advance(tester);
    expect(find.byType(SearchScreen), findsOneWidget);
    Navigator.of(tester.element(find.byType(SearchScreen))).pop();
    await advance(tester);
    await tester.tap(find.text(S.en.reelCode));
    await advance(tester);
    expect(find.byType(SearchScreen), findsNothing);
    expect(find.text(S.en.reelCodeSub), findsOneWidget);
    await tester.enterText(find.byType(EditableText).last, 'k482');
    await tester.tap(find.text(S.en.openStory));
    await advance(tester, const Duration(seconds: 2));
    final part = tester.widget<FromInstaScreen>(find.byType(FromInstaScreen));
    expect(part.episodeId, 'mahabharat-untold-02');
    expectNoErrors(tester);
    await shutDown(tester);
  });

  test('editor leads, no repeated series, scheduled episodes stay invisible', () async {
    final repo = FileRepo();
    final catalog = Catalog(repository: repo);
    await catalog.load();
    final pick = catalog.episodeById('last-train-02')!;
    final ordered = catalog.forYou(['suspense', 'romance']);
    final frames = storyFrames(catalog, pick, [...ordered, ...ordered]);
    expect(frames.first, same(pick));
    expect(frames[1].id, 'monsoon-letters-01');
    expect(frames.map((e) => e.seriesId).toSet(), hasLength(5));
    expect(frames.skip(1).every((e) => catalog.firstEpisode(e.seriesId) == e), isTrue);
    expect(frames.every((e) => !e.publishAt.isAfter(catalog.now)), isTrue);
    expect(storyFrames(catalog, pick, catalog.byGenre('suspense')), [pick]);
  });

  testWidgets('scrub either way, save, replay the selected frame, and return', (tester) async {
    final prefs = await bootApp(tester, storage: returningViewer);
    await passSplash(tester);
    final reel = find.byType(StoryReel);
    final frames = tester.widget<StoryReel>(reel).frames;
    final rect = tester.getRect(reel);
    final strip = rect.bottomCenter - const Offset(0, 42);
    final width = (rect.width - 2 * KSpace.gutter - 28) / frames.length;
    final drag = await tester.startGesture(strip);
    await drag.moveBy(Offset(width * 2, 0));
    await tester.pump();
    await drag.moveBy(Offset(-width * 3, 0));
    await drag.up();
    await advance(tester);
    final selected = frames[1];
    expect(find.descendant(of: reel, matching: find.text(selected.titleFor('en'))), findsOneWidget);
    await tester.tap(find.descendant(of: reel, matching: find.byIcon(Icons.bookmark_border_rounded)));
    await advance(tester);
    expect(prefs.inMyList(selected.seriesId), isTrue);
    expect(find.byType(PlayerScreen), findsNothing);
    await tester.tapAt(rect.center);
    await advance(tester);
    expect(find.byType(PlayerScreen), findsOneWidget);
    expect(tester.widget<PlayerScreen>(find.byType(PlayerScreen)).episodeId, selected.id);
    Navigator.of(tester.element(find.byType(PlayerScreen))).pop();
    await advance(tester);
    await tester.drag(reel, const Offset(105, 0));
    await advance(tester);
    expect(find.text(S.en.todaysPick), findsOneWidget);
    expectNoErrors(tester);
    await shutDown(tester);
  });

  testWidgets('a fresh catalog can shrink the strip down to just the pick', (tester) async {
    await bootApp(tester, storage: returningViewer);
    await passSplash(tester);
    final reel = find.byType(StoryReel);
    final ctx = tester.element(find.byType(AppShell));
    final catalog = ctx.read<Catalog>();
    final pick = tester.widget<StoryReel>(reel).frames.first;
    await tester.drag(reel, const Offset(-105, 0));
    await advance(tester);
    catalog.setData(
      CatalogData(genres: catalog.genres, series: [catalog.seriesOf(pick)!], episodes: [pick], shorts: const []),
    );
    await advance(tester);
    expect(tester.widget<StoryReel>(reel).frames, [pick]);
    expect(find.text(S.en.todaysPick), findsOneWidget);
    expectNoErrors(tester);
    await shutDown(tester);
  });

  testWidgets('low memory swaps the artwork directly and keeps the scrubber usable', (tester) async {
    KPerf.debugSet(lowEnd: true);
    addTearDown(() => KPerf.debugSet());
    await bootApp(tester, storage: returningViewer);
    await passSplash(tester);
    final reel = find.byType(StoryReel);
    expect(find.descendant(of: reel, matching: find.byType(AnimatedSwitcher)), findsNothing);
    final frames = tester.widget<StoryReel>(reel).frames;
    await tester.tapAt(tester.getRect(reel).bottomCenter - const Offset(0, 42));
    await advance(tester);
    expect(find.descendant(of: reel, matching: find.text(frames[2].titleFor('en'))), findsOneWidget);
    expectNoErrors(tester);
    await shutDown(tester);
  });
}
