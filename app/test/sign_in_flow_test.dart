/// Login screen with Google / Apple (default, PHONE_LOGIN off) in the
/// offline demo: the sign-in is simulated.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:kahani/app/shell.dart';
import 'package:kahani/config.dart';
import 'package:kahani/l10n/strings.dart';
import 'package:kahani/screens/home/home_screen.dart';
import 'package:kahani/screens/onboarding/login_screen.dart';
import 'package:kahani/screens/profile/profile_screen.dart';
import 'package:kahani/services/auth_service.dart';
import 'package:kahani/services/social_sign_in.dart';
import 'package:kahani/state/user_prefs.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_app.dart';

const s = S.en;

Future<void> _toLogin(WidgetTester tester) async {
  await bootApp(
    tester,
    storage: {
      'interests_v3': <String>['facts', 'news', 'romance'],
    },
  );
  await passSplash(tester);
  await tester.tap(find.text(s.continueSelected(3)));
  await advance(tester);
  await agreeToNotice(tester);
  expect(find.byType(LoginScreen), findsOneWidget);
}

// Each filesystem operation crosses from fake animation time to actual I/O.
// Pump between operations, stopping as soon as the completion toast appears.
Future<void> _waitForConfirmation(WidgetTester tester, String message) async {
  for (var i = 0; i < 25 && find.text(message).evaluate().isEmpty; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pump(const Duration(milliseconds: 50));
  }
  expect(find.text(message), findsOneWidget);
}

