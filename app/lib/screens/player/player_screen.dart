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

/// Share button green (Player.dc.html #25a35a) and liked-heart red.
const _shareGreen = KAccent.shareGreen;
const _heartRed = KAccent.heartRed;

/// Screen 07 — full-screen vertical player. Swipe up/down moves through the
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

  Future<void> _animateTo(int i) async {
    final pager = _pager;
    if (pager == null || !pager.hasClients) return;
    _programmatic = true;
    try {
      if (context.reduceMotion || (i - _index).abs() > 1) {
        pager.jumpToPage(i);
      } else {
        await pager.animateToPage(i, duration: KMotion.slow, curve: KMotion.easeOut);
      }
    } finally {
      _programmatic = false;
    }
  }

  /// "Play now", the autoplay countdown, or an episode picked in the sheet.
  Future<void> _goTo(int i) async {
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
      await _animateTo(i);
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
              current: i == _index,
              active: i == _index && !_covered && !_backgrounded,
              heroTag: ep.id == widget.episodeId ? HeroTags.episode(ep.id) : null,
              onClose: _close,
              onSeries: () => _openSeries(ep.seriesId),
              onPlayNext: () => _goTo(i + 1),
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
        // The player is always black: token-driven widgets (badges, buttons)
        // use the video palette whatever the app theme is.
        body: Theme(
          data: Theme.of(context).copyWith(extensions: const [KahaniColors.video]),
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
    required this.current,
    required this.active,
    required this.heroTag,
    required this.onClose,
    required this.onSeries,
    required this.onPlayNext,
    required this.onEpisodes,
    required this.onUnlock,
    required this.onReadyForPreload,
  });

  final Episode episode;
  final Series? series;
  final Episode? next;
  final int total;
  final bool locked;

  /// On screen, route on top, app in the foreground.
  final bool active;

  /// The page the viewer is on (may be covered by a sheet).
  final bool current;
  final Object? heroTag;
  final VoidCallback onClose;
  final VoidCallback onSeries;
  final VoidCallback onPlayNext;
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
  final List<_Burst> _bursts = [];
  int _burstId = 0;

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
  }

  @override
  void didUpdateWidget(_EpisodePage old) {
    super.didUpdateWidget(old);
    // Swiped away from a finished episode: next visit starts it again.
    if (old.current && !widget.current && _ended) _restartFromEnd();
    if (widget.current && !old.current) _preloadAsked = false;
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
      _failed(denied: e is VideoAccessDenied);
    }
  }

  /// A load or playback failure: network errors retry on their own (1 s,
  /// then 3 s, resuming where the viewer was); after that, or when the
  /// server refused the episode, the error + Retry shows.
  void _failed({bool denied = false}) {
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
    if (v.isBuffering != _buffering || v.isInitialized != _initialized) {
      setState(() {
        _buffering = v.isBuffering;
        _initialized = v.isInitialized;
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

  void _onDoubleTapDown(TapDownDetails d) {
    if (widget.locked) return;
    HapticFeedback.lightImpact();
    unawaited(_prefs.like(ep.id));
    setState(() => _bursts.add(_Burst(_burstId++, d.localPosition)));
  }

  void _onLongPressStart(LongPressStartDetails _) {
    final c = _c;
    if (c == null || !_ours || !c.value.isPlaying) return;
    HapticFeedback.selectionClick();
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
    // The design's bottom chrome sits 48 / 96 / 200 px up (a 34 px home
    // indicator); keep that spacing on phones with a smaller inset too.
    final bottom = math.max(media.padding.bottom, 34.0);
    final c = _ours ? _c : null;
    final ready = c != null && c.value.isInitialized;
    final series = widget.series;
    // Loading or buffering: an indeterminate sweep on the scrub bar (and a
    // soft pulse in the middle if it lasts), so slow phones never look frozen.
    final waiting = widget.active && !widget.locked && !_error && (!ready || c.value.isBuffering);

    // Tablets / unfolded foldables: the whole video over a blurred poster.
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

    Widget? video;
    if (ready) {
      video = RepaintBoundary(
        child: _FittedVideo(controller: c, whole: whole),
      );
      // Poster → first frame without a hard cut (instant when preloaded).
      video = TweenAnimationBuilder<double>(
        key: ObjectKey(c),
        tween: Tween(begin: _instant || context.reduceMotion ? 1 : 0, end: 1),
        duration: KMotion.imageFade,
        builder: (context, o, child) => o >= 1 ? child! : Opacity(opacity: o, child: child),
        child: video,
      );
    }

    final layers = <Widget>[
      if (whole)
        Positioned.fill(
          child: VideoBackdrop(
            child: KImage(ep.poster, seed: ep.id, placeholderColor: Colors.black, cacheWidth: 360),
          ),
        ),
      Positioned.fill(child: poster),
      // Video + anti-piracy: FLAG_SECURE (Android) while this is the current
      // page, blur while the iOS screen is recorded, moving viewer watermark
      // when the server asked for it.
      Positioned.fill(
        child: SecureVideoGuard(
          active: widget.current && !widget.locked,
          watermark: ready && _pool.watermarkOf(ep.id),
          userId: context.select<AuthService?, String?>((a) => a?.userId),
          child: video ?? const SizedBox.expand(),
        ),
      ),
      if (widget.locked) const Positioned.fill(child: ColoredBox(color: Color(0x99000000))),
      // Soft gradient scrims (no hard edge across the video).
      // Tall enough (status bar + 120) that the header reads over bright art.
      Positioned(
        left: 0,
        right: 0,
        top: 0,
        height: media.padding.top + 120,
        child: const IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0x8C000000), Color(0x4D000000), Color(0x00000000)],
                stops: [0, 0.55, 1],
              ),
            ),
          ),
        ),
      ),
      const Positioned(
        left: 0,
        right: 0,
        bottom: 0,
        height: 340,
        child: IgnorePointer(
          child: DecoratedBox(decoration: BoxDecoration(gradient: videoBottomScrim)),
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
      // Center state: play / pause flash / lock / error.
      Positioned.fill(
        child: IgnorePointer(
          ignoring: !(widget.locked || _error),
          child: Align(
            alignment: const Alignment(0, -0.12),
            child: _CenterState(
              locked: widget.locked,
              error: _error,
              paused: _userPaused && !_ended,
              flash: _flash,
              unlockLabel: s.unlockShort,
              errorText: _denied ? s.videoLocked : s.videoError,
              retryLabel: s.retry,
              onUnlock: widget.onUnlock,
              onRetry: _manualRetry,
              pauseLabel: s.pause,
              playLabel: s.play,
            ),
          ),
        ),
      ),
      Positioned.fill(
        child: IgnorePointer(
          child: Align(
            alignment: const Alignment(0, -0.12),
            child: _LoadingPulse(waiting: waiting && !_userPaused),
          ),
        ),
      ),
      for (final b in _bursts)
        _HeartBurst(key: ValueKey(b.id), at: b.at, onDone: () => setState(() => _bursts.remove(b))),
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
        left: 12,
        right: 12,
        child: _TopBar(
          seriesTitle: series?.titleFor(lang) ?? '',
          episodeLine: s.episodeOf(ep.episodeNumber, widget.total),
          closeLabel: s.closePlayer,
          onClose: widget.onClose,
          onSeries: widget.onSeries,
        ),
      ),
      // Right rail: between the top bar and the captions, whatever the
      // phone height and text size.
      Positioned(
        right: 12,
        top: media.padding.top + 60,
        bottom: bottom + 166,
        child: _Rail(episode: ep, onEpisodes: widget.onEpisodes),
      ),
      // Title + description.
      Positioned(
        left: KSpace.gutter,
        right: 80,
        bottom: bottom + 62,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (series?.appOnly ?? false) ...[
              KBadge(s.appOnlyBadge, tone: KBadgeTone.primary),
              const SizedBox(height: 6),
            ],
            Text(
              ep.titleFor(lang),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: KText.title.copyWith(fontWeight: FontWeight.w700, color: Colors.white),
            ),
            if (ep.summaryFor(lang).isNotEmpty) ...[
              const SizedBox(height: 6),
              _Summary(text: ep.summaryFor(lang), more: s.more, less: s.less),
            ],
          ],
        ),
      ),
      // Scrub bar + time + swipe hint.
      Positioned(
        left: KSpace.gutter,
        right: KSpace.gutter,
        bottom: bottom + 14,
        child: _ScrubBar(
          controller: ready ? c : null,
          fallbackDuration: ep.duration,
          onSeek: _seek,
          loading: waiting,
          positionText: (pos, dur) => s.positionOf(formatDuration(pos), formatDuration(dur)),
          hint: widget.next == null ? '' : s.swipeUpFor(widget.next!.episodeNumber),
        ),
      ),
      if (_ended && widget.current)
        Positioned.fill(
          child: _FadeIn(
            child: Selector<UserPrefs, bool>(
              selector: (_, p) => p.autoplay,
              builder: (context, autoplay, _) => NextUpOverlay(
                finished: ep,
                next: widget.next,
                autoplay: autoplay && widget.next != null && widget.active,
                onPlayNext: widget.onPlayNext,
                onClose: widget.onClose,
                onShare: () => AppNav.showShareSheet(context, ep.id),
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

class _Burst {
  _Burst(this.id, this.at);
  final int id;
  final Offset at;
}

// ==================================================================== video

/// Poster decode width shared by the page and the next-part precache.
const _posterCacheWidth = 720;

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

/// Fills the screen with a vertical video on phones; on tablets ([whole])
/// it shows whole over the blurred poster. Wide (16:9) videos are
/// letterboxed instead of cropped.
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
    return Row(
      children: [
        Pressable(
          onTap: onClose,
          semanticLabel: closeLabel,
          child: Container(
            width: 48,
            height: 48,
            decoration: railCircle,
            alignment: Alignment.center,
            child: const Icon(Icons.keyboard_arrow_down_rounded, size: 30, color: Colors.white),
          ),
        ),
        const SizedBox(width: 10),
        Flexible(
          child: Pressable(
            onTap: onSeries,
            scale: .98,
            semanticLabel: seriesTitle,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: KSize.tapTarget),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          seriesTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: KText.caption.copyWith(
                            color: Colors.white,
                            fontWeight: FontWeight.w600,
                            shadows: railLabelShadows,
                          ),
                        ),
                        Text(
                          episodeLine,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: KText.caption.copyWith(
                            fontSize: 12,
                            color: const Color(0xD9FFFFFF),
                            fontWeight: FontWeight.w400,
                            shadows: railLabelShadows,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 2),
                  const Icon(
                    Icons.chevron_right_rounded,
                    size: 18,
                    color: Color(0xE6FFFFFF),
                    shadows: railLabelShadows,
                  ),
                ],
              ),
            ),
          ),
        ),
        // Keeps the tappable title off the right edge (room for the rail).
        const SizedBox(width: KSpace.s8),
      ],
    );
  }
}

