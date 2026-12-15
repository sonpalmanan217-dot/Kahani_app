import 'dart:async';

import 'package:flutter/physics.dart' show SpringSimulation;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';

import '../../app/qa_screens.dart';
import '../../app/routes.dart';
import '../../app/shell.dart';
import '../../design/widgets/widgets.dart';
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../services/analytics.dart';
import '../../services/auth_service.dart';
import '../../services/user_sync.dart';
import '../../services/video_pool.dart';
import '../../state/access.dart';
import '../../state/catalog.dart';
import '../../state/user_prefs.dart';
import '../player/video_chrome.dart';

part 'shorts_pages.dart';

/// The Stories feed: one reel per story, its first visible part (Part 1,
/// the episode posted on Instagram), newest Part 1 first (ties: catalog
/// order). Uploaded `shorts` rows are not part of it. Read-only.
///
/// [Catalog.firstEpisode] already applies the free-only, exclusive and
/// scheduled filters.
List<Episode> storyReels(Catalog catalog) {
  final order = <String, int>{};
  final out = <Episode>[];
  for (final s in catalog.series) {
    final first = catalog.firstEpisode(s.id);
    if (first == null) continue;
    order[s.id] = order.length;
    out.add(first);
  }
  out.sort((a, b) {
    final byDate = b.publishAt.compareTo(a.publishAt);
    return byDate != 0 ? byDate : order[a.seriesId]!.compareTo(order[b.seriesId]!);
  });
  return List.unmodifiable(out);
}

/// Screen 12 · Stories (tab body, a dark stage). Internal names keep the
/// old "Shorts" wording.
///
/// A looping feed of every story's Part 1 ([storyReels]), played with the
/// episode playback path (pool key = episode id, `video-token` kind
/// `episode`), so a reel shares its player and progress with the episode
/// player. Plays only while the Stories tab is showing, the shell route is
/// on top and the app is in the foreground.
class ShortsScreen extends StatefulWidget {
  const ShortsScreen({super.key});

  @override
  State<ShortsScreen> createState() => _ShortsScreenState();
}

class _ShortsScreenState extends State<ShortsScreen> with RouteAware, WidgetsBindingObserver {
  final _pageController = PageController();
  int _catalogVersion = -1;
  List<Episode> _reels = const [];
  int _offset = 0;
  int _index = 0;

  // Visibility.
  ModalRoute<dynamic>? _route;
  bool _routeVisible = true;
  bool _appVisible = true;
  bool _lastActive = false;

  /// Pool keys (episode ids) this screen owns (prev / current / next reel).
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

  // Map pages directly to reels so repeated loops never grow a page list.
  Episode _reelAt(int index) => _reels[(index + _offset) % _reels.length];

  String? get _currentKey => _reels.isEmpty ? null : _reelAt(_index).id;

  Episode? get _nextReel => _reels.length < 2 ? null : _reelAt(_index + 1);

  /// Keeps prev / current / next reel controllers (current / next on
  /// low-RAM phones), pins the current one and fetches the next one's
  /// playback token. The next video itself loads once the current one
  /// plays ([_preloadNext]).
  void _syncPool() {
    final pool = _pool;
    if (pool == null || _reels.isEmpty) return;
    final keys = <String>{};
    if (!pool.lowMemory && _index > 0) keys.add(_reelAt(_index - 1).id);
    final current = _currentKey;
    if (current != null) keys.add(current);
    final next = _nextReel;
    if (next != null) keys.add(next.id);
    for (final k in _ownKeys.difference(keys)) {
      pool.release(k);
    }
    _ownKeys = keys;
    _warm.removeWhere((k) => !keys.contains(k));
    if (_pinned != null && _pinned != current) pool.unpin(_pinned!);
    _pinned = current;
    if (current != null) pool.pin(current);
    pool.prefetchEpisode(next);
  }

