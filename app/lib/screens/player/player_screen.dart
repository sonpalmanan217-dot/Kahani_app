import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:video_player/video_player.dart';

import '../../app/qa_screens.dart';
import '../../app/routes.dart';
import '../../config.dart';
import '../../design/widgets/widgets.dart';
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../services/analytics.dart';
import '../../services/auth_service.dart';
import '../../services/net_warmup.dart';
import '../../services/user_sync.dart';
import '../../services/video_pool.dart';
import '../../services/video_token_service.dart';
import '../../state/access.dart';
import '../../state/catalog.dart';
import '../../state/user_prefs.dart';
import '../series/episode_row.dart';
import 'next_up_overlay.dart';
import 'video_chrome.dart';

/// Liked-heart red.
const _heartRed = KAccent.heartRed;

/// Screen 07 — full-screen vertical player (a dark stage: [KStage]). Swipe up/down moves through the
/// series; the next episode is preloaded through [VideoPool].
///
/// Immersive by default (`player_chrome.dart`): while a part plays only the
/// video and a 2 dp progress line show (drag or tap it to scrub, the screen
/// stays clear), and the status bar hides; a tap
/// pauses and shows everything (close, like / save / share / "⋯", series
/// line, "Part 10 ›", Episodes, summary, seek bar); play clears the screen
/// again after 1 s. Nothing ever sits in the caption zone (top 22 % of the
/// frame) while playing.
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

  /// A sheet or another route covers the player.
  bool _covered = false;

  /// App in the background.
  bool _backgrounded = false;

  bool _navBusy = false;

  /// Keeps the media socket warm while this screen is visible.
  final _warmer = NetWarmupTicker();
  final Set<String> _touched = {};
  String? _pinned;
  ModalRoute<dynamic>? _route;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    A11yTimeouts.warmUp();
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
    _warmer.dispose();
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

  /// Closing: the pages go inactive at once, so the system bars come back
  /// (and the story pauses) while the close transition runs, not after it.
  @override
  void didPop() {
    if (mounted) setState(() => _covered = true);
  }

  /// Only a real trip to the background stops the story. `inactive` is the
  /// window losing focus while still on screen: Android's own "Viewing full
  /// screen" confirmation (shown when the bars hide), the notification
  /// shade, a permission or call dialog, iOS Control Centre. Treating it as
  /// background paused the story and brought the bars back, which removed
  /// the confirmation, which gave the focus back, which hid the bars again:
  /// a loop every ~2 s that kept the video from playing.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive) return;
    final bg = state != AppLifecycleState.resumed;
    if (bg != _backgrounded) setState(() => _backgrounded = bg);
  }

  // ---------------------------------------------------------------- paging

  Episode? _at(int i) => (i >= 0 && i < _episodes.length) ? _episodes[i] : null;

  /// Keeps prev/current/next alive (current/next on low-RAM phones), pins
  /// the current one and fetches the next one's token. Its video loads
  /// later, once the current one is ready ([_preloadNext]); its sharp
  /// poster once the current one shows its first frame ([_precacheNextPoster]).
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
      // Its soft backdrop (the ~10 KB w240 file): on whole-video phones the
      // bars around the next part would flash black for a frame while it
      // decodes.
      final soft = KImage.provider(next.poster, cacheWidth: videoBackdropCacheWidth, background: true);
      if (soft != null) unawaited(precacheImage(soft, context, onError: (_, _) {}));
    }
  }

  /// The current part shows its first frame: now decode the next part's
  /// sharp poster (w720), so it never competes with this part's first
  /// segment.
  void _precacheNextPoster(int i) {
    if (i != _index || !mounted) return;
    final next = _at(i + 1);
    if (next == null || !context.read<AccessController>().canPlay(next)) return;
    final poster = KImage.provider(next.poster, cacheWidth: _posterCacheWidth, background: true);
    if (poster != null) unawaited(precacheImage(poster, context, onError: (_, _) {}));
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
    if (i != _index) {
      setState(() => _index = i);
      _afterPageSettled(i);
    }
    return false;
  }

  /// [jump]: NextUp's "turn the page" already filled the screen with the
  /// next poster, so the page switches without a slide.
  Future<void> _animateTo(int i, {bool jump = false}) async {
    final pager = _pager;
    if (pager == null || !pager.hasClients) return;
    if (jump || context.reduceMotion || (i - _index).abs() > 1) {
      pager.jumpToPage(i);
    } else {
      await pager.animateToPage(i, duration: KMotion.slow, curve: KMotion.easeOut);
    }
  }

  /// "Play now", the autoplay countdown, the near-end pill, "Part 10 ›",
  /// an episode picked in the sheet, or the screen-reader part actions.
  Future<void> _goTo(int i, {bool jump = false}) async {
    final ep = _at(i);
    if (ep == null || i == _index || _navBusy) return;
    _navBusy = true;
    try {
      if (!context.read<AccessController>().canPlay(ep)) return;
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
    // Visible (not covered, app in front): a warm socket for the next play.
    _warmer.visible = !_covered && !_backgrounded;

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
              hasPrevious: i > 0,
              total: total,
              locked: access.gate(ep) != Gate.open,
              current: i == _index,
              active: i == _index && !_covered && !_backgrounded,
              heroTag: ep.id == widget.episodeId ? HeroTags.episode(ep.id) : null,
              onClose: _close,
              onSeries: () => _openSeries(ep.seriesId),
              onPlayNext: () => _goTo(i + 1, jump: true),
              onSwipeNext: () => _goTo(i + 1),
              onSwipePrev: () => _goTo(i - 1),
              onEpisodes: _showEpisodes,
              onReadyForPreload: () => _preloadNext(i),
              onFirstFrame: () => _precacheNextPoster(i),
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
    required this.hasPrevious,
    required this.total,
    required this.locked,
    required this.current,
    required this.active,
    required this.heroTag,
    required this.onClose,
    required this.onSeries,
    required this.onPlayNext,
    required this.onSwipeNext,
    required this.onSwipePrev,
    required this.onEpisodes,
    required this.onReadyForPreload,
    this.onFirstFrame,
  });

  final Episode episode;
  final Series? series;
  final Episode? next;

  /// An earlier part exists (the "Previous part" screen-reader action).
  final bool hasPrevious;
  final int total;
  final bool locked;

  /// On screen, route on top, app in the foreground.
  final bool active;

  /// The page the viewer is on (may be covered by a sheet).
  final bool current;
  final Object? heroTag;
  final VoidCallback onClose;
  final VoidCallback onSeries;

  /// NextUp: countdown / Play now (after the poster expanded: no slide).
  final VoidCallback onPlayNext;

  /// The near-end pill, "Part 10 ›" and "Next part": same as a swipe up.
  final VoidCallback onSwipeNext;

  /// "Previous part" (screen readers): same as a swipe down.
  final VoidCallback onSwipePrev;
  final Future<void> Function() onEpisodes;

  /// The current video plays well enough to start loading the next one.
  final VoidCallback onReadyForPreload;

  /// Once per visit: the current part shows its first frame (or is locked
  /// and never will).
  final VoidCallback? onFirstFrame;

  @override
  State<_EpisodePage> createState() => _EpisodePageState();
}