class _RoundIcon extends StatelessWidget {
  const _RoundIcon({required this.icon, this.size = 48, this.iconSize = 24, this.bg});
  final IconData icon;
  final double size;
  final double iconSize;
  final Color? bg;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(color: bg ?? const Color(0x73000000), shape: BoxShape.circle),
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
  const _Rail({required this.episode, required this.onEpisodes});
  final Episode episode;
  final VoidCallback onEpisodes;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final liked = context.select<UserPrefs, bool>((p) => p.isLiked(episode.id));
    final saved = context.select<UserPrefs, bool>((p) => p.inMyList(episode.seriesId));
    final prefs = context.read<UserPrefs>();
    return VideoRail(
      children: [
        _RailButton(
          label: s.compactCount(episode.likes + (liked ? 1 : 0)),
          semanticLabel: s.like,
          onTap: () => prefs.toggleLike(episode.id),
          child: _PopIcon(
            on: liked,
            icon: liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
            color: liked ? _heartRed : Colors.white,
          ),
        ),
        _RailButton(
          label: saved ? s.saved : s.save,
          onTap: () async {
            final added = await prefs.toggleMyList(episode.seriesId);
            if (context.mounted) AppNav.toast(context, added ? s.addedToMyList : s.removedFromMyList);
          },
          child: _PopIcon(
            on: saved,
            icon: saved ? Icons.bookmark_rounded : Icons.bookmark_border_rounded,
            color: Colors.white,
          ),
        ),
        _RailButton(
          label: s.share,
          bg: _shareGreen,
          onTap: () => AppNav.showShareSheet(context, episode.id),
          child: const Icon(Icons.ios_share_rounded, size: 24, color: Colors.white),
        ),
        _RailButton(
          label: s.episodes,
          onTap: onEpisodes,
          child: const Icon(Icons.menu_rounded, size: 26, color: Colors.white),
        ),
      ],
    );
  }
}

