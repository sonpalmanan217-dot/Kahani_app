import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kahani/data/content_repository.dart';
import 'package:kahani/l10n/strings.dart';
import 'package:kahani/main.dart';
import 'package:kahani/models/models.dart';
import 'package:kahani/state/user_prefs.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Reads the demo feed synchronously (no platform channels in widget tests).
class _FileRepo implements ContentRepository {
  @override
  Future<CatalogData> fetch() async =>
      DemoContentRepository.parseDemoFeed(File('assets/demo_feed.json').readAsStringSync(), DateTime.now().toUtc());
}

void main() {
  testWidgets('app boots to the splash and moves on to onboarding', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = UserPrefs(await SharedPreferences.getInstance());
    await tester.pumpWidget(KahaniApp(prefs: prefs, repository: _FileRepo(), platformServices: false));
    await tester.pump();
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('returning viewer lands on the tab shell', (tester) async {
    SharedPreferences.setMockInitialValues({
      'onboarding_done_v3': true,
      'language_v3': 'hi',
      UserPrefs.kLegalAccepted: '2026-12-01T10:00:00.000Z',
    });
    final prefs = UserPrefs(await SharedPreferences.getInstance());
    await tester.pumpWidget(KahaniApp(prefs: prefs, repository: _FileRepo(), platformServices: false));
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(seconds: 1));
    // English only, even if an older install saved Hindi.
    expect(find.text(S.en.tabHome), findsOneWidget);
    expect(find.text(S.en.tabStories), findsOneWidget);
  });

  test('every string getter works in both languages', () {
    for (final s in [S.en, S.hi]) {
      expect(s.continueSelected(3), contains('3'));
      expect(s.episodeOf(9, 40), contains('40'));
      expect(s.compactCount(210000), s.isHindi ? '2.1 लाख' : '2.1L');
      expect(s.compactCount(12000), s.isHindi ? '12 हज़ार' : '12K');
      expect(s.shareCaption('Who was the beggar?', 'kahani.app/k482', part: 'Part 2'), contains('kahani.app/k482'));
    }
    expect(
      S.en.shareCaption("Who asked for it?", 'kahani.app/k482', part: 'Part 2'),
      'Who asked for it? Watch Part 2 free on Kahani: kahani.app/k482',
    );
  });
}