class _EpisodePageState extends State<_EpisodePage> with TickerProviderStateMixin {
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

  /// Playing = clean screen; a tap pauses and shows everything.
  late final ChromeController _chrome = ChromeController()..addListener(_onChrome);

  /// Position for the playing hairline and the paused seek bar.
  late final VideoProgressTracker _progress = VideoProgressTracker(
    vsync: this,
    fallbackDuration: widget.episode.duration,
  );

  /// Paused state before the last tap, so a double-tap can undo it.
  bool _pausedBeforeTap = false;

  /// Last seen buffering / initialized state, to rebuild only on changes.
  bool _buffering = false;
  bool _initialized = false;

  /// The video has drawn a frame (position > 0): it may fade in over the
  /// poster (never a black frame).
  bool _hasFrame = false;

  /// Double-tap love: pops the heart even when it was already liked.
  int _likePop = 0;

  /// Locked page settled: the lock shakes.
  int _shake = 0;

  /// Past max(85 %, the last 12 s): "Next: Part 10 ›" shows (once per visit).
  bool _nearEnd = false;

  /// "Series · Part 9 of 40" for the first 2.5 s of each visit.
  bool _reveal = false;
  Timer? _revealTimer;

  /// First-time "Tap to pause · like, save, share" (once per install).
  bool _hint = false;
  Timer? _hintTimer;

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

  /// [_EpisodePage.onFirstFrame] was called during this visit.
  bool _firstFrameSent = false;

  /// The video was ready when the page appeared (preloaded): no fade-in.
  bool _instant = false;

  /// A scrub is under way (the playing line or the paused seek bar): end
  /// detection, the next pill, the reveal and the hint wait for it.
  bool _scrubbing = false;

  /// The part was playing when the scrub started: it plays again after.
  bool _resumeAfterScrub = false;

  /// Playback actually watched on this page (the view counts at 5 s of it,
  /// never at a scrub past 0:05).
  final _watch = VideoWatchClock();

  /// No first frame [videoFirstFrameTimeout] after the page started playing:
  /// one retry with a fresh token and the plain key file ([_onNoFirstFrame]).
  Timer? _frameWatch;
  bool _stallRetried = false;
  final _played = VideoProgressWatch();

  /// Bumped by every load and by a stall retry, so an older load that
  /// finishes late is ignored.
  int _loadGen = 0;

  Episode get ep => widget.episode;

  @override
  void initState() {
    super.initState();
    PlayerSession.cleanView.addListener(_onCleanView);
    // A preloaded controller shows its first frame even before we're active.
    final pre = _pool.peek(ep.id);
    if (pre != null && pre.value.isInitialized && !pre.value.hasError) {
      _attach(pre);
      _instant = true;
    } else if (QaScreens.posterOnly && widget.current && widget.next != null) {
      // Design QA (still poster): the near-end state.
      _progress.bind(null, preview: 0.85);
    }
    if (widget.active && !widget.locked) unawaited(_acquire());
    if (widget.current) _onBecameCurrent();
  }

