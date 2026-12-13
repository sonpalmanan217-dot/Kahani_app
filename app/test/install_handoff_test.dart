import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kahani/l10n/strings.dart';
import 'package:kahani/main.dart';
import 'package:kahani/screens/home/home_screen.dart';
import 'package:kahani/screens/insta/from_insta_screen.dart';
import 'package:kahani/screens/insta/reel_code.dart';
import 'package:kahani/screens/onboarding/interests_screen.dart';
import 'package:kahani/services/install_handoff.dart';
import 'package:kahani/state/user_prefs.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_app.dart';

const s = S.en;
const share = 'https://kahani.app';

class FakeClipboard implements ClipboardAccess {
  FakeClipboard(this.text);
  String? text;
  int reads = 0;

  /// Like iOS `detectPatterns(.probableWebURL)`: only a web link counts.
  @override
  Future<bool> hasLink() async => RegExp(r'https?://\S').hasMatch(text ?? '');

  @override
  Future<String?> read() async {
    reads++;
    return text;
  }

  @override
  Future<void> clear() async => text = '';
}

Future<SharedPreferences> _prefs([Map<String, Object> values = const {}]) async {
  SharedPreferences.setMockInitialValues(values);
  return SharedPreferences.getInstance();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('linkFromInstallReferrer', () {
    test('code and episode', () {
      expect(linkFromInstallReferrer('kahani_code=K482').toString(), 'kahani://code/K482');
      expect(linkFromInstallReferrer('kahani_code=k482').toString(), 'kahani://code/K482');
      expect(linkFromInstallReferrer('kahani_ep=ep-2').toString(), 'kahani://episode/ep-2');
      expect(
        linkFromInstallReferrer('utm_source=insta&kahani_code=K482&utm_medium=reel').toString(),
        'kahani://code/K482',
      );
    });

    test('still-encoded values are decoded once', () {
      expect(linkFromInstallReferrer('kahani_code%3DK482').toString(), 'kahani://code/K482');
    });

    test('organic, empty and junk referrers are ignored', () {
      expect(linkFromInstallReferrer(null), isNull);
      expect(linkFromInstallReferrer(''), isNull);
      expect(linkFromInstallReferrer('utm_source=google-play&utm_medium=organic'), isNull);
      expect(linkFromInstallReferrer('kahani_code=hello'), isNull);
      expect(linkFromInstallReferrer('kahani_ep=../etc'), isNull);
      expect(linkFromInstallReferrer('kahani_ep=%E0%A4'), isNull);
      expect(linkFromInstallReferrer('x' * 2000), isNull);
    });
  });

  group('linkFromClipboard', () {
    test('markers from the share page', () {
      expect(linkFromClipboard('kahani:K482', shareBaseUrl: share).toString(), 'kahani://code/K482');
      expect(linkFromClipboard('  KAHANI:k482\n', shareBaseUrl: share).toString(), 'kahani://code/K482');
      expect(linkFromClipboard('kahani:e/ep-2', shareBaseUrl: share).toString(), 'kahani://episode/ep-2');
    });

    test('share links on our domain', () {
      expect(linkFromClipboard('https://kahani.app/k482', shareBaseUrl: share).toString(), 'kahani://code/K482');
      expect(linkFromClipboard('https://kahani.app/code/K482', shareBaseUrl: share).toString(), 'kahani://code/K482');
      expect(
        linkFromClipboard('https://www.kahani.app/e/ep-2', shareBaseUrl: share).toString(),
        'kahani://episode/ep-2',
      );
    });

    test('anything else is ignored', () {
      for (final t in [
        null,
        '',
        'hello',
        'K482',
        'kahani:',
        'kahani:hello',
        'kahani:e/',
        'kahani:e/<script>',
        'kahani://code/K482',
        'https://evil.example/k482',
        'https://kahani.app/terms',
        'https://kahani.app/k482/x',
        'http://kahani.app/k482',
        'my otp is 482',
        'kahani:K482 ${'x' * 400}',
      ]) {
        expect(linkFromClipboard(t, shareBaseUrl: share), isNull, reason: '$t');
      }
    });
  });

  group('InstallHandoff', () {
    const channel = MethodChannel('kahani/install-test');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    test('Android: reads the install referrer once', () async {
      var calls = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls++;
        expect(call.method, 'installReferrer');
        return 'kahani_code=K482';
      });
      final prefs = await _prefs();
      InstallHandoff h() => InstallHandoff(prefs, channel: channel, platform: TargetPlatform.android);
      expect((await h().run(newViewer: true)).toString(), 'kahani://code/K482');
      expect(await h().run(newViewer: true), isNull);
      expect(calls, 1);
      expect(prefs.getBool(InstallHandoff.doneKey), isTrue);
    });

    test('Android: a missing native side or error is harmless', () async {
      messenger.setMockMethodCallHandler(channel, (call) async => throw PlatformException(code: 'x'));
      final prefs = await _prefs();
      final h = InstallHandoff(prefs, channel: channel, platform: TargetPlatform.android);
      expect(await h.run(newViewer: true), isNull);
      expect(prefs.getBool(InstallHandoff.doneKey), isTrue);
    });

    test('iOS: reads the copied share link and clears it', () async {
      final clip = FakeClipboard('https://kahani.app/k482');
      final h = InstallHandoff(await _prefs(), platform: TargetPlatform.iOS, clipboard: clip, shareBaseUrl: share);
      expect((await h.run(newViewer: true)).toString(), 'kahani://code/K482');
      expect(clip.text, '');
      expect(clip.reads, 1);
    });

    test('iOS: text that is not a web link is never read (no "Allow Paste" prompt)', () async {
      for (final t in ['482913', 'call mom', '12 MG Road, Pune', 'kahani:K482']) {
        final clip = FakeClipboard(t);
        final h = InstallHandoff(await _prefs(), platform: TargetPlatform.iOS, clipboard: clip, shareBaseUrl: share);
        expect(await h.run(newViewer: true), isNull, reason: t);
        expect(clip.reads, 0, reason: t);
        expect(clip.text, t);
      }
    });

    test('iOS: a missing native pattern check counts as "no link"', () async {
      expect(await const ClipboardAccess().hasLink(), isFalse);
    });

    test('iOS: no text → clipboard is never read (no paste prompt)', () async {
      final clip = FakeClipboard(null);
      final h = InstallHandoff(await _prefs(), platform: TargetPlatform.iOS, clipboard: clip, shareBaseUrl: share);
      expect(await h.run(newViewer: true), isNull);
      expect(clip.reads, 0);
    });

    test('iOS: another web link is read but left alone', () async {
      final clip = FakeClipboard('https://example.com/recipe');
      final h = InstallHandoff(await _prefs(), platform: TargetPlatform.iOS, clipboard: clip, shareBaseUrl: share);
      expect(await h.run(newViewer: true), isNull);
      expect(clip.text, 'https://example.com/recipe');
    });

    test('returning viewers (app update) and disabled builds never look', () async {
      final clip = FakeClipboard('https://kahani.app/k482');
      final prefs = await _prefs();
      final h = InstallHandoff(prefs, platform: TargetPlatform.iOS, clipboard: clip, shareBaseUrl: share);
      expect(await h.run(newViewer: false), isNull);
      expect(clip.reads, 0);
      expect(prefs.getBool(InstallHandoff.doneKey), isTrue);

      final off = InstallHandoff(await _prefs(), platform: TargetPlatform.iOS, clipboard: clip, enabled: false);
      expect(await off.run(newViewer: true), isNull);
      expect(clip.reads, 0);
    });
  });

  group('first open', () {
    Future<UserPrefs> boot(WidgetTester tester, InstallHandoff Function(SharedPreferences) handoff) async {
      tester.view.physicalSize = const Size(390 * 3, 844 * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      final raw = await SharedPreferences.getInstance();
      final prefs = UserPrefs(raw);
      await tester.pumpWidget(
        KahaniApp(prefs: prefs, repository: FileRepo(), platformServices: false, installHandoff: handoff(raw)),
      );
      return prefs;
    }

    testWidgets('iPhone clipboard share link skips setup and opens that part', (tester) async {
      final clip = FakeClipboard('https://kahani.app/k482');
      final prefs = await boot(
        tester,
        (raw) => InstallHandoff(raw, platform: TargetPlatform.iOS, clipboard: clip, shareBaseUrl: share),
      );
      await passSplash(tester);
      expect(find.byType(FromInstaScreen), findsOneWidget);
      expect(find.byType(InterestsScreen), findsNothing);
      expect(prefs.onboardingDone, isTrue);
      expect(clip.text, '');
      expectNoErrors(tester);
      await shutDown(tester);
    });

    testWidgets('a slow referrer still lands on the part (splash waits)', (tester) async {
      const channel = MethodChannel('kahani/install-slow');
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        await Future<void>.delayed(const Duration(milliseconds: 2500));
        return 'kahani_code=K482';
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await boot(tester, (raw) => InstallHandoff(raw, channel: channel, platform: TargetPlatform.android));
      await passSplash(tester);
      expect(find.byType(FromInstaScreen), findsOneWidget);
      await shutDown(tester);
    });

    testWidgets('nothing to hand off: normal setup', (tester) async {
      await boot(
        tester,
        (raw) =>
            InstallHandoff(raw, platform: TargetPlatform.iOS, clipboard: FakeClipboard('hello'), shareBaseUrl: share),
      );
      await passSplash(tester);
      expect(find.byType(InterestsScreen), findsOneWidget);
      await shutDown(tester);
    });
  });

  group('reel code entry', () {
    testWidgets('Interests: wrong, unknown, then a real code opens that part', (tester) async {
      final prefs = await bootApp(tester);
      await passSplash(tester);
      expect(find.byType(InterestsScreen), findsOneWidget);
      expect(find.text(s.cameFromInstagram), findsOneWidget);

      await tester.tap(find.byType(ReelCodePrompt));
      await advance(tester);
      expect(find.text(s.reelCodeSub), findsOneWidget);

      await tester.enterText(find.byType(EditableText).last, 'hello');
      await tester.tap(find.text(s.openStory));
      await advance(tester);
      expect(find.text(s.notACode), findsOneWidget);

      await tester.enterText(find.byType(EditableText).last, 'k 9999');
      await tester.tap(find.text(s.openStory));
      await advance(tester, const Duration(seconds: 2));
      expect(find.text(s.codeNotFound('K9999')), findsOneWidget);

      await tester.enterText(find.byType(EditableText).last, 'k482');
      await tester.testTextInput.receiveAction(TextInputAction.go);
      await advance(tester, const Duration(seconds: 2));
      expect(find.byType(FromInstaScreen), findsOneWidget);
      expect(prefs.onboardingDone, isTrue);
      expectNoErrors(tester);
      await shutDown(tester);
    });

    testWidgets('Home shows the entry only until something is watched', (tester) async {
      await bootApp(tester, storage: returningViewer);
      await passSplash(tester);
      expect(find.byType(HomeScreen), findsOneWidget);
      expect(find.byType(ReelCodePrompt), findsOneWidget);
      await shutDown(tester);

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
      expect(find.byType(ReelCodePrompt), findsNothing);
      await shutDown(tester);
    });
  });
}
