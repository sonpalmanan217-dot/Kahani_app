import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';

import '../../app/qa_screens.dart';
import '../../app/routes.dart';
import '../../design/widgets/widgets.dart';
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../services/ad_service.dart';
import '../../services/analytics.dart';
import '../../services/auth_service.dart';
import '../../services/user_sync.dart';
import '../../services/video_pool.dart';
import '../../services/video_token_service.dart';
import '../../state/access.dart';
import '../../state/catalog.dart';
import '../../state/rules.dart';
import '../../state/user_prefs.dart';
import '../series/episode_row.dart';
import 'next_up_overlay.dart';
import 'video_chrome.dart';

/// Share disc green and liked-heart red.
const _shareGreen = KAccent.shareGreen;
const _heartRed = KAccent.heartRed;

/// Screen 07 — full-screen vertical player (a dark stage: [KStage]). Swipe up/down moves through the
/// series; the next episode is preloaded through [VideoPool].
class PlayerScreen extends StatefulWidget {
  const PlayerScreen({super.key, required this.episodeId});

  /// Episode to start on; swipe up/down moves through its series.
  final String episodeId;

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> with RouteAware, WidgetsBindingObserver {
  late final VideoPool _pool = context.read<VideoPool>();
  PageController? _pager;
  List<Episode> _episodes = const [];
  int _index = 0;

  /// Another route (sheet, ad break, share) covers the player.
  bool _covered = false;

  /// App in the background.
  bool _backgrounded = false;

  /// Moving pages from code (play next / episodes sheet): skip the
  /// lock + ad checks that a finger swipe triggers.
  bool _programmatic = false;
  bool _gating = false;
  bool _navBusy = false;
  final Set<String> _touched = {};
  String? _pinned;
  ModalRoute<dynamic>? _route;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route != null && route != _route) {
      if (_route != null) routeObserver.unsubscribe(this);
      _route = route;
      routeObserver.subscribe(this, route);
    }
    if (_pager == null) {
      final catalog = context.read<Catalog>();
      final ep = catalog.episodeById(widget.episodeId);
      if (ep != null) {
        final list = catalog.episodesOf(ep.seriesId);
        _episodes = list.any((e) => e.id == ep.id) ? list : [ep];
        _index = _episodes.indexWhere((e) => e.id == ep.id);
        _pager = PageController(initialPage: _index);
        _afterPageSettled(_index);
      }
    }
  }

  @override
  void dispose() {
    routeObserver.unsubscribe(this);
    WidgetsBinding.instance.removeObserver(this);
    _pager?.dispose();
    // Pages (children) have saved their progress by now.
    for (final id in _touched) {
      _pool.release(id);
    }
    super.dispose();
  }

  // ---------------------------------------------------------------- lifecycle

  @override
  void didPushNext() => setState(() => _covered = true);

  @override
  void didPopNext() => setState(() => _covered = false);

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final bg = state != AppLifecycleState.resumed;
    if (bg != _backgrounded) setState(() => _backgrounded = bg);
  }

  // ---------------------------------------------------------------- paging

  Episode? _at(int i) => (i >= 0 && i < _episodes.length) ? _episodes[i] : null;

  /// Keeps prev/current/next alive (current/next on low-RAM phones), pins
  /// the current one and fetches the next one's token. Its video loads
  /// later, once the current one plays well ([_preloadNext]).
  void _afterPageSettled(int i) {
    final access = context.read<AccessController>();
    final keep = <String>{};
    for (final e in [if (!_pool.lowMemory) _at(i - 1), _at(i), _at(i + 1)]) {
      if (e != null) keep.add(e.id);
    }
    for (final id in _touched.where((id) => !keep.contains(id)).toList()) {
      _pool.release(id);
      _touched.remove(id);
    }
    _touched.addAll(keep);
    final cur = _at(i);
    if (_pinned != null && _pinned != cur?.id) _pool.unpin(_pinned!);
    _pinned = cur?.id;
    if (cur != null) _pool.pin(cur.id);
    final next = _at(i + 1);
    if (next != null && access.canPlay(next)) {
      _pool.prefetchEpisode(next);
      final poster = KImage.provider(next.poster, cacheWidth: _posterCacheWidth);
      if (poster != null) unawaited(precacheImage(poster, context, onError: (_, _) {}));
    }
  }

  /// The current page plays well: now load the next part's video.
  void _preloadNext(int i) {
    if (i != _index || !mounted) return;
    final next = _at(i + 1);
    if (next == null || !context.read<AccessController>().canPlay(next)) return;
    _pool.preloadEpisode(next, startAt: context.read<UserPrefs>().positionOf(next.id));
  }

  /// Page switches run once the swipe has settled, never mid-drag (no
  /// player release / create or play / pause while the finger moves).
  bool _onScroll(ScrollNotification n) {
    final pager = _pager;
    if (n is! ScrollEndNotification || n.depth != 0 || pager == null || !pager.hasClients) return false;
    final page = pager.page;
    if (page == null || (page - page.round()).abs() > 0.01) return false;
    final i = page.round();
    if (i != _index) unawaited(_onPageSettled(i));
    return false;
  }

  Future<void> _onPageSettled(int i) async {
    final from = _index;
    setState(() => _index = i);
    _afterPageSettled(i);
    if (_programmatic) return;
    final ep = _at(i);
    if (ep == null) return;
    final access = context.read<AccessController>();
    if (access.gate(ep) != Gate.open) {
      final ok = await _unlock(ep);
      if (!ok && mounted && _index == i && _pager!.hasClients) {
        await _animateTo(from);
      }
      return;
    }
    if (i > from) await _maybeAdBreak(ep);
  }

  Future<bool> _unlock(Episode ep) async {
    if (_gating) return false;
    _gating = true;
    try {
      return await AppNav.showUnlockSheet(context, ep.id);
    } finally {
      _gating = false;
    }
  }

  Future<void> _maybeAdBreak(Episode next) async {
    if (!context.read<AdService>().breakDue) return;
    setState(() => _covered = true); // don't let the next video start under the ad
    await AppNav.openAdBreak(context, next.id);
  }

  /// [jump]: NextUp's "turn the page" already filled the screen with the
  /// next poster, so the page switches without a slide.
  Future<void> _animateTo(int i, {bool jump = false}) async {
    final pager = _pager;
    if (pager == null || !pager.hasClients) return;
    _programmatic = true;
    try {
      if (jump || context.reduceMotion || (i - _index).abs() > 1) {
        pager.jumpToPage(i);
      } else {
        await pager.animateToPage(i, duration: KMotion.slow, curve: KMotion.easeOut);
      }
    } finally {
      _programmatic = false;
    }
  }

  /// "Play now", the autoplay countdown, the 85 % teaser, or an episode
  /// picked in the sheet.
  Future<void> _goTo(int i, {bool jump = false}) async {
    final ep = _at(i);
    if (ep == null || i == _index || _navBusy) return;
    _navBusy = true;
    try {
      final access = context.read<AccessController>();
      var unlocked = false;
      if (access.gate(ep) != Gate.open) {
        final ok = await _unlock(ep);
        if (!ok || !mounted) return;
        unlocked = true;
      }
      // Never two full-screen ads back to back (same as the swipe path).
      if (i == _index + 1 && !unlocked) await _maybeAdBreak(ep);
      if (!mounted) return;
      await _animateTo(i, jump: jump);
    } finally {
      _navBusy = false;
    }
  }

  Future<void> _showEpisodes() async {
    final s = S.of(context);
    final current = _at(_index);
    final picked = await showKSheet<int>(
      context,
      dark: true,
      builder: (ctx) => _EpisodesSheet(episodes: _episodes, currentId: current?.id, title: s.episodes),
    );
    if (picked != null && mounted) await _goTo(picked);
  }

  void _close() => Navigator.of(context).maybePop();

  /// Series title tapped: back to the series page if the player was opened
  /// from it, otherwise replace the player with that series page.
  void _openSeries(String seriesId) {
    final nav = Navigator.of(context, rootNavigator: true);
    var first = true;
    var seriesBelow = false;
    // Pops exactly the player and peeks at the route underneath.
    nav.popUntil((r) {
      if (first) {
        first = false;
        return false;
      }
      seriesBelow = r.settings.name == Routes.series && r.settings.arguments == seriesId;
      return true;
    });
    if (!seriesBelow) unawaited(nav.pushNamed(Routes.series, arguments: seriesId));
  }

  // ---------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final catalog = context.watch<Catalog>();
    final access = context.watch<AccessController>();
    final pager = _pager;

    Widget body;
    if (pager == null || _episodes.isEmpty) {
      body = _Message(text: catalog.isReady ? s.episodeNotFound : '', onClose: _close, closeLabel: s.closePlayer);
    } else {
      final series = catalog.seriesById(_episodes.first.seriesId);
      final total = series == null ? _episodes.length : catalog.episodeCount(series);
      body = NotificationListener<ScrollNotification>(
        onNotification: _onScroll,
        child: PageView.builder(
          controller: pager,
          scrollDirection: Axis.vertical,
          itemCount: _episodes.length,
          itemBuilder: (context, i) {
            final ep = _episodes[i];
            final next = _at(i + 1);
            return _EpisodePage(
              key: ValueKey(ep.id),
              episode: ep,
              series: series,
              next: next,
              total: total,
              locked: access.gate(ep) != Gate.open,
              premiumLock: access.gate(ep) == Gate.premiumOnly,
              nextGate: next == null ? null : access.gate(next),
              nextBatch: next == null || access.gate(next) != Gate.adOrPremium ? 0 : access.adBatch(next).length,
              current: i == _index,
              active: i == _index && !_covered && !_backgrounded,
              heroTag: ep.id == widget.episodeId ? HeroTags.episode(ep.id) : null,
              onClose: _close,
              onSeries: () => _openSeries(ep.seriesId),
              onPlayNext: () => _goTo(i + 1, jump: true),
              onSwipeNext: () => _goTo(i + 1),
              onEpisodes: _showEpisodes,
              onUnlock: () async {
                await _unlock(ep);
              },
              onReadyForPreload: () => _preloadNext(i),
            );
          },
        ),
      );
    }

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light.copyWith(statusBarColor: Colors.transparent),
      child: Scaffold(
        backgroundColor: Colors.black,
        resizeToAvoidBottomInset: false,
        // A dark stage whatever the app theme: token-driven widgets (badges,
        // buttons, sheets opened from here) use the warm-dark palette.
        body: KStage(
          child: DefaultTextStyle.merge(
            style: const TextStyle(color: Colors.white),
            child: body,
          ),
        ),
      ),
    );
  }
}

