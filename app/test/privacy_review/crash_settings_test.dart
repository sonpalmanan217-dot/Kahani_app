import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:kahani/services/crash_reporting.dart';

void main() {
  test('a slow startup identity cannot enable crash reports after opt-out', () async {
    final wait = Completer<void>();
    final started = Completer<void>();
    final calls = <String>[];
    final writer = CrashSettingsWriter(
      setCollection: (v) async => calls.add('allow $v'),
      identify: (id) async {
        calls.add('viewer $id');
        if (id == 'A') {
          started.complete();
          await wait.future;
        }
      },
      deletePending: () async => calls.add('delete'),
    );
    final first = writer.write(enabled: true, viewer: 'A');
    await started.future;
    final off = writer.write(enabled: false);
    wait.complete();
    await Future.wait([first, off]);
    expect(calls, ['viewer A', 'allow false', 'viewer ', 'delete']);
  });

  test('a new opt-in must wait for the previous viewer’s pending report cleanup', () async {
    final calls = <String>[];
    final writer = CrashSettingsWriter(
      setCollection: (v) async => calls.add('allow $v'),
      identify: (id) async {
        calls.add('viewer $id');
        if (id.isEmpty) throw StateError('fake native error');
      },
      deletePending: () async => calls.add('delete'),
    );
    await Future.wait([writer.write(enabled: false), writer.write(enabled: true, viewer: 'B')]);
    expect(calls, ['allow false', 'viewer ', 'delete', 'viewer B', 'allow true']);
  });

  test('failure to identify the current viewer fails closed', () async {
    final settings = <bool>[];
    final writer = CrashSettingsWriter(
      setCollection: (v) async => settings.add(v),
      identify: (_) async => throw StateError('offline'),
      deletePending: () async {},
    );
    await writer.write(enabled: true, viewer: 'B');
    expect(settings, [false]);
  });
}