class _RailButton extends StatelessWidget {
  const _RailButton({required this.label, required this.child, required this.onTap, this.bg, this.semanticLabel});
  final String label;
  final Widget child;
  final VoidCallback onTap;
  final Color? bg;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      semanticLabel: semanticLabel ?? label,
      // Grows with the label ("Episodes" at 1.3x text) up to what the
      // 80dp caption gutter leaves; ellipsis only beyond that.
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 64, maxWidth: 84),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: bg == null ? railCircle : BoxDecoration(color: bg, shape: BoxShape.circle),
              alignment: Alignment.center,
              child: child,
            ),
            const SizedBox(height: 4),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: KText.caption.copyWith(
                fontSize: 12,
                color: Colors.white,
                fontWeight: FontWeight.w600,
                shadows: railLabelShadows,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Icon that pops to 135% when it turns on.
class _PopIcon extends StatefulWidget {
  const _PopIcon({required this.on, required this.icon, required this.color});
  final bool on;
  final IconData icon;
  final Color color;

  @override
  State<_PopIcon> createState() => _PopIconState();
}

class _PopIconState extends State<_PopIcon> with SingleTickerProviderStateMixin {
  late final AnimationController _a = AnimationController(vsync: this, duration: KMotion.like);

  @override
  void didUpdateWidget(_PopIcon old) {
    super.didUpdateWidget(old);
    if (widget.on && !old.on && !context.reduceMotion) _a.forward(from: 0);
  }

  @override
  void dispose() {
    _a.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _a,
      builder: (context, child) {
        final t = _a.value;
        final scale = t == 0 ? 1.0 : 1 + (KMotion.likeScale - 1) * math.sin(t * math.pi);
        return Transform.scale(scale: scale, child: child);
      },
      child: Icon(widget.icon, size: 26, color: widget.color),
    );
  }
}

