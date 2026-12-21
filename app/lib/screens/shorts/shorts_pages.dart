part of 'shorts_screen.dart';

// ---------------------------------------------------------------- geometry

/// The story bar: 48 dp tall, 16 dp from each side, 8 dp above the tab bar.
const _storyBarHeight = 48.0;
const _storyBarInset = 8.0;

/// Widest the story bar gets (tablets, landscape).
const _storyBarMaxWidth = 520.0;

/// The story bar keeps at least this much room for the series name; a
/// longer Continue label falls back to "Continue ▶".
const _storyBarMinName = 96.0;

/// The playing scrub strip ([VideoScrubLine], 32 dp) sits right on top of
/// the story bar (no story bar: 8 dp above the tab bar, where the bar would
/// start), never touching the tab bar, so a scrub never lands on a tab.
const _storyScrubBottom = _storyBarInset + _storyBarHeight;

/// The bottom band above the scrub line (first-time hint, 2× pill).
const _storyBandInset = _storyScrubBottom + videoBandInset;

/// Clean view: from this share of the reel the Continue pill comes back on
/// its own (it is the whole point of the tab).
const _continueReturnsAt = 0.85;

// ---------------------------------------------------------------- clip page

/// One Stories reel = a story's Part 1, "immersive by default" like the
/// episode player (`player_chrome.dart`).
///
/// Playing: only the video, the 2 dp progress line just above the story
/// bar (drag or tap it to scrub, like Reels; the controls stay hidden) and
/// the slim story bar (series name + "Continue · Part 2 ▶"), which
/// appears with the first frame (a 200 ms fade, a cut with reduce motion).
/// A tap pauses at once and shows everything: 20 % dim, 64 dp play glyph,
/// the compact Like / Save / Share / "⋯" column, title and caption (one
/// line each, "More"), and a seek bar above the story bar. A second tap
/// within 250 ms / 40 dp undoes the pause and likes; a hold plays 2×.
/// Clean view ("⋯") hides the story bar and the line; from 85 % of the reel
/// the Continue pill alone comes back. Screen readers keep every control.
/// Nothing sits in [captionZone] (top 22 % of the frame).
///
/// Playing it counts as watching Part 1 (progress, completion, view), as in
/// the episode player; at the end it loops.
class _ClipPage extends StatefulWidget {
  const _ClipPage({
    super.key,
    required this.episode,
    required this.active,
    this.warm = false,
    this.onHealthy,
    this.onFirstFrame,
    this.sharpPoster = true,
  });

  final Episode episode;

  /// Current page and the screen is visible: play.
  final bool active;

  /// The pool is loading this reel ahead: show its first frame when ready.
  /// Pages that are neither active nor warm never create a player.
  final bool warm;

  /// Called once per visit when the reel is ready with ~6 s downloaded
  /// ahead ([VideoPool.readyForNext]): the screen then loads the next reel.
  final VoidCallback? onHealthy;

  /// Called once per visit when the reel shows its first frame on screen:
  /// the screen then decodes the next reel's sharp poster (never competing
  /// with this reel's first segment).
  final VoidCallback? onFirstFrame;

  /// Decode the sharp poster (w720). A neighbour page waits until the reel
  /// on screen shows its first frame and draws the small w240 poster until
  /// then; once sharp, a page stays sharp for its reel.
  final bool sharpPoster;

  @override
  State<_ClipPage> createState() => _ClipPageState();
}

class _ClipPageState extends State<_ClipPage> with TickerProviderStateMixin {
  late final VideoPool _pool = context.read<VideoPool>();
  late final UserPrefs _prefs;
  VideoPlayerController? _controller;
  bool _failed = false;
  bool _userPaused = false;
  int _token = 0;

  /// The [_token] of the load on its way, if any.
  int? _loadingToken;
  bool get _loading => _loadingToken != null && _loadingToken == _token;
  bool _healthy = false;

  /// Automatic retries after a load or player error since the reel last
  /// played well: 1 s, then 3 s (as in the episode player); then the error.
  int _retries = 0;
  Timer? _retryTimer;

  /// Loads in a row that ended with the slot released ([VideoReleased]).
  int _releasedRetries = 0;

  /// Why the reel could not play (`playbackErrorCode`), shown small under
  /// "Couldn't play. Tap to retry." and logged.
  String? _errorCode;

  /// The frame watch found the player ready but not playing (play never
  /// reached it, or the system paused it: audio focus) and asked again.
  bool _nudged = false;

  /// [_ClipPage.onFirstFrame] was called during this visit.
  bool _firstFrameSent = false;

  /// This reel's poster was drawn sharp (w720) on this page: it stays so.
  bool _sharp = false;

  /// The video was ready when the page appeared: no fade from the poster.
  bool _instant = false;

  /// The reel shows a picture (ready, and playing past 0:00 or preloaded).
  bool _framed = false;

  /// Last seen buffering state (the loading ring follows it).
  bool _buffering = false;

  /// No first frame [videoFirstFrameTimeout] after the reel should have
  /// started: one retry with a fresh token and the plain key file.
  Timer? _frameWatch;
  bool _stallRetried = false;
  final _played = VideoProgressWatch();

  /// Double-tap love: pops the heart even when already liked.
  int _likePop = 0;

  /// Playing = clean screen; a tap pauses and shows everything.
  late final ChromeController _chrome = ChromeController()..addListener(_onChrome);

  /// Position for the scrub line and the paused seek bar. Follows the video
  /// while either shows (not in Clean view while playing, not while hidden).
  late final VideoProgressTracker _progress = VideoProgressTracker(
    vsync: this,
    fallbackDuration: widget.episode.duration,
  );

  /// Paused state before the last tap, so a double tap can undo it.
  bool _pausedBeforeTap = false;

  /// Held: playing at 2×.
  bool _fast = false;

  /// A sheet opened from the controls covers the feed (the page goes
  /// inactive meanwhile but keeps its paused state).
  bool _sheetOpen = false;

  /// A screen reader is on: the controls never hide.
  bool _pinned = false;

  /// The reel has shown its first frame on this page: the story bar is in.
  bool _shown = false;

  /// Past 85 % of the reel (Clean view: the Continue pill comes back).
  bool _pastContinue = false;

  /// Clean view for this reel only (from "⋯"): the story bar hides while it
  /// plays. The next reel starts with its bar again (Continue is the point
  /// of the tab); the player's session-wide Clean view does not apply here.
  bool _cleanReel = false;

  /// First-time "Tap to pause · like, save, share" (once per install).
  bool _hint = false;
  Timer? _hintTimer;

  /// Position of the last frame played here (saved when the page leaves).
  Duration _lastPos = Duration.zero;

