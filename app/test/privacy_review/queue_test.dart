import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kahani/services/analytics.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  for (final switched in [false, true]) {
    test('queued episode events, switched accounts = $switched', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      var user = 'A';
      final posts = <String>[];
      final analytics = Analytics(
        prefs,
        viewerId: () => user,
        accessToken: ({bool forceRefresh = false}) async => user,
        enabled: true,
        endpoint: 'https://mock.invalid/track',
        client: MockClient((r) async {
          posts.add('${r.headers["authorization"]} ${r.body}');
          return http.Response('{}', 200);
        }),
      );
      addTearDown(analytics.dispose);
      analytics.log('episode_start', {'series': 'private-A', 'ep': 1});
      expect(analytics.queued, hasLength(1));
      if (switched) user = 'B';
      await analytics.flush();
      if (!switched) expect(posts.single, contains('Bearer A'));
      expect(posts.where((p) => p.contains('Bearer B') && p.contains('private-A')), isEmpty);
    });
  }

  test('a delayed token must never send the previous viewer’s queued events', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    var user = 'A';
    final posts = <String>[];
    final token = Completer<String>();
    final analytics = Analytics(
      prefs,
      viewerId: () => user,
      accessToken: ({bool forceRefresh = false}) => token.future,
      enabled: true,
      endpoint: 'https://mock.invalid/track',
      client: MockClient((r) async {
        posts.add('${r.headers["authorization"]} ${r.body}');
        return http.Response('{}', 200);
      }),
    );
    addTearDown(analytics.dispose);
    analytics.log('A-only');
    final sending = analytics.flush();
    user = 'B';
    analytics.viewerChanged();
    analytics.log('B-only');
    token.complete(user);
    await sending;
    expect(posts, isEmpty);
    await analytics.flush();
    expect(posts.single, contains('B-only'));
    expect(posts.single, isNot(contains('A-only')));
  });

  test('a queue survives a same-user restart but never another owner or opt-out', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    String? user = 'A';
    final paths = <String>[];
    Analytics create() => Analytics(
      prefs,
      viewerId: () => user,
      enabled: true,
      accessToken: ({bool forceRefresh = false}) async => user,
      endpoint: 'https://mock.invalid/track',
      forgetEndpoint: 'https://mock.invalid/forget',
      client: MockClient((r) async {
        paths.add(r.url.path);
        return http.Response('{}', 200);
      }),
    );
    create()
      ..log('A-only')
      ..dispose();
    user = null;
    final restored = create();
    expect(restored.queued, isEmpty);
    user = 'A';
    restored.viewerChanged();
    expect(restored.queued.single['n'], 'A-only');
    restored.dispose();
    user = 'B';
    final b = create();
    addTearDown(b.dispose);
    expect(b.queued, isEmpty);
    expect(prefs.getString(Analytics.queueKey), isNull);
    b.log('B-only');
    b.clearViewer();
    await b.flush();
    expect(b.queued, isEmpty);
    expect(prefs.containsKey(Analytics.saltKey), isFalse);
    expect(paths, isEmpty, reason: 'switching viewers must not invoke forget for the new identity');
  });

  test('an outstanding forget request cannot be sent under a new identity', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    var owner = 'A';
    final paths = <String>[];
    final wait = Completer<String>();
    final started = Completer<void>();
    final analytics = Analytics(
      prefs,
      viewerId: () => owner,
      enabled: true,
      accessToken: ({bool forceRefresh = false}) async {
        started.complete();
        return wait.future;
      },
      forgetEndpoint: 'https://mock.invalid/forget',
      client: MockClient((r) async {
        paths.add(r.url.path);
        return http.Response('{}', 200);
      }),
    );
    addTearDown(analytics.dispose);
    final result = analytics.forget();
    await started.future;
    owner = 'B';
    wait.complete(owner);
    expect(await result, isFalse);
    expect(paths, isEmpty);
  });
}