/// Center: lock + Unlock, error + Retry, or the play/pause circle.
class _CenterState extends StatelessWidget {
  const _CenterState({
    required this.locked,
    required this.error,
    required this.paused,
    required this.flash,
    required this.unlockLabel,
    required this.errorText,
    required this.retryLabel,
    required this.onUnlock,
    required this.onRetry,
    required this.pauseLabel,
    required this.playLabel,
  });

  final bool locked;
  final bool error;
  final bool paused;
  final int flash;
  final String unlockLabel;
  final String errorText;
  final String retryLabel;
  final VoidCallback onUnlock;
  final VoidCallback onRetry;
  final String pauseLabel;
  final String playLabel;

  @override
  Widget build(BuildContext context) {
    if (locked) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const _RoundIcon(icon: Icons.lock_rounded, size: 72, iconSize: 32),
          const SizedBox(height: KSpace.s4),
          KButton(label: unlockLabel, onTap: onUnlock, expand: false, variant: KButtonVariant.light),
        ],
      );
    }
    if (error) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: KSpace.s8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              errorText,
              textAlign: TextAlign.center,
              style: KText.body.copyWith(color: Colors.white),
            ),
            const SizedBox(height: KSpace.s3),
            KButton(label: retryLabel, onTap: onRetry, expand: false, variant: KButtonVariant.light),
          ],
        ),
      );
    }
    return _PlayPauseFlash(paused: paused, flash: flash, label: paused ? playLabel : pauseLabel);
  }
}