// ==================================================================== page

class _EpisodePage extends StatefulWidget {
  const _EpisodePage({
    super.key,
    required this.episode,
    required this.series,
    required this.next,
    required this.total,
    required this.locked,
    required this.premiumLock,
    required this.nextGate,
    required this.nextBatch,
    required this.current,
    required this.active,
    required this.heroTag,
    required this.onClose,
    required this.onSeries,
    required this.onPlayNext,
    required this.onSwipeNext,
    required this.onEpisodes,
    required this.onUnlock,
    required this.onReadyForPreload,
  });

  final Episode episode;
  final Series? series;
  final Episode? next;
  final int total;
  final bool locked;

  /// Locked for Premium only (gold lock).
  final bool premiumLock;

  /// The next part's gate (null = last part) and, when one ad unlocks it,
  /// how many parts that ad opens (85 % teaser copy).
  final Gate? nextGate;
  final int nextBatch;

  /// On screen, route on top, app in the foreground.
  final bool active;

  /// The page the viewer is on (may be covered by a sheet).
  final bool current;
  final Object? heroTag;
  final VoidCallback onClose;
  final VoidCallback onSeries;

  /// NextUp: countdown / Play now (after the poster expanded: no slide).
  final VoidCallback onPlayNext;

  /// The 85 % teaser: same as a swipe up.
  final VoidCallback onSwipeNext;
  final VoidCallback onEpisodes;
  final VoidCallback onUnlock;

  /// The current video plays well enough to start loading the next one.
  final VoidCallback onReadyForPreload;

  @override
  State<_EpisodePage> createState() => _EpisodePageState();
}

class _EpisodePageState extends State<_EpisodePage> {
  late final VideoPool _pool = context.read<VideoPool>();
  late final UserPrefs _prefs = context.read<UserPrefs>();
  VideoPlayerController? _c;
  bool _loading = false;
  bool _error = false;

  /// The server refused this episode for this viewer (HTTP 401/403).
  bool _denied = false;

  /// The refusal is one Premium opens (403 needs_ad / needs_premium).
  bool _deniedPremiumWouldOpen = false;

  /// View counted (bump_view after 5 s watched).
  bool _viewReported = false;
  bool _userPaused = false;
  bool _ended = false;

  /// End detection is off until the position is clearly before the end
  /// (after a rewind the plugin still reports "completed" for a moment).
  bool _armed = true;
  bool _fast = false;
  Timer? _tick;
  Duration _lastPos = Duration.zero;

  /// Center play/pause icon flash after a tap.
  int _flash = 0;

  /// Last seen buffering / initialized state, to rebuild only on changes.
  bool _buffering = false;
  bool _initialized = false;

  /// The video has drawn a frame (position > 0): it may fade in over the
  /// poster (never a black frame).
  bool _hasFrame = false;

  /// Double-tap love: pops the rail heart even when it was already liked.
  int _likePop = 0;

  /// Locked page settled: the lock shakes.
  int _shake = 0;

  /// The 85 % "PART N · READY" teaser is showing (once per visit).
  bool _teaser = false;

  /// Today was not a streak day when this part started; NextUp then shows
  /// the streak pill if finishing it lit the day ([_streakDay]).
  bool _todayWasLit = true;
  int? _streakDay;

  /// Automatic retries after a network error (1 s, then 3 s) before the
  /// Retry button shows.
  int _retries = 0;
  Timer? _retryTimer;
  int _releasedRetries = 0;

  /// The next part was asked to preload during this visit.
  bool _preloadAsked = false;

  /// The video was ready when the page appeared (preloaded): no fade-in.
  bool _instant = false;

  Episode get ep => widget.episode;

  @override
  void initState() {
    super.initState();
    // A preloaded controller shows its first frame even before we're active.
    final pre = _pool.peek(ep.id);
    if (pre != null && pre.value.isInitialized && !pre.value.hasError) {
      _attach(pre);
      _instant = true;
    }
    if (widget.active && !widget.locked) unawaited(_acquire());
    if (widget.current) _onBecameCurrent();
  }

  /// Notes the streak day and (design QA only) shows the 85 % teaser on the
  /// still poster.
  void _onBecameCurrent() {
    final st = _prefs.streak;
    _todayWasLit = st.week[st.todayIndex];
    _teaser = QaScreens.posterOnly && widget.next != null;
  }

  @override
  void didUpdateWidget(_EpisodePage old) {
    super.didUpdateWidget(old);
    // Swiped away from a finished episode: next visit starts it again.
    if (old.current && !widget.current && _ended) _restartFromEnd();
    if (widget.current && !old.current) {
      _preloadAsked = false;
      _onBecameCurrent();
      // A locked part settled: the lock shakes as the Unlock sheet rises.
      if (widget.locked) {
        _shake++;
        KHaptics.medium();
      }
    }
    if (widget.active != old.active || widget.locked != old.locked) {
      if (widget.active && !widget.locked) {
        unawaited(_acquire());
      } else {
        _pause();
      }
    }
  }

