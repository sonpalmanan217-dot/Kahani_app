import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kahani/app/deep_links.dart';
import 'package:kahani/config.dart';
import 'package:kahani/l10n/strings.dart';
import 'package:kahani/models/models.dart';
import 'package:kahani/services/ad_service.dart';
import 'package:kahani/services/download_service.dart';
import 'package:kahani/services/share_service.dart';
import 'package:kahani/state/access.dart';
import 'package:kahani/state/rules.dart';
import 'package:kahani/state/user_prefs.dart';
import 'package:shared_preferences/shared_preferences.dart';

Episode _ep(String id, {EpisodeAccess access = EpisodeAccess.free, DateTime? publishAt, String? url}) => Episode(
  id: id,
  seriesId: 's',
  episodeNumber: 1,
  title: id,
  videoUrl: url ?? 'https://cdn.example/$id.mp4',
  durationSec: 100,
  publishAt: publishAt ?? DateTime.utc(2026, 1, 1),
  access: access,
);

/// Settable "store" flag so tests can flip Premium like a purchase would.
class _PremiumFlag extends ChangeNotifier {
  bool value = false;
  void set(bool v) {
    value = v;
    notifyListeners();
  }
}

void main() {
  final now = DateTime.utc(2026, 12, 5, 12);

  group('AccessController', () {
    late SharedPreferences sp;
    late _PremiumFlag premium;
    late AccessController access;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      sp = await SharedPreferences.getInstance();
      premium = _PremiumFlag();
      access = AccessController(
        sp,
        isPremium: () => premium.value,
        premiumAvailable: () => true,
        premiumChanges: premium,
        clock: () => now,
      );
    });

    test('rewarded ad unlocks exactly that episode and is remembered', () async {
      final a = _ep('a', access: EpisodeAccess.ad);
      final b = _ep('b', access: EpisodeAccess.ad);
      expect(access.isLocked(a), isTrue);
      await access.unlockWithAd('a');
      expect(access.canPlay(a), isTrue);
      expect(access.canPlay(b), isFalse);

      // A fresh controller over the same storage still knows about it.
      final again = AccessController(sp, isPremium: () => false, premiumAvailable: () => true, clock: () => now);
      expect(again.canPlay(a), isTrue);
      expect(again.unlockedByAd, {'a'});
    });

    test('one rewarded ad unlocks the next ad parts of the series', () async {
      Episode part(int n, EpisodeAccess a) => Episode(
        id: 'p$n',
        seriesId: 's',
        episodeNumber: n,
        title: 'p$n',
        videoUrl: 'https://cdn.example/p$n.mp4',
        durationSec: 100,
        publishAt: DateTime.utc(2026, 1, 1),
        access: a,
      );
      final parts = [
        part(1, EpisodeAccess.free),
        part(2, EpisodeAccess.ad),
        part(3, EpisodeAccess.ad),
        part(4, EpisodeAccess.free),
        part(5, EpisodeAccess.ad),
        part(6, EpisodeAccess.ad),
        part(7, EpisodeAccess.premium),
      ];
      final batched = AccessController(
        sp,
        isPremium: () => false,
        premiumAvailable: () => true,
        clock: () => now,
        seriesEpisodesOf: (_) => parts,
        adUnlockCount: 3,
      );
      var notified = 0;
      batched.addListener(() => notified++);
      expect(batched.adBatch(parts[1]).map((e) => e.id), ['p2', 'p3', 'p5']);

      expect(await batched.unlockWithAd('p2'), ['p2', 'p3', 'p5']);
      expect(notified, 1);
      // The player then plays through them without asking again.
      for (final e in parts.take(5)) {
        expect(batched.canPlay(e), isTrue, reason: e.id);
      }
      expect(batched.gate(parts[5]), Gate.adOrPremium);
      expect(batched.gate(parts[6]), Gate.premiumOnly, reason: 'an ad never unlocks Premium parts');

      // Near the end of the series the batch is smaller.
      expect(await batched.unlockWithAd('p6'), ['p6']);
      expect(batched.unlockedByAd, {'p2', 'p3', 'p5', 'p6'});
      // Only the parts the ads were watched for send the claim at once; remembered.
      final again = AccessController(sp, isPremium: () => false, premiumAvailable: () => true, clock: () => now);
      expect(['p2', 'p3', 'p5', 'p6'].where(again.adWatchedFor), ['p2', 'p6']);
    });

    test('exclusive series: Premium-only, an ad unlock never opens it', () async {
      final excl = AccessController(
        sp,
        isPremium: () => premium.value,
        premiumAvailable: () => true,
        premiumChanges: premium,
        clock: () => now,
        exclusiveOf: (e) => e.seriesId == 'x',
      );
      final free = Episode(
        id: 'x1',
        seriesId: 'x',
        episodeNumber: 1,
        title: 'x1',
        videoUrl: 'https://cdn.example/x1.mp4',
        durationSec: 100,
        publishAt: DateTime.utc(2026, 1, 1),
      );
      expect(excl.isExclusive(free), isTrue);
      expect(excl.isExclusive(_ep('a')), isFalse);
      expect(excl.gate(free), Gate.premiumOnly);
      expect(excl.canPlay(_ep('a')), isTrue, reason: 'other series unchanged');
      await excl.unlockWithAd('x1');
      expect(excl.gate(free), Gate.premiumOnly);
      final xs = AccessController(
        sp,
        isPremium: () => false,
        premiumAvailable: () => true,
        clock: () => now,
        exclusiveOf: (e) => e.seriesId == 'x',
        seriesEpisodesOf: (_) => [free],
        adUnlockCount: 3,
      );
      expect(xs.adBatch(free), isEmpty, reason: 'never in an ad batch');
      expect(await xs.unlockWithAd('x1'), isEmpty);
      premium.set(true);
      expect(excl.canPlay(free), isTrue);
    });

    test('an episode not out yet stays hidden, even after an ad unlock', () async {
      final soon = _ep('soon', publishAt: now.add(const Duration(hours: 3)));
      await access.unlockWithAd('soon');
      expect(access.gate(soon), Gate.hidden);
      expect(access.canPlay(soon), isFalse);
      expect(access.isLocked(soon), isFalse);
    });

    test('buying Premium opens everything and notifies listeners', () {
      var notified = 0;
      access.addListener(() => notified++);
      final p = _ep('p', access: EpisodeAccess.premium);
      expect(access.canPlay(p), isFalse);
      premium.set(true);
      expect(notified, 1);
      expect(access.canPlay(p), isTrue);
      expect(
        access.gate(_ep('soon', publishAt: now.add(const Duration(hours: 3)))),
        Gate.hidden,
        reason: 'no early access',
      );
      expect(access.gate(_ep('far', publishAt: now.add(const Duration(days: 2)))), Gate.hidden);
    });
  });

  group('UserPrefs', () {
    late DateTime clock;
    late UserPrefs prefs;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      clock = DateTime(2026, 12, 3, 20);
      prefs = UserPrefs(await SharedPreferences.getInstance(), clock: () => clock);
    });

    test('defaults are sensible for a first open', () {
      expect(prefs.onboardingDone, isFalse);
      expect(prefs.language, 'en');
      expect(prefs.autoplay, isTrue);
      expect(prefs.myList, isEmpty);
      expect(prefs.streak.current, 0);
    });

    test('streak counts days with a completed episode or 30 s watched', () async {
      await prefs.markCompleted('e1');
      clock = DateTime(2026, 12, 4, 9);
      prefs.saveProgress('e2', const Duration(seconds: 10));
      expect(prefs.streak.current, 1, reason: '10 s is not enough to count the day');
      prefs.saveProgress('e2', const Duration(seconds: 31));
      expect(prefs.streak.current, 2);
      clock = DateTime(2026, 12, 5, 9);
      expect(prefs.streak.current, 2, reason: 'today not watched yet keeps the streak');
      clock = DateTime(2026, 12, 7, 9);
      expect(prefs.streak.current, 0);
      expect(prefs.streak.best, 2);
    });

    test('progress, completion and continue-watching order', () async {
      prefs.saveProgress('a', const Duration(seconds: 40));
      prefs.saveProgress('b', const Duration(seconds: 20));
      expect(prefs.inProgressIds, ['b', 'a']);
      expect(prefs.progressFraction('a', 100), closeTo(0.4, 1e-9));
      await prefs.markCompleted('b');
      expect(prefs.inProgressIds, ['a']);
      expect(prefs.progressFraction('b', 100), 1);
      expect(prefs.positionOf('b'), Duration.zero);
      expect(prefs.history.first.episodeId, 'b');
      await prefs.clearHistory();
      expect(prefs.history, isEmpty);
    });

    test('my list, likes and settings persist', () async {
      expect(await prefs.toggleMyList('ramayan'), isTrue);
      expect(prefs.inMyList('ramayan'), isTrue);
      expect(await prefs.toggleMyList('ramayan'), isFalse);
      await prefs.like('e1');
      await prefs.like('e1');
      expect(prefs.isLiked('e1'), isTrue);
      await prefs.setAutoplay(false);
      await prefs.setInterests(['horror', 'facts', 'news']);
      await prefs.completeOnboarding();

      final reopened = UserPrefs(prefs.raw);
      expect(reopened.language, 'en');
      expect(reopened.autoplay, isFalse);
      expect(reopened.interests, ['horror', 'facts', 'news']);
      expect(reopened.onboardingDone, isTrue);
    });
  });

  group('DownloadService', () {
    late Directory dir;
    late SharedPreferences sp;
    var premium = false;
    var requests = 0;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      sp = await SharedPreferences.getInstance();
      dir = await Directory.systemTemp.createTemp('kahani_dl_');
      premium = false;
      requests = 0;
    });
    tearDown(() async {
      if (await dir.exists()) await dir.delete(recursive: true);
    });

    DownloadService make({int status = 200}) => DownloadService(
      sp,
      isPremium: () => premium,
      baseDir: () async => dir,
      client: MockClient((req) async {
        requests++;
        return http.Response.bytes(List.filled(2048, 7), status);
      }),
    );

    test('free viewers are capped at the free limit, counting downloads in flight', () async {
      final d = make();
      const limit = AppConfig.freeDownloadLimit;
      final running = [for (var i = 0; i < limit; i++) d.download(_ep('e$i'))];
      expect(d.usedSlots, limit);
      expect(await d.download(_ep('extra')), DownloadResult.limitReached);
      expect(await Future.wait(running), everyElement(DownloadResult.done));
      expect(d.downloadedIds.length, limit);
      expect(d.totalBytes, 2048 * limit);
      expect(d.freeSlotsLeft, 0);

      await d.remove('e0');
      expect(d.canDownloadMore, isTrue);
      expect(await d.download(_ep('extra')), DownloadResult.done);
    });

    test('Premium is unlimited', () async {
      premium = true;
      final d = make();
      for (var i = 0; i < AppConfig.freeDownloadLimit + 2; i++) {
        expect(await d.download(_ep('p$i')), DownloadResult.done);
      }
      expect(d.downloadedIds.length, AppConfig.freeDownloadLimit + 2);
    });

    test('same episode twice is one download; HLS is not supported; failures clean up', () async {
      final d = make();
      final f1 = d.download(_ep('x'));
      final f2 = d.download(_ep('x'));
      expect(await f1, DownloadResult.done);
      expect(await f2, DownloadResult.done);
      expect(requests, 1);
      expect(await d.localFile('x'), isNotNull);
      expect(await d.download(_ep('hls', url: 'https://cdn.example/a/master.m3u8')), DownloadResult.notSupported);

      final bad = make(status: 404);
      expect(await bad.download(_ep('missing')), DownloadResult.failed);
      expect(bad.isDownloaded('missing'), isFalse);
      expect(dir.listSync(recursive: true).where((f) => f.path.endsWith('.part')), isEmpty);
    });

    test('index survives a restart and drops files deleted from disk', () async {
      final d = make();
      await d.download(_ep('keep'));
      await d.download(_ep('gone'));
      File('${dir.path}/downloads/gone.mp4').deleteSync();
      final again = make();
      expect(again.isDownloaded('keep'), isTrue);
      expect(await again.localFile('gone'), isNull);
      expect(again.isDownloaded('gone'), isFalse);
    });
  });

  group('AdService', () {
    test('no ads before the SDK is ready, and never for Premium', () {
      var premium = false;
      final ads = AdService(isPremium: () => premium);
      for (var i = 0; i < 6; i++) {
        ads.onEpisodeCompleted();
      }
      expect(ads.policy.completedSinceLast, 6);
      expect(ads.enabled, isFalse);
      expect(ads.breakDue, isFalse, reason: 'not initialised (tests, simulator, no consent)');
      premium = true;
      expect(ads.policy.isDue(now: DateTime.now(), isPremium: premium), isFalse);
      ads.dispose();
    });

    test('a break only follows completed episodes (never mid-story)', () {
      final p = AdBreakPolicy(every: AppConfig.interstitialEvery, minGap: Duration.zero);
      // Progress inside an episode never touches the policy; only completions do.
      expect(p.isDue(now: now, isPremium: false), isFalse);
      for (var i = 0; i < AppConfig.interstitialEvery - 1; i++) {
        p.onEpisodeCompleted();
        expect(p.isDue(now: now, isPremium: false), isFalse);
      }
      p.onEpisodeCompleted();
      expect(p.isDue(now: now, isPremium: false), isTrue);
      p.onShown(now);
      expect(p.completedSinceLast, 0);
      expect(p.isDue(now: now, isPremium: false), isFalse);
    });

    test('config defaults match the product rules', () {
      expect(AppConfig.interstitialEvery, 3);
      expect(AppConfig.shortsNativeAdEvery, 6);
      expect(AppConfig.interstitialGapMinutes, greaterThan(0));
    });
  });

  group('DeepLinkController', () {
    test('holds the latest valid link until taken', () {
      final links = DeepLinkController(enabled: false);
      var notified = 0;
      links.addListener(() => notified++);
      links.handle(Uri.parse('mailto:x@y.z'));
      expect(links.pending, isNull);
      links.handle(Uri.parse('kahani://code/k482'));
      links.handle(Uri.parse('https://kahani.app/e/last-train-02'));
      expect(notified, 2);
      expect(links.take()?.episodeId, 'last-train-02');
      expect(links.take(), isNull);
      links.dispose();
    });

    test('share links built from config parse back', () {
      AppConfig.debugShareBaseUrl = 'https://kahani-links.example.workers.dev/';
      addTearDown(() => AppConfig.debugShareBaseUrl = null);
      expect(AppConfig.hasShareLinks, isTrue);
      final ep = Episode(
        id: 'abc-01',
        seriesId: 's',
        episodeNumber: 1,
        title: 'abc',
        videoUrl: 'https://cdn.example/abc.mp4',
        durationSec: 100,
        publishAt: DateTime.utc(2026, 1, 1),
        appCode: 'K482',
      );
      final link = ShareService.linkFor(ep)!;
      expect(link.toString(), 'https://kahani-links.example.workers.dev/k482');
      expect(parseLink(link)?.code, 'K482');
      expect(ShareService.captionFor(S.en, ep), contains('kahani-links.example.workers.dev/k482'));
      expect(parseLink(Uri.parse('${AppConfig.deepLinkScheme}://episode/abc-01'))?.episodeId, 'abc-01');
    });

    test('no SHARE_BASE_URL (the default): store link + app code, never a dead link', () {
      AppConfig.debugShareBaseUrl = '';
      addTearDown(() => AppConfig.debugShareBaseUrl = null);
      expect(AppConfig.hasShareLinks, isFalse);
      for (final bad in ['kahani.app', 'ftp://x.workers.dev', '  ']) {
        AppConfig.debugShareBaseUrl = bad;
        expect(AppConfig.shareBaseUri, isNull, reason: bad);
      }
      AppConfig.debugShareBaseUrl = '';
      final ep = Episode(
        id: 'abc-01',
        seriesId: 's',
        episodeNumber: 1,
        title: 'abc',
        videoUrl: 'https://cdn.example/abc.mp4',
        durationSec: 100,
        publishAt: DateTime.utc(2026, 1, 1),
        appCode: 'K482',
      );
      expect(ShareService.episodeLink(ep), isNull);
      // Tests run as Android: the Play page is always known.
      expect(ShareService.linkFor(ep).toString(), AppConfig.playStoreUrl);
      expect(AppConfig.inviteUrl, AppConfig.playStoreUrl);
      final caption = ShareService.captionFor(S.en, ep);
      expect(caption, contains('play.google.com/store/apps/details?id=${AppConfig.androidPackage}'));
      expect(caption, contains('K482'));
      expect(caption, isNot(contains('kahani.app')));
    });
  });
}