/// Shows the play icon while paused; flashes the pause icon briefly after
/// resuming.
class _PlayPauseFlash extends StatefulWidget {
  const _PlayPauseFlash({required this.paused, required this.flash, required this.label});
  final bool paused;
  final int flash;
  final String label;

  @override
  State<_PlayPauseFlash> createState() => _PlayPauseFlashState();
}

class _PlayPauseFlashState extends State<_PlayPauseFlash> {
  bool _visible = false;
  Timer? _hide;

  @override
  void didUpdateWidget(_PlayPauseFlash old) {
    super.didUpdateWidget(old);
    if (widget.flash != old.flash) {
      _visible = true;
      _hide?.cancel();
      if (!widget.paused) {
        _hide = Timer(const Duration(milliseconds: 700), () {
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
        duration: KMotion.base,
        child: AnimatedScale(
          scale: show || context.reduceMotion ? 1 : 0.85,
          duration: KMotion.base,
          curve: KMotion.easeOut,
          child: _RoundIcon(
            icon: widget.paused ? Icons.play_arrow_rounded : Icons.pause_rounded,
            size: 72,
            iconSize: 40,
            bg: const Color(0x66000000),
          ),
        ),
      ),
    );
  }
}

/// A small rotating ring (deliberately not the play glyph, so it never reads
/// as "paused, tap to play") while a slow load or buffer lasts more than
/// 600 ms (a Timer, so fast loads never flash it).
class _LoadingPulse extends StatefulWidget {
  const _LoadingPulse({required this.waiting});
  final bool waiting;

  @override
  State<_LoadingPulse> createState() => _LoadingPulseState();
}

class _LoadingPulseState extends State<_LoadingPulse> with SingleTickerProviderStateMixin {
  static const _delay = Duration(milliseconds: 600);
  late final AnimationController _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));
  Timer? _timer;
  bool _show = false;

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(_LoadingPulse old) {
    super.didUpdateWidget(old);
    if (old.waiting != widget.waiting) _sync();
  }

  void _sync() {
    _timer?.cancel();
    if (widget.waiting) {
      _timer = Timer(_delay, () {
        if (!mounted) return;
        setState(() => _show = true);
        if (!context.reduceMotion) _pulse.repeat();
      });
    } else {
      _pulse.stop();
      if (_show) setState(() => _show = false);
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const ring = SizedBox(
      width: 44,
      height: 44,
      child: DecoratedBox(
        decoration: BoxDecoration(color: Color(0x4D000000), shape: BoxShape.circle),
        child: Padding(
          padding: EdgeInsets.all(10),
          child: CustomPaint(painter: _ArcPainter()),
        ),
      ),
    );
    return AnimatedOpacity(
      opacity: _show ? 1 : 0,
      duration: KMotion.base,
      child: context.reduceMotion ? ring : RotationTransition(turns: _pulse, child: ring),
    );
  }
}

/// A 270 degree white arc on a faint full track (the loading ring).
class _ArcPainter extends CustomPainter {
  const _ArcPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final track = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..color = const Color(0x33FFFFFF);
    final arc = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round
      ..color = const Color(0xE6FFFFFF);
    canvas.drawArc(rect, 0, 2 * math.pi, false, track);
    canvas.drawArc(rect, -math.pi / 2, math.pi * 1.5, false, arc);
  }

  @override
  bool shouldRepaint(_ArcPainter old) => false;
}

/// Double-tap heart: pops to 135% with a ring burst, then fades.
class _HeartBurst extends StatefulWidget {
  const _HeartBurst({super.key, required this.at, required this.onDone});
  final Offset at;
  final VoidCallback onDone;