  @override
  void dispose() {
    _tick?.cancel();
    _retryTimer?.cancel();
    PlaybackWakelock.set(this, false);
    _c?.removeListener(_onValue);
    if (!_ended) _savePosition();
    super.dispose();
  }

  // ---------------------------------------------------------------- video

  bool get _ours => _c != null && identical(_pool.peek(ep.id), _c);

  void _attach(VideoPlayerController c) {
    if (identical(c, _c)) return;
    _c?.removeListener(_onValue);
    _c = c..addListener(_onValue);
    // A new player has drawn nothing yet: the poster shows until it does.
    _hasFrame = c.value.isInitialized && c.value.position > Duration.zero;
  }

  /// Retry button: a fresh round of automatic retries.
  void _manualRetry() {
    _retries = 0;
    unawaited(_acquire());
  }

  Future<void> _acquire({bool retry = false}) async {
    if (QaScreens.posterOnly) return;
    var resumeAt = _prefs.positionOf(ep.id);
    final broken = retry || _error || (_c?.value.hasError ?? false);
    if (broken) {
      // Retry after a failure (network drop, offline): throw the dead
      // controller away and start a fresh one where the viewer was.
      if (_loading) return;
      final dead = _c;
      dead?.removeListener(_onValue);
      if (dead != null && identical(_pool.peek(ep.id), dead)) _pool.release(ep.id);
      _c = null;
      if (_lastPos > Duration.zero) resumeAt = _lastPos;
    } else if (_ours && _c!.value.isInitialized) {
      // Preloaded before we got here: apply the saved resume position first.
      final seek = _pool.applyResume(ep.id, resumeAt);
      if (seek != null) {
        await seek;
        if (!mounted) return;
      }
      _sync();
      return;
    }
    if (_loading) return;
    _retryTimer?.cancel();
    _retryTimer = null;
    setState(() {
      _loading = true;
      _error = false;
      _denied = false;
    });
    try {
      final c = await _pool.episode(ep, startAt: resumeAt);
      if (!mounted) return;
      _attach(c);
      _loading = false;
      _releasedRetries = 0;
      setState(() {});
      _sync();
    } on VideoReleased {
      if (!mounted) return;
      _loading = false;
      // Evicted / released while loading (fast swipes): ask again if this
      // page is still the one on screen.
      if (widget.active && !widget.locked && _releasedRetries++ < 3) {
        unawaited(_acquire());
      } else {
        setState(() {});
      }
    } catch (e) {
      if (!mounted) return;
      _loading = false;
      _failed(denied: e is VideoAccessDenied, premiumWouldOpen: e is VideoAccessDenied && e.premiumWouldOpen);
    }
  }

  /// A load or playback failure: network errors retry on their own (1 s,
  /// then 3 s, resuming where the viewer was); after that, or when the
  /// server refused the episode, the error + Retry shows.
  void _failed({bool denied = false, bool premiumWouldOpen = false}) {
    PlaybackWakelock.set(this, false);
    if (!denied && _retries < 2 && widget.active && !widget.locked) {
      final wait = Duration(seconds: _retries == 0 ? 1 : 3);
      _retries++;
      _retryTimer?.cancel();
      _retryTimer = Timer(wait, () {
        _retryTimer = null;
        if (mounted && widget.active && !widget.locked) unawaited(_acquire(retry: true));
      });
      setState(() {});
      return;
    }
    setState(() {
      _error = true;
      _denied = denied;
      _deniedPremiumWouldOpen = denied && premiumWouldOpen;
    });
  }

  /// Play when active and not paused/ended; otherwise pause.
  void _sync() {
    final c = _c;
    if (c == null || !_ours || !c.value.isInitialized) return;
    final shouldPlay = widget.active && !widget.locked && !_userPaused && !_ended;
    if (shouldPlay) {
      final v = c.value;
      if (v.duration > Duration.zero && v.position >= v.duration - const Duration(milliseconds: 250)) {
        _armed = false;
        unawaited(c.seekTo(Duration.zero));
      }
      if (!v.isPlaying) unawaited(c.play());
      PlaybackWakelock.set(this, true);
      _tick ??= Timer.periodic(const Duration(seconds: 1), (_) => _saveTick());
    } else {
      _pause();
    }
  }

  void _pause() {
    _tick?.cancel();
    _tick = null;
    PlaybackWakelock.set(this, false);
    final c = _c;
    if (c != null && _ours && c.value.isPlaying) {
      unawaited(c.pause());
      unawaited(c.setPlaybackSpeed(1));
    }
    if (_fast) setState(() => _fast = false);
    if (!_ended) _savePosition();
  }

  /// Saves the last position outside the build/dispose phase (UserPrefs
  /// notifies listeners, which must not happen while the tree is locked).
  void _savePosition() {
    final pos = _lastPos;
    if (pos <= Duration.zero) return;
    final prefs = _prefs;
    final id = ep.id;
    scheduleMicrotask(() => prefs.saveProgress(id, pos));
  }

  void _saveTick() {
    final c = _c;
    if (c == null || !_ours || !c.value.isPlaying) return;
    _retries = 0; // playing fine again
    _lastPos = c.value.position;
    _prefs.saveProgress(ep.id, _lastPos);
    if (!_viewReported && _lastPos >= const Duration(seconds: 5)) {
      _viewReported = true;
      Analytics.I.episodeStart(ep);
      Provider.of<UserSyncService?>(context, listen: false)?.reportView(ep.id);
    }
    // NextUp's sponsored card loads in the last 30 s, so it never pops in.
    if (widget.current && c.value.duration - _lastPos <= const Duration(seconds: 30)) {
      context.read<AdService>().preloadNextUpAd();
    }
  }

  void _onValue() {
    final c = _c;
    if (c == null || !mounted) return;
    final v = c.value;
    if (v.hasError) {
      if (!_error && _retryTimer == null && !_loading) _failed();
      return;
    }
    if (v.isPlaying && !v.isBuffering) _maybePreloadNext(v);
    final frame = _hasFrame || (v.isInitialized && v.position > Duration.zero);
    // 85 %: "PART N · READY" slides in (once per visit).
    final teaser =
        _teaser ||
        (widget.current && widget.next != null && v.duration > Duration.zero && v.position >= v.duration * 0.85);
    if (teaser && !_teaser) {
      // NextUp's soft background is decoded before the part ends.
      final soft = KImage.provider(ep.poster, cacheWidth: nextUpBlurWidth);
      if (soft != null) unawaited(precacheImage(soft, context, onError: (_, _) {}));
    }
    if (v.isBuffering != _buffering || v.isInitialized != _initialized || frame != _hasFrame || teaser != _teaser) {
      setState(() {
        _buffering = v.isBuffering;
        _initialized = v.isInitialized;
        _hasFrame = frame;
        _teaser = teaser;
      });
    }
    if (!v.isInitialized) return;
    if (v.position > Duration.zero) _lastPos = v.position;
    if (!_armed) {
      if (v.duration > Duration.zero && v.position < v.duration - const Duration(seconds: 1)) _armed = true;
      return;
    }
    final atEnd =
        v.isCompleted ||
        (v.duration > Duration.zero && !v.isPlaying && v.position >= v.duration - const Duration(milliseconds: 250));
    if (atEnd && !_ended && widget.active) _onEnded();
  }

  /// Loads the next part only once this one plays smoothly, so both never
  /// split a slow connection: after ~5 s of playback with 20 s downloaded
  /// ahead, or in the last 25 s (low-RAM phones: only the last 25 s).
  void _maybePreloadNext(VideoPlayerValue v) {
    if (_preloadAsked || !widget.current || widget.next == null) return;
    final remaining = v.duration - v.position;
    final nearEnd = v.duration > Duration.zero && remaining <= const Duration(seconds: 25);
    final warm =
        !_pool.lowMemory &&
        v.position >= const Duration(seconds: 5) &&
        VideoPool.hasBufferedAhead(v, const Duration(seconds: 20));
    if (!nearEnd && !warm) return;
    _preloadAsked = true;
    widget.onReadyForPreload();
  }

