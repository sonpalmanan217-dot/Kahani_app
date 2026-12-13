import 'dart:async';

import 'package:flutter/physics.dart' show SpringSimulation;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';

import '../../app/qa_screens.dart';
import '../../app/routes.dart';
import '../../app/shell.dart';
import '../../config.dart';
import '../../design/widgets/widgets.dart';
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../services/ad_service.dart';
import '../../services/auth_service.dart';
import '../../services/video_pool.dart';
import '../../services/video_token_service.dart';
import '../../state/catalog.dart';
import '../../state/rules.dart';
import '../../state/user_prefs.dart';
import '../player/video_chrome.dart';

part 'shorts_pages.dart';

/// Screen 12 · Shorts (tab body, a dark stage).
///
/// An endless vertical feed: the clip list loops forever. After every
/// [AppConfig.shortsNativeAdEvery] clips a native ad page is inserted, but
/// only if one has already loaded (otherwise the slot is skipped, so the
/// viewer never lands on an empty page). Plays only while the Shorts tab is
/// showing, the shell route is on top and the app is in the foreground.
class ShortsScreen extends StatefulWidget {
  const ShortsScreen({super.key});

  @override
  State<ShortsScreen> createState() => _ShortsScreenState();
}

/// One page of the feed: a clip or a native ad. When an ad is dropped (far
/// behind, or ads turned off) the page falls back to showing [clip]. The
/// clip itself is stored, so a catalog refresh never swaps the clip under a
/// page that is already built.
class _FeedItem {
  _FeedItem(this.clip, {this.ad});
  final Short clip;
  NativeAd? ad;
  bool get isAd => ad != null;
}

class _ShortsScreenState extends State<ShortsScreen> with RouteAware, WidgetsBindingObserver {
  final _pageController = PageController();
  final _feed = <_FeedItem>[];

  List<Short> _shorts = const [];
  int _nextClip = 0;
  int _clipsSinceAd = 0;
  int _index = 0;

  // Native ads (Shorts slot).
  NativeAd? _loadingAd;
  NativeAd? _readyAd;
  int _adFailures = 0;
  DateTime? _adRetryAt;

  // Visibility.
  ModalRoute<dynamic>? _route;
  bool _routeVisible = true;
  bool _appVisible = true;
  bool _lastActive = false;

  /// Pool keys this screen owns (prev / current / next clip).
  Set<String> _ownKeys = {};

  /// Keys whose video the pool was asked to load ahead (pages attach to it).
  final Set<String> _warm = {};
  String? _pinned;
  VideoPool? _pool;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _pool = context.read<VideoPool>();
    final route = ModalRoute.of(context);
    if (route != _route) {
      if (_route != null) routeObserver.unsubscribe(this);
      _route = route;
      if (route != null) {
        routeObserver.subscribe(this, route);
        _routeVisible = route.isCurrent;
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_route != null) routeObserver.unsubscribe(this);
    for (final k in _ownKeys) {
      _pool?.release(k);
    }
    for (final item in _feed) {
      item.ad?.dispose();
      item.ad = null;
    }
    _readyAd?.dispose();
    _loadingAd?.dispose();
    _pageController.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------ visibility

  @override
  void didPushNext() => setState(() => _routeVisible = false);

  @override
  void didPopNext() => setState(() => _routeVisible = true);

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final visible = state == AppLifecycleState.resumed;
    if (state == AppLifecycleState.inactive) return; // brief (control centre, calls): keep as is
    if (visible != _appVisible && mounted) setState(() => _appVisible = visible);
  }

  /// Hidden (other tab, route on top, app in background): free every clip
  /// but the current one (paused, poster covers a reload), and that one too
  /// in the background. Shown again: the current clip loads, then the next.
  void _onActiveChanged(bool active) {
    if (!mounted) return;
    final pool = _pool;
    if (pool == null) return;
    if (active) {
      _syncPool();
      return;
    }
    final current = _currentKey;
    if (_pinned != null) pool.unpin(_pinned!);
    _pinned = null;
    for (final k in _ownKeys) {
      if (k != current || !_appVisible) pool.release(k);
    }
    _ownKeys = {if (_appVisible && current != null) current};
    _warm.clear();
    setState(() {});
  }