  /// Past the 1-second mark since the last start (an end seen while a
  /// resume seek is still landing is not the end).
  bool _armed = false;

  /// Restarting from the end (seek to 0, then play).
  bool _looping = false;

  /// Marked completed during this page's life (the loop that follows does
  /// not save progress again).
  bool _completed = false;

  /// A scrub is under way (the line or the paused seek bar): the loop, the
  /// end and saving wait for it.
  bool _scrubbing = false;

  /// The reel was playing when the scrub started: it plays again after.
  bool _resumeAfterScrub = false;

  /// Playback actually watched since the reel started on this page (a scrub
  /// never counts as watching).
  final _watch = VideoWatchClock();

  /// ≥5 s watched: counted as a view (Analytics + bump_view) and from then
  /// on the position is saved, so a reel only swiped past never lands in
  /// Continue Watching.
  bool _viewed = false;

  Episode get ep => widget.episode;

  /// Pool key: the episode id, shared with the episode player.
  String get _key => ep.id;

  @override
  void initState() {
    super.initState();
    _prefs = context.read<UserPrefs>();
    // Preloaded: take it now (no async gap, no poster flash).
    final pre = _pool.peek(_key);
    if (pre != null && pre.value.isInitialized && !pre.value.hasError) {
      _attach(pre);
      _instant = true;
      _framed = true;
    }
    if (widget.active) {
      _apply();
    } else if (widget.warm) {
      unawaited(_attachWhenReady());
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final pinned = chromePinned(context);
    if (pinned != _pinned) {
      _pinned = pinned;
      _syncProgress();
    }
  }

  @override
  void didUpdateWidget(covariant _ClipPage old) {
    super.didUpdateWidget(old);
    if (old.episode.id != widget.episode.id) {
      // Never leave the old reel playing unseen.
      final c = _controller;
      if (c != null && identical(_pool.peek(old.episode.id), c) && c.value.isPlaying) {
        unawaited(c.pause());
      }
      if (old.active) _saveOnLeave(old.episode.id);
      _token++; // a load for the old reel is ignored
      _detach();
      _resetWatch();
      _failed = false;
      _errorCode = null;
      _retries = 0;
      _releasedRetries = 0;
      _retryTimer?.cancel();
      _retryTimer = null;
      _stallRetried = false;
      _userPaused = false;
      _instant = false;
      _healthy = false;
      _firstFrameSent = false;
      _sharp = false;
      _fast = false;
      _shown = false;
      _pastContinue = false;
      _cleanReel = false;
      _scrubbing = false;
      _resumeAfterScrub = false;
      _progress.fallbackDuration = widget.episode.duration;
      _chrome.hide();
      if (widget.active) unawaited(_load());
      return;
    }
    if (widget.warm && !old.warm && _controller == null) unawaited(_attachWhenReady());
    if (old.active != widget.active) {
      if (!widget.active) {
        // Covered by a sheet opened from the controls: keep the pause (the
        // sheet closes back onto it). Otherwise leave clean and playing.
        if (!_sheetOpen) {
          _userPaused = false;
          _chrome.hide();
        }
        _saveOnLeave(ep.id);
        // A retry waiting to run belongs to the visit that just ended.
        _retryTimer?.cancel();
        _retryTimer = null;
      }
      if (widget.active) {
        _healthy = false;
        _firstFrameSent = false;
        _armed = false;
        _stallRetried = false;
        _releasedRetries = 0;
        if (_failed) {
          // Back on a reel that failed (the network may be back): a new
          // attempt with a fresh player, not the old error.
          _failed = false;
          _errorCode = null;
          _retries = 0;
          final c = _controller;
          _detach();
          if (c != null && identical(_pool.peek(_key), c)) _pool.release(_key);
          unawaited(_load(fresh: true));
          return;
        }
      }
      _apply();
    }
  }

  @override
  void dispose() {
    if (widget.active) _saveOnLeave(ep.id);
    _guard?.cancel();
    _frameWatch?.cancel();
    _retryTimer?.cancel();
    _hintTimer?.cancel();
    _controller?.removeListener(_onValue);
    _controller = null;
    PlaybackWakelock.set(this, false);
    _progress.dispose();
    _chrome.dispose();
    super.dispose();
  }

  void _onChrome() {
    if (!mounted) return;
    _syncProgress();
    setState(() {});
  }

  /// The progress follows the video while the controls show, and while the
  /// reel plays on screen with its scrub line (not in Clean view).
  void _syncProgress() {
    final c = _valid ? _controller : null;
    final follow = _pinned || _chrome.showsControls || (widget.active && !_cleanReel);
    _progress.bind(follow ? c : null);
  }

  void _attach(VideoPlayerController c) {
    if (identical(c, _controller)) return;
    _controller?.removeListener(_onValue);
    _controller = c..addListener(_onValue);
    final v = c.value;
    _framed = v.isInitialized && v.position > Duration.zero;
    _buffering = v.isBuffering;
    _played.reset();
    // A new player gets its own [videoFirstFrameTimeout] from now (the
    // next build arms it), not what is left of the time its loading took.
    _frameWatch?.cancel();
    _frameWatch = null;
    _nudged = false;
    _syncProgress();
  }

  void _detach() {
    _controller?.removeListener(_onValue);
    _controller = null;
    _framed = false;
    _buffering = false;
    _progress.bind(null);
  }

  /// Watches for the first frame while the reel should be playing.
  void _syncFrameWatch() {
    final want = !QaScreens.posterOnly && widget.active && !_failed && !_userPaused && !_scrubbing && !_played.moved;
    if (!want) {
      _frameWatch?.cancel();
      _frameWatch = null;
    } else {
      _frameWatch ??= Timer(videoFirstFrameTimeout, _onNoFirstFrame);
    }
  }

  /// Not playing forward [videoFirstFrameTimeout] after the player was
  /// ready (or the reel became active): a load still on its way, a retry
  /// waiting to run or a download still growing gets another period. A
  /// ready player the platform is not playing (play never reached it, or
  /// the system paused it for a call or another app's audio) is asked to
  /// play once more, then shown paused: it is not broken. Only a player
  /// that "plays" but neither moves nor downloads is dropped and tried once
  /// more with a fresh token and the key file; then the error (`E-STALL`).
  void _onNoFirstFrame() {
    _frameWatch = null;
    if (!mounted || _played.moved || !widget.active || _failed || _userPaused || _scrubbing) return;
    final c = _controller;
    if (_retryTimer != null || (c == null && _loading) || (c != null && _played.keepWaiting(c.value))) {
      _frameWatch = Timer(videoFirstFrameTimeout, _onNoFirstFrame);
      return;
    }
    if (c != null && _valid && !c.value.isPlaying && !c.value.isBuffering) {
      if (!_nudged) {
        _nudged = true;
        debugPrint('Kahani: Stories ${ep.id}: ready but not playing, play again');
        unawaited(c.play());
        _frameWatch = Timer(videoFirstFrameTimeout, _onNoFirstFrame);
        return;
      }
      debugPrint('Kahani: Stories ${ep.id}: still not playing, shown paused');
      setState(() => _userPaused = true);
      _chrome.pause();
      _apply();
      return;
    }
    if (c != null && c.value.isPlaying) unawaited(c.pause());
    _dropPlayer();
    if (!_stallRetried) {
      _stallRetried = true;
      unawaited(_load(fresh: true, stalled: true));
      return;
    }
    _fail('E-STALL', retry: false);
  }

  /// The network was slow or gone ([code]): the retry keeps the token and
  /// the inline key (a new token costs another round trip on that same
  /// network; nothing was wrong with either).
  static bool _networkOnly(String code) =>
      code.contains('IO_NETWORK') || code == 'E-INIT-TIMEOUT' || code == 'E-TOKEN: net' || code == 'E-TOKEN: timeout';

  /// A load or playback failure ([code], see `playbackErrorCode`): retries
  /// on its own after 1 s, then 3 s (where the viewer was; [fresh]: with a
  /// new token and the key file, see [VideoPool.episode]), unless [retry] is
  /// false (refused by the server, a start-up timeout, stalled twice); then "Couldn't play. Tap
  /// to retry." with [code] under it, logged.
  void _fail(String code, {bool retry = true, bool fresh = true}) {
    if (!mounted) return;
    PlaybackWakelock.set(this, false);
    _retryTimer?.cancel();
    _retryTimer = null;
    if (retry && widget.active && _retries < 2) {
      final wait = Duration(seconds: _retries == 0 ? 1 : 3);
      _retries++;
      debugPrint('Kahani: Stories ${ep.id}: $code, retry $_retries in ${wait.inSeconds} s');
      _retryTimer = Timer(wait, () {
        _retryTimer = null;
        if (mounted && widget.active && !_failed) unawaited(_load(fresh: fresh));
      });
      setState(() {});
      return;
    }
    _token++; // a load still on its way is ignored
    setState(() {
      _failed = true;
      _errorCode = code;
    });
    // Not on screen (left while loading): it retries when it comes back.
    if (widget.active) PlaybackDiagnostics.report(code, screen: 'stories', id: ep.id);
  }

  /// While this reel plays, re-check once a second that its controller is
  /// still the pool's live one. The episode player shares the same pool slot
  /// ("Continue story" keeps Part 1 as its previous page) and releases it when
  /// it closes, which sends this page no update: reload instead of freezing.
  Timer? _guard;

  void _armGuard(bool on) {
    if (!on) {
      _guard?.cancel();
      _guard = null;
      return;
    }
    _guard ??= Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && widget.active && _controller != null && !_valid) {
        setState(_detach);
        unawaited(_load());
      }
    });
  }

  /// Another reel in this page: its own watch state.
  void _resetWatch() {
    _lastPos = Duration.zero;
    _armed = false;
    _looping = false;
    _completed = false;
    _viewed = false;
    _watch.reset();
  }

  /// Leaving a reel watched ≥5 s: keep where the viewer was (Continue
  /// Watching resumes there). Outside the build phase: UserPrefs notifies.
  void _saveOnLeave(String id) {
    final pos = _lastPos;
    if (!_viewed || _completed || pos <= Duration.zero) return;
    final prefs = _prefs;
    scheduleMicrotask(() => prefs.saveProgress(id, pos));
  }

  /// The controller is still the pool's live one (it may have been evicted
  /// while another screen played).
  bool get _valid {
    final c = _controller;
    if (c == null || !mounted) return false;
    return identical(_pool.peek(_key), c) && c.value.isInitialized;
  }

  /// Warm neighbour: show the first frame once the preload is ready.
  Future<void> _attachWhenReady() async {
    final token = _token;
    final c = await _pool.whenReady(_key);
    if (!mounted || c == null || token != _token || _controller != null) return;
    setState(() => _attach(c));
    _apply();
  }

  /// Detaches the player and gives its pool slot back, so a `fresh` load
  /// makes a new one (the pool keeps a slot that looks healthy).
  void _dropPlayer() {
    final c = _controller;
    setState(_detach);
    if (c != null && identical(_pool.peek(_key), c)) _pool.release(_key);
  }

  /// [fresh]: a retry after an error or a stalled start (a new token, the
  /// plain key file; see [VideoPool.episode]). [stalled]: the retry after
  /// [_onNoFirstFrame].
  Future<void> _load({bool fresh = false, bool stalled = false}) async {
    if (QaScreens.posterOnly) return;
    final token = ++_token;
    _loadingToken = token;
    try {
      // Same path as the episode player: offline copy or `video-token`
      // kind 'episode', from the saved position.
      final c = await _pool.episode(ep, startAt: _prefs.positionOf(ep.id), fresh: fresh, stalled: stalled);
      if (!mounted || token != _token) return;
      _releasedRetries = 0;
      setState(() {
        _attach(c);
        _failed = false;
        _errorCode = null;
      });
      _apply();
    } on VideoReleased {
      // Released while loading (fast swipes / tab switch): ask again if
      // this clip is still the one on screen (a few times, never a loop).
      if (mounted && token == _token && widget.active) {
        _controller = null;
        if (_releasedRetries++ < 3) {
          unawaited(_load());
        } else {
          _fail('E-RELEASED', retry: false);
        }
      }
    } catch (e) {
      // Token or a player error before it was ready: the same automatic
      // retries as a later player error. Not a refusal, and not a start-up
      // timeout: the pool already waited (and extended a slow but moving
      // start); waiting that long again would hide Retry for minutes.
      if (mounted && token == _token) {
        final code = playbackErrorCode(e);
        _fail(code, retry: e is! VideoAccessDenied && e is! VideoInitTimeout, fresh: !_networkOnly(code));
      }
    } finally {
      if (_loadingToken == token) _loadingToken = null;
    }
  }

  /// Errors after the start (network drop, expired token, codec lost):
  /// drop the player and retry on its own (1 s, 3 s); then show Retry.
  void _onValue() {
    final c = _controller;
    if (c == null || !mounted) return;
    final v = c.value;
    // Hidden (e.g. the episode player on top plays this same pooled
    // controller): that screen owns its errors and progress.
    if (!widget.active) {
      if (v.hasError) setState(_detach);
      return;
    }
    if (v.hasError) {
      _detach();
      if (identical(_pool.peek(_key), c)) _pool.release(_key);
      // Retries on its own (1 s, 3 s); then the error. The story bar stays
      // (the story is still one tap away).
      final code = playerErrorCode(v.errorDescription);
      _fail(code, fresh: !_networkOnly(code));
      return;
    }
    _track(c, v);
    if (_played.update(v)) {
      // This player plays forward ([_played] restarts with each attach): a
      // later error gets its 1 s / 3 s retries again.
      _retries = 0;
      _syncFrameWatch();
    }
    final framed = _framed || (v.isInitialized && v.position > Duration.zero);
    if (framed != _framed || v.isBuffering != _buffering) {
      setState(() {
        _framed = framed;
        _buffering = v.isBuffering;
      });
    }
    if (!_firstFrameSent && v.isInitialized && (_instant || v.position > Duration.zero)) {
      _firstFrameSent = true;
      widget.onFirstFrame?.call();
    }
    // 85 %: in Clean view the Continue pill comes back (once per visit).
    if (!_pastContinue && v.duration > Duration.zero && v.position >= v.duration * _continueReturnsAt) {
      setState(() => _pastContinue = true);
    }
    if (v.isPlaying) _maybeHint();
    // Healthy = ready with 6 s (or the rest) downloaded ahead
    // (VideoPool.readyForNext, same rule as the episode player and on
    // low-RAM phones): the next reel starts loading without starving this
    // one on weak 4G.
    if (!_healthy && VideoPool.readyForNext(v)) {
      _healthy = true;
      _retries = 0;
      widget.onHealthy?.call();
    }
  }

  /// The first time a reel plays clean on this install: "Tap to pause ·
  /// like, save, share" above the story bar for 3 s (or until a tap).
  void _maybeHint() {
    if (_hint || _pinned || QaScreens.posterOnly || _prefs.videoHintSeen) return;
    unawaited(_prefs.markVideoHintSeen());
    setState(() => _hint = true);
    _hintTimer?.cancel();
    _hintTimer = Timer(A11yTimeouts.scaled(KMotion.firstHint), () {
      if (mounted) setState(() => _hint = false);
    });
  }

  /// Counts the reel as watching Part 1, like the episode player: the view
  /// at 5 s, the position from then on, completion at the end; then the
  /// reel loops (an episode player does not loop on its own).
  void _track(VideoPlayerController c, VideoPlayerValue v) {
    if (!v.isInitialized || _looping) return;
    _watch.update(v);
    // Preview positions while dragging: no save, no end, no loop.
    if (_scrubbing) return;
    if (v.position > Duration.zero) _lastPos = v.position;
    if (v.isPlaying && !_viewed && _watch.watched >= const Duration(seconds: 5)) {
      _viewed = true;
      Analytics.I.episodeStart(ep);
      Provider.of<UserSyncService?>(context, listen: false)?.reportView(ep.id);
    }
    if (v.isPlaying && _viewed && !_completed) _prefs.saveProgress(ep.id, v.position);
    if (!_armed) {
      if (v.duration > Duration.zero && v.position < v.duration - const Duration(seconds: 1)) _armed = true;
      return;
    }
    final atEnd =
        v.isCompleted ||
        (v.duration > Duration.zero && !v.isPlaying && v.position >= v.duration - const Duration(milliseconds: 250));
    if (!atEnd || _userPaused) return;
    _armed = false;
    _lastPos = Duration.zero;
    if (!_completed) {
      _completed = true;
      unawaited(_prefs.markCompleted(ep.id));
      Analytics.I.episodeComplete(ep);
    }
    _looping = true;
    // After "completed" the plugin pauses and seeks to the end itself;
    // queue behind that, then restart (unless paused or left meanwhile).
    unawaited(
      c
          .pause()
          .then((_) => c.seekTo(Duration.zero))
          .then((_) async {
            if (mounted && widget.active && !_userPaused && identical(_controller, c) && _valid) await c.play();
          })
          .catchError((Object _) {})
          .whenComplete(() => _looping = false),
    );
  }

  void _apply() {
    final c = _controller;
    if (!_valid || c == null) {
      PlaybackWakelock.set(this, false);
      if (widget.active && !_failed && _retryTimer == null) {
        _detach();
        unawaited(_load());
      }
      return;
    }
    final play = widget.active && !_userPaused;
    PlaybackWakelock.set(this, play);
    _armGuard(widget.active);
    _syncProgress();
    if (play) {
      // Left at its end (an earlier visit, or the episode player): start over.
      final v = c.value;
      if (!_looping && v.duration > Duration.zero && v.position >= v.duration - const Duration(milliseconds: 250)) {
        _armed = false;
        unawaited(c.seekTo(Duration.zero));
      }
      // The speed chosen in "⋯" (session-wide, shared with the player).
      if (!_fast && v.playbackSpeed != PlayerSession.speed) unawaited(c.setPlaybackSpeed(PlayerSession.speed));
      if (!v.isPlaying) unawaited(c.play());
    } else {
      if (_fast) {
        _fast = false;
        unawaited(c.setPlaybackSpeed(PlayerSession.speed));
      }
      if (c.value.isPlaying) unawaited(c.pause());
    }
  }

  void _retry() {
    _retries = 0;
    _releasedRetries = 0;
    _stallRetried = false;
    _retryTimer?.cancel();
    _retryTimer = null;
    _dropPlayer();
    setState(() {
      _failed = false;
      _errorCode = null;
    });
    unawaited(_load(fresh: true));
  }

  // ---------------------------------------------------------------- gestures

  /// Tap: pause and show everything, or play and clear the screen. Acts at
  /// once (a second tap may still turn it into a like, see [_onDoubleTap]).
  void _onTap() {
    _pausedBeforeTap = _userPaused;
    if (_hint) setState(() => _hint = false);
    if (_failed) {
      // "Couldn't play. Tap to retry."
      _retry();
      return;
    }
    // Still loading: a tap never pauses a reel before it starts; the
    // controls show for a moment instead.
    if (!_valid) {
      _chrome.peek(const Duration(seconds: 3));
      return;
    }
    setState(() => _userPaused = !_userPaused);
    if (_userPaused) {
      _chrome.pause();
    } else {
      _chrome.play();
    }
    _apply();
  }

  /// Second tap within 250 ms / 40 dp: undo the first tap, clear the
  /// screen and like (a burst of hearts at the finger).
  void _onDoubleTap(Offset at) {
    if (_userPaused != _pausedBeforeTap) {
      setState(() => _userPaused = _pausedBeforeTap);
      _apply();
    }
    if (_userPaused) {
      _chrome.pause();
    } else {
      _chrome.hide();
    }
    _like(at);
  }

  /// Double-tap love (or the screen-reader Like action): like, the heart
  /// pops.
  void _like([Offset? at]) {
    KHaptics.light();
    unawaited(_prefs.like(ep.id));
    if (at != null) KBurst.show(context, globalPosition: at, kind: BurstKind.hearts);
    setState(() => _likePop++);
  }

  /// Hold = 2× while held (the pill sits above the story bar).
  void _onLongPressStart() {
    final c = _controller;
    if (!_valid || c == null || !c.value.isPlaying) return;
    unawaited(c.setPlaybackSpeed(2));
    _chrome.hide();
    setState(() {
      _fast = true;
      _hint = false;
    });
  }

  void _onLongPressEnd() {
    if (!_fast) return;
    final c = _controller;
    if (c != null && _valid) unawaited(c.setPlaybackSpeed(PlayerSession.speed));
    setState(() => _fast = false);
  }

  // ---------------------------------------------------------------- scrub

  /// A scrub starts (the line or the paused seek bar): a playing reel
  /// pauses for the drag without showing the controls, and plays again
  /// after it ([_onScrubEnd]).
  void _onScrubStart() {
    final c = _valid ? _controller : null;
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
    if (resume) _apply();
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
    final c = _controller;
    if (!_valid || c == null) return;
    final target = videoScrubTarget(c.value.duration, fraction);
    if (videoCanPreview(c.value, target)) await c.seekTo(target);
  }

  /// The precise seek on release (never the last 0.5 s, so the reel loops
  /// only by playing into its end).
  Future<void> _seek(double fraction) async {
    final c = _controller;
    if (!_valid || c == null) return;
    final target = videoScrubTarget(c.value.duration, fraction);
    await c.seekTo(target);
    if (target > Duration.zero) _lastPos = target;
  }

  // ---------------------------------------------------------------- actions

  /// The episode's like, the series' My List, the episode's share sheet
  /// (the same actions as the episode player).
  Future<void> _toggleSave(S s) async {
    final added = await _prefs.toggleMyList(ep.seriesId);
    if (!mounted) return;
    AppNav.toast(context, added ? s.addedToMyList : s.removedFromMyList);
  }

  /// Opens a sheet over the paused controls; the page keeps its pause while
  /// the sheet covers the feed.
  Future<void> _overSheet(Future<void> Function() open) async {
    _sheetOpen = true;
    _chrome.sheetOpened();
    try {
      await open();
    } finally {
      _sheetOpen = false;
    }
  }

  Future<void> _share() async {
    await _overSheet(() => AppNav.showShareSheet(context, ep.id));
    if (mounted) _chrome.sheetClosed();
  }

  /// "⋯": playback speed, Clean view, Report a problem.
  Future<void> _openOptions() async {
    final s = S.of(context);
    final wasClean = _cleanReel;
    final canReport = AppConfig.supportMailto() != null;
    await _overSheet(
      () => showVideoOptionsSheet(
        context,
        speed: PlayerSession.speed,
        onSpeed: (x) {
          PlayerSession.speed = x;
          final c = _controller;
          if (c != null && _valid && !_fast) unawaited(c.setPlaybackSpeed(x));
        },
        cleanView: wasClean,
        onCleanView: (on) {
          if (mounted) setState(() => _cleanReel = on);
          if (mounted) _syncProgress();
          if (on) unawaited(Navigator.of(context, rootNavigator: true).maybePop());
        },
        onReport: canReport ? _report : null,
      ),
    );
    if (!mounted) return;
    if (_cleanReel && !wasClean) {
      // Clean view on: back to the story, nothing but the video.
      if (_userPaused) {
        setState(() => _userPaused = false);
        _apply();
      }
      _chrome.hide();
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
    final catalog = context.watch<Catalog>();
    final series = catalog.seriesById(ep.seriesId);
    final next = AppNav.storyContinuation(catalog, context.watch<AccessController>(), ep.id);
    final c = _valid ? _controller : null;
    final clean = _cleanReel;
    // The story bar comes with the first frame (or the error / QA poster),
    // and stays for the rest of this reel's visit.
    final shown = _shown = _shown || c != null || _failed || QaScreens.posterOnly;
    // A ready (warm) video means the next segment is already here: sharp.
    final sharp = _sharp = _sharp || widget.sharpPoster || widget.active || c != null;
    final paused = _userPaused && c != null;
    final controls = !_failed && (_pinned || _chrome.showsControls);
    // Loading, buffering or no picture yet: the ring (after 280 ms; 400 ms
    // for a stall mid-reel) and the sweep along the progress line.
    final pictured = _instant || _framed;
    final buffering = c != null && c.value.isBuffering;
    final waiting = !QaScreens.posterOnly && widget.active && !_failed && (c == null || buffering || !pictured);
    final ring = waiting && !_userPaused && !_scrubbing && !(controls && c != null);
    // Starting: 280 ms; ready but the first frame is late: 1.2 s; a stall
    // after the picture: 400 ms. A fast start shows nothing.
    final ringDelay = c == null || (buffering && !pictured)
        ? videoLoaderDelay
        : buffering
        ? videoStallDelay
        : videoFrameWaitDelay;
    _syncFrameWatch();
    // Clean view hides the bar while playing; pausing shows everything.
    final showBar = series != null && shown && (!clean || controls || _failed);
    final showPill = series != null && shown && (showBar || _pastContinue);
    final title = ep.titleFor(s.lang);
    final caption = ep.summaryFor(s.lang);

    return LayoutBuilder(
      builder: (context, box) {
        final size = box.biggest;
        // Unless cover would crop only a sliver (2 %), the whole clip shows
        // over a soft poster. Poster and video share the fit, so nothing
        // moves when the first frame replaces the poster.
        final whole = showWholeVideo(size);
        // The one rect poster and video both fill: the centred 9:16 frame
        // (whole), else the page (cover).
        final frame = videoFrameRect(size);
        final zone = captionZone(frame);
        final aboveBar = series == null ? KSpace.s2 : _storyBarInset + _storyBarHeight + KSpace.s1;
        // Keyed layers: a layer shown conditionally (backdrop, error, glyph,
        // 2×, line) must not rebuild the ones after it (their fades and
        // expanded text keep their state).
        return Stack(
          fit: StackFit.expand,
          children: [
            if (whole) VideoBackdrop(key: const ValueKey('backdrop'), source: ep.poster),
            // Poster until the first frame, then the looping video (never a
            // black frame).
            Positioned.fromRect(
              key: const ValueKey('poster'),
              rect: frame,
              child: KImage(
                ep.poster,
                seed: ep.seriesId,
                placeholderColor: Colors.black,
                cacheWidth: sharp ? storyPosterCacheWidth : KImage.previewWidth,
                fit: BoxFit.cover,
              ),
            ),
            // FLAG_SECURE / capture blur / watermark while this reel is on screen.
            SecureVideoGuard(
              key: const ValueKey('video'),
              active: widget.active,
              watermark: c != null && _pool.watermarkOf(_key),
              userId: context.select<AuthService?, String?>((a) => a?.userId),
              child: c == null
                  ? const SizedBox.expand()
                  // Poster → first frame without a hard cut (instant when
                  // the clip was ready before the page appeared).
                  // Exactly the poster's rect (never the reported video
                  // size: it can be a first, smaller quality or unknown).
                  : Stack(
                      children: [
                        Positioned.fromRect(
                          rect: frame,
                          child: _ClipFade(
                            key: ObjectKey(c),
                            instant: _instant,
                            child: RepaintBoundary(child: _FrameVideo(controller: c)),
                          ),
                        ),
                      ],
                    ),
            ),
            // Paused: the frame dims a little (colour alpha, no layer).
            VideoDim(key: const ValueKey('dim'), on: paused),
            // Tap = pause / play at once, double tap = like (hearts at the
            // finger), hold = 2×. Screen readers: "Story video" + Like.
            VideoTapSurface(
              key: const ValueKey('surface'),
              onTap: _onTap,
              onDoubleTap: _onDoubleTap,
              onLongPressStart: _onLongPressStart,
              onLongPressEnd: _onLongPressEnd,
              semanticLabel: s.storyVideo,
              semanticTapHint: (paused ? s.play : s.pause).toLowerCase(),
              semanticActions: {CustomSemanticsAction(label: s.like): _like},
            ),
            // Loading / stalled: the ring in the middle of the frame (never
            // in the caption zone), never over the paused play glyph.
            Center(
              key: const ValueKey('loading'),
              child: VideoLoadingRing(loading: ring, delay: ringDelay),
            ),

            if (_failed)
              Align(
                key: const ValueKey('error'),
                alignment: const Alignment(0, -0.25),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 32),
                      child: Text(
                        s.videoErrorTapRetry,
                        textAlign: TextAlign.center,
                        style: KText.forText(KText.bodyStrong.copyWith(color: Colors.white), s.videoErrorTapRetry),
                      ),
                    ),
                    // A short code for support ("E-STALL", "E-TOKEN: 403").
                    if (_errorCode != null) ...[
                      const SizedBox(height: KSpace.s1),
                      Text(
                        _errorCode!,
                        key: const ValueKey('error-code'),
                        textAlign: TextAlign.center,
                        style: KText.label.copyWith(
                          color: const Color(0xCCFFFFFF),
                          letterSpacing: 0,
                          shadows: railLabelShadows,
                        ),
                      ),
                    ],
                    const SizedBox(height: KSpace.s3),
                    _GlassPill(label: s.retry, onTap: _retry),
                  ],
                ),
              ),

            // ---- Paused (tap) / screen reader: everything, never in the
            // caption zone. A 220 dp scrim only while the controls show.
            Positioned(
              key: const ValueKey('scrim'),
              left: 0,
              right: 0,
              bottom: 0,
              height: videoPausedScrimHeight,
              child: ChromeFade(
                visible: controls,
                child: const IgnorePointer(
                  child: DecoratedBox(decoration: BoxDecoration(gradient: videoPausedScrim)),
                ),
              ),
            ),
            if (c != null)
              Center(
                key: const ValueKey('glyph'),
                child: ChromeFade(
                  visible: controls,
                  child: VideoPlayGlyph(paused: _userPaused),
                ),
              ),
            Positioned(
              key: const ValueKey('controls'),
              left: 0,
              right: 0,
              // Never above the caption zone; just above the story bar.
              top: zone.bottom + KSpace.s2,
              bottom: aboveBar,
              child: ChromeFade(
                visible: controls,
                child: _FitBottom(
                  child: _ReelControls(
                    episode: ep,
                    title: title,
                    caption: caption,
                    likePop: _likePop,
                    progress: _progress,
                    seekEnabled: c != null,
                    loading: waiting,
                    onTitle: series == null ? null : () => unawaited(AppNav.openSeries(context, ep.seriesId)),
                    onSave: () => unawaited(_toggleSave(s)),
                    onShare: () => unawaited(_share()),
                    onMore: () => unawaited(_openOptions()),
                    onSeek: _seek,
                    onPreview: _preview,
                    onScrubStart: _onBarScrubStart,
                    onScrubEnd: _onBarScrubEnd,
                    onTouch: _chrome.touch,
                  ),
                ),
              ),
            ),

            // ---- Playing: the bottom band only.
            // Once per install, above the story bar.
            Positioned(
              key: const ValueKey('hint'),
              left: KSpace.gutter,
              right: KSpace.gutter,
              bottom: _storyBandInset,
              child: ChromeFade(
                visible: _hint && !controls && !_fast && !_scrubbing,
                child: Center(child: VideoBandLabel(text: s.videoFirstHint, boxed: true)),
              ),
            ),
            // Hold = 2×: centred above the story bar.
            if (_fast && !_scrubbing)
              Positioned(
                key: const ValueKey('fast'),
                left: 0,
                right: 0,
                bottom: _storyBandInset,
                child: Center(
                  child: VideoBandLabel(text: s.fastForward2x, icon: Icons.fast_forward_rounded, boxed: true),
                ),
              ),
            // The story bar: series name (→ series page) and "Continue ·
            // Part 2 ▶" (→ Part 2 in the episode player; only Part 1 out →
            // the series page). In with the first frame.
            if (series != null)
              Positioned(
                key: const ValueKey('story-bar'),
                left: KSpace.gutter,
                right: KSpace.gutter,
                bottom: _storyBarInset,
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: _storyBarMaxWidth),
                    child: _StoryBar(
                      series: series.titleFor(s.lang),
                      next: next,
                      showBar: showBar,
                      showPill: showPill,
                      onSeries: () => unawaited(AppNav.openSeries(context, ep.seriesId)),
                      onContinue: () => unawaited(AppNav.continueStory(context, ep.id)),
                    ),
                  ),
                ),
              ),

            // Playing progress: the 2 dp line in a 32 dp strip on top of
            // the story bar; drag or tap it to scrub (the controls stay
            // hidden). Clean view hides it; paused, the seek bar takes over.
            if ((c != null || waiting) && !clean && !controls)
              Positioned(
                key: const ValueKey('line'),
                left: 0,
                right: 0,
                bottom: series == null ? _storyBarInset : _storyScrubBottom,
                height: videoScrubStripHeight,
                child: VideoScrubLine(
                  progress: _progress,
                  enabled: c != null && !_fast,
                  loading: waiting,
                  left: KSpace.gutter,
                  right: KSpace.gutter,
                  onSeek: _seek,
                  onPreview: _preview,
                  onScrubStart: _onScrubStart,
                  onScrubEnd: _onScrubEnd,
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Decode width of a Stories reel poster (the page and the next-reel
/// precache share it).
const storyPosterCacheWidth = 720;

/// Poster → first frame fade (180 ms), a FadeTransition (no layer once
/// opaque). Instant when the clip was ready before the page appeared.
class _ClipFade extends StatefulWidget {
  const _ClipFade({super.key, required this.instant, required this.child});
  final bool instant;
  final Widget child;

  @override
  State<_ClipFade> createState() => _ClipFadeState();
}

class _ClipFadeState extends State<_ClipFade> with SingleTickerProviderStateMixin {
  late final AnimationController _a = AnimationController(
    vsync: this,
    duration: KMotion.videoFade,
    value: widget.instant ? 1 : 0,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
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

/// The video in its frame rect ([videoFrameRect], the poster's rect too):
/// a 9:16 story (or one whose size is not known yet) fills it exactly, so
/// nothing moves or zooms when the first frame replaces the poster. Any
/// other shape (a wide video) shows whole inside it on black, never cropped.
class _FrameVideo extends StatelessWidget {
  const _FrameVideo({required this.controller});
  final VideoPlayerController controller;

  @override
  Widget build(BuildContext context) {
    final v = controller.value.size;
    if (v.width <= 0 || v.height <= 0 || storyShaped(v)) return SizedBox.expand(child: VideoPlayer(controller));
    return ColoredBox(
      color: Colors.black,
      child: SizedBox.expand(
        child: FittedBox(
          clipBehavior: Clip.hardEdge,
          child: SizedBox(width: v.width, height: v.height, child: VideoPlayer(controller)),
        ),
      ),
    );
  }
}

/// Compact translucent pill (Retry on black screens); sizes to its label.
class _GlassPill extends StatelessWidget {
  const _GlassPill({required this.label, required this.onTap});
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      semanticLabel: label,
      child: AnimatedOpacity(
        duration: KMotion.base,
        opacity: onTap == null ? 0.45 : 1,
        child: Container(
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 24),
          decoration: BoxDecoration(color: const Color(0x29FFFFFF), borderRadius: BorderRadius.circular(KRadius.full)),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.refresh_rounded, size: 18, color: Colors.white),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: KText.bodyStrong.copyWith(color: Colors.white),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- story bar

/// The playing-state story bar: 48 dp on 55 % black (radius 24). Left: the
/// series name (14/22 w600, white 90 %; tap = series page). Right: the
/// saffron "Continue · Part 2 ▶" pill (40 dp, 48 dp tap area). [showBar]
/// and [showPill] fade separately: in Clean view only the pill comes back.
class _StoryBar extends StatelessWidget {
  const _StoryBar({
    required this.series,
    required this.next,
    required this.showBar,
    required this.showPill,
    required this.onSeries,
    required this.onContinue,
  });

  final String series;

  /// The part "Continue" opens (null: only Part 1 is out → series page).
  final Episode? next;
  final bool showBar;
  final bool showPill;
  final VoidCallback onSeries;
  final VoidCallback onContinue;

  static const _background = BoxDecoration(
    color: Color(0x8C000000),
    borderRadius: BorderRadius.all(Radius.circular(_storyBarHeight / 2)),
  );

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final next = this.next;
    final full = next == null ? s.continueStory : s.continuePart(next.episodeNumber);
    final spoken = next == null ? s.continueStory : s.continueStoryPart(next.episodeNumber);
    final nameStyle = KText.forText(
      KText.body.copyWith(fontSize: 14, height: 22 / 14, fontWeight: FontWeight.w600, color: const Color(0xE6FFFFFF)),
      series,
    );
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: LayoutBuilder(
        builder: (context, box) {
          // The full label unless it would squeeze the series name.
          final room = box.maxWidth - _storyBarMinName;
          final label = _ContinuePill.widthOf(context, full) <= room ? full : s.continueShort;
          return SizedBox(
            height: _storyBarHeight,
            child: Stack(
              children: [
                Positioned.fill(
                  child: ChromeFade(
                    visible: showBar,
                    fadeIn: KMotion.storyBarIn,
                    child: const IgnorePointer(child: DecoratedBox(decoration: _background)),
                  ),
                ),
                Row(
                  children: [
                    Expanded(
                      child: ChromeFade(
                        visible: showBar,
                        fadeIn: KMotion.storyBarIn,
                        child: Pressable(
                          key: const ValueKey('story-bar-series'),
                          onTap: onSeries,
                          scale: .98,
                          child: SizedBox(
                            height: _storyBarHeight,
                            child: Padding(
                              padding: const EdgeInsetsDirectional.only(start: KSpace.s4, end: KSpace.s2),
                              child: Align(
                                alignment: AlignmentDirectional.centerStart,
                                child: Text(series, maxLines: 1, overflow: TextOverflow.ellipsis, style: nameStyle),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    ChromeFade(
                      visible: showPill,
                      fadeIn: KMotion.storyBarIn,
                      child: _ContinuePill(label: label, semanticLabel: spoken, onTap: onContinue),
                    ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// "Continue · Part 2 ▶": saffron ([KAccent.ctaOnVideo], white text at
/// 4.5:1), 40 dp tall inside a 48 dp tap area, 15 sp w600. Screen readers
/// hear [semanticLabel] ("Continue story · Part 2").
class _ContinuePill extends StatelessWidget {
  const _ContinuePill({required this.label, required this.semanticLabel, required this.onTap});
  final String label;
  final String semanticLabel;
  final VoidCallback onTap;

  static const _padStart = 16.0;
  static const _padEnd = 10.0;
  static const _gap = 2.0;
  static const _icon = 20.0;
  static const _margin = 4.0;

  static TextStyle styleFor(String text) => KText.forText(
    KText.bodyStrong.copyWith(fontSize: 15, height: 20 / 15, fontWeight: FontWeight.w600, color: Colors.white),
    text,
  );

  /// Laid-out width of the pill (with its margin) for [text].
  static double widthOf(BuildContext context, String text) {
    final tp = TextPainter(
      text: TextSpan(text: text, style: styleFor(text)),
      maxLines: 1,
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final w = tp.width;
    tp.dispose();
    return w + _padStart + _gap + _icon + _padEnd + _margin;
  }

  @override
  Widget build(BuildContext context) {
    return Pressable(
      key: const ValueKey('story-bar-continue'),
      onTap: onTap,
      // Part 2 starts next: warm the media socket on finger down.
      onTapDown: NetWarmup.warmTapDown,
      strongHaptic: true,
      scale: .95,
      semanticLabel: semanticLabel,
      child: SizedBox(
        height: _storyBarHeight,
        child: Center(
          widthFactor: 1,
          child: Container(
            constraints: const BoxConstraints(minHeight: 40),
            margin: const EdgeInsetsDirectional.only(end: _margin),
            padding: const EdgeInsetsDirectional.fromSTEB(_padStart, 2, _padEnd, 2),
            decoration: BoxDecoration(color: KAccent.ctaOnVideo, borderRadius: BorderRadius.circular(KRadius.full)),
            child: ExcludeSemantics(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: styleFor(label)),
                  ),
                  const SizedBox(width: _gap),
                  const Icon(Icons.play_arrow_rounded, size: _icon, color: Colors.white),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- paused controls

/// Lays [child] out at the full width and its natural height at the
/// bottom of the box; scrolls (never scales down, never grows upward) when
/// it is taller than the room between the caption zone and the story bar
/// (small phones at large text).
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

/// The paused block above the story bar: title and caption (one line each,
/// "More") beside the compact Like / Save / Share / "⋯" column, then the
/// seek bar.
class _ReelControls extends StatelessWidget {
  const _ReelControls({
    required this.episode,
    required this.title,
    required this.caption,
    required this.likePop,
    required this.progress,
    required this.seekEnabled,
    required this.loading,
    required this.onTitle,
    required this.onSave,
    required this.onShare,
    required this.onMore,
    required this.onSeek,
    required this.onPreview,
    required this.onScrubStart,
    required this.onScrubEnd,
    required this.onTouch,
  });

  final Episode episode;
  final String title;
  final String caption;
  final int likePop;
  final VideoProgressTracker progress;
  final bool seekEnabled;
  final bool loading;
  final VoidCallback? onTitle;
  final VoidCallback onSave;
  final VoidCallback onShare;
  final VoidCallback onMore;
  final Future<void> Function(double fraction) onSeek;
  final Future<void> Function(double fraction) onPreview;
  final VoidCallback onScrubStart;
  final VoidCallback onScrubEnd;

  /// Any touch on the controls (restarts the after-play timer).
  final VoidCallback onTouch;

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => onTouch(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsetsDirectional.only(start: KSpace.gutter),
                  child: _ReelText(title: title, caption: caption, onTitle: onTitle),
                ),
              ),
              const SizedBox(width: KSpace.s2),
              Padding(
                padding: const EdgeInsetsDirectional.only(end: 4),
                child: _ReelActions(
                  episode: episode,
                  popTick: likePop,
                  onSave: onSave,
                  onShare: onShare,
                  onMore: onMore,
                ),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: KSpace.gutter),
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

/// Like / Save / Share / "⋯": the compact column shared with the player
/// (26 dp white icons, no discs or labels, only Like shows its count; Share
/// is white).
class _ReelActions extends StatelessWidget {
  const _ReelActions({
    required this.episode,
    required this.popTick,
    required this.onSave,
    required this.onShare,
    required this.onMore,
  });

  final Episode episode;

  /// Bumped by a double tap: the heart pops.
  final int popTick;
  final VoidCallback onSave;
  final VoidCallback onShare;
  final VoidCallback onMore;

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
          onTap: () => unawaited(prefs.toggleLike(episode.id)),
          icon: RailPopIcon(
            on: liked,
            popTick: popTick,
            icon: liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
            color: liked ? KAccent.heartRed : Colors.white,
            shadows: videoIconShadows,
          ),
        ),
        VideoActionButton(
          semanticLabel: saved ? s.saved : s.save,
          toggled: saved,
          onTap: onSave,
          icon: RailPopIcon(
            on: saved,
            icon: saved ? Icons.bookmark_rounded : Icons.bookmark_border_rounded,
            shadows: videoIconShadows,
          ),
        ),
        VideoActionButton(
          semanticLabel: s.share,
          onTap: onShare,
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

/// Title (tap = series page) and caption, one line each; when either is
/// cut, a "More" line expands both in place (title up to 3 lines, caption
/// up to 5, then "Less"). Grows only within the paused block, which never
/// reaches the caption zone.
class _ReelText extends StatefulWidget {
  const _ReelText({required this.title, required this.caption, required this.onTitle});
  final String title;
  final String caption;
  final VoidCallback? onTitle;

  @override
  State<_ReelText> createState() => _ReelTextState();
}

class _ReelTextState extends State<_ReelText> {
  bool _expanded = false;

  @override
  void didUpdateWidget(_ReelText old) {
    super.didUpdateWidget(old);
    if (old.title != widget.title || old.caption != widget.caption) _expanded = false;
  }

  bool _cut(String text, TextStyle style, double width) {
    if (text.isEmpty || width <= 0) return false;
    final tp = TextPainter(
      text: TextSpan(text: text, style: style),
      maxLines: 1,
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout(maxWidth: width);
    final cut = tp.didExceedMaxLines;
    tp.dispose();
    return cut;
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final title = widget.title;
    final caption = widget.caption;
    final titleStyle = KText.forText(KText.bodyStrong.copyWith(color: Colors.white, shadows: videoIconShadows), title);
    final captionStyle = KText.forText(
      KText.body.copyWith(fontSize: 14, height: 20 / 14, color: const Color(0xCCFFFFFF), shadows: videoIconShadows),
      caption,
    );
    final moreStyle = captionStyle.copyWith(color: Colors.white, fontWeight: FontWeight.w600);
    return LayoutBuilder(
      builder: (context, box) {
        final long = _cut(title, titleStyle, box.maxWidth) || _cut(caption, captionStyle, box.maxWidth);
        final expanded = _expanded && long;
        final titleText = Text(title, maxLines: expanded ? 3 : 1, overflow: TextOverflow.ellipsis, style: titleStyle);
        Widget? lower;
        if (long) {
          lower = Semantics(
            expanded: expanded,
            child: Pressable(
              onTap: () => setState(() => _expanded = !_expanded),
              scale: .98,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: KSize.tapTarget),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  widthFactor: 1,
                  heightFactor: 1,
                  child: expanded
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (caption.isNotEmpty)
                              Text(caption, maxLines: 5, overflow: TextOverflow.ellipsis, style: captionStyle),
                            Text(s.less, style: moreStyle),
                          ],
                        )
                      : Row(
                          children: [
                            if (caption.isNotEmpty) ...[
                              Flexible(
                                child: Text(caption, maxLines: 1, overflow: TextOverflow.ellipsis, style: captionStyle),
                              ),
                              const SizedBox(width: KSpace.s1),
                            ],
                            Text(s.more, style: moreStyle),
                          ],
                        ),
                ),
              ),
            ),
          );
        } else if (caption.isNotEmpty) {
          lower = Text(caption, maxLines: 1, style: captionStyle);
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Pressable(
              onTap: widget.onTitle,
              scale: .98,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: KSize.tapTarget),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  widthFactor: 1,
                  heightFactor: 1,
                  child: titleText,
                ),
              ),
            ),
            ?lower,
          ],
        );
      },
    );
  }
}
