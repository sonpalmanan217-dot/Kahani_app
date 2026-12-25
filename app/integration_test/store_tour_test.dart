// Store screenshot tour (not a regular test). Drives the real app on a
// simulator and prints `SHOT:<name>` when a screen is ready; the host script
// (docs/store/source/capture_ios.sh) takes a simulator screenshot on each marker.
// Run only with --dart-define=KAHANI_STORE_CAPTURE=true.
import 'package:flutter/material.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:kahani/main.dart' as app;

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('store tour', (tester) async {
    Future<void> wait(int ms) async {
      await tester.pump();
      await Future<void>.delayed(Duration(milliseconds: ms));
      await tester.pump();
    }

    Future<bool> waitFor(Finder f, {int seconds = 30}) async {
      for (var i = 0; i < seconds * 4; i++) {
        if (f.evaluate().isNotEmpty) return true;
        await wait(250);
      }
      return false;
    }

    void dump(String where) {
      final texts = find.byType(Text).evaluate().map((e) => (e.widget as Text).data).whereType<String>().take(40).join(' | ');
      // ignore: avoid_print
      print('TEXTS@$where: $texts');
    }

    Future<void> shot(String name, {int settleMs = 2500}) async {
      await wait(settleMs);
      // ignore: avoid_print
      print('SHOT:$name');
      await wait(2500); // host takes the screenshot meanwhile
    }

    Future<void> tapText(String t, {bool last = false}) async {
      final f = find.text(t);
      if (!await waitFor(f)) {
        dump('missing "$t"');
        fail('text not found: $t');
      }
      await tester.tap(last ? f.last : f.first, warnIfMissed: false);
      await wait(600);
    }

    Future<void> back() async {
      await tester.binding.handlePopRoute();
      await wait(1500);
    }

    Future<void> openCode(String code) async {
      await tapText('Stories or codes');
      await wait(1200);
      final field = find.byType(EditableText);
      await waitFor(field);
      await tester.enterText(field.first, code);
      await wait(3000);
      FocusManager.instance.primaryFocus?.unfocus();
      await wait(1500);
    }

    app.main();
    await waitFor(find.text('Pick a genre'), seconds: 60);
    await wait(1500);

    // Onboarding: pick genres, accept terms, skip sign-in.
    for (final g in ['Mythology', 'Suspense', 'Romance', 'Horror']) {
      final f = find.text(g);
      if (f.evaluate().isNotEmpty) {
        await tester.tap(f.first, warnIfMissed: false);
        await wait(400);
      }
    }
    final cta = find.byWidgetPredicate((w) => w is Text && w.data != null && RegExp(r'^(Continue|Next|Start|Let)').hasMatch(w.data!));
    if (!await waitFor(cta, seconds: 5)) dump('onboarding-cta');
    await tester.tap(cta.last, warnIfMissed: false);
    await wait(1500);
    await tapText('I agree');
    await wait(1500);
    await tapText('Later');
    await wait(8000);
    await shot('home', settleMs: 3000);

    // Reel code search result (live code K107 = At My Ex's Wedding, Part 2).
    await openCode('K107');
    await shot('code');

    // Watch two parts briefly so Continue watching has entries.
    for (final c in ['K100', 'K125']) {
      await tapText('Play');
      await wait(12000);
      await back();
      await wait(1000);
      final clear = find.byIcon(Icons.close);
      if (clear.evaluate().isNotEmpty) {
        await tester.tap(clear.first, warnIfMissed: false);
        await wait(500);
      }
      await tester.enterText(find.byType(EditableText).first, c == 'K100' ? 'K125' : 'K106');
      await wait(3000);
      FocusManager.instance.primaryFocus?.unfocus();
      await wait(1000);
    }

    // Player: K106 (At My Ex's Wedding, Part 1). Frames through the episode, then pause.
    await tapText('Play');
    for (var s = 1; s <= 11; s++) {
      await wait(5500);
      // ignore: avoid_print
      print('SHOT:play_$s');
    }
    await tester.tapAt(const Offset(220, 420));
    await shot('paused', settleMs: 1500);
    await back();
    await back();

    // Stories feed.
    await tapText('Stories', last: true);
    await wait(10000);
    await shot('stories_1', settleMs: 500);
    for (var i = 2; i <= 6; i++) {
      await tester.fling(find.byType(PageView).first, const Offset(0, -700), 2000);
      await wait(9000);
      await shot('stories_$i', settleMs: 500);
    }

    // Home, scrolled to Continue watching.
    await tapText('Home', last: true);
    await wait(4000);
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -650));
    await shot('continue_1');
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -350));
    await shot('continue_2');
    dump('end');
  }, timeout: const Timeout(Duration(minutes: 12)));
}