  String? get _currentKey {
    if (_index >= _feed.length || _feed[_index].isAd) return null;
    return VideoPool.shortKey(_feed[_index].clip.id);
  }

  // ------------------------------------------------------------ feed

  bool get _adsOn => context.read<AdService>().enabled && AppConfig.shortsNativeAdEvery > 0;

  /// Grows the feed so [index] + 2 exists. Decides ad slots as it goes.
  void _extendTo(int index) {
    if (_shorts.isEmpty) return;
    const every = AppConfig.shortsNativeAdEvery;
    while (_feed.length <= index + 2) {
      if (every > 0 && _clipsSinceAd >= every) {
        _clipsSinceAd = 0;
        final ad = _readyAd;
        if (ad != null && _adsOn) {
          _readyAd = null;
          _feed.add(_FeedItem(_shorts[_nextClip % _shorts.length], ad: ad));
          continue;
        }
        // No ad loaded: skip this slot, keep the clips flowing.
      }
      _feed.add(_FeedItem(_shorts[_nextClip++ % _shorts.length]));
      _clipsSinceAd++;
    }
  }

  /// Starts loading the next native ad a few clips before its slot. Called
  /// after a page settles (never from build or mid-swipe).
  void _maybeLoadAd() {
    const every = AppConfig.shortsNativeAdEvery;
    if (!_adsOn || _readyAd != null || _loadingAd != null) return;
    if (_clipsSinceAd < every - 4) return;
    final retryAt = _adRetryAt;
    if (retryAt != null && DateTime.now().isBefore(retryAt)) return;
    _loadingAd = context.read<AdService>().createNativeAd(
      templateType: TemplateType.medium,
      onLoaded: (ad) {
        _loadingAd = null;
        _adFailures = 0;
        _adRetryAt = null;
        if (!mounted) {
          ad.dispose();
          return;
        }
        _readyAd = ad;
      },
      onFailed: () {
        _loadingAd = null;
        _adRetryAt = DateTime.now().add(adRetryDelay(_adFailures++));
      },
    );
  }

  /// Frees ads far behind the viewer and every ad when ads are off.
  void _dropAds({required bool all}) {
    for (var i = 0; i < _feed.length; i++) {
      final item = _feed[i];
      if (item.ad == null) continue;
      if (all || i < _index - 4) {
        item.ad!.dispose();
        item.ad = null;
      }
    }
    if (all) {
      _readyAd?.dispose();
      _readyAd = null;
    }
  }

  /// The next clip after the current page (skipping an ad page).
  Short? get _nextShort {
    for (var i = _index + 1; i <= _index + 2 && i < _feed.length; i++) {
      if (!_feed[i].isAd) return _feed[i].clip;
    }
    return null;
  }

  /// The clips the viewer will most likely see next, in order, the current
  /// one first (ad pages skipped): their tokens are fetched together.
  List<Short> _upcomingShorts({int count = 2 * VideoTokenService.shortBatchMax}) {
    final out = <Short>[];
    final seen = <String>{};
    for (var i = _index; i < _feed.length && out.length < count; i++) {
      if (!_feed[i].isAd && seen.add(_feed[i].clip.id)) out.add(_feed[i].clip);
    }
    // Pages not built yet draw from _shorts in order (an ad slot takes no clip).
    for (var k = 0; out.length < count && k < _shorts.length; k++) {
      final s = _shorts[(_nextClip + k) % _shorts.length];
      if (seen.add(s.id)) out.add(s);
    }
    return out;
  }

  /// Keeps prev / current / next clip controllers (current / next on
  /// low-RAM phones), pins the current one and makes sure the coming clips
  /// have tokens (~10 per call). The next video itself loads once the
  /// current one plays ([_preloadNext]).
  void _syncPool() {
    final pool = _pool;
    if (pool == null || _shorts.isEmpty || _feed.isEmpty) return;
    final keys = <String>{};
    if (!pool.lowMemory && _index > 0 && !_feed[_index - 1].isAd) {
      keys.add(VideoPool.shortKey(_feed[_index - 1].clip.id));
    }
    final current = _currentKey;
    if (current != null) keys.add(current);
    final next = _nextShort;
    if (next != null) keys.add(VideoPool.shortKey(next.id));
    for (final k in _ownKeys.difference(keys)) {
      pool.release(k);
    }
    _ownKeys = keys;
    _warm.removeWhere((k) => !keys.contains(k));
    if (_pinned != null && _pinned != current) pool.unpin(_pinned!);
    _pinned = current;
    if (current != null) pool.pin(current);
    // First, so a clip loaded below picks its token up from this batch.
    pool.prefetchShorts(_upcomingShorts());
    if (current == null && next != null) {
      // On an ad page: nothing competes, load the next clip now.
      pool.preloadShort(next);
      _warm.add(VideoPool.shortKey(next.id));
    }
  }

