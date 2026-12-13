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
    int maxBatch = Analytics.defaultMaxBatch,
    int maxQueue = 1000,
    String? token = 'jwt',
    bool allowed = true,
    http.Client? client,
  }) => Analytics(
    p,
    accessToken: ({bool forceRefresh = false}) async => token,
    enabled: enabled,
    allowed: allowed,
    client: client ?? server.client,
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

  group('fewer track calls (Supabase counts every function call)', () {
    test('defaults: every 5 minutes, up to 200 events a call (the server limit)', () async {
      expect(Analytics.defaultFlushEvery, const Duration(minutes: 5));
      expect(Analytics.defaultMaxBatch, 200);
      final a = Analytics(
        await _prefs(),
        accessToken: ({bool forceRefresh = false}) async => 'jwt',
        enabled: true,
        client: server.client,
        endpoint: 'https://x.supabase.co/functions/v1/track',
      );
      expect(a.flushEvery, const Duration(minutes: 5));
      expect(a.maxBatch, 200);
      expect(a.maxQueue, greaterThanOrEqualTo(a.maxBatch));
    });

    testWidgets('the timer sends after 5 minutes, and never with nothing waiting', (tester) async {
      final a = make(await _prefs())..start();
      await tester.pump(const Duration(minutes: 5, seconds: 1));
      expect(server.bodies, isEmpty, reason: 'empty queue: no call');

      a
        ..adUnlock()
        ..share('copyLink');
      await tester.pump(const Duration(minutes: 4));
      expect(server.bodies, isEmpty, reason: 'not before 5 minutes');
      await tester.pump(const Duration(minutes: 1, seconds: 1));
      expect(server.bodies, hasLength(1));
      expect(server.names(), ['ad_unlock', 'share']);
      expect(a.queued, isEmpty);

      await tester.pump(const Duration(minutes: 5, seconds: 1));
      expect(server.bodies, hasLength(1), reason: 'sent already: the next tick is free');
      a.dispose();
    });

    test('going to the background sends at once, whatever the count', () async {
      final a = make(await _prefs())
        ..appOpen()
        ..paywallView();
      expect(server.bodies, isEmpty);
      await a.onPause();
      expect(server.bodies, hasLength(1));
      expect(server.names(), ['app_open', 'paywall_view']);
      expect(a.queued, isEmpty);
      await a.onPause();
      expect(server.bodies, hasLength(1), reason: 'nothing waiting: no call');
    });

    test('199 events wait; the 200th sends all 200 in one call', () async {
      final a = make(await _prefs());
      for (var i = 0; i < 199; i++) {
        a.paywallView();
      }
      await Future<void>.delayed(Duration.zero);
      expect(server.bodies, isEmpty);
      a.paywallView();
      await a.flush();
      expect(server.bodies, hasLength(1));
      expect(server.bodies.single['events'] as List, hasLength(200));
      expect(a.queued, isEmpty);
    });

    test('a longer backlog goes out 200 at a time, nothing lost', () async {
      final p = await _prefs();
      final a = make(p, token: null); // no session yet: everything waits
      for (var i = 0; i < 450; i++) {
        a.share(i.isEven ? 'copyLink' : 'system');
      }
      a.dispose();
      final b = make(p);
      expect(b.queued, hasLength(450));
      await b.onPause();
      for (var i = 0; i < 5 && b.queued.isNotEmpty; i++) {
        await Future<void>.delayed(Duration.zero);
        await b.flush();
      }
      expect(server.bodies.map((x) => (x['events'] as List).length), [200, 200, 50]);
      expect(server.bodies.map((x) => x['batch']).toSet(), hasLength(3));
      expect(b.queued, isEmpty);
    });

    test('opted out ("Share usage data" off): going to the background sends nothing', () async {
      final a = make(await _prefs(), allowed: false)
        ..appOpen()
        ..adUnlock();
      await a.onPause();
      expect(a.queued, isEmpty);
      expect(server.bodies, isEmpty);

      final b = make(await _prefs())..adUnlock();
      b.allowed = false;
      await b.onPause();
      expect(server.bodies, isEmpty, reason: 'the waiting queue is deleted, never sent');
    });

    test('a batch in flight when the app is closed is resent with the same id', () async {
      final p = await _prefs();
      final never = Completer<http.Response>();
      final ids = <String>[];
      final a = make(
        p,
        client: MockClient((req) {
          ids.add((jsonDecode(req.body) as Map)['batch'] as String);
          return never.future; // the OS closes the app before the answer
        }),
      )..adUnlock();
      unawaited(a.onPause());
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(ids, hasLength(1));

      // Next start: same events, same batch id (the server drops a batch it already counted).
      final b = make(p)..interstitialShown();
      expect(b.queued.map((e) => e['n']), ['ad_unlock', 'interstitial_shown']);
      await b.flush();
      expect(server.bodies.first['batch'], ids.single);
      expect(server.names(0), ['ad_unlock']);
      await b.flush();
      expect(server.names(), ['interstitial_shown']);
      expect(server.bodies.last['batch'], isNot(ids.single));
      expect(b.queued, isEmpty);
    });
  });
}