void main() {
  test('phone sign-in is off by default', () {
    expect(AppConfig.phoneLogin, isFalse);
    expect(LoginScreen.phoneLoginEnabled, isFalse);
  });

  testWidgets('Android: Google only, no phone UI; demo Google sign-in finishes onboarding', (tester) async {
    await _toLogin(tester);
    expect(find.text(s.mobileNumber), findsNothing);
    expect(find.text(s.sendCode), findsNothing);
    expect(find.text(s.or), findsNothing);
    expect(find.text(s.socialLoginSub), findsOneWidget);
    expect(find.text(s.continueWithApple), findsNothing, reason: 'Apple is iPhone only');
    expect(find.text(s.continueWithGoogle), findsOneWidget);
    expect(find.text(s.demoSignInNote), findsOneWidget);
    expect(find.text(s.later), findsOneWidget);

    await tester.tap(find.text(s.continueWithGoogle));
    await advance(tester, const Duration(seconds: 2));
    final auth = tester.element(find.byType(AppShell)).read<AuthService>();
    expect(auth.isSignedIn, isTrue);
    expect(auth.provider, SocialProvider.google);
    expect(find.byType(HomeScreen), findsOneWidget);

    // Profile shows the account instead of "Sign in".
    await goToTab(tester, AppTab.profile);
    expect(find.byType(ProfileScreen), findsOneWidget);
    expect(find.text(AuthService.demoName), findsOneWidget);
    expect(find.text(AuthService.demoEmail), findsOneWidget);
    expect(find.text(s.signInToSave), findsNothing);

    // Delete account (stores require it): confirm sheet, then a guest again.
    final list = find.descendant(of: find.byType(ProfileScreen), matching: find.byType(Scrollable)).first;
    await tester.drag(list, const Offset(0, -2000));
    await advance(tester);
    await tester.tap(find.text(s.deleteAccount));
    await advance(tester);
    expect(find.text(s.deleteAccountTitle), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('confirm-delete-account')));
    await advance(tester);
    await _waitForConfirmation(tester, s.accountDeleted);
    expect(auth.isSignedIn, isFalse);
    expect(find.text(s.deleteAccount), findsNothing);
    expectNoErrors(tester);
    await shutDown(tester);
  });

  testWidgets(
    'cancelling sign out preserves the viewer, confirming it clears local activity and consent to analytics',
    (tester) async {
      await _toLogin(tester);
      await tester.tap(find.text(s.continueWithGoogle));
      await advance(tester, const Duration(seconds: 2));
      final shell = tester.element(find.byType(AppShell));
      final auth = shell.read<AuthService>();
      final prefs = shell.read<UserPrefs>();
      await prefs.toggleMyList('private');
      await prefs.setShareUsageData(true);
      await goToTab(tester, AppTab.profile);
      final list = find.descendant(of: find.byType(ProfileScreen), matching: find.byType(Scrollable)).first;
      await tester.drag(list, const Offset(0, -2000));
      await advance(tester);
      await tester.tap(find.text(s.signOut));
      await advance(tester);
      expect(find.text(s.signOutTitle), findsOneWidget);
      await tester.tap(find.text(s.cancel));
      await advance(tester);
      expect(auth.isSignedIn, isTrue);
      expect(prefs.myList, contains('private'));
      expect(prefs.shareUsageData, isTrue);
      await tester.tap(find.text(s.signOut));
      await advance(tester);
      await tester.tap(find.byKey(const ValueKey('confirm-sign-out')));
      await advance(tester);
      await _waitForConfirmation(tester, s.signedOut);
      expect(auth.isSignedIn, isFalse);
      expect(prefs.myList, isEmpty);
      expect(prefs.shareUsageData, isFalse);
      expect(find.text(s.signOut), findsNothing);
      expectNoErrors(tester);
      await shutDown(tester);
    },
  );

  testWidgets('iPhone: Apple first, then Google; demo Apple sign-in works', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    try {
      await _toLogin(tester);
      final apple = find.text(s.continueWithApple);
      final google = find.text(s.continueWithGoogle);
      expect(apple, findsOneWidget);
      expect(google, findsOneWidget);
      expect(tester.getTopLeft(apple).dy, lessThan(tester.getTopLeft(google).dy));
      expect(
        tester.getSize(find.byKey(const ValueKey('sign-in-apple'))),
        tester.getSize(find.byKey(const ValueKey('sign-in-google'))),
        reason: 'Apple at least as prominent as Google',
      );
      expect(tester.getSize(find.byKey(const ValueKey('sign-in-apple'))).height, greaterThanOrEqualTo(48));

      await tester.tap(apple);
      await advance(tester, const Duration(seconds: 2));
      final auth = tester.element(find.byType(AppShell)).read<AuthService>();
      expect(auth.provider, SocialProvider.apple);
      expect(find.byType(HomeScreen), findsOneWidget);
      expectNoErrors(tester);
      await shutDown(tester);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('PHONE_LOGIN=true: phone field plus the Google button under "or"', (tester) async {
    LoginScreen.debugPhoneLogin = true;
    addTearDown(() => LoginScreen.debugPhoneLogin = null);
    await _toLogin(tester);
    expect(find.text(s.mobileNumber), findsOneWidget);
    expect(find.text(s.sendCode), findsOneWidget);
    expect(find.text(s.or), findsOneWidget);
    expect(find.text(s.continueWithGoogle), findsOneWidget);
    expectNoErrors(tester);
    await shutDown(tester);
  });

  testWidgets('dark theme renders both brand buttons', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    try {
      await bootApp(tester, storage: {...returningViewer, 'theme_mode_v3': 'dark'});
      await passSplash(tester);
      await goToTab(tester, AppTab.profile);
      await tester.tap(find.text(s.signIn));
      await advance(tester);
      expect(find.byType(LoginScreen), findsOneWidget);
      expect(find.text(s.later), findsOneWidget);
      expect(find.text(s.continueWithApple), findsOneWidget);
      // From Profile, "Later" pops back without signing in.
      await tester.tap(find.text(s.later));
      await advance(tester);
      expect(find.byType(LoginScreen), findsNothing);
      expect(find.text(s.signInToSave), findsOneWidget);
      expectNoErrors(tester);
      await shutDown(tester);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  test('release builds hide Google when it is not set up (debug builds show it to explain)', () async {
    SharedPreferences.setMockInitialValues({});
    final auth = AuthService(
      await SharedPreferences.getInstance(),
      client: MockClient((req) async => fail('no network')),
      backend: true,
      social: _NotSetUp(),
    );
    addTearDown(() => LoginScreen.debugShowUnconfigured = kDebugMode);
    LoginScreen.debugShowUnconfigured = true;
    expect(LoginScreen.showGoogle(auth), isTrue);
    LoginScreen.debugShowUnconfigured = false;
    expect(LoginScreen.showGoogle(auth), isFalse);
    expect(LoginScreen.showApple(auth), isFalse);
    expect(LoginScreen.offersSignIn(auth), isFalse, reason: 'Profile then hides "Sign in"');
  });
}

/// Backend build whose Google / Apple sheets are not configured.
class _NotSetUp implements SocialSignIn {
  @override
  Future<void> prepare() async {}
  @override
  bool get googleReady => false;
  @override
  bool get appleReady => false;
  @override
  Future<SocialCredential?> google() async => null;
  @override
  Future<SocialCredential?> apple() async => null;
  @override
  Future<String?> appleAuthorizationCode() async => null;
  @override
  Future<void> signOut() async {}
}
