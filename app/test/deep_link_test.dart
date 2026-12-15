import 'package:flutter_test/flutter_test.dart';
import 'package:kahani/app/deep_links.dart';
import 'package:kahani/data/content_repository.dart';
import 'package:kahani/models/models.dart';
import 'package:kahani/screens/insta/from_insta_screen.dart';
import 'package:kahani/screens/onboarding/interests_screen.dart';
import 'package:kahani/screens/onboarding/splash_screen.dart';
import 'package:kahani/screens/series/series_screen.dart';
import 'package:kahani/state/catalog.dart';
import 'package:provider/provider.dart';

import 'test_app.dart';

DeepLinkController _links(WidgetTester tester) => tester.element(find.byType(SplashScreen)).read<DeepLinkController>();

void main() {
  testWidgets('first open with a code link skips setup and opens FromInsta', (tester) async {
    final prefs = await bootApp(tester);
    _links(tester).handle(Uri.parse('kahani://code/K482'));
    await passSplash(tester);
    expect(prefs.onboardingDone, isFalse);
    await agreeToNotice(tester);
    expect(find.byType(FromInstaScreen), findsOneWidget);
    expect(find.byType(InterestsScreen), findsNothing);
    expect(prefs.onboardingDone, isTrue);
    expectNoErrors(tester);
    await shutDown(tester);
  });

  testWidgets('a link the cached catalog does not know is not dropped', (tester) async {
    await bootApp(tester, storage: returningViewer);
    _links(tester).handle(Uri.parse('kahani://episode/not-published-yet'));
    await passSplash(tester);
    // FromInsta opens on the raw id and says "not found" once the refresh is done.
    expect(find.byType(FromInstaScreen), findsOneWidget);
    expectNoErrors(tester);
    await shutDown(tester);
  });

  testWidgets('a series link on first open skips setup and opens the series', (tester) async {
    final prefs = await bootApp(tester);
    final catalog = tester.element(find.byType(SplashScreen)).read<Catalog>();
    await catalog.whenReady();
    _links(tester).handle(Uri.parse('kahani://series/${catalog.series.first.id}'));
    await passSplash(tester);
    expect(prefs.onboardingDone, isFalse);
    await agreeToNotice(tester);
    expect(find.byType(SeriesScreen), findsOneWidget);
    expect(prefs.onboardingDone, isTrue);
    await shutDown(tester);
  });

  test('catalog: refresh calls join one fetch; staleness by age', () async {
    var fetches = 0;
    var now = DateTime(2026, 1, 1, 12);
    final repo = _CountingRepo(() => fetches++);
    final catalog = Catalog(repository: repo, clock: () => now);
    expect(catalog.isStale(const Duration(minutes: 15)), isTrue);
    await Future.wait([catalog.refresh(), catalog.refresh()]);
    expect(fetches, 1);
    expect(catalog.isStale(const Duration(minutes: 15)), isFalse);
    now = now.add(const Duration(minutes: 16));
    expect(catalog.isStale(const Duration(minutes: 15)), isTrue);
    await catalog.refreshIfStale();
    expect(fetches, 2);
  });
}

class _CountingRepo implements ContentRepository {
  _CountingRepo(this.onFetch);
  final void Function() onFetch;

  @override
  Future<CatalogData> fetch() async {
    onFetch();
    return FileRepo().fetch();
  }
}