  @override
  State<_HeartBurst> createState() => _HeartBurstState();
}

class _HeartBurstState extends State<_HeartBurst> with SingleTickerProviderStateMixin {
  late final AnimationController _a = AnimationController(vsync: this, duration: const Duration(milliseconds: 750))
    ..forward().whenComplete(() {
      if (mounted) widget.onDone();
    });

  @override
  void dispose() {
    _a.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const size = 96.0;
    final reduce = context.reduceMotion;
    return Positioned(
      left: widget.at.dx - size / 2,
      top: widget.at.dy - size / 2,
      width: size,
      height: size,
      child: IgnorePointer(
        child: AnimatedBuilder(
          animation: _a,
          builder: (context, _) {
            // 0..0.4 = 300 ms pop (0 → 135% → 100%), then fade out.
            final t = _a.value;
            final pop = (t / 0.4).clamp(0.0, 1.0);
            final scale = reduce
                ? 1.0
                : pop < 0.6
                ? Curves.easeOut.transform(pop / 0.6) * KMotion.likeScale
                : KMotion.likeScale - (KMotion.likeScale - 1) * Curves.easeInOut.transform((pop - 0.6) / 0.4);
            final fade = t < 0.6 ? 1.0 : 1 - (t - 0.6) / 0.4;
            final ring = Curves.easeOut.transform(pop);
            return Opacity(
              opacity: fade.clamp(0.0, 1.0),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  if (!reduce)
                    Transform.scale(
                      scale: 0.6 + ring * 0.9,
                      child: Container(
                        width: size,
                        height: size,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(color: _heartRed.withValues(alpha: (1 - ring) * 0.8), width: 3),
                        ),
                      ),
                    ),
                  Transform.scale(
                    scale: scale,
                    child: const Icon(
                      Icons.favorite_rounded,
                      size: 72,
                      color: _heartRed,
                      shadows: [Shadow(color: Color(0x66000000), blurRadius: 12)],
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _FadeIn extends StatelessWidget {
  const _FadeIn({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: 0, end: 1),
    duration: KMotion.base,
    curve: KMotion.easeOut,
    builder: (context, v, child) => Opacity(opacity: v, child: child),
    child: child,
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
  static const _maxLines = 3;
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
    final style = KText.caption.copyWith(color: const Color(0xE6FFFFFF), fontWeight: FontWeight.w400, height: 19 / 13);
    final moreStyle = style.copyWith(color: Colors.white, fontWeight: FontWeight.w700);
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

/// 4 px saffron progress with a white thumb. Drag or tap to seek. The fill
/// is interpolated every frame between the plugin's position updates so it
/// moves smoothly; only this bar repaints.
class _ScrubBar extends StatefulWidget {
  const _ScrubBar({
    required this.controller,
    required this.fallbackDuration,
    required this.onSeek,
    required this.positionText,
    required this.hint,
    this.loading = false,
  });

  final VideoPlayerController? controller;

  /// Loading / buffering: indeterminate sweep, no thumb.
  final bool loading;
  final Duration fallbackDuration;
  final Future<void> Function(double fraction) onSeek;
  final String Function(Duration pos, Duration dur) positionText;
  final String hint;

  @override
  State<_ScrubBar> createState() => _ScrubBarState();
}

class _ScrubBarState extends State<_ScrubBar> with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_onTick);
  final _fraction = ValueNotifier<double>(0);

  /// Indeterminate sweep phase 0..1 (one pass every 1.2 s) while loading.
  final _sweep = ValueNotifier<double>(0);
  static const _sweepPeriod = 1200;
  double? _drag;

  // Last plugin update, for interpolation.
  Duration _basePos = Duration.zero;
  Duration _baseAt = Duration.zero;
  Duration _now = Duration.zero;

  /// Whole seconds shown in the label (rebuilds only when it changes).
  final _second = ValueNotifier<int>(0);

  @override
  void initState() {
    super.initState();
    _bind(null, widget.controller);
  }

  @override
  void didUpdateWidget(_ScrubBar old) {
    super.didUpdateWidget(old);
    if (!identical(old.controller, widget.controller)) _bind(old.controller, widget.controller);
    if (old.loading != widget.loading) _syncTicker();
  }

  /// Reduce motion, cached in didChangeDependencies (initState can't read it).
  bool _reduce = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduce = context.reduceMotion;
    if (reduce != _reduce) {
      _reduce = reduce;
      _syncTicker();
    }
  }

  bool get _sweeping => widget.loading && !_reduce;

  /// Runs the ticker while playing (smooth fill) or loading (sweep).
  void _syncTicker() {
    final playing = widget.controller?.value.isPlaying ?? false;
    final run = playing || _sweeping;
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
      _fraction.value = 0;
      _second.value = 0;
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
    if (widget.loading) {
      _sweep.value = (elapsed.inMilliseconds % _sweepPeriod) / _sweepPeriod;
      return;
    }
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
    _sweep.dispose();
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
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
              height: 24,
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: _BarPainter(
                    fraction: _fraction,
                    sweep: _sweep,
                    color: saffron,
                    thumb: enabled && !widget.loading,
                    thumbRadius: dragging ? 9 : 7,
                    loading: widget.loading,
                    reduceMotion: context.reduceMotion,
                  ),
                ),
              ),
            ),
          ),
        ),
        Row(
          children: [
            ValueListenableBuilder<int>(
              valueListenable: _second,
              builder: (context, sec, _) => Text(
                widget.positionText(Duration(seconds: sec), _duration),
                style: KText.caption.copyWith(
                  fontSize: 12,
                  color: const Color(0xD9FFFFFF),
                  fontWeight: FontWeight.w400,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
            const SizedBox(width: KSpace.s3),
            Expanded(
              child: Text(
                widget.hint,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.right,
                style: KText.caption.copyWith(
                  fontSize: 12,
                  color: const Color(0xD9FFFFFF),
                  fontWeight: FontWeight.w400,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _BarPainter extends CustomPainter {
  _BarPainter({
    required this.fraction,
    required this.sweep,
    required this.color,
    required this.thumb,
    required this.thumbRadius,
    required this.loading,
    required this.reduceMotion,
  }) : super(repaint: Listenable.merge([fraction, sweep]));

  final ValueNotifier<double> fraction;
  final ValueNotifier<double> sweep;
  final Color color;
  final bool thumb;
  final double thumbRadius;
  final bool loading;
  final bool reduceMotion;

  static const _sweepWidth = 80.0;

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height / 2;
    final track = RRect.fromRectAndRadius(Rect.fromLTWH(0, y - 2, size.width, 4), const Radius.circular(2));
    canvas.drawRRect(track, Paint()..color = const Color(0x4DFFFFFF));
    final x = size.width * fraction.value;
    if (x > 0) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(0, y - 2, x, 4), const Radius.circular(2)),
        Paint()..color = color,
      );
    }
    if (loading) {
      final paint = Paint()..color = color.withValues(alpha: .8);
      if (reduceMotion) {
        // Static hint instead of motion.
        canvas.drawRRect(
          RRect.fromRectAndRadius(Rect.fromLTWH(0, y - 2, size.width * 0.4, 4), const Radius.circular(2)),
          paint,
        );
      } else {
        final left = -_sweepWidth + (size.width + _sweepWidth) * sweep.value;
        final l = math.max(0.0, left);
        final r = math.min(size.width, left + _sweepWidth);
        if (r > l) {
          canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTRB(l, y - 2, r, y + 2), const Radius.circular(2)), paint);
        }
      }
    }
    if (thumb) canvas.drawCircle(Offset(x, y), thumbRadius, Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(_BarPainter old) =>
      old.color != color ||
      old.thumb != thumb ||
      old.thumbRadius != thumbRadius ||
      old.fraction != fraction ||
      old.sweep != sweep ||
      old.loading != loading ||
      old.reduceMotion != reduceMotion;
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