  /// The current reel has started well: load the next one now (at its
  /// saved position, like the episode player's preload).
  void _preloadNext(Episode from) {
    final pool = _pool;
    if (pool == null || !mounted || _currentKey != from.id) return;
    final next = _nextReel;
    if (next == null) return;
    pool.preloadEpisode(next, startAt: context.read<UserPrefs>().positionOf(next.id));
    if (_warm.add(next.id)) setState(() {});
  }

  /// The next reel's poster is decoded before the swipe reaches it (the
  /// page shows it until the first frame: never a black frame).
  void _precacheNextPoster() {
    final next = _nextReel;
    if (next == null) return;
    final p = KImage.provider(next.poster, cacheWidth: storyPosterCacheWidth);
    if (p != null) unawaited(precacheImage(p, context, onError: (_, _) {}));
  }

  /// First Stories visit of the session for a viewer with no history: the
  /// feed nudges up 64 dp and springs back, showing that it swipes.
  static bool _nudgedThisSession = false;

  void _maybeNudge() {
    if (_nudgedThisSession || !mounted || context.reduceMotion) return;
    if (context.read<UserPrefs>().hasHistory || !_pageController.hasClients || _reels.length < 2) return;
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
    _syncPool();
    _precacheNextPoster();
  }

  /// A catalog change rebuilds the feed. The reel on screen stays put (and
  /// the next one already buffered stays next); new or reordered reels
  /// take the other places.
  void _syncReels(Catalog catalog) {
    if (catalog.version == _catalogVersion) return;
    final version = _catalogVersion = catalog.version;
    final reels = storyReels(catalog);
    final current = _reels.isEmpty ? null : _reelAt(_index).id;
    final next = _nextReel?.id;
    final anchor = reels.indexWhere((e) => e.id == current);
    _reels = reels;
    if (reels.length <= 1) _index = 0;
    _offset = anchor < 0 ? 0 : anchor - _index;
    if (anchor >= 0 && next != null && reels.length > 1) {
      // Preserve the adjacent video already buffered. Retain only reels
      // still present after filtering and always take their new metadata.
      final buffered = reels.indexWhere((e) => e.id == next);
      final slot = (anchor + 1) % reels.length;
      if (buffered >= 0 && buffered != slot) {
        _reels = List.of(reels);
        _reels[slot] = reels[buffered];
        _reels[buffered] = reels[slot];
      }
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || version != _catalogVersion) return;
      if (_lastActive && _reels.isNotEmpty) {
        _syncPool();
      } else {
        _onActiveChanged(false);
      }
    });
  }

  // ------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    final catalog = context.watch<Catalog>();
    final tabActive = context.select<ShellController, bool>((s) => s.tab == AppTab.shorts);
    final active = tabActive && _routeVisible && _appVisible;
    if (active != _lastActive) {
      _lastActive = active;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _onActiveChanged(active);
        if (active) _maybeNudge();
      });
    }

    if (catalog.isReady) _syncReels(catalog);

    final Widget body;
    if (!catalog.isReady) {
      body = const _ShortsSkeleton();
    } else if (_reels.isEmpty) {
      body = _ShortsEmpty(onRetry: catalog.loading ? null : () => unawaited(catalog.refresh()));
    } else {
      body = NotificationListener<ScrollNotification>(
        onNotification: _onScroll,
        child: PageView.builder(
          controller: _pageController,
          itemCount: _reels.length == 1 ? 1 : null,
          scrollDirection: Axis.vertical,
          // Build adjacent reels before a swipe reaches them.
          allowImplicitScrolling: true,
          itemBuilder: (context, i) {
            final reel = _reelAt(i);
            return _ClipPage(
              key: ValueKey('clip-$i'),
              episode: reel,
              active: active && i == _index,
              warm: _warm.contains(reel.id),
              onHealthy: () => _preloadNext(reel),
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

/// "Stories" + search, over a soft top gradient (no hard band edge).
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
                s.storiesTitle,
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
              s.noStoriesYet,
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
