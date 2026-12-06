import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:kahani/app/shell.dart';
import 'package:kahani/l10n/strings.dart';
import 'package:kahani/screens/home/home_screen.dart';
import 'package:kahani/screens/library/my_list_screen.dart';
import 'package:kahani/screens/onboarding/interests_screen.dart';
import 'package:kahani/screens/onboarding/language_screen.dart';
import 'package:kahani/screens/onboarding/login_screen.dart';
import 'package:kahani/screens/profile/profile_screen.dart';
import 'package:kahani/screens/search/search_screen.dart';

import 'test_app.dart';

const s = S.en;

void main() {
  testWidgets('first open: splash → language → interests → login (Later) → home', (tester) async {
    final prefs = await bootApp(tester);
    await passSplash(tester);
    expect(find.byType(LanguageScreen), findsOneWidget);
    expect(find.text(s.chooseLanguageTitle), findsOneWidget);

    // Switching language re-renders the screen in Hindi at once, and back.
    await tester.tap(find.text(s.languageHindi));
    await advance(tester);
    expect(prefs.language, 'hi');
    expect(find.text(S.hi.chooseLanguageTitle), findsOneWidget);
    await tester.tap(find.text(s.languageEnglish));
    await advance(tester);
    expect(prefs.language, 'en');

    await tester.tap(find.text(s.continueLabel));
    await advance(tester);
    expect(find.byType(InterestsScreen), findsOneWidget);

    // CTA stays disabled until 3 genres are picked.
    expect(find.text(s.pickMore(3)), findsOneWidget);
    for (final g in ['Mythology', 'Suspense', 'Horror']) {
      await tester.tap(find.text(g).first);
      await advance(tester, const Duration(milliseconds: 400));
    }
    expect(find.text(s.continueSelected(3)), findsOneWidget);
    await tester.tap(find.text(s.continueSelected(3)));
    await advance(tester);
    expect(prefs.interests.toSet(), {'mythology', 'suspense', 'horror'});
    expect(find.byType(LoginScreen), findsOneWidget);
    expect(prefs.onboardingDone, isFalse);

    await tester.tap(find.text(s.later));
    await advance(tester, const Duration(seconds: 2));
    expect(prefs.onboardingDone, isTrue);
    expect(find.byType(AppShell), findsOneWidget);
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(find.text(s.searchHint), findsOneWidget);
    expectNoErrors(tester);
    await shutDown(tester);
  });

  testWidgets('login with the demo OTP finishes onboarding', (tester) async {
    final prefs = await bootApp(
      tester,
      storage: {
        'interests_v3': <String>['facts', 'news', 'romance'],
      },
    );
    await passSplash(tester);
    await tester.tap(find.text(s.continueLabel));
    await advance(tester);
    await tester.tap(find.text(s.continueSelected(3)));
    await advance(tester);
    expect(find.byType(LoginScreen), findsOneWidget);

    await tester.enterText(find.byType(EditableText).first, '9876543210');
    await tester.tap(find.text(s.sendCode));
    await advance(tester, const Duration(seconds: 2));
    expect(find.text(s.enterCode), findsOneWidget);

    await tester.enterText(find.byType(EditableText).last, '1234');
    await advance(tester, const Duration(seconds: 3));
    expect(prefs.onboardingDone, isTrue);
    expect(find.byType(HomeScreen), findsOneWidget);
    expectNoErrors(tester);
    await shutDown(tester);
  });

  testWidgets('home shows today\'s pick, Instagram part 2s and continue watching', (tester) async {
    await bootApp(
      tester,
      storage: returningViewer,
      seed: (p) async {
        p.saveProgress('mahabharat-untold-09', const Duration(seconds: 50));
        await p.flush();
      },
    );
    await passSplash(tester);
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(find.text(s.todaysPick), findsOneWidget);
    expect(find.text(s.forYou), findsOneWidget);
    expect(find.text(s.fromInstagramRow), findsOneWidget);
    expect(find.text(s.codeLabel('K482')), findsWidgets);

    await tester.scrollUntilVisible(find.text(s.continueWatching), 200, scrollable: find.byType(Scrollable).first);
    expect(find.text(s.continueWatching), findsOneWidget);
    expectNoErrors(tester);
    await shutDown(tester);
  });

  testWidgets('home renders in Hindi and dark mode without layout errors', (tester) async {
    await bootApp(tester, storage: {...returningViewer, 'language_v3': 'hi', 'theme_mode_v3': 'dark'});
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await passSplash(tester);
    expect(find.text(S.hi.todaysPick), findsOneWidget);
    expect(find.text(S.hi.tabHome), findsOneWidget);
    expectNoErrors(tester);
    await shutDown(tester);
  });

  testWidgets('search: an app code jumps to its episode; unknown codes say so', (tester) async {
    await bootApp(tester, storage: returningViewer);
    await passSplash(tester);
    await tester.tap(find.text(s.searchHint));
    await advance(tester);
    expect(find.byType(SearchScreen), findsOneWidget);
    expect(find.text(s.codeHelp), findsOneWidget);

    await tester.enterText(find.byType(EditableText), 'k482');
    await advance(tester, const Duration(milliseconds: 600));
    expect(find.text(s.appCodeMatch), findsOneWidget);
    expect(find.textContaining("Shakuni's Dice"), findsWidgets);

    await tester.enterText(find.byType(EditableText), 'K999');
    await advance(tester, const Duration(milliseconds: 600));
    expect(find.text(s.appCodeMatch), findsNothing);
    expect(find.text(s.codeNotFound('K999')), findsOneWidget);

    await tester.enterText(find.byType(EditableText), 'karna');
    await advance(tester, const Duration(milliseconds: 600));
    expect(find.textContaining("Karna's Last Gift"), findsWidgets);
    expectNoErrors(tester);
    await shutDown(tester);
  });

  testWidgets('my list: saved, downloads and history tabs', (tester) async {
    await bootApp(
      tester,
      storage: returningViewer,
      seed: (p) async {
        await p.toggleMyList('last-train');
        await p.markCompleted('mahabharat-untold-01');
      },
    );
    await passSplash(tester);
    await goToTab(tester, AppTab.myList);
    expect(find.byType(MyListScreen), findsOneWidget);
    expect(find.text(s.tabSaved), findsOneWidget);
    expect(find.text('The Last Train'), findsOneWidget);

    await tester.tap(find.text(s.tabDownloads));
    await advance(tester);
    expect(find.text(s.emptyDownloads), findsOneWidget);
    expect(find.text(s.browseStories), findsOneWidget);

    await tester.tap(find.text(s.tabHistory));
    await advance(tester);
    expect(find.text(s.clearHistory), findsOneWidget);
    expect(find.textContaining('Watched'), findsWidgets);
    expectNoErrors(tester);
    await shutDown(tester);
  });

  testWidgets('profile: toggles and language switch update preferences', (tester) async {
    final prefs = await bootApp(tester, storage: returningViewer);
    await passSplash(tester);
    await goToTab(tester, AppTab.profile);
    expect(find.byType(ProfileScreen), findsOneWidget);
    expect(find.text(s.guest), findsOneWidget);

    expect(prefs.autoplay, isTrue);
    await tester.tap(find.text(s.autoplayNext));
    await advance(tester);
    expect(prefs.autoplay, isFalse);

    expect(prefs.reminder, isTrue);
    await tester.tap(find.text(s.dailyReminder));
    await advance(tester);
    expect(prefs.reminder, isFalse);

    await tester.tap(find.text(s.darkMode));
    await advance(tester);
    expect(prefs.themeMode, ThemeMode.dark);
    await tester.tap(find.text(s.darkMode));
    await advance(tester);
    expect(prefs.themeMode, ThemeMode.light);

    await tester.tap(find.text(s.language));
    await advance(tester);
    await tester.tap(find.text('हिंदी').last);
    await advance(tester);
    expect(prefs.language, 'hi');
    expect(find.text(S.hi.tabProfile), findsOneWidget);
    expectNoErrors(tester);
    await shutDown(tester);
  });
}
