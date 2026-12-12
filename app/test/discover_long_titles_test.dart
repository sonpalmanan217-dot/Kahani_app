// Discover screens with long titles: story titles can be Hindi
// (Devanagari) OR English per story. Every card, row, hero and sheet on
// Home, Series, FromInsta and Search must take a long title of either kind
// (maxLines + ellipsis, no overflow) on a small phone at large text.
//
//   flutter test test/discover_long_titles_test.dart
//   DISCOVER_SHOTS=/dir …  a PNG per screen (to eyeball matras / ellipsis)
//
// ignore_for_file: depend_on_referenced_packages
library;

import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kahani/app/routes.dart';
import 'package:kahani/data/content_repository.dart';
import 'package:kahani/main.dart';
import 'package:kahani/models/models.dart';
import 'package:kahani/screens/home/home_screen.dart';
import 'package:kahani/screens/insta/from_insta_screen.dart';
import 'package:kahani/screens/search/search_screen.dart';
import 'package:kahani/screens/series/series_screen.dart';
import 'package:kahani/state/user_prefs.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_app.dart';

const _hindi = 'द्रौपदी का सवाल: पूरी सभा चुप क्यों रही, और किसने उठाई आवाज़?';
const _english = 'Draupadi Challenges the Entire Court of Hastinapur at Midnight';

/// The demo feed with every other story titled in long Hindi only (no
/// English title, so the English UI shows the Hindi) and the rest in long
/// English.
class _LongTitleRepo implements ContentRepository {
  @override
  Future<CatalogData> fetch() async {
    final j = jsonDecode(File('assets/demo_feed.json').readAsStringSync()) as Map<String, dynamic>;
    var i = 0;
    for (final key in ['series', 'episodes']) {
      for (final x in (j[key] as List).cast<Map<String, dynamic>>()) {
        if ((i++).isEven) {
          x['title'] = _hindi;
          x['title_en'] = '';
        } else {
          x['title_en'] = _english;
        }
      }
    }
    return DemoContentRepository.parseDemoFeed(jsonEncode(j), DateTime.now().toUtc());
  }
}

Future<void> _loadRealFonts() async {
  const families = {'Poppins': 'Poppins', 'Noto Sans Devanagari': 'NotoSansDevanagari'};
  for (final e in families.entries) {
    final loader = FontLoader(e.key);
    for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      loader.addFont(Future.value(ByteData.sublistView(File('assets/fonts/${e.value}-$w.ttf').readAsBytesSync())));
    }
    await loader.load();
  }
  await (FontLoader(
    'RozhaOne',
  )..addFont(Future.value(ByteData.sublistView(File('assets/fonts/RozhaOne-Regular.ttf').readAsBytesSync())))).load();
}

Future<void> _shot(WidgetTester tester, String name, double dpr) async {
  final dir = Platform.environment['DISCOVER_SHOTS'];
  if (dir == null) return;
  final layer = tester.binding.renderViews.first.debugLayer;
  if (layer is! OffsetLayer) return;
  await tester.runAsync(() async {
    final image = await layer.toImage(Offset.zero & tester.view.physicalSize, pixelRatio: 1 / dpr);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    if (png != null) File('$dir/$name.png').writeAsBytesSync(png.buffer.asUint8List());
  });
}

void main() {
  setUpAll(_loadRealFonts);

  for (final (size, scale) in [(const Size(360, 740), 1.0), (const Size(320, 568), 1.3)]) {
    testWidgets('long Hindi + English titles: ${size.width.toInt()}x${size.height.toInt()} @${scale}x', (tester) async {
      final errors = <String>[];
      final previous = FlutterError.onError;
      FlutterError.onError = (d) => errors.add(d.exceptionAsString().split('\n').first);
      addTearDown(() => FlutterError.onError = previous);

      SharedPreferences.setMockInitialValues(returningViewer);
      final prefs = UserPrefs(await SharedPreferences.getInstance());
      prefs.saveProgress('mahabharat-untold-09', const Duration(seconds: 50));
      prefs.saveProgress('last-train-02', const Duration(seconds: 30));
      await prefs.flush();
      const dpr = 2.0;
      tester.view.physicalSize = size * dpr;
      tester.view.devicePixelRatio = dpr;
      addTearDown(tester.view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(KahaniApp(prefs: prefs, repository: _LongTitleRepo(), platformServices: false));
      await passSplash(tester);
      expect(find.byType(HomeScreen), findsOneWidget);
      final tag = '${size.width.toInt()}_$scale';

      // Home: page through the whole scroll view.
      final home = tester.state<ScrollableState>(find.byType(Scrollable).first);
      for (var i = 0; i < 8 && home.position.pixels < home.position.maxScrollExtent; i++) {
        await _shot(tester, 'home_${tag}_$i', dpr);
        home.position.jumpTo((home.position.pixels + size.height * 0.8).clamp(0, home.position.maxScrollExtent));
        await advance(tester, const Duration(milliseconds: 400));
      }
      await _shot(tester, 'home_${tag}_end', dpr);
      home.position.jumpTo(0);
      await advance(tester, const Duration(milliseconds: 300));

      final nav = AppNav.navigatorKey.currentState!;
      Future<void> visit(String name, Widget page) async {
        nav.push(MaterialPageRoute<void>(builder: (_) => page));
        await advance(tester, const Duration(milliseconds: 1400));
        await _shot(tester, '${name}_$tag', dpr);
        final lists = tester
            .stateList<ScrollableState>(find.byType(Scrollable))
            .where((s) => s.mounted && s.position.hasContentDimensions)
            .toList();
        for (final s in lists) {
          if (!s.mounted) continue;
          s.position.jumpTo(s.position.maxScrollExtent * 0.5);
          await tester.pump(const Duration(milliseconds: 100));
          if (!s.mounted) continue;
          s.position.jumpTo(s.position.maxScrollExtent);
          await tester.pump(const Duration(milliseconds: 100));
        }
        await _shot(tester, '${name}_${tag}_end', dpr);
        nav.pop();
        await advance(tester, const Duration(milliseconds: 600));
      }

      await visit('series', const SeriesScreen(seriesId: 'mahabharat-untold'));
      await visit('series2', const SeriesScreen(seriesId: 'last-train'));
      await visit('frominsta', const FromInstaScreen(episodeId: 'mahabharat-untold-02'));
      await visit('search_code', const SearchScreen(initialQuery: 'K482'));
      await visit('search_results', const SearchScreen(initialQuery: 'Draupadi'));

      expect(errors, isEmpty, reason: errors.join('\n'));
      await shutDown(tester);
    }, timeout: const Timeout(Duration(minutes: 3)));
  }
}