  /// The current clip has started well: load the next one now.
  void _preloadNext(Short from) {
    final pool = _pool;
    if (pool == null || !mounted || _currentKey != VideoPool.shortKey(from.id)) return;
    final next = _nextShort;
    if (next == null) return;
    final key = VideoPool.shortKey(next.id);
    pool.preloadShort(next);
    if (_warm.add(key)) setState(() {});
  }

  /// The next clip's poster is decoded before the swipe reaches it (the
  /// page shows it until the first frame: never a black frame).
  void _precacheNextPoster() {
    final next = _nextShort;
    if (next == null) return;
    final p = KImage.provider(next.poster, cacheWidth: shortPosterCacheWidth);
    if (p != null) unawaited(precacheImage(p, context, onError: (_, _) {}));
  }

  /// First Shorts visit of the session for a viewer with no history: the
  /// feed nudges up 64 dp and springs back, showing that it swipes.
  static bool _nudgedThisSession = false;

  void _maybeNudge() {
    if (_nudgedThisSession || !mounted || context.reduceMotion) return;
    if (context.read<UserPrefs>().hasHistory || !_pageController.hasClients || _feed.length < 2) return;
    _nudgedThisSession = true;
    KHaptics.light();
    final pos = _pageController.position;
    unawaited(
      pos.animateTo(64, duration: const Duration(milliseconds: 260), curve: KMotion.emphasized).then((_) {
        if (!mounted || !_pageController.hasClients) return;
        final p = _pageController.position;
        final sim = SpringSimulation(KMotion.dragSpring, p.pixels, 0, 0);
        unawaited(p.animateTo(0, duration: const Duration(milliseconds: 440), curve: _SpringCurve(sim)));
      }),
    );
  }

  /// PageView reports a new page half-way through the drag: only grow the
  /// feed there. The switch itself waits for the swipe to settle.
  void _onPageChanged(int i) => _extendTo(i);

  bool _onScroll(ScrollNotification n) {
    if (n is! ScrollEndNotification || n.depth != 0 || !_pageController.hasClients) return false;
    final page = _pageController.page;
    if (page == null || (page - page.round()).abs() > 0.01) return false;
    final i = page.round();
    if (i != _index) _onPageSettled(i);
    return false;
  }