  /// Notes the streak day, starts the part reveal and (design QA only) shows the near-end pill on the poster.
  void _onBecameCurrent() {
    // Locked: no first frame will come, nothing competes with the poster.
    if (widget.locked) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.current) _sendFirstFrame();
      });
    }
    final st = _prefs.streak;
    _todayWasLit = st.week[st.todayIndex];
    _stallRetried = false;
    _nearEnd = QaScreens.posterOnly && widget.next != null;
    if (!_userPaused) _chrome.hide();
    _revealTimer?.cancel();
    _reveal = !widget.locked && !PlayerSession.cleanView.value;
    if (_reveal) {
      _revealTimer = Timer(A11yTimeouts.scaled(KMotion.partReveal), () {
        if (mounted) setState(() => _reveal = false);
      });
    }
  }

  /// Once per install, the first time the screen clears while the story
  /// actually plays (never over the loading poster, never marked seen before
  /// the viewer could see it).
  void _maybeHint(VideoPlayerValue v) {
    if (_hint || !v.isPlaying || !widget.current || widget.locked || _userPaused || _ended) return;
    if (_prefs.videoHintSeen || chromePinned(context)) return;
    setState(() => _hint = true);
    unawaited(_prefs.markVideoHintSeen());
    _hintTimer?.cancel();
    _hintTimer = Timer(A11yTimeouts.scaled(KMotion.firstHint), () {
      if (mounted) setState(() => _hint = false);
    });
  }

  void _onChrome() {
    if (mounted) setState(() {});
  }

  void _onCleanView() {
    if (!mounted) return;
    setState(() {
      if (PlayerSession.cleanView.value) _reveal = false;
    });
  }

  @override
  void didUpdateWidget(_EpisodePage old) {
    super.didUpdateWidget(old);
    // Swiped away from a finished episode: next visit starts it again.
    if (old.current && !widget.current && _ended) _restartFromEnd();
    if (widget.current && !old.current) {
      _preloadAsked = false;
      _firstFrameSent = false;
      _onBecameCurrent();
      // Show the unavailable state if access changed while swiping.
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
    _frameWatch?.cancel();
    _revealTimer?.cancel();
    _hintTimer?.cancel();
    PlayerSession.cleanView.removeListener(_onCleanView);
    PlaybackWakelock.set(this, false);
    PlayerSystemUi.set(this, false);
    _c?.removeListener(_onValue);
    _progress.dispose();
    _chrome.dispose();
    if (!_ended) _savePosition();
    super.dispose();
  }

  // ---------------------------------------------------------------- video

  bool get _ours => _c != null && identical(_pool.peek(ep.id), _c);

  void _attach(VideoPlayerController c) {
    if (identical(c, _c)) return;
    _c?.removeListener(_onValue);
    _c = c..addListener(_onValue);
    _progress.bind(c);
    _played.reset();
    // A new player gets its own videoFirstFrameTimeout from now (the next
    // build arms it), not what is left of the time its loading took.
    _frameWatch?.cancel();
    _frameWatch = null;
    // A new player has drawn nothing yet: the poster shows until it does.
    _hasFrame = c.value.isInitialized && c.value.position > Duration.zero;
  }

  /// Retry button (or a tap anywhere on the error): a fresh round of
  /// automatic retries.
  void _manualRetry() {
    _retries = 0;
    _stallRetried = false;
    unawaited(_acquire());
  }

  /// Watches for the first frame while the page should be playing.
  void _syncFrameWatch() {
    final want =
        !QaScreens.posterOnly &&
        widget.active &&
        !widget.locked &&
        !_error &&
        !_userPaused &&
        !_ended &&
        !_played.moved &&
        !_scrubbing &&
        _retryTimer == null;
    if (!want) {
      _frameWatch?.cancel();
      _frameWatch = null;
    } else {
      _frameWatch ??= Timer(videoFirstFrameTimeout, _onNoFirstFrame);
    }
  }

  /// Still no picture after [videoFirstFrameTimeout] (a token the CDN
  /// refuses without an error, an inline key the phone's player chokes on,
  /// a decoder that never starts): drop this player and try once more with
  /// a fresh token and the key file; then "Couldn't play" + Retry.
  /// A load still on its way, or a download still growing, is not stuck: it
  /// gets another period (the pool's load timeout ends a load that never
  /// gets ready, with an error and the usual retries).
  void _onNoFirstFrame() {
    _frameWatch = null;
    if (!mounted || _played.moved || !widget.active || widget.locked || _error || _userPaused || _ended) return;
    final c = _c;
    if ((c == null && _loading) || (c != null && _played.keepWaiting(c.value))) {
      _frameWatch = Timer(videoFirstFrameTimeout, _onNoFirstFrame);
      return;
    }
    // The stuck player stops at once (its release disposes it later).
    if (c != null && c.value.isPlaying) unawaited(c.pause());
    // Whatever is still loading is abandoned.
    _loadGen++;
    _loading = false;
    if (!_stallRetried) {
      _stallRetried = true;
      unawaited(_acquire(retry: true, stalled: true));
      return;
    }
    _retries = 2; // no more automatic retries: show the error now
    _pause();
    _failed();
  }

  /// [stalled]: the retry after [_onNoFirstFrame] (counts towards switching
  /// the inline key off, see [VideoPool.episode]).
  Future<void> _acquire({bool retry = false, bool stalled = false}) async {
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
      _progress.bind(null);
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
    final gen = ++_loadGen;
    setState(() {
      _loading = true;
      _error = false;
      _denied = false;
    });
    try {
      // After a failure: a fresh token and the plain key file.
      final c = await _pool.episode(ep, startAt: resumeAt, fresh: broken, stalled: stalled);
      if (!mounted || gen != _loadGen) return;
      _attach(c);
      _loading = false;
      _releasedRetries = 0;
      setState(() {});
      _sync();
    } on VideoReleased {
      if (!mounted || gen != _loadGen) return;
      _loading = false;
      // Evicted / released while loading (fast swipes): ask again if this
      // page is still the one on screen.
      if (widget.active && !widget.locked && _releasedRetries++ < 3) {
        unawaited(_acquire());
      } else {
        setState(() {});
      }
    } catch (e) {
      if (!mounted || gen != _loadGen) return;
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
      if (!_fast && v.playbackSpeed != PlayerSession.speed) unawaited(c.setPlaybackSpeed(PlayerSession.speed));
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
      if (_fast) unawaited(c.setPlaybackSpeed(PlayerSession.speed));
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
    if (!_viewReported && _watch.watched >= const Duration(seconds: 5)) {
      _viewReported = true;
      Analytics.I.episodeStart(ep);
      Provider.of<UserSyncService?>(context, listen: false)?.reportView(ep.id);
    }
  }

  /// Where "Next: Part 10 ›" appears: max(85 %, the last 12 s).
  static Duration _nextPillAt(Duration d) {
    final a = d * 0.85;
    final b = d - const Duration(seconds: 12);
    return a > b ? a : b;
  }

  void _onValue() {
    final c = _c;
    if (c == null || !mounted) return;
    final v = c.value;
    if (v.hasError) {
      if (!_error && _retryTimer == null && !_loading) _failed();
      return;
    }
    if (_played.update(v)) _syncFrameWatch();
    _watch.update(v);
    if (_scrubbing) {
      // Preview positions: no end, no next pill, no preload from them.
      if (v.isBuffering != _buffering) setState(() => _buffering = v.isBuffering);
      return;
    }
    _maybePreloadNext(v);
    if (v.isPlaying && !v.isBuffering) _maybeHint(v);
    final frame = _hasFrame || (v.isInitialized && v.position > Duration.zero);
    final nearEnd = _nearEnd || (widget.current && v.duration > Duration.zero && v.position >= _nextPillAt(v.duration));
    if (nearEnd && !_nearEnd) _precacheCaughtUp();
    if (v.isBuffering != _buffering || v.isInitialized != _initialized || frame != _hasFrame || nearEnd != _nearEnd) {
      setState(() {
        _buffering = v.isBuffering;
        _initialized = v.isInitialized;
        _hasFrame = frame;
        _nearEnd = nearEnd;
      });
    }
    if (frame && widget.current) _sendFirstFrame();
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

  /// Loads the next part as soon as this one is ready with 6 s downloaded
  /// ahead ([VideoPool.readyForNext]), so the two never split a slow
  /// connection before this one can play, yet a swipe a few seconds in
  /// already starts at once. Low-RAM phones use the same rule (they keep
  /// only this part and the next alive). The last 25 s also count, for a
  /// player that never reports its buffer.
  void _maybePreloadNext(VideoPlayerValue v) {
    if (_preloadAsked || !widget.current || widget.next == null) return;
    final nearEnd = v.isPlaying && v.duration > Duration.zero && v.duration - v.position <= const Duration(seconds: 25);
    if (!nearEnd && !VideoPool.readyForNext(v)) return;
    _preloadAsked = true;
    widget.onReadyForPreload();
  }

  void _sendFirstFrame() {
    if (_firstFrameSent) return;
    _firstFrameSent = true;
    widget.onFirstFrame?.call();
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
    _chrome.hide();
    setState(() {
      _ended = true;
      _fast = false;
    });
    unawaited(_c?.setPlaybackSpeed(PlayerSession.speed));
  }

  void _restartFromEnd() {
    _ended = false;
    _nearEnd = false;
    _streakDay = null;
    _armed = false;
    _userPaused = false;
    _lastPos = Duration.zero;
    final c = _c;
    if (c != null && _ours) unawaited(c.seekTo(Duration.zero));
  }

  // ---------------------------------------------------------------- gestures

  /// Tap: pause and show everything, or play and clear the screen. Acts at
  /// once (the double-tap check runs after, see [_onDoubleTap]).
  void _onTap() {
    if (widget.locked) return;
    if (_error) {
      // A tap anywhere retries, like the card's Retry (never for an episode
      // the server refused: that cannot succeed).
      if (!_denied) _manualRetry();
      return;
    }
    _pausedBeforeTap = _userPaused;
    if (_hint) setState(() => _hint = false);
    // While the episode is still loading a tap must never pause it: on a slow
    // phone the viewer would otherwise stop the video before it starts. The
    // controls show for a moment instead (close stays reachable).
    final c = _ours ? _c : null;
    if (!_ended && !_userPaused && (c == null || !c.value.isInitialized)) {
      _chrome.peek(const Duration(seconds: 3));
      return;
    }
    if (_ended) {
      setState(_restartFromEnd);
      _chrome.hide();
      _sync();
      return;
    }
    setState(() => _userPaused = !_userPaused);
    if (_userPaused) {
      _chrome.pause();
    } else {
      _chrome.play();
    }
    _sync();
  }

  /// Second tap within 250 ms / 40 dp: undo the first tap's pause, clear
  /// the screen and like (a burst of hearts at the finger).
  void _onDoubleTap(Offset at) {
    if (widget.locked || _error || _ended) return;
    if (_userPaused != _pausedBeforeTap) {
      setState(() => _userPaused = _pausedBeforeTap);
      _sync();
    }
    if (_userPaused) {
      _chrome.pause();
    } else {
      _chrome.hide();
    }
    _like(at: at);
  }

  void _like({Offset? at}) {
    if (widget.locked) return;
    KHaptics.light();
    unawaited(_prefs.like(ep.id));
    if (at != null) KBurst.show(context, globalPosition: at, kind: BurstKind.hearts);
    setState(() => _likePop++);
  }

  void _onLongPressStart() {
    final c = _c;
    if (c == null || !_ours || !c.value.isPlaying) return;
    unawaited(c.setPlaybackSpeed(2));
    _chrome.hide();
    setState(() {
      _fast = true;
      _hint = false;
    });
  }

  void _onLongPressEnd() {
    if (!_fast) return;
    final c = _c;
    if (c != null && _ours) unawaited(c.setPlaybackSpeed(PlayerSession.speed));
    setState(() => _fast = false);
  }

  // ---------------------------------------------------------------- scrub

  /// A scrub starts (the playing line or the paused seek bar): a playing
  /// part pauses for the drag without showing the controls, and plays
  /// again after it ([_onScrubEnd]).
  void _onScrubStart() {
    final c = _ours ? _c : null;
    _resumeAfterScrub = c != null && c.value.isPlaying;
    if (_resumeAfterScrub) unawaited(c!.pause());
    setState(() {
      _scrubbing = true;
      _hint = false;
    });
  }

  void _onScrubEnd() {
    if (!mounted) return;
    final resume = _resumeAfterScrub;
    _resumeAfterScrub = false;
    setState(() => _scrubbing = false);
    if (resume) _sync();
  }

  /// The paused seek bar also keeps the chrome up while it drags.
  void _onBarScrubStart() {
    _chrome.scrubStart();
    _onScrubStart();
  }

  void _onBarScrubEnd() {
    _chrome.scrubEnd();
    _onScrubEnd();
  }

  /// A frame while dragging, only where it is cheap ([videoCanPreview]).
  Future<void> _preview(double fraction) async {
    final c = _c;
    if (c == null || !_ours || !c.value.isInitialized) return;
    final target = videoScrubTarget(c.value.duration, fraction);
    if (videoCanPreview(c.value, target)) await c.seekTo(target);
  }

  /// Near the end of the last available part: the caught-up screen's soft
  /// background is decoded before the end (also after a scrub there).
  void _precacheCaughtUp() {
    if (widget.next != null) return;
    final soft = KImage.provider(ep.poster, cacheWidth: nextUpBlurWidth);
    if (soft != null) unawaited(precacheImage(soft, context, onError: (_, _) {}));
  }

  /// The precise seek on release (never the last 0.5 s: [videoScrubTarget]).
  /// The next pill follows the new position.
  Future<void> _seek(double fraction) async {
    final c = _c;
    if (c == null || !_ours || !c.value.isInitialized) return;
    final d = c.value.duration;
    final target = videoScrubTarget(d, fraction);
    await c.seekTo(target);
    if (!mounted) return;
    _lastPos = target;
    final near = widget.current && d > Duration.zero && target >= _nextPillAt(d);
    if (near && !_nearEnd) _precacheCaughtUp();
    final wasEnded = _ended;
    if (wasEnded || near != _nearEnd) {
      setState(() {
        _ended = false;
        _nearEnd = near;
      });
    }
    if (wasEnded) _sync();
  }

  // ---------------------------------------------------------------- sheets

  Future<void> _openEpisodes() async {
    _chrome.sheetOpened();
    await widget.onEpisodes();
    if (mounted) _chrome.sheetClosed();
  }

  Future<void> _openOptions() async {
    final s = S.of(context);
    final wasClean = PlayerSession.cleanView.value;
    final canReport = AppConfig.supportMailto() != null;
    _chrome.sheetOpened();
    await showVideoOptionsSheet(
      context,
      speed: PlayerSession.speed,
      onSpeed: (x) {
        PlayerSession.speed = x;
        final c = _c;
        if (c != null && _ours && !_fast) unawaited(c.setPlaybackSpeed(x));
      },
      cleanView: wasClean,
      onCleanView: (on) {
        PlayerSession.cleanView.value = on;
        if (on) Navigator.of(context, rootNavigator: true).maybePop();
      },
      onReport: canReport ? _report : null,
    );
    if (!mounted) return;
    if (PlayerSession.cleanView.value && !wasClean) {
      // Clean view on: back to the story, nothing but the video.
      if (_userPaused && !_ended) setState(() => _userPaused = false);
      _chrome.hide();
      _sync();
      AppNav.toast(context, s.cleanViewOn);
    } else {
      _chrome.sheetClosed();
    }
  }

  Future<void> _report() async {
    final s = S.of(context);
    final mail = AppConfig.supportMailto(subject: s.reportProblemSubject, body: s.reportProblemBody(ep.id));
    if (mail == null) return;
    unawaited(Navigator.of(context, rootNavigator: true).maybePop());
    var ok = false;
    try {
      ok = await launchUrl(mail, mode: LaunchMode.externalApplication);
    } catch (_) {
      ok = false;
    }
    if (!ok && mounted) AppNav.toast(context, s.couldNotOpen);
  }

  // ---------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final lang = s.lang;
    final media = MediaQuery.of(context);
    // Insets that do not shrink when the bars hide (nothing jumps).
    final pad = stableVideoPadding(context);
    final bottom = pad.bottom;
    final c = _ours ? _c : null;
    final ready = c != null && c.value.isInitialized;
    final series = widget.series;
    final next = widget.next;
    // Last visible part of a series that plans more: NextUp says so.
    final moreComing = context.select<Catalog, bool>((cat) => cat.morePartsComing(ep));
    // Loading, buffering or no picture yet: an ember sweep along the
    // progress line, and (after a short delay) the loading ring.
    final pictured = _instant || _hasFrame;
    final buffering = ready && c.value.isBuffering;
    final waiting =
        !QaScreens.posterOnly && widget.active && !widget.locked && !_error && (!ready || buffering || !pictured);
    // Starting: 280 ms; ready but the first frame is late: 1.2 s; a stall
    // after the picture: 400 ms. A fast start shows nothing.
    final ringDelay = !ready || (buffering && !pictured)
        ? videoLoaderDelay
        : buffering
        ? videoStallDelay
        : videoFrameWaitDelay;
    final paused = _userPaused && !_ended && !widget.locked && !_error;
    final pinned = chromePinned(context);
    final clean = PlayerSession.cleanView.value;
    // Locked or failed: the close button must stay reachable.
    final forced = widget.locked || _error;
    final controls = !_ended && (pinned || forced || _chrome.showsControls);
    final band = !controls && !_ended && !widget.locked && !_error;
    // The ring: never over the paused play glyph (the seek bar shows the
    // loading state there).
    final ring = waiting && !paused && !_ended && !_scrubbing && !(controls && ready);
    // While the line scrubs, the band keeps only the line (no reveal, hint,
    // 2× or next pill over the thumb and its time).
    final quiet = band && !_scrubbing;
    // The playing line's strip starts above the system gesture area.
    final scrubBottom = videoScrubBottom(context);
    // Bars hide while the story plays; back on pause, cover and end. Set
    // once per change (PlayerSystemUi ignores repeats), never by buffering,
    // progress, the reveal or the chrome peek.
    PlayerSystemUi.set(this, widget.active && !_userPaused && !_ended && !forced && !pinned);
    _syncFrameWatch();

    // Unless cover would crop only a sliver (16:9 phones), the whole video
    // shows over a soft poster: the art runs to its edges.
    final whole = showWholeVideo(media.size);
    final zone = captionZone(videoFrameRect(media.size));
    Widget poster = KImage(
      ep.poster,
      seed: ep.id,
      placeholderColor: Colors.black,
      cacheWidth: _posterCacheWidth,
      fit: BoxFit.cover,
    );
    // The flight shows the list thumbnail (already decoded), not a black box.
    if (widget.heroTag != null) poster = Hero(tag: widget.heroTag!, flightShuttleBuilder: _thumbShuttle, child: poster);
    // Whole: the poster (and so the Hero's landing rect) is exactly the
    // video's contained 9:16 rect, so the flight and the first frame land
    // where the poster is.
    if (whole) {
      poster = Center(
        child: AspectRatio(aspectRatio: storyAspectRatio, child: poster),
      );
    }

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

    final partLine = s.dotJoin([series?.titleFor(lang) ?? '', s.partOf(ep.episodeNumber, widget.total)]);
    final layers = <Widget>[
      if (whole)
        Positioned.fill(
          key: const ValueKey('backdrop'),
          child: VideoBackdrop(source: ep.poster),
        ),
      // Keep the poster visible while video initializes.
      Positioned.fill(
        key: const ValueKey('veil'),
        child: VeilReveal(
          locked: widget.locked,
          lockSize: 56,
          shakeTick: _shake,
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
      // Paused: the frame dims a little (colour alpha, no layer).
      Positioned.fill(
        key: const ValueKey('dim'),
        child: VideoDim(on: paused),
      ),
      // Gesture surface: tap = pause / play at once, double tap = like,
      // hold = 2x. Screen readers: "Story video", plus Like / Next part /
      // Previous part actions.
      Positioned.fill(
        key: const ValueKey('surface'),
        child: VideoTapSurface(
          onTap: _onTap,
          onDoubleTap: _onDoubleTap,
          onLongPressStart: _onLongPressStart,
          onLongPressEnd: _onLongPressEnd,
          semanticLabel: s.storyVideo,
          semanticTapHint: (paused ? s.play : s.pause).toLowerCase(),
          semanticActions: {
            CustomSemanticsAction(label: s.like): _like,
            if (next != null) CustomSemanticsAction(label: s.nextPart): widget.onSwipeNext,
            if (widget.hasPrevious) CustomSemanticsAction(label: s.previousPart): widget.onSwipePrev,
          },
        ),
      ),
      // Loading / stalled: the ring in the middle of the frame (below the
      // caption zone's 22 %), after 280 ms (400 ms for a stall mid-story).
      Positioned.fill(
        key: const ValueKey('loading'),
        child: Center(
          child: VideoLoadingRing(loading: ring, delay: ringDelay),
        ),
      ),
      // The error card.
      if (_error)
        Positioned.fill(
          key: const ValueKey('error'),
          child: Align(
            alignment: const Alignment(0, -0.12),
            child: _ErrorCard(
              text: _denied ? s.episodeNotFound : s.videoError,
              denied: _denied,
              retryLabel: s.retry,
              onRetry: _manualRetry,
            ),
          ),
        ),
      // ---- Playing: the bottom band only (never the caption zone).
      // 2 dp progress line, hidden by Clean view; drag or tap it to scrub
      // (Reels / Shorts), the controls stay hidden.
      if (band && !clean)
        Positioned(
          key: const ValueKey('hairline'),
          left: pad.left,
          right: pad.right,
          bottom: scrubBottom,
          height: videoScrubStripHeight,
          child: VideoScrubLine(
            progress: _progress,
            enabled: ready && !_fast,
            loading: waiting,
            left: KSpace.gutter,
            right: KSpace.gutter,
            onSeek: _seek,
            onPreview: _preview,
            onScrubStart: _onScrubStart,
            onScrubEnd: _onScrubEnd,
          ),
        ),
      // "Series · Part 9 of 40" for 2.5 s at the start of each part.
      Positioned(
        key: const ValueKey('reveal'),
        left: KSpace.gutter + pad.left,
        right: KSpace.gutter + pad.right,
        bottom: scrubBottom + videoBandInset,
        child: ChromeFade(
          visible: quiet && _reveal && !clean && !_fast,
          fadeOut: KMotion.partRevealFade,
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: VideoBandLabel(text: partLine),
          ),
        ),
      ),
      // Once per install, above the reveal.
      Positioned(
        key: const ValueKey('hint'),
        left: KSpace.gutter + pad.left,
        right: KSpace.gutter + pad.right,
        bottom: scrubBottom + videoBandInset + 34,
        child: ChromeFade(
          visible: quiet && _hint && !pinned,
          child: Center(child: VideoBandLabel(text: s.videoFirstHint, boxed: true)),
        ),
      ),
      // Hold = 2x: centred just above the progress line.
      if (_fast)
        Positioned(
          key: const ValueKey('fast'),
          left: 0,
          right: 0,
          bottom: scrubBottom + videoBandInset,
          child: Center(
            child: VideoBandLabel(text: s.fastForward2x, icon: Icons.fast_forward_rounded, boxed: true),
          ),
        ),
      // Near the end: "Next: Part 10 ›", bottom right, no countdown.
      if (next != null)
        Positioned(
          key: const ValueKey('next-pill'),
          right: 12 + pad.right,
          // On the scrub strip's top edge: it never takes a scrub.
          bottom: scrubBottom + videoScrubStripHeight,
          child: ChromeFade(
            fadeIn: KMotion.storyBarIn,
            visible: quiet && _nearEnd && widget.current && !clean,
            child: VideoNextPill(label: s.nextPartShort(next.episodeNumber), onTap: widget.onSwipeNext),
          ),
        ),
      // ---- Paused (tap) / screen reader: everything, never in the caption
      // zone except the close button.
      Positioned.fill(
        key: const ValueKey('controls'),
        child: ChromeFade(
          visible: controls,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: videoPausedScrimHeight + bottom,
                child: const IgnorePointer(
                  child: DecoratedBox(decoration: BoxDecoration(gradient: videoPausedScrim)),
                ),
              ),
              if (!forced && ready) Center(child: VideoPlayGlyph(paused: paused)),
              Positioned(
                top: pad.top + 4,
                left: 4 + pad.left,
                child: VideoCloseButton(onTap: widget.onClose, semanticLabel: s.closePlayer),
              ),
              if (!forced)
                Positioned(
                  left: pad.left,
                  right: pad.right,
                  // Never above the caption zone, never over the close button.
                  top: math.max(zone.bottom + 8, pad.top + 4 + KSize.tapTarget + 8),
                  bottom: bottom + 8,
                  child: _FitBottom(
                    child: _PausedBlock(
                      episode: ep,
                      next: next,
                      partLine: partLine,
                      likePop: _likePop,
                      progress: _progress,
                      seekEnabled: ready,
                      loading: waiting,
                      onSeries: widget.onSeries,
                      onEpisodes: _openEpisodes,
                      onNext: widget.onSwipeNext,
                      onMore: _openOptions,
                      onSeek: _seek,
                      onPreview: _preview,
                      onScrubStart: _onBarScrubStart,
                      onScrubEnd: _onBarScrubEnd,
                      onTouch: _chrome.touch,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      // End of the part: dim the frozen last frame, the compact next card
      // rises (or "You're caught up" after the last part).
      if (_ended && widget.current)
        Positioned.fill(
          key: const ValueKey('end'),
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
                morePartsComing: next == null && moreComing,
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

/// Shows the whole video over the soft poster ([whole], see
/// [showWholeVideo]); otherwise fills the screen (16:9 phones, where cover
/// crops only a sliver). Wide (16:9) videos are letterboxed, never cropped.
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

/// Lays [child] out at the full width and its natural height at the
/// bottom of the box; scrolls (never scales down, never grows upward) when
/// it is taller than the room below the caption zone (small phones at
/// large text).
class _FitBottom extends StatelessWidget {
  const _FitBottom({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    // Only as tall as the block (taps above it reach the video); one that
    // does not fit (small phones at 200 % text) scrolls inside the box
    // instead of shrinking, so tap areas stay 48 dp and nothing reaches the
    // caption zone. Content that fits never takes a drag (swipes still page).
    builder: (context, box) => Align(
      alignment: Alignment.bottomCenter,
      child: SingleChildScrollView(
        reverse: true,
        physics: const ClampingScrollPhysics(),
        // Gaps in the block still reach the video (tap = play).
        hitTestBehavior: HitTestBehavior.deferToChild,
        child: SizedBox(width: box.maxWidth, child: child),
      ),
    ),
  );
}

/// The paused bottom block, top down: the compact action column (right);
/// "Series · Part 9 of 40" (tap = series page) with "Part 10 ›"; the
/// Episodes chip; the summary (1 line + More, up to 5 when expanded); the
/// seek bar.
class _PausedBlock extends StatelessWidget {
  const _PausedBlock({
    required this.episode,
    required this.next,
    required this.partLine,
    required this.likePop,
    required this.progress,
    required this.seekEnabled,
    required this.loading,
    required this.onSeries,
    required this.onEpisodes,
    required this.onNext,
    required this.onMore,
    required this.onSeek,
    required this.onPreview,
    required this.onScrubStart,
    required this.onScrubEnd,
    required this.onTouch,
  });

  final Episode episode;
  final Episode? next;
  final String partLine;
  final int likePop;
  final VideoProgressTracker progress;
  final bool seekEnabled;
  final bool loading;
  final VoidCallback onSeries;
  final VoidCallback onEpisodes;
  final VoidCallback onNext;
  final VoidCallback onMore;
  final Future<void> Function(double fraction) onSeek;
  final Future<void> Function(double fraction) onPreview;
  final VoidCallback onScrubStart;
  final VoidCallback onScrubEnd;

  /// Any touch on the controls (restarts the after-play timer).
  final VoidCallback onTouch;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final next = this.next;
    final summary = episode.summaryFor(s.lang);
    final titleStyle = KText.forText(
      KText.bodyStrong.copyWith(color: Colors.white, shadows: videoIconShadows),
      partLine,
    );
    const gutter = EdgeInsets.symmetric(horizontal: KSpace.gutter);
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => onTouch(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: Padding(
              padding: const EdgeInsetsDirectional.only(end: 4),
              child: _Actions(episode: episode, popTick: likePop, onMore: onMore),
            ),
          ),
          const SizedBox(height: KSpace.s2),
          Padding(
            padding: gutter,
            child: Row(
              children: [
                Expanded(
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: Pressable(
                      onTap: onSeries,
                      scale: .98,
                      semanticLabel: partLine,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: KSize.tapTarget),
                        child: Align(
                          alignment: AlignmentDirectional.centerStart,
                          widthFactor: 1,
                          heightFactor: 1,
                          child: Text(partLine, maxLines: 2, overflow: TextOverflow.ellipsis, style: titleStyle),
                        ),
                      ),
                    ),
                  ),
                ),
                if (next != null) ...[
                  const SizedBox(width: KSpace.s2),
                  _Chip(
                    label: s.partN(next.episodeNumber),
                    semanticLabel: s.dotJoin([s.nextPart, s.partN(next.episodeNumber)]),
                    trailing: Icons.chevron_right_rounded,
                    filled: true,
                    onTap: onNext,
                  ),
                ],
              ],
            ),
          ),
          Padding(
            padding: gutter,
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: _Chip(label: s.episodes, leading: Icons.playlist_play_rounded, onTap: onEpisodes),
            ),
          ),
          if (summary.isNotEmpty)
            Padding(
              padding: gutter.copyWith(top: KSpace.s1),
              child: _Summary(text: summary, more: s.more, less: s.less),
            ),
          const SizedBox(height: KSpace.s1),
          Padding(
            padding: gutter,
            child: VideoSeekBar(
              progress: progress,
              onSeek: onSeek,
              onPreview: onPreview,
              enabled: seekEnabled,
              loading: loading,
              onScrubStart: onScrubStart,
              onScrubEnd: onScrubEnd,
            ),
          ),
        ],
      ),
    );
  }
}

/// A 13 sp text chip in a 48 dp tap area: "Episodes" (outlined) or
/// "Part 10 ›" ([filled]).
class _Chip extends StatelessWidget {
  const _Chip({
    required this.label,
    required this.onTap,
    this.semanticLabel,
    this.leading,
    this.trailing,
    this.filled = false,
  });

  final String label;
  final String? semanticLabel;
  final IconData? leading;
  final IconData? trailing;
  final bool filled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final style = KText.forText(KText.caption.copyWith(color: Colors.white, fontWeight: FontWeight.w600), label);
    return Pressable(
      onTap: onTap,
      semanticLabel: semanticLabel ?? label,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: KSize.tapTarget),
        child: Center(
          widthFactor: 1,
          heightFactor: 1,
          child: Container(
            constraints: const BoxConstraints(minHeight: 32),
            padding: EdgeInsets.fromLTRB(leading == null ? 12 : 8, 4, trailing == null ? 12 : 6, 4),
            decoration: BoxDecoration(
              color: filled ? const Color(0x33FFFFFF) : const Color(0x33000000),
              borderRadius: BorderRadius.circular(KRadius.full),
              border: filled ? null : Border.all(color: const Color(0x66FFFFFF)),
            ),
            child: MediaQuery.withClampedTextScaling(
              maxScaleFactor: 1.3,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (leading != null) ...[Icon(leading, size: 18, color: Colors.white), const SizedBox(width: 4)],
                  Flexible(
                    child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: style),
                  ),
                  if (trailing != null) Icon(trailing, size: 18, color: Colors.white),
                ],
              ),
            ),
          ),
        ),
      ),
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

