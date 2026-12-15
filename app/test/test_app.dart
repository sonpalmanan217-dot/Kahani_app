/// Shared helpers for widget tests. Not a test file itself.
///
/// The app is started with `platformServices: false`, so no ads SDK, store,
/// deep-link plugin or consent form is touched. Content comes from the bundled
/// demo feed read straight from disk (no asset channel needed).
library;

import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kahani/app/shell.dart';
import 'package:kahani/data/content_repository.dart';
import 'package:kahani/main.dart';
import 'package:kahani/models/models.dart';
import 'package:kahani/state/user_prefs.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Demo feed, synchronously from disk.
class FileRepo implements ContentRepository {
  @override
  Future<CatalogData> fetch() async =>
      DemoContentRepository.parseDemoFeed(File('assets/demo_feed.json').readAsStringSync(), DateTime.now().toUtc());
}

/// Values a returning viewer has in storage (skips onboarding).
const returningViewer = <String, Object>{
  'onboarding_done_v3': true,
  UserPrefs.kLegalAccepted: '2026-12-01T10:00:00.000Z',
  'language_v3': 'en',
  'interests_v3': <String>['mythology', 'suspense', 'horror'],
};

/// Boots [KahaniApp] on a phone-sized screen and returns its [UserPrefs].
Future<UserPrefs> bootApp(
  WidgetTester tester, {
  Map<String, Object> storage = const {},
  Future<void> Function(UserPrefs prefs)? seed,
  ContentRepository? repository,
}) async {
  tester.view.physicalSize = const Size(390 * 3, 844 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);

  SharedPreferences.setMockInitialValues(storage);
  final prefs = UserPrefs(await SharedPreferences.getInstance());
  if (seed != null) await seed(prefs);
  await tester.pumpWidget(KahaniApp(prefs: prefs, repository: repository ?? FileRepo(), platformServices: false));
  return prefs;
}

/// Pumps frames for [d]. Use instead of pumpAndSettle: shimmer skeletons and
/// loading bars animate forever by design.
Future<void> advance(WidgetTester tester, [Duration d = const Duration(seconds: 1)]) async {
  const step = Duration(milliseconds: 50);
  var left = d;
  while (left > Duration.zero) {
    await tester.pump(step);
    left -= step;
  }
}

/// Splash (2 s) → wherever the app goes next.
Future<void> passSplash(WidgetTester tester) => advance(tester, const Duration(milliseconds: 3200));

/// Confirm the first-run sheet using the actual visible action.
Future<void> agreeToNotice(WidgetTester tester) async {
  final button = find.byKey(const ValueKey('accept-terms'));
  expect(button, findsOneWidget);
  await tester.ensureVisible(button);
  await tester.pump();
  await tester.tap(button);
  await advance(tester, const Duration(milliseconds: 1400));
}

/// Switches the bottom tab without depending on tab bar labels.
Future<void> goToTab(WidgetTester tester, AppTab tab) async {
  tester.element(find.byType(AppShell)).read<ShellController>().tab = tab;
  await advance(tester, const Duration(milliseconds: 800));
}

/// Fails the test on any framework exception collected so far.
void expectNoErrors(WidgetTester tester) => expect(tester.takeException(), isNull);

/// Disposes the app tree and lets pending timers (debounces, flushes) run.
Future<void> shutDown(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await advance(tester, const Duration(seconds: 6));
}
