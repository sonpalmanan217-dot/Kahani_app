import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kahani/models/models.dart';
import 'package:kahani/services/analytics.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<SharedPreferences> _prefs([Map<String, Object> values = const {}]) async {
  SharedPreferences.setMockInitialValues(values);
  return SharedPreferences.getInstance();
}

Episode _ep(String id, int n, {bool part2 = false}) => Episode(
  id: id,
  seriesId: 'last-train',
  episodeNumber: n,
  title: 't',
  videoUrl: '',
  durationSec: 90,
  publishAt: DateTime(2026),
  instagramPart2: part2,
);

/// Records every POST body; answers with [status].
class _Server {
  int status = 200;
  final List<Map<String, dynamic>> bodies = [];
  final List<String?> auth = [];

  http.Client get client => MockClient((req) async {
    bodies.add(jsonDecode(req.body) as Map<String, dynamic>);
    auth.add(req.headers['authorization']);
    return http.Response('{}', status);
  });

  List<String> names([int i = -1]) =>
      ((i < 0 ? bodies.last : bodies[i])['events'] as List).map((e) => (e as Map)['n'] as String).toList();
}

void main() {
  late DateTime now;
  late _Server server;

  Analytics make(
    SharedPreferences p, {
    bool enabled = true,
    TargetPlatform platform = TargetPlatform.android,
    int maxBatch = 50,
    int maxQueue = 500,
    String? token = 'jwt',
  }) => Analytics(
    p,
    accessToken: ({bool forceRefresh = false}) async => token,
    enabled: enabled,
    client: server.client,
    endpoint: 'https://x.supabase.co/functions/v1/track',
    platform: platform,
    maxBatch: maxBatch,
    maxQueue: maxQueue,
    clock: () => now,
  );

  setUp(() {
    now = DateTime.utc(2026, 12, 12, 10);
    server = _Server();
  });

  test('off: nothing is queued or sent', () async {
    final a = make(await _prefs(), enabled: false);
    a
      ..appOpen(newViewer: true)
      ..adUnlock();
    await a.flush();
    expect(a.queued, isEmpty);
    expect(server.bodies, isEmpty);
  });

  test('the global instance is a silent no-op until installed', () {
    Analytics.install(null);
    expect(Analytics.I.enabled, isFalse);
    Analytics.I.adUnlock(); // must not throw
  });

  test('batches events with the user token and clears them on 200', () async {
    final p = await _prefs();
    final a = make(p);
    a
      ..appOpen()
      ..adUnlock()
      ..share('whatsappStatus');
    await a.flush();
    expect(server.bodies, hasLength(1));
    expect(server.auth.single, 'Bearer jwt');
    expect(server.names(), ['app_open', 'ad_unlock', 'share']);
    final ev = (server.bodies.single['events'] as List).last as Map;
    expect(ev['p'], {'target': 'whatsappStatus'});
    expect(ev['t'], now.millisecondsSinceEpoch);
    expect(server.bodies.single['batch'], isA<String>());
    expect(a.queued, isEmpty);
  });

  test('no token yet (no session): events wait', () async {
    final a = make(await _prefs(), token: null);
    a.adUnlock();
    await a.flush();
    expect(server.bodies, isEmpty);
    expect(a.queued, hasLength(1));
  });

  test('a failed send keeps the events and retries the same batch id', () async {
    final a = make(await _prefs());
    a.adUnlock();
    server.status = 503;
    await a.flush();
    expect(a.queued, hasLength(1));
    a.interstitialShown(); // arrives after the failed attempt
    await a.flush(); // backing off: nothing sent
    expect(server.bodies, hasLength(1));
    now = now.add(const Duration(minutes: 2));
    server.status = 200;
    await a.flush();
    expect(server.bodies, hasLength(2));
    expect(server.bodies[1]['batch'], server.bodies[0]['batch']);
    expect(server.names(1), ['ad_unlock']);
    expect(a.queued, hasLength(1));
    await a.flush();
    expect(server.names(), ['interstitial_shown']);
    expect(server.bodies.last['batch'], isNot(server.bodies[0]['batch']));
    expect(a.queued, isEmpty);
  });

  test('400 (bad batch) is dropped, never retried forever', () async {
    final a = make(await _prefs());
    a.adUnlock();
    server.status = 400;
    await a.flush();
    expect(a.queued, isEmpty);
  });

  test('queue is capped and a full batch flushes on its own', () async {
    final a = make(await _prefs(), maxBatch: 3, maxQueue: 4, token: null);
    for (var i = 0; i < 6; i++) {
      a.paywallView();
    }
    expect(a.queued, hasLength(4));
  });

  test('trimming a full queue never touches the batch being sent', () async {
    final gate = Completer<void>();
    final sent = <List<String>>[];
    final ids = <String>[];
    final slow = Analytics(
      await _prefs(),
      accessToken: ({bool forceRefresh = false}) async => 'jwt',
      enabled: true,
      client: MockClient((req) async {
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        sent.add((body['events'] as List).map((e) => '${((e as Map)['p'] as Map?)?['target']}').toList());
        ids.add(body['batch'] as String);
        await gate.future;
        return http.Response('{}', 200);
      }),
      endpoint: 'https://x.supabase.co/functions/v1/track',
      maxBatch: 2,
      maxQueue: 4,
      clock: () => now,
    );
    slow.share('a');
    slow.share('b'); // full batch: sending a, b (waits on the gate)
    await Future<void>.delayed(Duration.zero);
    for (final t in ['c', 'd', 'e', 'f']) {
      slow.share(t); // over the cap while a, b are in flight
    }
    expect(slow.queued.map((e) => (e['p'] as Map)['target']), ['a', 'b', 'e', 'f']);
    gate.complete();
    await slow.flush();
    await Future<void>.delayed(Duration.zero);
    await slow.flush();
    expect(sent.first, ['a', 'b']);
    expect(sent.last, ['e', 'f'], reason: 'unsent events are not deleted as "sent"');
    expect(ids.toSet(), hasLength(ids.length));
    expect(slow.queued, isEmpty);
  });

  test('queue survives an app restart', () async {
    final p = await _prefs();
    make(p, token: null)
      ..adUnlock()
      ..dispose();
    final b = make(p);
    expect(b.queued, hasLength(1));
    await b.flush();
    expect(server.names(), ['ad_unlock']);
  });

  test('episode start/complete only the first time; part 2 flagged', () async {
    final a = make(await _prefs());
    a
      ..episodeStart(_ep('lt-1', 1))
      ..episodeStart(_ep('lt-1', 1))
      ..episodeStart(_ep('lt-2', 2))
      ..episodeStart(_ep('lt-7', 7, part2: true))
      ..episodeComplete(_ep('lt-1', 1))
      ..episodeComplete(_ep('lt-1', 1));
    expect(a.queued.map((e) => e['n']), [
      'episode_start',
      'episode_start',
      'part2_start',
      'episode_start',
      'part2_start',
      'episode_complete',
    ]);
    expect(a.queued.first['p'], {'series': 'last-train', 'ep': 1});
  });

  group('install source (first open only)', () {
    List<Object?> sources(Analytics a) =>
        a.queued.where((e) => e['n'] == 'install_source').map((e) => (e['p'] as Map)['source']).toList();

    test('Android referrer / iPhone clipboard', () async {
      final a = make(await _prefs())..appOpen(newViewer: true);
      expect(a.queued.first['p'], {'first': true});
      a.installChecked(link: Uri.parse('kahani://code/K482'));
      expect(sources(a), ['referrer']);

      final b = make(await _prefs(), platform: TargetPlatform.iOS)
        ..appOpen(newViewer: true)
        ..installChecked(link: Uri.parse('kahani://code/K482'));
      expect(sources(b), ['clipboard']);
    });

    test('opened by a share link', () async {
      final a = make(await _prefs())
        ..appOpen(newViewer: true)
        ..installChecked(openedByLink: true);
      expect(sources(a), ['link']);
    });

    test('typed an app code in the first session', () async {
      final a = make(await _prefs())
        ..appOpen(newViewer: true)
        ..installChecked();
      expect(sources(a), isEmpty);
      a
        ..searchCodeUsed()
        ..searchCodeUsed();
      expect(sources(a), ['code']);
    });

    test('nothing: organic when the app goes to the background', () async {
      final a = make(await _prefs(), token: null)
        ..appOpen(newViewer: true)
        ..installChecked();
      await a.onPause();
      expect(sources(a), ['organic']);
    });

    test('killed before it was known: organic on the next start', () async {
      final p = await _prefs();
      make(p, token: null)
        ..appOpen(newViewer: true)
        ..installChecked()
        ..dispose();
      final b = make(p, token: null)..appOpen();
      expect(sources(b), ['organic']);
    });

    test('app update (setup already done): no first open, no source', () async {
      final a = make(await _prefs())
        ..appOpen()
        ..installChecked(link: Uri.parse('kahani://code/K482'));
      expect(a.queued.single['p'], isNull);
      expect(sources(a), isEmpty);
    });
  });

  test('resume counts as an open only after 30 minutes away', () async {
    final a = make(await _prefs(), token: null)..appOpen();
    now = now.add(const Duration(minutes: 10));
    a.onResume();
    expect(a.queued.where((e) => e['n'] == 'app_open'), hasLength(1));
    now = now.add(const Duration(minutes: 31));
    a.onResume();
    expect(a.queued.where((e) => e['n'] == 'app_open'), hasLength(2));
  });
}
