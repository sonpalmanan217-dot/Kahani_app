// One rewarded ad unlocks the next several parts (AppConfig.adUnlockEpisodes, default 3).
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:kahani/screens/money/unlock_sheet.dart';
import 'package:kahani/app/routes.dart';
import 'package:kahani/models/models.dart';
import 'package:kahani/screens/home/home_screen.dart';
import 'package:kahani/state/access.dart';
import 'package:kahani/state/catalog.dart';
import 'package:provider/provider.dart';

import 'test_app.dart';

Episode _part(int n, EpisodeAccess access) => Episode(
  id: 'last-train-0$n',
  seriesId: 'last-train',
  episodeNumber: n,
  title: 'Part $n',
  videoUrl: 'https://cdn.example/$n.mp4',
  durationSec: 100,
  publishAt: DateTime.now().toUtc().subtract(const Duration(days: 1)),
  access: access,
);

void main() {
  testWidgets('unlock sheet: one ad unlocks the next 3 parts, then they play without asking', (tester) async {
    await bootApp(tester, storage: returningViewer);
    await advance(tester, const Duration(seconds: 2));
    final ctx = tester.element(find.byType(HomeScreen));
    final catalog = ctx.read<Catalog>();
    final access = ctx.read<AccessController>();
    // last-train: 1-3 free (demo), 4 ad (demo); added: 5-6 ad, 7 free, 8 ad.
    catalog.setData(
      CatalogData(
        genres: catalog.genres,
        series: catalog.series,
        episodes: [
          ...catalog.episodes.where((e) => e.seriesId != 'last-train' || e.episodeNumber <= 4),
          _part(5, EpisodeAccess.ad),
          _part(6, EpisodeAccess.ad),
          _part(7, EpisodeAccess.free),
          _part(8, EpisodeAccess.ad),
        ],
        shorts: catalog.shorts,
      ),
    );
    final four = catalog.episodeById('last-train-04')!;
    expect(access.gate(four), Gate.adOrPremium);

    unawaited(AppNav.showUnlockSheet(ctx, 'last-train-04'));
    await advance(tester);
    expect(find.text('Watch one ad'), findsOneWidget);
    expect(find.text('Unlock the next 3 parts for free'), findsOneWidget);

    await tester.tap(find.text('Unlock the next 3 parts for free'));
    // Seal Break: the sheet itself celebrates ("3 parts unlocked"), no toast.
    // (The debug fake ad takes 600 ms; the number shows 600 ms into the reveal.)
    await advance(tester, const Duration(milliseconds: 1350));
    expect(find.text('parts unlocked'), findsOneWidget);
    await advance(tester, const Duration(milliseconds: 1000));
    expect(access.unlockedByAd, containsAll(['last-train-04', 'last-train-05', 'last-train-06']));
    expect(access.unlockedByAd.contains('last-train-08'), isFalse);
    expect(find.byType(UnlockSheet), findsNothing);
    for (final id in ['last-train-05', 'last-train-06', 'last-train-07']) {
      expect(access.canPlay(catalog.episodeById(id)!), isTrue, reason: id);
    }

    // Part 8 is the last ad part: the sheet offers just that one.
    unawaited(AppNav.showUnlockSheet(ctx, 'last-train-08'));
    await advance(tester);
    expect(find.text('Watch a short ad'), findsOneWidget);
    expect(find.text('Unlock episode 8 for free'), findsOneWidget);
  });
}
