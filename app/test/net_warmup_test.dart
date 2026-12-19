import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kahani/design/widgets/k_button.dart';
import 'package:kahani/design/widgets/pressable.dart';
import 'package:kahani/services/net_warmup.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('kahani/net');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late List<MethodCall> calls;
  late DateTime now;
  bool reply = true;

  void install({FutureOr<Object?> Function(MethodCall)? handler}) {
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (handler != null) return handler(call);
      return reply;
    });
  }

  setUp(() {
    NetWarmup.debugReset();
    calls = [];
    now = DateTime(2026, 12, 19, 10);
    reply = true;
    NetWarmup.debugNow = () => now;
    NetWarmup.debugPlatform = TargetPlatform.android;
    NetWarmup.debugBaseUrl = 'https://media.example.test';
    install();
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    NetWarmup.debugReset();
  });

  test('Android: calls kahani/net warm with the media base URL', () async {
    await NetWarmup.warm();
    expect(calls, hasLength(1));
    expect(calls.single.method, 'warm');
    expect(calls.single.arguments, 'https://media.example.test');
    expect(NetWarmup.warmCount, 1);
  });

  test('throttled to once per 45 s (well under the ~5 min keep-alive)', () async {
    expect(NetWarmup.interval, const Duration(seconds: 45));
    await NetWarmup.warm();
    now = now.add(const Duration(seconds: 20));
    await NetWarmup.warm();
    now = now.add(const Duration(seconds: 24));
    await NetWarmup.warm();
    expect(calls, hasLength(1));
    now = now.add(const Duration(seconds: 1)); // 45 s after the first
    await NetWarmup.warm();
    expect(calls, hasLength(2));
  });

  test('warmNow (tap-down) skips the throttle once the last warm-up is 20 s old', () async {
    await NetWarmup.warm();
    now = now.add(const Duration(seconds: 19));
    await NetWarmup.warmNow();
    expect(calls, hasLength(1), reason: 'socket used 19 s ago: still fresh');
    now = now.add(const Duration(seconds: 1));
    await NetWarmup.warmNow();
    expect(calls, hasLength(2), reason: '20 s: warm before the play, not after 45 s');
    // and it counts as a warm-up for the plain throttle
    now = now.add(const Duration(seconds: 30));
    await NetWarmup.warm();
    expect(calls, hasLength(2));
  });

  test('warmNow joins a warm-up that is running', () async {
    final gate = Completer<bool>();
    install(handler: (_) => gate.future);
    final a = NetWarmup.warm();
    now = now.add(const Duration(minutes: 1));
    final b = NetWarmup.warmNow();
    gate.complete(true);
    await Future.wait([a, b]);
    expect(calls, hasLength(1));
  });

  test('concurrent calls share one native request', () async {
    final gate = Completer<bool>();
    install(handler: (_) => gate.future);
    final a = NetWarmup.warm();
    final b = NetWarmup.warm();
    gate.complete(true);
    await Future.wait([a, b]);
    expect(calls, hasLength(1));
  });

  test('a failed warm-up can retry after 30 s, not the full interval', () async {
    reply = false;
    await NetWarmup.warm();
    now = now.add(const Duration(seconds: 10));
    await NetWarmup.warm();
    expect(calls, hasLength(1));
    now = now.add(const Duration(seconds: 20));
    reply = true;
    await NetWarmup.warm();
    expect(calls, hasLength(2));
  });

  test('platform error is swallowed', () async {
    install(handler: (_) => throw PlatformException(code: 'boom'));
    await expectLater(NetWarmup.warm(), completes);
  });

  test('missing native handler is a silent no-op', () async {
    messenger.setMockMethodCallHandler(channel, null);
    await expectLater(NetWarmup.warm(), completes);
  });

  test('iOS: no native call', () async {
    NetWarmup.debugPlatform = TargetPlatform.iOS;
    await NetWarmup.warm();
    expect(calls, isEmpty);
    expect(NetWarmup.warmCount, 0);
  });

  test('no MEDIA_BASE_URL: no native call', () async {
    NetWarmup.debugBaseUrl = '';
    await NetWarmup.warm();
    expect(calls, isEmpty);
  });

  testWidgets('a card warms on finger down, before the tap', (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: Pressable(
              onTapDown: NetWarmup.warmTapDown,
              onTap: () => taps++,
              haptic: false,
              child: const SizedBox(width: 100, height: 100),
            ),
          ),
        ),
      ),
    );
    final g = await tester.startGesture(tester.getCenter(find.byType(Pressable)));
    await tester.pump();
    expect(calls, hasLength(1), reason: 'warm-up started on tap-down');
    expect(taps, 0);
    await g.up();
    await tester.pump(const Duration(milliseconds: 300));
    expect(taps, 1);
  });

  testWidgets('watchLifecycle warms at start and on resume', (tester) async {
    NetWarmup.watchLifecycle();
    NetWarmup.watchLifecycle(); // second call is ignored
    await tester.pump();
    expect(calls, hasLength(1));

    now = now.add(const Duration(minutes: 1));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(calls, hasLength(2));
  });

  testWidgets('NetWarmupTicker: warms at once and every interval while visible; stops when hidden', (tester) async {
    final t = NetWarmupTicker();
    t.visible = true;
    await tester.pump();
    expect(t.running, isTrue);
    expect(calls, hasLength(1));
    t.visible = true; // no second timer
    now = now.add(NetWarmup.interval);
    await tester.pump(NetWarmup.interval);
    expect(calls, hasLength(2));
    t.visible = false;
    expect(t.running, isFalse);
    now = now.add(NetWarmup.interval * 3);
    await tester.pump(NetWarmup.interval * 3);
    expect(calls, hasLength(2), reason: 'hidden: no warm-ups');
    t.dispose();
  });

  testWidgets('NetWarmupTicker: no timer where warm-ups do nothing (iOS, no media host)', (tester) async {
    NetWarmup.debugPlatform = TargetPlatform.iOS;
    final t = NetWarmupTicker()..visible = true;
    expect(t.running, isFalse);
    NetWarmup.debugPlatform = TargetPlatform.android;
    NetWarmup.debugBaseUrl = '';
    t.visible = true;
    expect(t.running, isFalse);
    expect(calls, isEmpty);
    t.dispose();
  });

  testWidgets('KButton onTapDown fires on finger down when enabled, never when busy or disabled', (tester) async {
    var downs = 0;
    var taps = 0;
    Future<void> show({bool busy = false, bool enabled = true}) => tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: SizedBox(
            width: 200,
            child: KButton(label: 'Play', busy: busy, onTap: enabled ? () => taps++ : null, onTapDown: () => downs++),
          ),
        ),
      ),
    );
    await show();
    final g = await tester.startGesture(tester.getCenter(find.byType(KButton)));
    await tester.pump();
    expect(downs, 1);
    expect(taps, 0);
    await g.up();
    await tester.pump(const Duration(milliseconds: 300));
    expect(taps, 1);
    await show(busy: true);
    await tester.tap(find.byType(KButton));
    await show(enabled: false);
    await tester.tap(find.byType(KButton), warnIfMissed: false);
    await tester.pump(const Duration(seconds: 2));
    expect(downs, 1);
    expect(taps, 1);
  });
}