  void _onEnded() {
    _armed = false;
    PlaybackWakelock.set(this, false);
    _tick?.cancel();
    _tick = null;
    _lastPos = Duration.zero;
    unawaited(_prefs.markCompleted(ep.id));
    // Finishing this part lit today's streak day: NextUp celebrates it.
    final st = _prefs.streak;
    _streakDay = !_todayWasLit && st.week[st.todayIndex] && st.current > 0 ? st.current : null;
    _todayWasLit = true;
    Analytics.I.episodeComplete(ep);
    context.read<AdService>().onEpisodeCompleted();
    setState(() {
      _ended = true;
      _fast = false;
    });
    unawaited(_c?.setPlaybackSpeed(1));
  }

  void _restartFromEnd() {
    _ended = false;
    _teaser = false;
    _streakDay = null;
    _armed = false;
    _userPaused = false;
    _lastPos = Duration.zero;
    final c = _c;
    if (c != null && _ours) unawaited(c.seekTo(Duration.zero));
  }

  // ---------------------------------------------------------------- gestures

  void _onTap() {
    if (widget.locked) return widget.onUnlock();
    if (_error) return;
    // While the episode is still loading a tap must never pause it: on a slow
    // phone the viewer would otherwise stop the video before it starts.
    final c = _ours ? _c : null;
    if (!_ended && !_userPaused && (c == null || !c.value.isInitialized)) return;
    if (_ended) {
      setState(_restartFromEnd);
      _sync();
      return;
    }
    setState(() {
      _userPaused = !_userPaused;
      _flash++;
    });
    _sync();
  }

  /// Double-tap love: like, a burst of hearts at the finger, the rail heart
  /// pops.
  void _onDoubleTapDown(TapDownDetails d) {
    if (widget.locked) return;
    KHaptics.light();
    unawaited(_prefs.like(ep.id));
    KBurst.show(context, globalPosition: d.globalPosition, kind: BurstKind.hearts);
    setState(() => _likePop++);
  }

  void _onLongPressStart(LongPressStartDetails _) {
    final c = _c;
    if (c == null || !_ours || !c.value.isPlaying) return;
    unawaited(c.setPlaybackSpeed(2));
    setState(() => _fast = true);
  }

  void _onLongPressEnd() {
    if (!_fast) return;
    final c = _c;
    if (c != null && _ours) unawaited(c.setPlaybackSpeed(1));
    setState(() => _fast = false);
  }

  Future<void> _seek(double fraction) async {
    final c = _c;
    if (c == null || !_ours || !c.value.isInitialized) return;
    final target = c.value.duration * fraction.clamp(0.0, 1.0);
    await c.seekTo(target);
    _lastPos = target;
    if (_ended && fraction < 0.99) {
      setState(() => _ended = false);
      _sync();
    }
  }

  // ---------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final lang = s.lang;
    final media = MediaQuery.of(context);
    // The design's bottom chrome sits above a 34 px home indicator; keep
    // that spacing on phones with a smaller inset too.
    final bottom = math.max(media.padding.bottom, 34.0);
    final c = _ours ? _c : null;
    final ready = c != null && c.value.isInitialized;
    final series = widget.series;
    final next = widget.next;
    // Loading or buffering: an ember sweep along the progress bar (no
    // spinner over the story).
    final waiting =
        !QaScreens.posterOnly && widget.active && !widget.locked && !_error && (!ready || c.value.isBuffering);
    final paused = _userPaused && !_ended && !widget.locked && !_error;

    // Tablets / unfolded foldables: the whole video over a soft poster.
    final whole = showWholeVideo(media.size);
    Widget poster = KImage(
      ep.poster,
      seed: ep.id,
      placeholderColor: Colors.black,
      cacheWidth: _posterCacheWidth,
      fit: whole ? BoxFit.contain : BoxFit.cover,
    );
    // The flight shows the list thumbnail (already decoded), not a black box.
    if (widget.heroTag != null) poster = Hero(tag: widget.heroTag!, flightShuttleBuilder: _thumbShuttle, child: poster);

    Widget video = const SizedBox.expand();
    if (ready) {
      // Poster → first frame without a hard cut (instant when preloaded).
      video = _VideoFade(
        key: ObjectKey(c),
        show: _instant || _hasFrame,
        instant: _instant,
        child: RepaintBoundary(
          child: _FittedVideo(controller: c, whole: whole),
        ),
      );
    }

