// Device QA entry point. Build in debug mode with no backend or OAuth defines,
// CRASH_REPORTING=false and valid local Terms/Privacy URL defines. Run only
// on a fresh emulator or simulator. This file is never imported by lib/main.
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:provider/provider.dart';

import 'package:kahani/main.dart' as app;
import 'package:kahani/app/shell.dart';
import 'package:kahani/services/auth_service.dart';
import 'package:kahani/app/routes.dart';
import 'package:kahani/config.dart';
import 'package:kahani/screens/shorts/shorts_screen.dart';
import 'package:kahani/services/video_pool.dart';
import 'package:kahani/state/catalog.dart';
import 'package:kahani/l10n/strings.dart';
import 'package:kahani/state/user_prefs.dart';

Future<void> main() async {
  if (!kDebugMode ||
      AppConfig.hasBackend ||
      AppConfig.hasMediaCdn ||
      AppConfig.googleConfigured ||
      const bool.fromEnvironment('CRASH_REPORTING', defaultValue: true)) {
    throw StateError('Use an isolated debug build without a backend, social credentials or reporting.');
  }
  WidgetsFlutterBinding.ensureInitialized();
  final t = LiveWidgetController(WidgetsBinding.instance);
  final p = await SharedPreferences.getInstance();
  const s = S.en;
  if (p.getKeys().isNotEmpty) throw StateError('Use a fresh test installation.');
  await app.main();
  Future<void> wait(int ms) => Future.delayed(Duration(milliseconds: ms));
  Future<Finder> check(String text) async {
    final f = find.text(text);
    for (int i = 0; i < 45 && f.evaluate().isEmpty; i++) {
      await wait(200);
    }
    if (f.evaluate().isEmpty) throw StateError('Missing $text');
    debugPrint('FREE QA found $text');
    return f.last;
  }

  Future<void> tap(String label) async {
    final f = await check(label);
    await t.ensureVisible(f);
    final target = f.hitTestable();
    for (var i = 0; i < 40 && target.evaluate().isEmpty; i++) {
      await wait(200);
    }
    if (target.evaluate().isEmpty) throw StateError('Not tappable: $label');
    await wait(350);
    await t.tap(f);
    await wait(1350);
  }

  void checkFree() {
    for (final label in [
      s.goPremium,
      s.watchOneAd,
      s.watchShortAd,
      s.reportAd,
      s.tryFree,
      s.subscribe,
      s.restorePurchases,
      s.sponsored,
    ]) {
      if (find.text(label).evaluate().isNotEmpty) throw StateError('Unexpected offer: $label');
    }
  }

  Future<void> played(VideoPool pool, String id) async {
    final watch = Stopwatch()..start();
    for (var i = 0; i < 300; i++) {
      final value = pool.peek(id)?.value;
      if (i % 25 == 0) {
        debugPrint(
          'FREE QA load $id at ${watch.elapsed.inSeconds}s initialized ${value?.isInitialized} '
          'playing ${value?.isPlaying} buffering ${value?.isBuffering} error ${value?.hasError} '
          'position ${value?.position.inMilliseconds}',
        );
      }
      if (value != null && value.isPlaying && value.position > const Duration(milliseconds: 250)) {
        checkFree();
        debugPrint('FREE QA video running $id in ${watch.elapsedMilliseconds}ms');
        return;
      }
      await wait(200);
    }
    throw StateError('No playback progress for $id');
  }

  try {
    await wait(4800);
    if (!UserPrefs(p).onboardingDone) {
      if (UserPrefs(p).shareUsageData) throw StateError('Usage enabled by default');
      await tap(s.skip);
      await check(s.beforeWatching);
      final notice = find.descendant(of: find.byKey(const ValueKey('legal-notice')), matching: find.byType(RichText));
      final copy = (notice.evaluate().single.widget as RichText).text.toPlainText();
      if (!copy.contains('13 or older') || !copy.contains('parent or guardian') || copy.contains('18+')) {
        throw StateError('Wrong audience in the first-run notice');
      }
      for (final key in ['accept-terms', 'cancel-terms']) {
        // A sheet can be built before its first tappable frame on a cold device.
        final action = find.byKey(ValueKey(key)).hitTestable();
        for (var i = 0; i < 40 && action.evaluate().isEmpty; i++) {
          await wait(200);
        }
        if (action.evaluate().length != 1) {
          throw StateError('Unreachable notice action $key');
        }
      }
      debugPrint('FREE QA teen notice and both actions visible');
      await wait(1600);
      await tap(s.cancel);
      await p.reload();
      if (UserPrefs(p).legalAccepted || UserPrefs(p).onboardingDone) throw StateError('Cancel accepted terms');
      debugPrint('FREE QA cancel withheld agreement');
      await tap('Mythology');
      await tap(s.continueSelected(1));
      await tap(s.agreeAndContinue);
      await p.reload();
      if (!UserPrefs(p).legalAccepted || UserPrefs(p).shareUsageData) throw StateError('Consent boundaries');
      if (Platform.isIOS) await check(s.continueWithApple);
      await check(s.continueWithGoogle);
      await tap(s.later);
    }
    await check(s.searchHint);
    final shell = find.byType(AppShell).evaluate().first;
    final auth = shell.read<AuthService>();
    if (!auth.isDemo) throw StateError('Requires a demo-only build');
    final catalog = shell.read<Catalog>();
    final pool = shell.read<VideoPool>();
    checkFree();
    final part = catalog.episodeById('hill-road-house-03')!;
    unawaited(AppNav.openPlayer(shell, part.id));
    await played(pool, part.id);
    await t.dragFrom(const Offset(165, 580), const Offset(0, -480));
    await wait(850);
    await played(pool, 'hill-road-house-04');
    AppNav.navigatorKey.currentState!.pop();
    await wait(950);
    await tap(s.tabStories);
    // The Stories tab plays each story's Part 1 (pool key = episode id).
    await played(pool, storyReels(catalog).first.id);
    await tap(s.tabMyList);
    await tap(s.tabDownloads);
    await check(s.emptyDownloads);
    await tap(s.tabHistory);
    await tap(s.tabProfile);
    await check(s.guest);
    await t.dragFrom(const Offset(200, 650), const Offset(0, -490));
    await wait(1300);
    final before = UserPrefs(p).shareUsageData;
    await tap(s.shareUsageData);
    await p.reload();
    if (before == UserPrefs(p).shareUsageData) throw StateError('Usage switch did not persist');
    if (!before) {
      await tap(s.shareUsageData);
      await p.reload();
    }
    if (UserPrefs(p).shareUsageData) throw StateError('Usage switch still on');
    await check(s.termsOfUse);
    await check(s.privacyPolicy);
    debugPrint('FREE QA PASS usage now ${UserPrefs(p).shareUsageData}');
    checkFree();
    await tap(s.tabProfile);
    await tap(s.signIn);
    await tap(Platform.isIOS ? s.continueWithApple : s.continueWithGoogle);
    await wait(700);
    if (!auth.isSignedIn) throw StateError('Missing demo account');
    await t.dragFrom(const Offset(200, 650), const Offset(0, -520));
    await wait(1000);
    await tap(s.shareUsageData);
    if (!UserPrefs(p).shareUsageData) throw StateError('Missing usage preference');
    await tap(s.signOut);
    await check(s.signOutTitle);
    await tap(s.cancel);
    if (!auth.isSignedIn) throw StateError('Cancel signed out');
    debugPrint('FREE QA cancel retained account');
    await tap(s.signOut);
    final confirm = find.byKey(const ValueKey('confirm-sign-out'));
    await t.ensureVisible(confirm);
    await wait(500);
    await t.tap(confirm);
    await wait(2200);
    await p.reload();
    if (auth.isSignedIn || UserPrefs(p).shareUsageData) throw StateError('Sign out left viewer state');
    await tap(s.tabProfile);
    await check(s.guest);
    checkFree();
    debugPrint('FREE QA PASS guest after sign out, no offers or analytics opt-in');
  } catch (e, st) {
    debugPrint('FREE QA FAIL $e $st');
    debugPrint('FREE QA labels ${find.byType(Text).evaluate().map((e) => (e.widget as Text).data).take(30)}');
  }
}
