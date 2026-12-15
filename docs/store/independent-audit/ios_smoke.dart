// Historical probe for the previous paid implementation. For the free app use app/test/native_free_smoke.dart.
// QA only. Copy to lib/astra_smoke.dart in a disposable simulator project.
// This harness requires the local demo, no provider login, and no live payments.
// Start with fresh local storage and an isolated bundle ID.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:provider/provider.dart';

import 'main.dart' as app;
import 'app/shell.dart';
import 'services/auth_service.dart';
import 'services/premium_service.dart';
import 'l10n/strings.dart';
import 'state/user_prefs.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final t = LiveWidgetController(WidgetsBinding.instance);
  final p = await SharedPreferences.getInstance();
  final s = S.en;
  await app.main();
  Future<void> wait(int ms) => Future.delayed(Duration(milliseconds: ms));
  Future<Finder> check(String text) async {
    final f = find.text(text);
    for (int i = 0; i < 45 && f.evaluate().isEmpty; i++) {
      await wait(200);
    }
    if (f.evaluate().isEmpty) throw StateError('Missing $text');
    print('ASTRA found $text');
    return f.last;
  }

  Future<void> tap(String label) async {
    final f = await check(label);
    await t.ensureVisible(f);
    await wait(400);
    await t.tap(f);
    await wait(1350);
  }

  try {
    await wait(4800);
    if (!UserPrefs(p).onboardingDone) {
      if (UserPrefs(p).shareUsageData) throw StateError('Usage enabled by default');
      await tap(s.skip);
      await check(s.beforeWatching);
      final notice = find.descendant(
        of: find.byKey(const ValueKey('legal-notice')),
        matching: find.byType(RichText),
      );
      final copy = (notice.evaluate().single.widget as RichText).text.toPlainText();
      if (!copy.contains('13 or older') || !copy.contains('parent or guardian') || copy.contains('18+')) {
        throw StateError('Wrong audience in the first-run notice');
      }
      for (final key in ['accept-terms', 'cancel-terms']) {
        if (find.byKey(ValueKey(key)).hitTestable().evaluate().length != 1) {
          throw StateError('Unreachable notice action $key');
        }
      }
      print('ASTRA teen notice and both actions visible');
      await wait(1600);
      await tap(s.cancel);
      await p.reload();
      if (UserPrefs(p).legalAccepted || UserPrefs(p).onboardingDone) throw StateError('Cancel accepted terms');
      print('ASTRA cancel withheld agreement');
      await tap('Mythology');
      await tap(s.continueSelected(1));
      await tap(s.agreeAndContinue);
      await p.reload();
      if (!UserPrefs(p).legalAccepted || UserPrefs(p).shareUsageData) throw StateError('Consent boundaries');
      await check(s.continueWithApple);
      await check(s.continueWithGoogle);
      await tap(s.later);
    }
    await check(s.searchHint);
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
    print('ASTRA PASS usage now ${UserPrefs(p).shareUsageData}');
    // Only exercise local simulated sign-in and purchase behavior.
    final shell = find.byType(AppShell).evaluate().first;
    final auth = shell.read<AuthService>();
    final premium = shell.read<PremiumService>();
    if (!auth.isDemo || !premium.isDemo) throw StateError('Requires a demo-only build');
    await tap(s.tabProfile);
    if (find.text(s.tryFree).evaluate().isNotEmpty) throw StateError('No trial in demo');
    await tap(s.goPremium);
    await check(s.planYearly);
    await tap(s.notNow);
    if (premium.isPremium) throw StateError('Unexpected purchase');
    print('ASTRA closed paywall without buying');
    await tap(s.goPremium);
    await check(s.planYearly);
    await check(s.restorePurchases);
    await tap(s.planMonthly);
    await check(s.renewsAt(s.perMonth('₹199')));
    print('ASTRA monthly price visible');
    await wait(4400);
    await tap(s.subscribe);
    await wait(1800);
    if (!premium.isPremium) throw StateError('Missing demo entitlement');
    print('ASTRA active demo Premium');
    await tap(s.tabProfile);
    await tap(s.signIn);
    await tap(s.continueWithApple);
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
    print('ASTRA cancel retained account');
    await tap(s.signOut);
    final confirm = find.byKey(const ValueKey('confirm-sign-out'));
    await t.ensureVisible(confirm);
    await wait(500);
    await t.tap(confirm);
    await wait(2200);
    await p.reload();
    if (auth.isSignedIn || premium.isPremium || UserPrefs(p).shareUsageData)
      throw StateError('Sign out left viewer state');
    await tap(s.tabProfile);
    await check(s.guest);
    print('ASTRA PASS guest after sign out, no Premium or analytics opt-in');
  } catch (e, st) {
    print('ASTRA FAIL $e $st');
    print('ASTRA labels ${find.byType(Text).evaluate().map((e) => (e.widget as Text).data).take(30)}');
  }
}
