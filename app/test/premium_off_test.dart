// A build without this platform's RevenueCat key (Android v1) must show no
// Premium at all: no pill, crown, "Go Premium" row, price, upsell, Premium
// option in the unlock sheet, Premium labels, and no exclusive series (not
// even by link or app code). Premium-access parts of normal series are not
// shown either: the server only opens them with Premium, so an ad must never
// be offered for them (the rest of their series stays).
// The positive test proves the same screens DO show Premium when it is on.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kahani/app/routes.dart';
import 'package:kahani/app/shell.dart';
import 'package:kahani/data/content_repository.dart';
import 'package:kahani/design/widgets/widgets.dart';
import 'package:kahani/l10n/strings.dart';
import 'package:kahani/models/models.dart';
import 'package:kahani/screens/home/home_screen.dart';
import 'package:kahani/screens/insta/from_insta_screen.dart';
import 'package:kahani/screens/money/premium_screen.dart';
import 'package:kahani/screens/player/ad_break_screen.dart';
import 'package:kahani/screens/player/player_screen.dart';
import 'package:kahani/screens/search/search_screen.dart';
import 'package:kahani/screens/series/series_screen.dart';
import 'package:kahani/services/premium_service.dart';
import 'package:kahani/state/access.dart';
import 'package:kahani/state/catalog.dart';
import 'package:kahani/state/rules.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'test_app.dart';

const s = S.en;

/// "The Last Local" becomes a Premium exclusive (the demo feed has none).
const _exclusiveId = 'last-train';

/// "The Hill Road House": part 4 is `access: premium` in the demo feed,
/// part 3 is `access: ad`.
const _premiumSeries = 'hill-road-house';
const _premiumPart = 'hill-road-house-04';
const _adPart = 'hill-road-house-03';

/// App code of an exclusive part (last-train-02 in the demo feed).
const _exclusiveCode = 'K479';

class _ExclusiveRepo implements ContentRepository {
  @override
  Future<CatalogData> fetch() async {
    final d = await FileRepo().fetch();
    return CatalogData(
      genres: d.genres,
      series: [
        for (final x in d.series) x.id == _exclusiveId ? Series.fromJson({...x.toJson(), 'exclusive': true}) : x,
      ],
      episodes: d.episodes,
      shorts: d.shorts,
    );
  }
}

/// Titles (both languages) of the exclusive series and its parts and shorts.
final List<String> _exclusiveTitles = () {
  final j = jsonDecode(File('assets/demo_feed.json').readAsStringSync()) as Map<String, dynamic>;
  final out = <String>{};
  void add(Map<String, dynamic> m) {
    for (final k in ['title', 'title_en']) {
      final v = '${m[k] ?? ''}'.trim();
      if (v.isNotEmpty) out.add(v);
    }
  }

  for (final x in (j['series'] as List).cast<Map<String, dynamic>>()) {
    if (x['id'] == _exclusiveId) add(x);
  }
  for (final x in (j['episodes'] as List).cast<Map<String, dynamic>>()) {
    if (x['series_id'] == _exclusiveId) add(x);
  }
  for (final x in (j['shorts'] as List).cast<Map<String, dynamic>>()) {
    if (x['series_id'] == _exclusiveId) add(x);
  }
  return out.toList();
}();

Future<void> _boot(WidgetTester tester) async {
  await bootApp(
    tester,
    storage: returningViewer,
    repository: _ExclusiveRepo(),
    seed: (prefs) async {
      // Synced from another phone: an exclusive series in My List and in
      // Continue watching, next to a normal one.
      await prefs.toggleMyList(_exclusiveId);
      await prefs.toggleMyList(_premiumSeries);
      prefs.saveProgress('$_exclusiveId-02', const Duration(seconds: 40));
      prefs.saveProgress('$_premiumSeries-02', const Duration(seconds: 40));
    },
  );
  await passSplash(tester);
  await advance(tester, const Duration(seconds: 2));
}

BuildContext _ctx(WidgetTester tester) => tester.element(find.byType(HomeScreen, skipOffstage: false));

NavigatorState _nav(WidgetTester tester) => Navigator.of(_ctx(tester));

