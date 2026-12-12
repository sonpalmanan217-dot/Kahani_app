// Premium-only (exclusive) series: every part needs Premium, no ad option,
// gold badge on the series page.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:kahani/app/routes.dart';
import 'package:kahani/design/widgets/widgets.dart';
import 'package:kahani/models/models.dart';
import 'package:kahani/screens/home/home_screen.dart';
import 'package:kahani/services/premium_service.dart';
import 'package:kahani/state/access.dart';
import 'package:kahani/state/catalog.dart';
import 'package:provider/provider.dart';

import 'test_app.dart';

void main() {
  testWidgets('exclusive series: locked part opens the Premium sheet without the ad option', (tester) async {
    await bootApp(tester, storage: returningViewer);
    await advance(tester, const Duration(seconds: 2));
    final ctx = tester.element(find.byType(HomeScreen));
    final catalog = ctx.read<Catalog>();
    final access = ctx.read<AccessController>();
    if (!ctx.read<PremiumService>().available) {
      markTestSkipped('Premium is switched off in this build');
      return;
    }
    // last-train becomes exclusive; its part 1 is `free` in the demo feed.
    catalog.setData(
      CatalogData(
        genres: catalog.genres,
        series: [
          for (final s in catalog.series)
            s.id == 'last-train' ? Series.fromJson({...s.toJson(), 'exclusive': true}) : s,
        ],
        episodes: catalog.episodes,
        shorts: catalog.shorts,
      ),
    );
    final one = catalog.episodeById('last-train-01')!;
    expect(one.access, EpisodeAccess.free);
    expect(access.isExclusive(one), isTrue);
    expect(access.gate(one), Gate.premiumOnly);

    // An ad unlock (e.g. stored earlier) does not open it.
    await access.unlockWithAd('last-train-01');
    expect(access.gate(one), Gate.premiumOnly);

    unawaited(AppNav.openPlayer(ctx, 'last-train-01'));
    await advance(tester);
    expect(find.text('This series is a Premium exclusive. Get Premium to watch every part.'), findsOneWidget);
    expect(find.text('Get Premium'), findsOneWidget);
    expect(find.text('Watch a short ad'), findsNothing);
    expect(find.text('Watch one ad'), findsNothing);
    await tester.tap(find.text('Not now'));
    await advance(tester);

    unawaited(AppNav.openSeries(ctx, 'last-train'));
    await advance(tester, const Duration(seconds: 2));
    expect(find.widgetWithText(ExclusiveBadge, 'PREMIUM EXCLUSIVE'), findsOneWidget);
    expect(find.text('Only for Premium members'), findsOneWidget);
    expectNoErrors(tester);
    await shutDown(tester);
  });
}
