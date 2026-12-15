import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kahani/services/download_service.dart';
import 'package:kahani/services/offline_hls.dart';
import 'package:kahani/services/video_token_service.dart';
import 'package:kahani/state/access.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final offline in [false, true]) {
    test('a pending playback response cannot follow a different viewer (offline=$offline)', () async {
      final started = Completer<void>();
      final release = Completer<void>();
      var user = 'A';
      final requests = <String>[];
      final service = VideoTokenService(
        functionsUrl: 'https://mock.invalid',
        enabled: true,
        accessToken: ({bool forceRefresh = false}) async => user,
        client: MockClient((req) async {
          final owner = req.headers['authorization']!;
          requests.add(owner);
          if (owner == 'Bearer A') {
            started.complete();
            await release.future;
          }
          return http.Response(
            jsonEncode({
              'url': 'https://media.invalid/${owner.split(' ').last}/master.m3u8',
              'expires_in': 14400,
              'kind': 'episode',
              'id': 'episode',
              'offline': offline,
            }),
            200,
          );
        }),
      );
      Future<PlaybackSource> request() => service.resolve(MediaKind.episode, 'episode', offline: offline);
      final old = request();
      await started.future;
      user = 'B';
      service.clearViewer();
      final cancelled = expectLater(old, throwsStateError);
      final current = request();
      release.complete();
      final result = await current;
      await cancelled;
      expect(requests, ['Bearer A', 'Bearer B']);
      expect(result.uri.path, '/B/master.m3u8');
      if (!offline) {
        expect((await request()).uri.path, '/B/master.m3u8');
        expect(requests, hasLength(2));
      }
    });
  }

  test('sign-out removes downloaded media, its key, ad access and playback server', () async {
    SharedPreferences.setMockInitialValues({});
    final sp = await SharedPreferences.getInstance();
    final root = await Directory.systemTemp.createTemp('kahani-qa-media');
    addTearDown(() => root.delete(recursive: true));
    final vault = OfflineKeyVault(() async => root);
    final dir = await Directory('${root.path}/downloads').create();
    final file = await File('${dir.path}/episode.mp4').writeAsString('local media');
    await vault.seal(List<int>.filled(16, 7), 'episode');
    final key = File('${root.path}/secure/offline.key');
    expect(await key.exists(), isTrue);
    final server = OfflineHlsServer(root: () async => dir, vault: vault);
    addTearDown(server.close);
    await server.start();
    final downloads = DownloadService(
      sp,
      isPremium: () => false,
      baseDir: () async => root,
      vault: vault,
      server: server,
    );
    final access = AccessController(sp, isPremium: () => false, premiumAvailable: () => true);
    addTearDown(access.dispose);
    await access.unlockWithAd('episode');
    expect(access.adWatchedFor('episode'), isTrue);
    await Future.wait([access.clearViewer(), downloads.clearViewer()]);
    expect(access.unlockedByAd, isEmpty);
    expect(access.adWatchedFor('episode'), isFalse);
    expect(sp.containsKey('ad_unlocked_v3'), isFalse);
    expect(await file.exists(), isFalse);
    expect(await key.exists(), isFalse);
    expect(server.running, isFalse);
  });
}