/// What is on screen right now: plain text of Text/RichText widgets and
/// semantics labels.
List<String> _texts(WidgetTester tester) {
  final out = <String>[];
  for (final e in find.byWidgetPredicate((w) => w is Text || w is RichText || w is Semantics).evaluate()) {
    final w = e.widget;
    if (w is Text) {
      out.add(w.data ?? w.textSpan?.toPlainText() ?? '');
    } else if (w is RichText) {
      out.add(w.text.toPlainText());
    } else if (w is Semantics) {
      final l = w.properties.label;
      if (l != null && l.isNotEmpty) out.add(l);
    }
  }
  return out;
}

final _price = RegExp(r'₹\s?[\d.,—]+\s*/|\d\s*/\s*(mo|yr|माह|साल)\b');

/// Problems on the current frame (empty when Premium-free).
List<String> _premiumLeaks(WidgetTester tester) {
  final leaks = <String>[];
  for (final t in _texts(tester)) {
    final lower = t.toLowerCase();
    if (lower.contains('premium') || t.contains('प्रीमियम')) leaks.add('text "$t"');
    if (_price.hasMatch(t)) leaks.add('price "$t"');
    for (final title in _exclusiveTitles) {
      if (t.contains(title)) leaks.add('exclusive title "$title" in "$t"');
    }
  }
  for (final (name, f) in [
    ('PremiumPill', find.byType(PremiumPill)),
    ('CrownIcon', find.byType(CrownIcon)),
    ('ExclusiveBadge', find.byType(ExclusiveBadge)),
    ('crown icon', find.byIcon(Icons.workspace_premium_rounded)),
    ('PremiumScreen', find.byType(PremiumScreen)),
  ]) {
    if (f.evaluate().isNotEmpty) leaks.add(name);
  }
  return leaks;
}

/// Scrolls every (non-paged) scrollable end to end and returns every leak
/// seen along the way, plus all texts seen (for the positive test).
Future<(Set<String>, Set<String>)> _sweep(WidgetTester tester) async {
  final leaks = <String>{..._premiumLeaks(tester)};
  final seen = <String>{..._texts(tester)};
  for (var pass = 0; pass < 2; pass++) {
    final states = tester
        .stateList<ScrollableState>(find.byType(Scrollable))
        .where((st) => st.mounted && st.position.hasContentDimensions && st.position is! PageMetrics)
        .toList();
    for (final st in states) {
      var guard = 0;
      while (st.mounted && st.position.pixels < st.position.maxScrollExtent && guard++ < 25) {
        final p = st.position;
        p.jumpTo((p.pixels + p.viewportDimension * 0.8).clamp(p.minScrollExtent, p.maxScrollExtent));
        await tester.pump(const Duration(milliseconds: 60));
        leaks.addAll(_premiumLeaks(tester));
        seen.addAll(_texts(tester));
      }
      if (st.mounted) st.position.jumpTo(st.position.minScrollExtent);
      await tester.pump(const Duration(milliseconds: 60));
    }
  }
  await advance(tester, const Duration(milliseconds: 300));
  leaks.addAll(_premiumLeaks(tester));
  seen.addAll(_texts(tester));
  return (leaks, seen);
}

Future<void> _expectClean(WidgetTester tester, String where) async {
  final (leaks, _) = await _sweep(tester);
  expect(leaks, isEmpty, reason: 'Premium UI on $where');
}

Future<void> _back(WidgetTester tester) async {
  _nav(tester).popUntil((r) => r.isFirst);
  await advance(tester, const Duration(milliseconds: 800));
}