    final title = ep.titleFor(lang);
    final summary = ep.summaryFor(lang);
    final layers = <Widget>[
      if (whole) Positioned.fill(child: VideoBackdrop(source: ep.poster)),
      // Poster under the video, both under the veil of a locked part (the
      // veil wipes away when it unlocks).
      Positioned.fill(
        child: VeilReveal(
          locked: widget.locked,
          lockSize: 56,
          shakeTick: _shake,
          premium: widget.premiumLock,
          child: Stack(
            fit: StackFit.expand,
            children: [
              poster,
              // Video + anti-piracy: FLAG_SECURE (Android) while this is the
              // current page, blur while the iOS screen is recorded, moving
              // viewer watermark when the server asked for it.
              SecureVideoGuard(
                active: widget.current && !widget.locked,
                watermark: ready && _pool.watermarkOf(ep.id),
                userId: context.select<AuthService?, String?>((a) => a?.userId),
                child: video,
              ),
            ],
          ),
        ),
      ),
      // Soft gradient scrims (no hard edge across the video).
      Positioned(
        left: 0,
        right: 0,
        top: 0,
        height: media.padding.top + 124,
        child: const IgnorePointer(
          child: DecoratedBox(decoration: BoxDecoration(gradient: videoTopScrim)),
        ),
      ),
      Positioned(
        left: 0,
        right: 0,
        bottom: 0,
        height: videoBottomScrimHeight(media.size.height),
        child: const IgnorePointer(
          child: DecoratedBox(decoration: BoxDecoration(gradient: videoBottomScrim)),
        ),
      ),
      // Paused: the frame dims a little (colour alpha, no layer).
      Positioned.fill(
        child: IgnorePointer(
          child: TweenAnimationBuilder<double>(
            tween: Tween(end: paused ? 1 : 0),
            duration: KMotion.micro,
            builder: (context, v, _) => ColoredBox(color: Color.fromRGBO(0, 0, 0, 0.2 * v)),
          ),
        ),
      ),
      // Gesture surface: tap = play/pause, double tap = like, hold = 2x.
      Positioned.fill(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _onTap,
          onDoubleTapDown: _onDoubleTapDown,
          onDoubleTap: () {},
          onLongPressStart: _onLongPressStart,
          onLongPressEnd: (_) => _onLongPressEnd(),
          onLongPressCancel: _onLongPressEnd,
        ),
      ),
      // Waiting on the server after a 403 (just bought Premium, or AdMob's
      // reward callback is late): say so instead of looking stuck or locked.
      if (_loading && !_error && _pool.tokens != null)
        Positioned.fill(
          child: IgnorePointer(
            child: Align(
              alignment: const Alignment(0, -0.12),
              child: ValueListenableBuilder<Map<String, TokenWait>>(
                valueListenable: _pool.tokens!.waits,
                builder: (context, waits, _) => switch (waits[ep.id]) {
                  null => const SizedBox.shrink(),
                  final w => _WaitNote(
                    key: const ValueKey('token-wait'),
                    text: w == TokenWait.premium ? s.activatingPremium : s.confirmingUnlock,
                  ),
                },
              ),
            ),
          ),
        ),
      // Centre: play/pause glyph, or the error card.
      if (_error)
        Positioned.fill(
          child: Align(
            alignment: const Alignment(0, -0.12),
            child: _ErrorCard(
              // Store says Premium but the server still refused a lock that
              // Premium opens: it is catching up (RevenueCat webhook), not a
              // real lock. A 401 or another reason is a plain "locked".
              text: _denied
                  ? (_deniedPremiumWouldOpen && context.read<AccessController>().isPremium
                        ? s.premiumStillActivating
                        : s.videoLocked)
                  : s.videoError,
              denied: _denied,
              retryLabel: s.retry,
              onRetry: _manualRetry,
            ),
          ),
        )
      else if (!widget.locked)
        Positioned.fill(
          child: IgnorePointer(
            child: Center(
              child: _PlayPauseFlash(paused: paused, flash: _flash, label: paused ? s.play : s.pause),
            ),
          ),
        ),
      // Locked: the veil's lock sits in the centre; Unlock just below it.
      if (widget.locked && !_error)
        Positioned.fill(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.only(top: 140),
              child: KButton(
                label: s.unlockShort,
                onTap: widget.onUnlock,
                expand: false,
                variant: KButtonVariant.light,
                icon: Icons.lock_open_rounded,
              ),
            ),
          ),
        ),
      if (_fast)
        Positioned(
          top: media.padding.top + 72,
          left: 0,
          right: 0,
          child: const IgnorePointer(
            child: Center(
              child: _Pill(child: Icon(Icons.fast_forward_rounded, size: 16, color: Colors.white)),
            ),
          ),
        ),
      // Top bar.
      Positioned(
        top: media.padding.top + 4,
        left: 4,
        right: KSpace.gutter,
        child: _TopBar(
          seriesTitle: series?.titleFor(lang) ?? '',
          episodeLine: s.episodeOf(ep.episodeNumber, widget.total),
          closeLabel: s.closePlayer,
          onClose: widget.onClose,
          onSeries: widget.onSeries,
        ),
      ),
      // Right rail: below the top bar, down to the captions' baseline (the
      // captions stop 88 dp short of the edge), whatever the phone height
      // and text size.
      Positioned(
        right: 0,
        top: media.padding.top + 60,
        bottom: bottom + 104,
        child: _Rail(episode: ep, onEpisodes: widget.onEpisodes, popTick: _likePop),
      ),
      // Title + description.
      Positioned(
        left: KSpace.gutter,
        right: 88,
        bottom: bottom + 98,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (series?.appOnly ?? false) ...[
              KBadge(s.appOnlyBadge, tone: KBadgeTone.primary),
              const SizedBox(height: 8),
            ],
            Text(
              title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: KText.forText(KText.title.copyWith(color: Colors.white, shadows: railLabelShadows), title),
            ),
            if (summary.isNotEmpty) ...[const SizedBox(height: 6), _Summary(text: summary, more: s.more, less: s.less)],
          ],
        ),
      ),
      // 85 %: the next part slides in, already "ready".
      if (_teaser && next != null && widget.current && !_ended && !widget.locked)
        Positioned(
          right: 12,
          bottom: bottom + 30,
          child: _NextTeaser(
            next: next,
            kicker: switch (widget.nextGate) {
              Gate.adOrPremium => s.oneAdUnlocks(math.max(1, widget.nextBatch)).toUpperCase(),
              Gate.premiumOnly => s.premiumOnlyLabel.toUpperCase(),
              _ => s.nextPartReady(partNumberOf(next)),
            },
            locked: widget.nextGate == Gate.adOrPremium || widget.nextGate == Gate.premiumOnly,
            premium: widget.nextGate == Gate.premiumOnly,
            swipe: s.swipeUpShort,
            onTap: widget.onSwipeNext,
          ),
        ),
      // Ember progress (+ the swipe hint for the first seconds).
      Positioned(
        left: KSpace.gutter,
        right: KSpace.gutter,
        bottom: bottom + 2,
        child: _ScrubBar(
          controller: ready ? c : null,
          fallbackDuration: ep.duration,
          onSeek: _seek,
          loading: waiting,
          previewFraction: QaScreens.posterOnly && widget.current && next != null ? 0.85 : null,
          positionText: (pos, dur) => s.positionOf(formatDuration(pos), formatDuration(dur)),
          hint: next == null || _teaser ? '' : s.swipeUpFor(next.episodeNumber),
        ),
      ),
      if (_ended && widget.current)
        Positioned.fill(
          child: _FadeIn(
            child: Selector<UserPrefs, bool>(
              selector: (_, p) => p.autoplay,
              builder: (context, autoplay, _) => NextUpOverlay(
                finished: ep,
                next: next,
                autoplay: autoplay && next != null && widget.active,
                onPlayNext: widget.onPlayNext,
                onClose: widget.onClose,
                onShare: () => AppNav.showShareSheet(context, ep.id),
                streakDay: _streakDay,
              ),
            ),
          ),
        ),
    ];

    return ColoredBox(
      color: Colors.black,
      child: Stack(fit: StackFit.expand, children: layers),
    );
  }
}

// ==================================================================== video

/// Poster decode width shared by the page, the next-part precache and
/// NextUp's "turn the page" poster (one cache entry, never a black frame).
const _posterCacheWidth = nextPosterCacheWidth;

/// Hero flight: the thumbnail the viewer tapped (already in memory).
Widget _thumbShuttle(
  BuildContext flight,
  Animation<double> animation,
  HeroFlightDirection direction,
  BuildContext from,
  BuildContext to,
) {
  final hero = (direction == HeroFlightDirection.push ? from.widget : to.widget) as Hero;
  return hero.child;
}

/// Fades the video in over the poster (180 ms) once it has a frame. A
/// FadeTransition, so no layer is left once it is opaque.
class _VideoFade extends StatefulWidget {
  const _VideoFade({super.key, required this.show, required this.instant, required this.child});
  final bool show;
  final bool instant;
  final Widget child;

  @override
  State<_VideoFade> createState() => _VideoFadeState();
}