/// Like / Save / Share / "⋯": the compact column (26 dp white icons, no
/// discs or labels, only Like shows its count; Share is white).
class _Actions extends StatelessWidget {
  const _Actions({required this.episode, required this.popTick, required this.onMore});
  final Episode episode;
  final VoidCallback onMore;

  /// Bumped by a double-tap: the heart pops.
  final int popTick;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final liked = context.select<UserPrefs, bool>((p) => p.isLiked(episode.id));
    final saved = context.select<UserPrefs, bool>((p) => p.inMyList(episode.seriesId));
    final prefs = context.read<UserPrefs>();
    final likes = episode.likes + (liked ? 1 : 0);
    final count = s.compactCount(likes);
    return VideoActionColumn(
      children: [
        VideoActionButton(
          count: count,
          semanticLabel: liked ? s.liked : s.likeWithCount(s.compactCountSpoken(likes)),
          toggled: liked,
          onTap: () => prefs.toggleLike(episode.id),
          icon: RailPopIcon(
            on: liked,
            popTick: popTick,
            icon: liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
            color: liked ? _heartRed : Colors.white,
            shadows: videoIconShadows,
          ),
        ),
        VideoActionButton(
          semanticLabel: saved ? s.saved : s.save,
          toggled: saved,
          onTap: () async {
            final added = await prefs.toggleMyList(episode.seriesId);
            if (context.mounted) AppNav.toast(context, added ? s.addedToMyList : s.removedFromMyList);
          },
          icon: RailPopIcon(
            on: saved,
            icon: saved ? Icons.bookmark_rounded : Icons.bookmark_border_rounded,
            shadows: videoIconShadows,
          ),
        ),
        VideoActionButton(
          semanticLabel: s.share,
          onTap: () => AppNav.showShareSheet(context, episode.id),
          icon: const Icon(Icons.share_rounded, size: 26, color: Colors.white, shadows: videoIconShadows),
        ),
        VideoActionButton(
          semanticLabel: s.moreOptions,
          onTap: onMore,
          icon: const Icon(Icons.more_horiz_rounded, size: 26, color: Colors.white, shadows: videoIconShadows),
        ),
      ],
    );
  }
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