void main() {
  tearDown(() => PremiumService.debugAvailableOverride = null);

  testWidgets('Premium unavailable: no Premium UI and no exclusive series anywhere', (tester) async {
    PremiumService.debugAvailableOverride = false;
    await _boot(tester);
    final ctx = _ctx(tester);
    final catalog = ctx.read<Catalog>();
    final access = ctx.read<AccessController>();
    expect(ctx.read<PremiumService>().available, isFalse);
    expect(access.premiumAvailable, isFalse);
    expect(_exclusiveTitles, contains('The Last Local'));

    // Exclusive series are gone at the source; the rest of the feed is there.
    expect(catalog.seriesById(_exclusiveId), isNull);
    expect(catalog.episodeById('$_exclusiveId-02'), isNull);
    expect(catalog.byCode(_exclusiveCode), isNull);
    expect(catalog.shorts.where((x) => x.seriesId == _exclusiveId), isEmpty);
    expect(catalog.seriesById(_premiumSeries), isNotNull);
    // A Premium-access part is not offered at all (no ad the server would
    // refuse); its ad part is still there and takes an ad.
    expect(catalog.episodeById(_premiumPart), isNull);
    expect(catalog.episodesOf(_premiumSeries).map((e) => e.id), isNot(contains(_premiumPart)));
    expect(access.gate(catalog.episodeById(_adPart)!), Gate.adOrPremium);
    expect(
      gateFor(
        Episode.fromJson({'id': 'x', 'series_id': _premiumSeries, 'episode_number': 9, 'access': 'premium'}),
        now: DateTime.now().toUtc(),
        isPremium: false,
        unlockedByAd: false,
        premiumAvailable: false,
      ),
      Gate.hidden,
      reason: 'even a stale Premium part never shows "Watch one ad"',
    );

    // Home (header, reel, wheel, shelves, continue watching, new episodes).
    await _expectClean(tester, 'Home');

    // Search: empty state (suggestions), a query, an exclusive app code, a genre page.
    unawaited(AppNav.openSearch(ctx));
    await advance(tester);
    expect(find.byType(SearchScreen), findsOneWidget);
    await _expectClean(tester, 'Search (empty)');
    await tester.enterText(find.byType(TextField).first, 'local');
    await advance(tester);
    await _expectClean(tester, 'Search "local"');
    await tester.enterText(find.byType(TextField).first, 'house');
    await advance(tester);
    expect(find.textContaining('Hill Road House'), findsWidgets);
    await _expectClean(tester, 'Search "house"');
    await tester.enterText(find.byType(TextField).first, _exclusiveCode);
    await advance(tester);
    await _expectClean(tester, 'Search "$_exclusiveCode"');
    await _back(tester);
    unawaited(AppNav.openSearch(ctx, genreId: 'suspense'));
    await advance(tester);
    await _expectClean(tester, 'Search genre page');
    await _back(tester);

    // My List: Saved, Downloads, History.
    await goToTab(tester, AppTab.myList);
    await _expectClean(tester, 'My List (Saved)');
    for (final tab in [s.tabDownloads, s.tabHistory]) {
      final f = find.text(tab);
      if (f.evaluate().isNotEmpty) {
        await tester.tap(f.first, warnIfMissed: false);
        await advance(tester, const Duration(milliseconds: 700));
        await _expectClean(tester, 'My List ($tab)');
      }
    }

    // Shorts: the first clips.
    await goToTab(tester, AppTab.shorts);
    for (var i = 0; i < 4; i++) {
      expect(_premiumLeaks(tester), isEmpty, reason: 'Premium UI on Shorts page $i');
      await tester.fling(find.byType(PageView).first, const Offset(0, -500), 1500, warnIfMissed: false);
      await advance(tester, const Duration(milliseconds: 900));
    }

    // Profile: no Go Premium card.
    await goToTab(tester, AppTab.profile);
    expect(find.text(s.goPremium), findsNothing);
    await _expectClean(tester, 'Profile');
    await goToTab(tester, AppTab.home);

    // Series page of a series with a Premium-access part.
    unawaited(AppNav.openSeries(ctx, _premiumSeries));
    await advance(tester, const Duration(seconds: 2));
    expect(find.byType(SeriesScreen), findsOneWidget);
    await _expectClean(tester, 'Series ($_premiumSeries)');
    await _back(tester);

    // The Premium-access part cannot be opened (no unlock sheet, no ad).
    unawaited(AppNav.openPlayer(ctx, _premiumPart));
    await advance(tester);
    expect(find.byType(PlayerScreen), findsNothing);
    expect(find.text(s.watchShortAd), findsNothing);
    expect(find.text(s.watchOneAd), findsNothing);
    await advance(tester, const Duration(seconds: 3)); // toast gone

    // Unlock sheet for an ad part of the same series: an ad, never Premium.
    unawaited(AppNav.openPlayer(ctx, _adPart));
    await advance(tester);
    expect(find.text(s.watchShortAd).evaluate().length + find.text(s.watchOneAd).evaluate().length, 1);
    expect(find.text(s.getPremium), findsNothing);
    expect(_premiumLeaks(tester), isEmpty, reason: 'Premium UI in the unlock sheet');
    await tester.tap(find.text(s.notNow));
    await advance(tester);
    expect(find.byType(PlayerScreen), findsNothing);

    // Ad break (fallback layout): no "Watch without ads · Premium".
    unawaited(
      _nav(tester).push(
        MaterialPageRoute<void>(
          builder: (_) => const AdBreakScreen(nextEpisodeId: _adPart, previewFallback: true),
        ),
      ),
    );
    await advance(tester, const Duration(milliseconds: 1200));
    expect(find.byType(AdBreakScreen), findsOneWidget);
    expect(find.text(s.watchWithoutAds), findsNothing);
    expect(_premiumLeaks(tester), isEmpty, reason: 'Premium UI on the ad break');
    await _back(tester);

    // The paywall cannot be opened.
    final paywall = AppNav.openPremium(ctx);
    await advance(tester);
    expect(await paywall, isFalse);
    expect(find.byType(PremiumScreen), findsNothing);

    // Links and codes to the exclusive series do not open it.
    final seriesLink = AppNav.openLink(ctx, const LinkTarget(seriesId: _exclusiveId));
    await advance(tester);
    expect(await seriesLink, isFalse);
    expect(find.byType(SeriesScreen), findsNothing);
    expect(AppNav.openByCode(ctx, _exclusiveCode), isFalse);
    final reel = AppNav.openReelCode(ctx, _exclusiveCode);
    await advance(tester);
    expect(await reel, isFalse);
    expect(find.byType(FromInstaScreen), findsNothing);

    // Direct navigation (e.g. a stale My List entry) shows "not found".
    unawaited(AppNav.openSeries(ctx, _exclusiveId));
    await advance(tester, const Duration(seconds: 2));
    expect(find.text(s.seriesNotFound), findsOneWidget);
    expect(_premiumLeaks(tester), isEmpty, reason: 'Premium UI on the exclusive series page');
    await _back(tester);
    unawaited(AppNav.openPlayer(ctx, '$_exclusiveId-02'));
    await advance(tester);
    expect(find.byType(PlayerScreen), findsNothing);
    expect(_premiumLeaks(tester), isEmpty, reason: 'Premium UI after opening an exclusive part');

    // An episode/code share link opens FromInsta, which finds nothing.
    for (final t in const [LinkTarget(episodeId: '$_exclusiveId-02'), LinkTarget(code: _exclusiveCode)]) {
      final open = AppNav.openLink(ctx, t);
      await advance(tester, const Duration(seconds: 2));
      await open;
      expect(_premiumLeaks(tester), isEmpty, reason: 'Premium UI for link $t');
      await _back(tester);
    }

    expectNoErrors(tester);
    await shutDown(tester);
  });

  testWidgets('Premium available: the same screens show Premium and the exclusive series', (tester) async {
    PremiumService.debugAvailableOverride = true;
    await _boot(tester);
    final ctx = _ctx(tester);
    final catalog = ctx.read<Catalog>();
    final access = ctx.read<AccessController>();
    expect(ctx.read<PremiumService>().available, isTrue);
    expect(catalog.seriesById(_exclusiveId)?.exclusive, isTrue);
    expect(catalog.byCode(_exclusiveCode)?.seriesId, _exclusiveId);
    expect(access.gate(catalog.episodeById(_premiumPart)!), Gate.premiumOnly);

    // Home: the header pill and the exclusive series on a shelf.
    expect(find.byType(PremiumPill), findsOneWidget);
    final (homeLeaks, homeSeen) = await _sweep(tester);
    expect(homeLeaks, isNotEmpty);
    expect(homeSeen.any((t) => t.contains('The Last Local')), isTrue);

    // Profile: the Go Premium card.
    await goToTab(tester, AppTab.profile);
    await _sweep(tester);
    expect(find.text(s.goPremium), findsOneWidget);
    await goToTab(tester, AppTab.home);

    // Unlock sheet for the Premium-access part offers Premium.
    unawaited(AppNav.openPlayer(ctx, _premiumPart));
    await advance(tester);
    expect(find.text(s.getPremium), findsOneWidget);
    await tester.tap(find.text(s.notNow));
    await advance(tester);

    // The exclusive series page with its gold badge.
    unawaited(AppNav.openSeries(ctx, _exclusiveId));
    await advance(tester, const Duration(seconds: 2));
    expect(find.byType(ExclusiveBadge), findsWidgets);
    await _back(tester);

    expectNoErrors(tester);
    await shutDown(tester);
  });
}