  void _onPageSettled(int i) {
    setState(() => _index = i);
    _extendTo(i);
    _dropAds(all: false);
    _syncPool();
    _precacheNextPoster();
    // Ad request after the frame, off the swipe.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _maybeLoadAd();
    });
  }

  void _syncShorts(List<Short> shorts) {
    if (shorts.length == _shorts.length) {
      var same = true;
      for (var i = 0; i < shorts.length; i++) {
        if (shorts[i].id != _shorts[i].id) {
          same = false;
          break;
        }
      }
      if (same) return;
    }
    _shorts = shorts;
    if (shorts.isEmpty) return;
    // Built pages keep their clips; new pages draw from the new list.
    _extendTo(_index);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _syncPool();
    });
  }

  // ------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    final catalog = context.watch<Catalog>();
    final tabActive = context.select<ShellController, bool>((s) => s.tab == AppTab.shorts);
    final adsEnabled = context.select<AdService, bool>((a) => a.enabled);
    final active = tabActive && _routeVisible && _appVisible;
    if (active != _lastActive) {
      _lastActive = active;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _onActiveChanged(active);
        if (active) _maybeNudge();
      });
    }

    if (catalog.isReady) _syncShorts(catalog.shorts);
    if (!adsEnabled) _dropAds(all: true);

    final Widget body;
    if (!catalog.isReady) {
      body = const _ShortsSkeleton();
    } else if (_shorts.isEmpty) {
      body = _ShortsEmpty(onRetry: catalog.loading ? null : () => unawaited(catalog.refresh()));
    } else {
      body = NotificationListener<ScrollNotification>(
        onNotification: _onScroll,
        child: PageView.builder(
          controller: _pageController,
          scrollDirection: Axis.vertical,
          // Neighbour pages (and an ad's platform view) are built before
          // the swipe reaches them, not during it.
          allowImplicitScrolling: true,
          onPageChanged: _onPageChanged,
          itemBuilder: (context, i) {
            _extendTo(i);
            final item = _feed[i];
            final ad = item.ad;
            if (ad != null) return _AdPage(key: ValueKey(ad), ad: ad);
            final short = item.clip;
            return _ClipPage(
              key: ValueKey('clip-$i'),
              short: short,
              active: active && i == _index,
              warm: _warm.contains(VideoPool.shortKey(short.id)),
              onHealthy: () => _preloadNext(short),
            );
          },
        ),
      );
    }

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light.copyWith(statusBarColor: Colors.transparent),
      // A dark stage whatever the app theme (sheets opened from here too).
      child: KStage(
        child: ColoredBox(
          color: Colors.black,
          child: Stack(fit: StackFit.expand, children: [body, const _ShortsHeader()]),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- header

/// "Shorts" + search, over a soft top gradient (no hard band edge).
class _ShortsHeader extends StatelessWidget {
  const _ShortsHeader();

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final top = MediaQuery.paddingOf(context).top;
    return Positioned(
      left: 0,
      right: 0,
      top: 0,
      child: Container(
        height: top + 96,
        decoration: const BoxDecoration(gradient: videoTopScrim),
        padding: EdgeInsets.fromLTRB(KSpace.gutter, top + 8, KSpace.gutter, 0),
        alignment: Alignment.topCenter,
        child: Row(
          children: [
            Expanded(
              child: Text(
                s.shortsTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: KText.title.copyWith(color: Colors.white, fontWeight: FontWeight.w700),
              ),
            ),
            KIconButton(
              icon: Icons.search_rounded,
              semanticLabel: s.search,
              onVideo: true,
              size: 40,
              iconSize: 20,
              onTap: () => unawaited(AppNav.openSearch(context)),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- loading / empty

class _ShortsSkeleton extends StatelessWidget {
  const _ShortsSkeleton();

  @override
  Widget build(BuildContext context) {
    // Inside the dark stage: the warm shimmer reads on black.
    return const KStage(
      child: Shimmer(
        child: Stack(
          fit: StackFit.expand,
          children: [
            Positioned(
              right: 12,
              bottom: 178,
              child: Column(
                children: [
                  Skeleton(width: 48, height: 48, circle: true),
                  SizedBox(height: 28),
                  Skeleton(width: 48, height: 48, circle: true),
                  SizedBox(height: 28),
                  Skeleton(width: 48, height: 48, circle: true),
                ],
              ),
            ),
            Positioned(
              left: KSpace.gutter,
              bottom: 78,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Skeleton.line(width: 170, height: 12),
                  SizedBox(height: 10),
                  Skeleton.line(width: 210, height: 18),
                  SizedBox(height: 10),
                  Skeleton.line(width: 250, height: 12),
                ],
              ),
            ),
            Positioned(left: KSpace.gutter, right: KSpace.gutter, bottom: 16, child: Skeleton(height: 52, radius: 26)),
          ],
        ),
      ),
    );
  }
}

class _ShortsEmpty extends StatelessWidget {
  const _ShortsEmpty({required this.onRetry});
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.smart_display_outlined, size: 48, color: Colors.white54),
            const SizedBox(height: KSpace.s3),
            Text(
              s.noShortsYet,
              textAlign: TextAlign.center,
              style: KText.body.copyWith(color: Colors.white70),
            ),
            const SizedBox(height: KSpace.s4),
            _GlassPill(label: s.retry, onTap: onRetry),
          ],
        ),
      ),
    );
  }
}

/// A curve that follows a spring simulation from 1 to 0 (the nudge's
/// spring-back), normalised to 0..1.
class _SpringCurve extends Curve {
  const _SpringCurve(this.sim);
  final SpringSimulation sim;

  @override
  double transformInternal(double t) {
    final start = sim.x(0);
    if (start == 0) return t;
    return 1 - sim.x(t * 0.44) / start;
  }
}