/// NextUp fades in over 300 ms (a FadeTransition: no layer once opaque);
/// at once with reduce motion.
class _FadeIn extends StatefulWidget {
  const _FadeIn({required this.child});
  final Widget child;

  @override
  State<_FadeIn> createState() => _FadeInState();
}

class _FadeInState extends State<_FadeIn> with SingleTickerProviderStateMixin {
  late final AnimationController _a = AnimationController(vsync: this, duration: const Duration(milliseconds: 300));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_a.isAnimating || _a.value > 0) return;
    if (context.reduceMotion) {
      _a.value = 1;
    } else {
      unawaited(_a.forward());
    }
  }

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

/// One-line description ending in a bold "More"; tap to expand in place (up
/// to 5 lines, ending in "Less") or collapse.
class _Summary extends StatefulWidget {
  const _Summary({required this.text, required this.more, required this.less});
  final String text;
  final String more;
  final String less;

  @override
  State<_Summary> createState() => _SummaryState();
}

class _SummaryState extends State<_Summary> {
  static const _collapsedLines = 1;
  static const _expandedLines = 5;
  bool _expanded = false;

  // Truncations for (text, suffix, lines, width, scale).
  final _cache = <String, String?>{};

  /// Longest prefix that fits in [maxLines] with "… [suffix]" (null = all
  /// fits).
  String? _truncate(
    String suffix,
    int maxLines,
    TextStyle style,
    TextStyle moreStyle,
    double width,
    TextScaler scaler,
  ) {
    final text = widget.text;
    final key = '$text|$suffix|$maxLines|$width|${scaler.scale(10)}';
    if (_cache.containsKey(key)) return _cache[key];
    final tp = TextPainter(
      text: TextSpan(
        text: '$text ',
        style: style,
        children: [if (maxLines > _collapsedLines) TextSpan(text: suffix, style: moreStyle)],
      ),
      maxLines: maxLines,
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
          children: [TextSpan(text: suffix, style: moreStyle)],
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
    if (_cache.length > 8) _cache.clear();
    _cache[key] = cut;
    return cut;
  }

  @override
  Widget build(BuildContext context) {
    final style = KText.forText(
      KText.body.copyWith(fontSize: 14, height: 20 / 14, color: const Color(0xCCFFFFFF), shadows: videoIconShadows),
      widget.text,
    );
    final moreStyle = style.copyWith(color: Colors.white, fontWeight: FontWeight.w600);
    return LayoutBuilder(
      builder: (context, box) {
        final scaler = MediaQuery.textScalerOf(context);
        final cut = _truncate(widget.more, _collapsedLines, style, moreStyle, box.maxWidth, scaler);
        if (cut == null) return Text(widget.text, style: style);
        final long = _expanded ? _truncate(widget.less, _expandedLines, style, moreStyle, box.maxWidth, scaler) : null;
        final span = _expanded
            ? TextSpan(
                text: long ?? '${widget.text} ',
                style: style,
                children: [TextSpan(text: widget.less, style: moreStyle)],
              )
            : TextSpan(
                text: cut,
                style: style,
                children: [TextSpan(text: widget.more, style: moreStyle)],
              );
        // Screen readers: a button with an expanded state ("More" / "Less").
        return Semantics(
          button: true,
          expanded: _expanded,
          onTapHint: (_expanded ? widget.less : widget.more).toLowerCase(),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => setState(() => _expanded = !_expanded),
            child: AnimatedSize(
              duration: context.reduceMotion ? Duration.zero : KMotion.base,
              curve: KMotion.easeOut,
              alignment: Alignment.bottomLeft,
              child: Text.rich(span),
            ),
          ),
        );
      },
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
  // Account for two title lines, the metadata and vertical padding. A
  // fixed 104 dp forced every episode title onto one line at large type.
  double get _rowExtent {
    final scaler = MediaQuery.textScalerOf(context);
    return math.max(104, 20 + scaler.scale(15) * 3 + scaler.scale(13) * 1.5);
  }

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