class _VideoFadeState extends State<_VideoFade> with SingleTickerProviderStateMixin {
  late final AnimationController _a = AnimationController(
    vsync: this,
    duration: KMotion.videoFade,
    value: widget.instant && widget.show ? 1 : 0,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(_VideoFade old) {
    super.didUpdateWidget(old);
    _sync();
  }

  void _sync() {
    if (!widget.show) return;
    if (context.reduceMotion) {
      _a.value = 1;
    } else if (_a.value < 1 && !_a.isAnimating) {
      unawaited(_a.forward());
    }
  }

  @override
  void dispose() {
    _a.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(opacity: _a, child: widget.child);
}

/// Fills the screen with a vertical video on phones; on tablets ([whole])
/// it shows whole over the soft poster. Wide (16:9) videos are letterboxed
/// instead of cropped.
class _FittedVideo extends StatelessWidget {
  const _FittedVideo({required this.controller, this.whole = false});
  final VideoPlayerController controller;
  final bool whole;

  @override
  Widget build(BuildContext context) {
    final ar = controller.value.aspectRatio;
    final wide = ar > 0.8;
    return ColoredBox(
      color: wide ? Colors.black : Colors.transparent,
      child: SizedBox.expand(
        child: FittedBox(
          fit: wide || whole ? BoxFit.contain : BoxFit.cover,
          clipBehavior: Clip.hardEdge,
          child: SizedBox(width: 1000 * ar, height: 1000, child: VideoPlayer(controller)),
        ),
      ),
    );
  }
}

// ==================================================================== chrome

/// Close chevron + series title and "Episode 2 of 32" (rolls on page
/// change). The title opens the series.
class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.seriesTitle,
    required this.episodeLine,
    required this.closeLabel,
    required this.onClose,
    required this.onSeries,
  });

  final String seriesTitle;
  final String episodeLine;
  final String closeLabel;
  final VoidCallback onClose;

  /// Series title tapped: open the series page.
  final VoidCallback onSeries;

  @override
  Widget build(BuildContext context) {
    final titleStyle = KText.bodyStrong.copyWith(height: 20 / 15, color: Colors.white, shadows: railLabelShadows);
    final lineStyle = KText.caption.copyWith(color: const Color(0xCCFFFFFF), shadows: railLabelShadows);
    // Over video, the header grows to 1.3x text at most so it never runs
    // into the rail below it on small phones.
    return MediaQuery.withClampedTextScaling(maxScaleFactor: 1.3, child: _row(titleStyle, lineStyle));
  }

  Widget _row(TextStyle titleStyle, TextStyle lineStyle) {
    return Row(
      children: [
        Pressable(
          onTap: onClose,
          semanticLabel: closeLabel,
          child: const SizedBox(
            width: KSize.tapTarget,
            height: KSize.tapTarget,
            child: Icon(Icons.keyboard_arrow_down_rounded, size: 30, color: Colors.white, shadows: railLabelShadows),
          ),
        ),
        const SizedBox(width: 2),
        Flexible(
          child: Pressable(
            onTap: onSeries,
            scale: .98,
            semanticLabel: '$seriesTitle, $episodeLine',
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: KSize.tapTarget),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    seriesTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: KText.forText(titleStyle, seriesTitle, minHeight: 1.4),
                  ),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: AlignmentDirectional.centerStart,
                    child: OdometerText(episodeLine, style: KText.forText(lineStyle, episodeLine, minHeight: 1.4)),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _RoundIcon extends StatelessWidget {
  const _RoundIcon({required this.icon, this.iconSize = 24});
  final IconData icon;
  final double iconSize;

  @override
  Widget build(BuildContext context) => Container(
    width: 48,
    height: 48,
    decoration: railCircle,
    alignment: Alignment.center,
    child: Icon(icon, size: iconSize, color: Colors.white),
  );
}

class _Pill extends StatelessWidget {
  const _Pill({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    height: 32,
    padding: const EdgeInsets.symmetric(horizontal: 12),
    decoration: BoxDecoration(color: const Color(0x8C000000), borderRadius: BorderRadius.circular(KRadius.full)),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        child,
        const SizedBox(width: 6),
        Text(
          S.of(context).fastForward2x,
          style: KText.caption.copyWith(color: Colors.white, fontWeight: FontWeight.w600),
        ),
      ],
    ),
  );
}

/// Like / Save / Share / Episodes.
class _Rail extends StatelessWidget {
  const _Rail({required this.episode, required this.onEpisodes, required this.popTick});
  final Episode episode;
  final VoidCallback onEpisodes;

  /// Bumped by a double-tap: the heart pops.
  final int popTick;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final liked = context.select<UserPrefs, bool>((p) => p.isLiked(episode.id));
    final saved = context.select<UserPrefs, bool>((p) => p.inMyList(episode.seriesId));
    final prefs = context.read<UserPrefs>();
    final count = s.compactCount(episode.likes + (liked ? 1 : 0));
    return VideoRail(
      children: [
        VideoRailButton(
          label: count,
          semanticLabel: s.like,
          onTap: () => prefs.toggleLike(episode.id),
          labelWidget: OdometerText(
            count,
            style: KText.rail.copyWith(color: Colors.white, shadows: railLabelShadows),
          ),
          child: RailPopIcon(
            on: liked,
            popTick: popTick,
            icon: liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
            color: liked ? _heartRed : Colors.white,
          ),
        ),
        VideoRailButton(
          label: saved ? s.saved : s.save,
          onTap: () async {
            final added = await prefs.toggleMyList(episode.seriesId);
            if (context.mounted) AppNav.toast(context, added ? s.addedToMyList : s.removedFromMyList);
          },
          child: RailPopIcon(on: saved, icon: saved ? Icons.bookmark_rounded : Icons.bookmark_border_rounded),
        ),
        VideoRailButton(
          label: s.share,
          background: _shareGreen,
          onTap: () => AppNav.showShareSheet(context, episode.id),
          child: const Icon(Icons.share_rounded, size: 24, color: Colors.white),
        ),
        VideoRailButton(
          label: s.episodes,
          onTap: onEpisodes,
          child: const Icon(Icons.playlist_play_rounded, size: 28, color: Colors.white),
        ),
      ],
    );
  }
}

/// "Activating Premium…" / "Confirming your unlock…" while video-token retries.
class _WaitNote extends StatelessWidget {
  const _WaitNote({super.key, required this.text});
  final String text;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Container(
      margin: const EdgeInsets.symmetric(horizontal: KSpace.s8),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(color: const Color(0xB3000000), borderRadius: BorderRadius.circular(KRadius.full)),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: KText.forText(KText.caption.copyWith(color: Colors.white, fontWeight: FontWeight.w600), text),
      ),
    ),
  );
}

/// Inline error over the poster: a warm-dark card with the reason and Retry.
class _ErrorCard extends StatelessWidget {
  const _ErrorCard({required this.text, required this.denied, required this.retryLabel, required this.onRetry});
  final String text;
  final bool denied;
  final String retryLabel;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: KSpace.s8),
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
      decoration: BoxDecoration(
        color: const Color(0xE6171513),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0x1FFFFFFF)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(denied ? Icons.lock_outline_rounded : Icons.wifi_off_rounded, size: 28, color: const Color(0xCCFFFFFF)),
          const SizedBox(height: KSpace.s2),
          Text(
            text,
            textAlign: TextAlign.center,
            style: KText.forText(KText.body.copyWith(color: Colors.white), text),
          ),
          const SizedBox(height: KSpace.s3),
          KButton(
            label: retryLabel,
            onTap: onRetry,
            expand: false,
            variant: KButtonVariant.video,
            icon: Icons.refresh_rounded,
          ),
        ],
      ),
    );
  }
}

/// Shows the play glyph while paused (scales 0.8 → 1 and fades in, 150 ms);
/// flashes the pause glyph briefly after resuming.
class _PlayPauseFlash extends StatefulWidget {
  const _PlayPauseFlash({required this.paused, required this.flash, required this.label});
  final bool paused;
  final int flash;
  final String label;

  @override
  State<_PlayPauseFlash> createState() => _PlayPauseFlashState();
}

class _PlayPauseFlashState extends State<_PlayPauseFlash> {
  static const _d = Duration(milliseconds: 150);
  bool _visible = false;
  Timer? _hide;

  @override
  void didUpdateWidget(_PlayPauseFlash old) {
    super.didUpdateWidget(old);
    if (widget.flash != old.flash) {
      _visible = true;
      _hide?.cancel();
      if (!widget.paused) {
        _hide = Timer(const Duration(milliseconds: 600), () {
          if (mounted) setState(() => _visible = false);
        });
      }
    }
  }

  @override
  void dispose() {
    _hide?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final show = widget.paused || _visible;
    return Semantics(
      label: widget.label,
      child: AnimatedOpacity(
        opacity: show ? 1 : 0,
        duration: _d,
        child: AnimatedScale(
          scale: show || context.reduceMotion ? 1 : 0.8,
          duration: _d,
          curve: KMotion.emphasized,
          child: Container(
            width: 72,
            height: 72,
            decoration: const BoxDecoration(color: Color(0x66000000), shape: BoxShape.circle),
            alignment: Alignment.center,
            child: Icon(widget.paused ? Icons.play_arrow_rounded : Icons.pause_rounded, size: 42, color: Colors.white),
          ),
        ),
      ),
    );
  }
}

