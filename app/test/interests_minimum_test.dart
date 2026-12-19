// Onboarding Interests: the picks needed to continue never exceed the genres
// that have a story to watch, so a launch catalog with one genre (only
// Mythology) is not a dead end that only Skip gets out of.
import 'package:flutter_test/flutter_test.dart';
import 'package:kahani/l10n/strings.dart';
import 'package:kahani/models/models.dart';
import 'package:kahani/screens/onboarding/interests_screen.dart';
import 'package:kahani/screens/onboarding/login_screen.dart';
import 'package:kahani/state/catalog.dart';
import 'package:provider/provider.dart';

import 'test_app.dart';

const s = S.en;

void main() {
  test('interestPicksNeeded: the preferred count, capped by the genres with stories', () {
    expect(interestPicksNeeded(available: 6, shown: 6), 1, reason: 'one pick is enough by default');
    expect(interestPicksNeeded(available: 1, shown: 6), 1);
    expect(interestPicksNeeded(available: 6, shown: 6, preferred: 2), 2);
    expect(interestPicksNeeded(available: 1, shown: 6, preferred: 2), 1, reason: 'only Mythology has stories');
    expect(interestPicksNeeded(available: 0, shown: 4, preferred: 2), 2, reason: 'no catalog yet: the bundled grid');
    expect(interestPicksNeeded(available: 0, shown: 1, preferred: 2), 1);
    expect(interestPicksNeeded(available: 0, shown: 0, preferred: 2), 0);
  });

  testWidgets('a catalog with only Mythology stories: one pick continues to Login', (tester) async {
    final prefs = await bootApp(tester);
    await passSplash(tester);
    expect(find.byType(InterestsScreen), findsOneWidget);

    // Every genre listed, but stories in Mythology only (an unfiltered
    // catalog lists empty genres too).
    final catalog = tester.element(find.byType(InterestsScreen)).read<Catalog>();
    final data = await FileRepo().fetch();
    final series = data.series.where((x) => x.genre == 'mythology').toList();
    expect(series, isNotEmpty);
    final ids = {for (final x in series) x.id};
    catalog.setData(
      CatalogData(
        genres: data.genres,
        series: series,
        episodes: data.episodes.where((e) => ids.contains(e.seriesId)).toList(),
        shorts: const [],
      ),
    );
    await advance(tester);
    expect(catalog.genres.where((g) => catalog.byGenre(g.id).isNotEmpty).map((g) => g.id), ['mythology']);

    expect(find.text(s.interestsSub), findsOneWidget, reason: '"Pick at least one genre."');
    expect(find.text(s.pickGenres(1)), findsOneWidget, reason: 'not "Pick 1 more" before any pick');
    await tester.ensureVisible(find.text('Mythology').first);
    await tester.pump();
    await tester.tap(find.text('Mythology').first);
    await advance(tester, const Duration(milliseconds: 400));
    expect(find.text(s.continueSelected(1)), findsOneWidget);
    await tester.tap(find.text(s.continueSelected(1)));
    await advance(tester);
    await agreeToNotice(tester);
    expect(prefs.interests, ['mythology']);
    expect(find.byType(LoginScreen), findsOneWidget);
    expectNoErrors(tester);
    await shutDown(tester);
  });
}
