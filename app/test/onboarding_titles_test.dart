// Onboarding (Jump Cut): genre tiles and the Login poster fan cope with long
// English and long Devanagari names (the owner picks the language per item)
// on the smallest phone at the largest text size, without layout errors.
// Real fonts are loaded so widths match phones.
//   ONBOARDING_SHOTS=/dir flutter test test/onboarding_titles_test.dart
// also saves PNGs of both screens to eyeball.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kahani/l10n/strings.dart';
import 'package:kahani/models/models.dart';
import 'package:kahani/screens/onboarding/interests_screen.dart';
import 'package:kahani/screens/onboarding/login_screen.dart';
import 'package:kahani/state/catalog.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'test_app.dart';

const s = S.en;

const _longEn = 'Mythology, Legends and Forgotten Kingdoms of the Ancient World';
const _longHi = 'पौराणिक कथाएँ और भूले हुए राजाओं की अनसुनी कहानियाँ';

Future<void> _loadRealFonts() async {
  const families = {'Poppins': 'Poppins', 'Noto Sans Devanagari': 'NotoSansDevanagari'};
  for (final e in families.entries) {
    final loader = FontLoader(e.key);
    for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      loader.addFont(Future.value(ByteData.sublistView(File('assets/fonts/${e.value}-$w.ttf').readAsBytesSync())));
    }
    await loader.load();
  }
  final rozha = File('assets/fonts/RozhaOne-Regular.ttf').readAsBytesSync();
  await (FontLoader('RozhaOne')..addFont(Future.value(ByteData.sublistView(rozha)))).load();
}

Future<void> _shot(WidgetTester tester, String name) async {
  final dir = Platform.environment['ONBOARDING_SHOTS'];
  final layer = tester.binding.renderViews.first.debugLayer;
  if (dir == null || layer is! OffsetLayer) return;
  await tester.runAsync(() async {
    final image = await layer.toImage(Offset.zero & tester.view.physicalSize, pixelRatio: 1);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    if (png != null) File('$dir/$name.png').writeAsBytesSync(png.buffer.asUint8List());
  });
}

void main() {
  setUpAll(_loadRealFonts);

  testWidgets('long English and Devanagari genre names on 320x568 @1.6', (tester) async {
    await bootApp(tester);
    await passSplash(tester);
    expect(find.byType(InterestsScreen), findsOneWidget);

    final catalog = tester.element(find.byType(InterestsScreen)).read<Catalog>();
    final data = await FileRepo().fetch();
    final genres = [
      for (final (i, g) in data.genres.indexed)
        Genre(
          id: g.id,
          // Even: a long Hindi-only title (English UI falls back to it).
          title: i.isEven ? _longHi : g.title,
          titleEn: i.isEven ? '' : _longEn,
          art: g.art,
          sortOrder: g.sortOrder,
        ),
    ];
    catalog.setData(CatalogData(genres: genres, series: data.series, episodes: data.episodes, shorts: data.shorts));

    tester.view.physicalSize = const Size(320 * 2, 568 * 2);
    tester.view.devicePixelRatio = 2;
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await advance(tester);
    // The grid sits below the fold on this phone.
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -300));
    await advance(tester);
    expect(find.text(_longHi), findsWidgets);
    expect(find.text(_longEn), findsWidgets);
    expectNoErrors(tester);
    await _shot(tester, 'interests_long_titles');

    // Pick one, continue to Login: the fan and benefit rows lay out too.
    await tester.ensureVisible(find.text(_longEn).first);
    await advance(tester, const Duration(milliseconds: 200));
    await tester.tap(find.text(_longEn).first);
    await advance(tester, const Duration(milliseconds: 400));
    await tester.tap(find.text(s.continueSelected(1)));
    await advance(tester);
    await agreeToNotice(tester);
    expect(find.byType(LoginScreen), findsOneWidget);
    expect(find.text(s.loginTitle), findsOneWidget);
    expectNoErrors(tester);
    await _shot(tester, 'login_long_titles');
    await shutDown(tester);
  });
}