/// 85 % teaser: a pill sliding in from the right with the next part's
/// thumb, "PART 3 · READY" (or how it unlocks) and "Swipe up ↑". Tap = the
/// same as a swipe up. One-shot slide, nothing loops over the video.
class _NextTeaser extends StatefulWidget {
  const _NextTeaser({
    required this.next,
    required this.kicker,
    required this.swipe,
    required this.locked,
    required this.premium,
    required this.onTap,
  });

  final Episode next;
  final String kicker;
  final String swipe;
  final bool locked;
  final bool premium;
  final VoidCallback onTap;

  @override
  State<_NextTeaser> createState() => _NextTeaserState();
}

class _NextTeaserState extends State<_NextTeaser> with SingleTickerProviderStateMixin {
  late final AnimationController _in = AnimationController(vsync: this, duration: const Duration(milliseconds: 320));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_in.value == 0 && !_in.isAnimating) {
      if (context.reduceMotion) _in.duration = KMotion.micro;
      unawaited(_in.forward());
    }
  }

  @override
  void dispose() {
    _in.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduce = context.reduceMotion;
    final kicker = KText.forText(KText.kickerSmall.copyWith(color: Colors.white), widget.kicker, minHeight: 1.45);
    final swipe = KText.forText(KText.caption.copyWith(color: const Color(0xCCFFFFFF)), widget.swipe, minHeight: 1.45);
    Widget pill = Pressable(
      onTap: widget.onTap,
      semanticLabel: '${widget.kicker}. ${widget.swipe}',
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 56, maxWidth: 220),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: const Color(0xB3000000),
            borderRadius: BorderRadius.circular(KRadius.full),
            border: Border.all(color: const Color(0x26FFFFFF)),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 18, 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: SizedBox(
                    width: 28,
                    height: 46,
                    child: VeilReveal(
                      locked: widget.locked,
                      premium: widget.premium,
                      lockSize: 12,
                      child: KImage(widget.next.poster, cacheWidth: KImage.cacheWidthFor(context, 28)),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Flexible(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(widget.kicker, maxLines: 1, overflow: TextOverflow.ellipsis, style: kicker),
                      Text('${widget.swipe} ↑', maxLines: 1, overflow: TextOverflow.ellipsis, style: swipe),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    pill = MediaQuery.withClampedTextScaling(maxScaleFactor: 1.3, child: pill);
    if (reduce) return FadeTransition(opacity: _in, child: pill);
    return SlideTransition(
      position: Tween(
        begin: const Offset(1.15, 0),
        end: Offset.zero,
      ).animate(CurvedAnimation(parent: _in, curve: KMotion.emphasized)),
      child: pill,
    );
  }
}

/// NextUp fades in over 300 ms (a FadeTransition: no layer once opaque).
class _FadeIn extends StatefulWidget {
  const _FadeIn({required this.child});
  final Widget child;

  @override
  State<_FadeIn> createState() => _FadeInState();
}

class _FadeInState extends State<_FadeIn> with SingleTickerProviderStateMixin {
  late final AnimationController _a = AnimationController(vsync: this, duration: const Duration(milliseconds: 300))
    ..forward();

  @override
  void dispose() {
    _a.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: CurvedAnimation(parent: _a, curve: KMotion.easeOut),
    child: widget.child,
  );
}

// ==================================================================== description

/// Two-line description ending in a bold "More"; tap to expand / collapse.
class _Summary extends StatefulWidget {
  const _Summary({required this.text, required this.more, required this.less});
  final String text;
  final String more;
  final String less;

  @override
  State<_Summary> createState() => _SummaryState();
}

class _SummaryState extends State<_Summary> {
  static const _maxLines = 2;
  bool _expanded = false;

  // Cache: truncation for (text, width, scale).
  String? _key;
  String? _cut;

  /// Longest prefix that fits in [_maxLines] with "… More" (null = all fits).
  String? _truncate(String text, TextStyle style, TextStyle moreStyle, double width, TextScaler scaler) {
    final key = '$text|$width|${scaler.scale(10)}|${widget.more}';
    if (key == _key) return _cut;
    final tp = TextPainter(
      text: TextSpan(text: text, style: style),
      maxLines: _maxLines,
      textDirection: Directionality.of(context),
      textScaler: scaler,
    )..layout(maxWidth: width);
    String? cut;
    if (tp.didExceedMaxLines) {
      final chars = text.characters.toList();
      var lo = 0, hi = chars.length;
      while (lo < hi) {
        final mid = (lo + hi + 1) ~/ 2;
        tp.text = TextSpan(
          text: '${chars.take(mid).join().trimRight()}… ',
          style: style,
          children: [TextSpan(text: widget.more, style: moreStyle)],
        );
        tp.layout(maxWidth: width);
        if (tp.didExceedMaxLines) {
          hi = mid - 1;
        } else {
          lo = mid;
        }
      }
      cut = '${chars.take(lo).join().trimRight()}… ';
    }
    tp.dispose();
    _key = key;
    _cut = cut;
    return cut;
  }

  @override
  Widget build(BuildContext context) {
    final style = KText.forText(
      KText.body.copyWith(fontSize: 14, height: 20 / 14, color: const Color(0xCCFFFFFF), shadows: railLabelShadows),
      widget.text,
    );
    final moreStyle = style.copyWith(color: Colors.white, fontWeight: FontWeight.w600);
    return LayoutBuilder(
      builder: (context, box) {
        final scaler = MediaQuery.textScalerOf(context);
        final cut = _truncate(widget.text, style, moreStyle, box.maxWidth, scaler);
        if (cut == null) return Text(widget.text, style: style);
        final span = _expanded
            ? TextSpan(
                text: '${widget.text} ',
                style: style,
                children: [TextSpan(text: widget.less, style: moreStyle)],
              )
            : TextSpan(
                text: cut,
                style: style,
                children: [TextSpan(text: widget.more, style: moreStyle)],
              );
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => setState(() => _expanded = !_expanded),
          child: AnimatedSize(
            duration: KMotion.base,
            curve: KMotion.easeOut,
            alignment: Alignment.bottomLeft,
            child: Text.rich(span),
          ),
        );
      },
    );
  }
}

// ==================================================================== scrub bar

/// The ember progress: 3 dp saffron fill with a static ember head. On touch
/// it grows to 6 dp with a 16 dp saffron thumb and a time bubble above the
/// finger. Drag or tap to seek (no haptics). The fill is interpolated every
/// frame between the plugin's position updates; only the bar repaints.
/// Above it, the swipe hint shows for the first 5 s of each part.
class _ScrubBar extends StatefulWidget {
  const _ScrubBar({
    required this.controller,
    required this.fallbackDuration,
    required this.onSeek,
    required this.positionText,
    required this.hint,
    this.loading = false,
    this.previewFraction,
  });

  final VideoPlayerController? controller;

  /// Loading / buffering: an ember sweep along the track.
  final bool loading;
  final Duration fallbackDuration;
  final Future<void> Function(double fraction) onSeek;
  final String Function(Duration pos, Duration dur) positionText;
  final String hint;

  /// Design QA (still poster): a fixed fill.
  final double? previewFraction;

  @override
  State<_ScrubBar> createState() => _ScrubBarState();
}

class _ScrubBarState extends State<_ScrubBar> with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_onTick);
  final _fraction = ValueNotifier<double>(0);
  double? _drag;

  // Last plugin update, for interpolation.
  Duration _basePos = Duration.zero;
  Duration _baseAt = Duration.zero;
  Duration _now = Duration.zero;

  /// Whole seconds (the time bubble and the hint rebuild only on change).
  final _second = ValueNotifier<int>(0);

  @override
  void initState() {
    super.initState();
    _bind(null, widget.controller);
  }

  @override
  void didUpdateWidget(_ScrubBar old) {
    super.didUpdateWidget(old);
    if (!identical(old.controller, widget.controller)) {
      _bind(old.controller, widget.controller);
    } else if (old.previewFraction != widget.previewFraction) {
      _onValue();
    }
  }

  /// Runs the ticker while playing (smooth fill).
  void _syncTicker() {
    final run = widget.controller?.value.isPlaying ?? false;
    if (run && !_ticker.isActive) {
      _ticker.start();
      _now = Duration.zero;
      _baseAt = Duration.zero;
    } else if (!run && _ticker.isActive) {
      _ticker.stop();
    }
  }

  void _bind(VideoPlayerController? old, VideoPlayerController? c) {
    old?.removeListener(_onValue);
    c?.addListener(_onValue);
    _onValue();
  }

  void _onValue() {
    final c = widget.controller;
    if (c == null) {
      _fraction.value = widget.previewFraction ?? 0;
      _second.value = widget.previewFraction == null ? 0 : 99;
      _syncTicker();
      return;
    }
    final v = c.value;
    _basePos = v.position;
    _baseAt = _now;
    _syncTicker();
    _update(v.position);
  }

  void _onTick(Duration elapsed) {
    _now = elapsed;
    final c = widget.controller;
    if (c == null) return;
    final v = c.value;
    final est = _basePos + (elapsed - _baseAt) * v.playbackSpeed;
    _update(est > v.duration ? v.duration : est);
  }

  void _update(Duration pos) {
    if (_drag != null) return;
    final d = _duration;
    _fraction.value = d.inMilliseconds == 0 ? 0 : (pos.inMilliseconds / d.inMilliseconds).clamp(0.0, 1.0);
    _second.value = pos.inSeconds;
  }

  Duration get _duration {
    final c = widget.controller;
    if (c != null && c.value.duration > Duration.zero) return c.value.duration;
    return widget.fallbackDuration;
  }

  @override
  void dispose() {
    widget.controller?.removeListener(_onValue);
    _ticker.dispose();
    _fraction.dispose();
    _second.dispose();
    super.dispose();
  }

  double _fractionAt(double dx, double width) => width <= 0 ? 0 : (dx / width).clamp(0.0, 1.0);

  void _dragTo(double f) {
    _drag = f;
    _fraction.value = f;
    _second.value = (_duration * f).inSeconds;
    setState(() {});
  }

  Future<void> _commit() async {
    final f = _drag;
    if (f == null) return;
    await widget.onSeek(f);
    if (!mounted) return;
    setState(() => _drag = null);
    _basePos = _duration * f;
    _baseAt = _now;
  }

  @override
  Widget build(BuildContext context) {
    final saffron = KahaniColors.video.primary;
    final enabled = widget.controller != null;
    final dragging = _drag != null;
    final hintStyle = KText.forText(
      KText.caption.copyWith(color: const Color(0xCCFFFFFF), shadows: railLabelShadows),
      widget.hint,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.hint.isNotEmpty)
          IgnorePointer(
            child: ValueListenableBuilder<int>(
              valueListenable: _second,
              builder: (context, sec, _) => AnimatedOpacity(
                opacity: sec < 5 && !dragging ? 1 : 0,
                duration: KMotion.base,
                child: Text(
                  widget.hint,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.right,
                  style: hintStyle,
                ),
              ),
            ),
          ),
        LayoutBuilder(
          builder: (context, box) => GestureDetector(
            behavior: HitTestBehavior.opaque,
            onHorizontalDragStart: enabled ? (d) => _dragTo(_fractionAt(d.localPosition.dx, box.maxWidth)) : null,
            onHorizontalDragUpdate: enabled ? (d) => _dragTo(_fractionAt(d.localPosition.dx, box.maxWidth)) : null,
            onHorizontalDragEnd: enabled ? (_) => _commit() : null,
            onTapUp: enabled
                ? (d) {
                    _dragTo(_fractionAt(d.localPosition.dx, box.maxWidth));
                    _commit();
                  }
                : null,
            child: SizedBox(
              height: 28,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned.fill(
                    child: Center(
                      child: TweenAnimationBuilder<double>(
                        tween: Tween(end: dragging ? 6 : 3),
                        duration: KMotion.fast,
                        builder: (context, h, _) => EmberProgress(
                          listenable: _fraction,
                          height: h,
                          radius: h / 2,
                          onVideo: true,
                          head: !dragging,
                          buffering: widget.loading,
                        ),
                      ),
                    ),
                  ),
                  if (dragging)
                    Positioned.fill(
                      child: ValueListenableBuilder<double>(
                        valueListenable: _fraction,
                        builder: (context, f, _) {
                          final x = box.maxWidth * f;
                          final label = widget.positionText(Duration(seconds: _second.value), _duration);
                          return Stack(
                            clipBehavior: Clip.none,
                            children: [
                              Positioned(
                                left: x - 8,
                                top: 6,
                                child: Container(
                                  width: 16,
                                  height: 16,
                                  decoration: BoxDecoration(color: saffron, shape: BoxShape.circle),
                                ),
                              ),
                              Positioned(
                                left: (x - 60).clamp(0.0, math.max(0.0, box.maxWidth - 120)),
                                width: 120,
                                bottom: 32,
                                child: Center(
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                    decoration: BoxDecoration(
                                      color: const Color(0xE6171513),
                                      borderRadius: BorderRadius.circular(KRadius.full),
                                    ),
                                    child: Text(
                                      label,
                                      maxLines: 1,
                                      style: KText.caption.copyWith(
                                        color: Colors.white,
                                        fontWeight: FontWeight.w600,
                                        fontFeatures: const [FontFeature.tabularFigures()],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

// ==================================================================== sheet + misc

class _EpisodesSheet extends StatefulWidget {
  const _EpisodesSheet({required this.episodes, required this.currentId, required this.title});
  final List<Episode> episodes;
  final String? currentId;
  final String title;

  @override
  State<_EpisodesSheet> createState() => _EpisodesSheetState();
}

class _EpisodesSheetState extends State<_EpisodesSheet> {
  static const _rowExtent = 104.0;
  late final ScrollController _scroll = ScrollController(
    initialScrollOffset: math.max(0, widget.episodes.indexWhere((e) => e.id == widget.currentId) - 1) * _rowExtent,
  );

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final prefs = context.read<UserPrefs>();
    final access = context.watch<AccessController>();
    final height = MediaQuery.sizeOf(context).height * 0.62;
    return SizedBox(
      height: height,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(KSpace.gutter, KSpace.s2, KSpace.gutter, KSpace.s2),
            child: Text(widget.title, style: KText.heading.copyWith(color: Colors.white)),
          ),
          Expanded(
            child: ListView.builder(
              controller: _scroll,
              padding: const EdgeInsets.fromLTRB(KSpace.gutter, 0, KSpace.gutter, KSpace.s4),
              itemCount: widget.episodes.length,
              itemExtent: _rowExtent,
              itemBuilder: (context, i) {
                final e = widget.episodes[i];
                return EpisodeRow(
                  episode: e,
                  info: EpisodeRowInfo.of(s, e, prefs, access),
                  title: s.numberedTitle(e.episodeNumber, e.titleFor(s.lang)),
                  highlight: e.id == widget.currentId,
                  onVideo: true,
                  onTap: () => Navigator.of(context).pop(i),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.text, required this.onClose, required this.closeLabel});
  final String text;
  final VoidCallback onClose;
  final String closeLabel;

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    return Stack(
      children: [
        Center(
          child: Padding(
            padding: const EdgeInsets.all(KSpace.s8),
            child: Text(
              text,
              textAlign: TextAlign.center,
              style: KText.body.copyWith(color: Colors.white),
            ),
          ),
        ),
        Positioned(
          top: top + 4,
          left: 12,
          child: Pressable(
            onTap: onClose,
            semanticLabel: closeLabel,
            child: const _RoundIcon(icon: Icons.keyboard_arrow_down_rounded, iconSize: 30),
          ),
        ),
      ],
    );
  }
}
