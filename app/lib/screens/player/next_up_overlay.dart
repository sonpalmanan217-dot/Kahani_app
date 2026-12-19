import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart' hide Thumb;

import '../../design/widgets/widgets.dart';
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../services/net_warmup.dart';
import 'video_chrome.dart';

/// Decode width of the full-screen poster: the player page, its next-part
/// precache and NextUp's "turn the page" poster all use it, so the
/// expanding poster and the next page share one decoded image.
const nextPosterCacheWidth = 720;

/// Decode width of NextUp's soft background (the finished poster): the
/// same decode as the player's [VideoBackdrop], so one image serves both.
const nextUpBlurWidth = videoBackdropCacheWidth;

/// Episode-end overlay (screen 08), shown by PlayerScreen on top of the
/// finished video.
///
/// With a next part: the last frame stays (frozen, dimmed 30 %) and a
/// compact card (~170 dp) rises at the bottom: thumbnail, "Part 10 ·
/// title", the one-line cliffhanger, "Play now" and Cancel. The 5 s
/// countdown is a fill across "Play now" (static "Playing in 5 sec" text
/// with reduce motion; none at all with a screen reader). "Loved it? Share
/// it" and the streak pill show only after Cancel (or with autoplay off),
/// never in the autoplay path. When the countdown ends or Play now is
/// tapped, the card's poster expands to full screen ("turn the page",
/// 380 ms) and then [onPlayNext] runs, so the next page appears under an
/// identical poster.
///
/// After the last part: a dark stage over the finished poster (soft, no
/// blur) with "You're all caught up"; no countdown, no loop.
class NextUpOverlay extends StatefulWidget {
  const NextUpOverlay({
    super.key,
    required this.finished,
    required this.next,
    required this.autoplay,
    required this.onPlayNext,
    required this.onClose,
    this.onShare,
    this.streakDay,
    this.morePartsComing = false,
  });

  /// The episode that just ended.
  final Episode finished;

  /// Next episode in the series (null = last one: show "all caught up").
  final Episode? next;

  /// With [next] null: the series plans more parts than are visible
  /// ([Catalog.morePartsComing]), so say more parts are coming.
  final bool morePartsComing;

  /// Run the 5-second countdown (UserPrefs.autoplay).
  final bool autoplay;

  /// Countdown finished or "Play now" tapped.
  final VoidCallback onPlayNext;

  /// Close (X) / "Back to series": leave the player.
  final VoidCallback onClose;

  /// "Loved it? Put it on your Status".
  final VoidCallback? onShare;

  /// Finishing this part lit today's streak day: the streak count to
  /// celebrate (a pill drops from the top once per session). Null = none.
  final int? streakDay;

  @override
  State<NextUpOverlay> createState() => _NextUpOverlayState();

  /// Tests: forget the once-per-session word build and streak pill.
  @visibleForTesting
  static void debugResetSession() {
    _NextUpOverlayState._builtWordsThisSession = false;
    _NextUpOverlayState._streakShownThisSession = false;
  }
}

class _NextUpOverlayState extends State<NextUpOverlay> with TickerProviderStateMixin {
  /// The cliffhanger builds word by word only on the first NextUp of the
  /// session; later ones fade in.
  static bool _builtWordsThisSession = false;

  /// The streak pill shows once per session.
  static bool _streakShownThisSession = false;

  late final AnimationController _ring = AnimationController(vsync: this, duration: KMotion.autoplay);

  /// Card rise (0–280 ms) and the share prompt (400 ms later).
  late final AnimationController _enter = AnimationController(vsync: this, duration: const Duration(milliseconds: 700));

  /// Cliffhanger words.
  late final AnimationController _words = AnimationController(vsync: this);

  /// "Turn the page": the next poster growing from the card to full screen.
  late final AnimationController _expand = AnimationController(vsync: this, duration: KMotion.expand);

  final _posterKey = GlobalKey();
  final _stackKey = GlobalKey();
  Rect? _expandFrom;
  Timer? _expandReset;

  bool _cancelled = false;
  bool _wordByWord = false;
  int? _streak;

  /// A screen reader is on: no countdown, a plain "Play now".
  bool _pinned = false;

  /// When Cancel switched the outline button to "Back to series"; taps in the
  /// next 400 ms are ignored so a double tap on Cancel never leaves the story.
  DateTime? _cancelledAt;

  bool get _counting => widget.autoplay && widget.next != null && !_cancelled && !_pinned;

  @override
  void initState() {
    super.initState();
    _ring.addStatusListener((st) {
      if (st == AnimationStatus.completed) _playNext();
    });
  }

  /// The streak pill and the share prompt are off the autoplay path: they
  /// show once nothing counts down (Cancel, autoplay off, last part).
  void _showExtras() {
    if (_streak != null || _streakShownThisSession) return;
    final day = widget.streakDay;
    if (day != null && day > 0) {
      _streakShownThisSession = true;
      _streak = day;
    }
  }

  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final pinned = MediaQuery.maybeAccessibleNavigationOf(context) ?? false;
    if (pinned != _pinned) {
      _pinned = pinned;
      if (pinned) _ring.stop();
    }
    if (_started) return;
    _started = true;
    if (_counting) {
      unawaited(_ring.forward());
    } else {
      _showExtras();
    }
    final reduce = context.reduceMotion;
    _wordByWord = !reduce && !_builtWordsThisSession;
    _builtWordsThisSession = true;
    final cliff = _cliffText(S.of(context));
    final n = math.min(_wordCount(cliff), 14);
    _words.duration = _wordByWord ? Duration(milliseconds: 220 + 40 * math.max(0, n)) : KMotion.micro;
    unawaited(_words.forward());
    if (reduce) {
      _enter.value = 1;
    } else {
      unawaited(_enter.forward());
    }
  }

  @override
  void didUpdateWidget(NextUpOverlay old) {
    super.didUpdateWidget(old);
    if (old.autoplay != widget.autoplay || old.next?.id != widget.next?.id) {
      if (_counting && !_ring.isAnimating) {
        unawaited(_ring.forward());
      } else if (!_counting) {
        _ring.stop();
        _showExtras();
      }
    }
  }

  String _cliffText(S s) {
    if (widget.next == null) return s.allCaughtUp;
    final cliff = widget.finished.cliffhangerFor(s.lang);
    return cliff.isNotEmpty ? cliff : widget.finished.titleFor(s.lang);
  }

  static int _wordCount(String t) => t.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).length;

  void _playNext() {
    _ring.stop();
    // Run the countdown once per episode.
    if (!_cancelled) setState(() => _cancelled = true);
    if (_expand.isAnimating || _expandFrom != null) return;
    // Turn the page: grow the next poster from the card to full screen,
    // then switch to the next released part.
    final card = _posterKey.currentContext?.findRenderObject();
    final stack = _stackKey.currentContext?.findRenderObject();
    if (context.reduceMotion || card is! RenderBox || stack is! RenderBox || !card.hasSize || !stack.hasSize) {
      widget.onPlayNext();
      return;
    }
    final topLeft = card.localToGlobal(Offset.zero, ancestor: stack);
    setState(() => _expandFrom = topLeft & card.size);
    _expand.forward(from: 0).whenCompleteOrCancel(() {
      if (!mounted) return;
      widget.onPlayNext();
      // Safety: if the page did not change (a sheet is on top and
      // the viewer backed out), bring NextUp back.
      _expandReset?.cancel();
      _expandReset = Timer(const Duration(seconds: 3), () {
        if (mounted) setState(() => _expandFrom = null);
      });
    });
  }

  void _cancel() {
    _ring.stop();
    _cancelledAt = DateTime.now();
    setState(() {
      _cancelled = true;
      _showExtras();
    });
  }

  void _backToSeries() {
    final at = _cancelledAt;
    if (at != null && DateTime.now().difference(at) < const Duration(milliseconds: 400)) return;
    widget.onClose();
  }

  void _share() {
    _cancel();
    widget.onShare?.call();
  }

  @override
  void dispose() {
    _expandReset?.cancel();
    _ring.dispose();
    _enter.dispose();
    _words.dispose();
    _expand.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final next = widget.next;
    if (next != null) return _compact(context, next);
    return _caughtUp(context);
  }

  /// Bottom card over the frozen, dimmed last frame.
  Widget _compact(BuildContext context, Episode next) {
    final s = S.of(context);
    final media = MediaQuery.of(context);
    final bottomPad = math.max(media.padding.bottom, 16.0) + 8;
    final extras = !_counting;
    final cardRise = CurvedAnimation(
      parent: _enter,
      curve: const Interval(0, 0.4, curve: KMotion.emphasized),
    );
    final streak = extras ? _streak : null;
    final from = _expandFrom;
    final card = _CompactNextCard(
      next: next,
      posterKey: _posterKey,
      cliff: _cliffText(s),
      ring: _ring,
      counting: _counting,
      onPlay: _playNext,
      secondaryLabel: _counting ? s.cancel : s.backToSeries,
      onSecondary: _counting ? _cancel : _backToSeries,
    );
    return KStage(
      child: Stack(
        key: _stackKey,
        fit: StackFit.expand,
        children: [
          // The last frame stays, dimmed 30 %. Taps on it do nothing (never
          // restart the part by accident); swipes still reach the pager.
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {},
              excludeFromSemantics: true,
              child: const ColoredBox(color: KScrim.endFrame),
            ),
          ),
          Positioned(
            top: media.padding.top + 4,
            left: 4 + media.padding.left,
            child: KIconButton(
              icon: Icons.close_rounded,
              onTap: widget.onClose,
              semanticLabel: s.close,
              onVideo: true,
              size: 40,
              iconSize: 22,
            ),
          ),
          Positioned(
            left: 16 + media.padding.left,
            right: 16 + media.padding.right,
            bottom: bottomPad,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: DefaultTextStyle.merge(
                  style: const TextStyle(color: Colors.white),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (extras && widget.onShare != null) ...[
                        _Appear(
                          child: _StatusPrompt(title: s.lovedItStatus, subtitle: s.statusTargets, onTap: _share),
                        ),
                        const SizedBox(height: 12),
                      ],
                      AnimatedBuilder(
                        animation: cardRise,
                        builder: (context, child) => Transform.translate(
                          offset: Offset(0, 24 * (1 - cardRise.value)),
                          child: Opacity(opacity: cardRise.value.clamp(0.0, 1.0), child: child),
                        ),
                        child: card,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (streak != null)
            Positioned(
              top: media.padding.top + 8,
              left: 72,
              right: 72,
              child: _StreakPill(day: streak),
            ),
          if (from != null)
            Positioned.fill(
              child: IgnorePointer(
                child: _ExpandingPoster(animation: _expand, from: from, next: next),
              ),
            ),
        ],
      ),
    );
  }

  /// After the last visible part: "You're all caught up" over the soft
  /// finished poster. No countdown, no next card.
  Widget _caughtUp(BuildContext context) {
    final s = S.of(context);
    final media = MediaQuery.of(context);
    final cliff = _cliffText(s);
    final detail = widget.morePartsComing ? s.morePartsComing : widget.finished.titleFor(s.lang);
    final bottomPad = math.max(media.padding.bottom, 16.0) + 8;

    final promptIn = CurvedAnimation(
      parent: _enter,
      curve: const Interval(0.43, 1, curve: KMotion.emphasized),
    );

    final actions = KButton(label: s.backToSeries, onTap: _backToSeries, variant: KButtonVariant.outline);

    // Close stays top-left; everything else sits at the bottom, in thumb
    // reach, and still scrolls when text is scaled up.
    final content = CustomScrollView(
      physics: const ClampingScrollPhysics(),
      slivers: [
        SliverFillRemaining(
          hasScrollBody: false,
          // Padding inside the filler (a SliverPadding's trailing inset would
          // end up below the fold).
          child: Padding(
            padding: EdgeInsets.fromLTRB(20, media.padding.top + 4, 20, bottomPad),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: Transform.translate(
                    offset: const Offset(-8, 0),
                    child: KIconButton(
                      icon: Icons.close_rounded,
                      onTap: widget.onClose,
                      semanticLabel: s.close,
                      onVideo: true,
                      size: 40,
                      iconSize: 22,
                    ),
                  ),
                ),
                const SizedBox(height: 24),
                const Spacer(),
                _CaughtUpBlock(finished: widget.finished),
                const SizedBox(height: 20),
                Text(
                  s.episodeComplete(widget.finished.episodeNumber),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: KText.forText(
                    KText.kickerSmall.copyWith(color: KAccent.goldOnBlack),
                    s.episodeComplete(widget.finished.episodeNumber),
                  ),
                ),
                const SizedBox(height: 8),
                _Cliffhanger(text: cliff, words: _words, wordByWord: _wordByWord),
                const SizedBox(height: 8),
                Text(
                  detail,
                  style: KText.forText(
                    KText.body.copyWith(fontSize: 14, height: 20 / 14, color: const Color(0xB3FFFFFF)),
                    detail,
                  ),
                ),
                const SizedBox(height: 20),
                actions,
                if (widget.onShare != null) ...[
                  const SizedBox(height: 16),
                  AnimatedBuilder(
                    animation: promptIn,
                    builder: (context, child) => Transform.translate(
                      offset: Offset(0, 16 * (1 - promptIn.value)),
                      child: FadeTransition(opacity: promptIn, child: child),
                    ),
                    child: _StatusPrompt(title: s.lovedItStatus, subtitle: s.statusTargets, onTap: _share),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );

    final streak = _streak;
    return KStage(
      child: Stack(
        key: _stackKey,
        fit: StackFit.expand,
        children: [
          const ColoredBox(color: Colors.black),
          // Soft still of the finished episode under a 55 % tint: a 32 px
          // decode scaled up reads as blurred, with no blur pass.
          _SoftPoster(source: widget.finished.poster),
          DefaultTextStyle.merge(
            style: const TextStyle(color: Colors.white),
            child: content,
          ),
          if (streak != null)
            Positioned(
              top: media.padding.top + 8,
              left: 72,
              right: 72,
              child: _StreakPill(day: streak),
            ),
        ],
      ),
    );
  }
}

/// [PosterBlur] without the image fade-in: the finished poster decoded
/// [nextUpBlurWidth] px wide (the player precaches it at 85 %) and scaled up,
/// under a 55 % tint. Soft by nature, no blur pass.
class _SoftPoster extends StatelessWidget {
  const _SoftPoster({required this.source});
  final String source;

  @override
  Widget build(BuildContext context) {
    final image = KImage.provider(source, cacheWidth: nextUpBlurWidth);
    return Stack(
      fit: StackFit.expand,
      children: [
        if (image != null)
          Image(image: image, fit: BoxFit.cover, filterQuality: FilterQuality.low, gaplessPlayback: true),
        const ColoredBox(color: KScrim.nextUpTint),
      ],
    );
  }
}

/// The cliffhanger in Rozha (26/32, max 4 lines, text scale ≤ 1.15). The
/// first NextUp of the session builds it word by word (each word fades in
/// over 220 ms, 40 ms apart, at most 14 animated words; the block rises
/// 8 dp); later ones fade in. Colour alpha only: one Text, so maxLines and
/// the ellipsis still work.
class _Cliffhanger extends StatelessWidget {
  const _Cliffhanger({required this.text, required this.words, required this.wordByWord});
  final String text;
  final AnimationController words;
  final bool wordByWord;

  @override
  Widget build(BuildContext context) {
    final style = KText.forText(KText.cliff.copyWith(color: Colors.white), text);
    final parts = text.split(' ');
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.15,
      child: Semantics(
        label: text,
        child: ExcludeSemantics(
          child: AnimatedBuilder(
            animation: words,
            builder: (context, _) {
              final totalMs = words.duration?.inMilliseconds ?? 1;
              final t = words.value * totalMs;
              if (!wordByWord || words.value >= 1) {
                final a = wordByWord ? 1.0 : words.value;
                return Text(
                  text,
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                  style: style.copyWith(color: Color.fromRGBO(255, 255, 255, a)),
                );
              }
              final spans = <TextSpan>[];
              for (var i = 0; i < parts.length; i++) {
                final start = 40.0 * math.min(i, 14);
                final a = ((t - start) / 220).clamp(0.0, 1.0);
                spans.add(
                  TextSpan(
                    text: i == parts.length - 1 ? parts[i] : '${parts[i]} ',
                    style: TextStyle(color: Color.fromRGBO(255, 255, 255, Curves.easeOut.transform(a))),
                  ),
                );
              }
              final rise = 8 * (1 - KMotion.emphasized.transform((t / 300).clamp(0.0, 1.0)));
              return Transform.translate(
                offset: Offset(0, rise),
                child: Text.rich(
                  TextSpan(style: style, children: spans),
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

/// Show what was completed. A missing next part does not indicate a release date.
class _CaughtUpBlock extends StatelessWidget {
  const _CaughtUpBlock({required this.finished});
  final Episode finished;

  @override
  Widget build(BuildContext context) {
    // The episode number and title are already read by the adjacent labels.
    return ExcludeSemantics(
      child: Align(
        alignment: Alignment.centerLeft,
        child: Stack(
          children: [
            Thumb(image: finished.poster, width: 96, height: 140, radius: 14),
            const Positioned(
              left: 8,
              bottom: 8,
              child: DecoratedBox(
                decoration: BoxDecoration(color: Color(0xDF151210), shape: BoxShape.circle),
                child: Padding(
                  padding: EdgeInsets.all(3),
                  child: Icon(Icons.check_circle_rounded, color: KAccent.goldOnBlack, size: 26),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The compact next card: thumbnail (its rect is where "turn the page"
/// starts), "Part 10 · title", the one-line cliffhanger, then Cancel /
/// "Back to series" (a 48 dp text button) and "Play now" (52 dp, saffron,
/// the countdown filling across it).
class _CompactNextCard extends StatelessWidget {
  const _CompactNextCard({
    required this.next,
    required this.posterKey,
    required this.cliff,
    required this.ring,
    required this.counting,
    required this.onPlay,
    required this.secondaryLabel,
    required this.onSecondary,
  });

  final Episode next;
  final GlobalKey posterKey;
  final String cliff;
  final Animation<double> ring;
  final bool counting;
  final VoidCallback onPlay;
  final String secondaryLabel;
  final VoidCallback onSecondary;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final head = s.partTitle(s.partN(next.episodeNumber), next.titleFor(s.lang));
    // About 150 dp side by side (12 + 71 + 8 + 52 + 12): the frozen last
    // frame stays mostly visible.
    const thumbW = 40.0, thumbH = 71.0;
    final secondary = KButton(
      key: ValueKey(secondaryLabel),
      label: secondaryLabel,
      onTap: onSecondary,
      expand: false,
      height: KSize.tapTarget,
      variant: KButtonVariant.text,
    );
    final play = _PlayNowButton(ring: ring, counting: counting, onTap: onPlay);
    // Narrow phones / large text: the buttons stack.
    final stack = KContentWidth.tight(context, below: 362) || MediaQuery.textScalerOf(context).scale(10) > 13;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xE6171513),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0x1FFFFFFF)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Pressable(
            onTap: onPlay,
            scale: KMotion.cardPressScale,
            semanticLabel: head,
            child: Row(
              children: [
                SizedBox(
                  key: posterKey,
                  width: thumbW,
                  height: thumbH,
                  child: Thumb(image: next.poster, width: thumbW, height: thumbH, radius: 10),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        head,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: KText.forText(KText.bodyStrong.copyWith(color: Colors.white), head),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        cliff,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: KText.forText(KText.caption.copyWith(color: const Color(0xB3FFFFFF)), cliff),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          if (stack)
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                play,
                const SizedBox(height: 4),
                Center(child: secondary),
              ],
            )
          else
            Row(
              children: [
                secondary,
                const SizedBox(width: 8),
                Expanded(child: play),
              ],
            ),
        ],
      ),
    );
  }
}

/// "Play now": 52 dp, saffron. While [counting], the saffron fills across
/// it over the countdown; with reduce motion it stays full and reads
/// "Playing in 5 sec", "4 sec" … (static text, no sweep).
class _PlayNowButton extends StatelessWidget {
  const _PlayNowButton({required this.ring, required this.counting, required this.onTap});
  final Animation<double> ring;
  final bool counting;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final reduce = context.reduceMotion;
    final style = KText.forText(KText.bodyStrong.copyWith(color: Colors.white), s.playNow);
    Widget label(String text) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.play_arrow_rounded, size: 22, color: Colors.white),
        const SizedBox(width: 6),
        Flexible(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(text, maxLines: 1, style: style),
          ),
        ),
      ],
    );
    final sweep = counting && !reduce;
    return Pressable(
      onTap: onTap,
      // A play starts next: warm the media socket on finger down.
      onTapDown: NetWarmup.warmTapDown,
      strongHaptic: true,
      semanticLabel: s.playNow,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: KSize.buttonHeight),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(KRadius.full),
          child: Stack(
            children: [
              Positioned.fill(child: ColoredBox(color: sweep ? const Color(0x66B4520C) : KAccent.ctaOnVideo)),
              if (sweep)
                Positioned.fill(
                  child: AnimatedBuilder(
                    animation: ring,
                    builder: (context, _) => FractionallySizedBox(
                      alignment: AlignmentDirectional.centerStart,
                      widthFactor: ring.value.clamp(0.0, 1.0),
                      child: const ColoredBox(color: KAccent.ctaOnVideo),
                    ),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Center(
                  heightFactor: 1,
                  child: counting && reduce
                      ? AnimatedBuilder(
                          animation: ring,
                          builder: (context, _) {
                            final left = (KMotion.autoplay.inMilliseconds * (1 - ring.value) / 1000).ceil();
                            return label(s.playingIn(left.clamp(1, KMotion.autoplay.inSeconds)));
                          },
                        )
                      : label(s.playNow),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Fades in and rises 16 dp (260 ms) when it mounts; appears at once with
/// reduce motion.
class _Appear extends StatefulWidget {
  const _Appear({required this.child});
  final Widget child;

  @override
  State<_Appear> createState() => _AppearState();
}

class _AppearState extends State<_Appear> with SingleTickerProviderStateMixin {
  late final AnimationController _a = AnimationController(vsync: this, duration: const Duration(milliseconds: 260));
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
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
  Widget build(BuildContext context) {
    final t = CurvedAnimation(parent: _a, curve: KMotion.emphasized);
    return AnimatedBuilder(
      animation: t,
      builder: (context, child) => Transform.translate(
        offset: Offset(0, 16 * (1 - t.value)),
        child: FadeTransition(opacity: _a, child: child),
      ),
      child: widget.child,
    );
  }
}

/// "Turn the page": the next poster grows from the card rect to full
/// screen (radius 14 → 0), or to the whole-video rect where the next page
/// shows its poster ([showWholeVideo]). In whole mode the next page's soft
/// [VideoBackdrop] grows from the same card rect to the full screen under
/// it (same curve and radius), so the bars above and below end exactly as
/// the next page draws them and nothing of NextUp is left to cut away. The
/// card's small decode sits under the full-screen one, so it is never an
/// empty box.
class _ExpandingPoster extends StatelessWidget {
  const _ExpandingPoster({required this.animation, required this.from, required this.next});
  final Animation<double> animation;
  final Rect from;
  final Episode next;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final size = box.biggest;
        final whole = showWholeVideo(size);
        final full = Offset.zero & size;
        final to = whole ? wholeVideoRect(size) : full;
        final small = KImage(next.poster, cacheWidth: KImage.cacheWidthFor(context, 96));
        final big = KImage(next.poster, cacheWidth: nextPosterCacheWidth, placeholderColor: Colors.transparent);
        final backdrop = VideoBackdrop(source: next.poster);
        return AnimatedBuilder(
          animation: animation,
          builder: (context, child) {
            final t = KMotion.expandCurve.transform(animation.value);
            final radius = BorderRadius.circular(14 * (1 - t));
            return Stack(
              children: [
                if (whole)
                  Positioned.fromRect(
                    rect: Rect.lerp(from, full, t)!,
                    child: ClipRRect(borderRadius: radius, child: backdrop),
                  ),
                Positioned.fromRect(
                  rect: Rect.lerp(from, to, t)!,
                  child: ClipRRect(borderRadius: radius, child: child),
                ),
              ],
            );
          },
          child: Stack(fit: StackFit.expand, children: [small, big]),
        );
      },
    );
  }
}

/// Streak ignition: a pill drops from the top (260 ms overshoot) with the
/// flame and "Day N" rolling from N-1, holds 1.8 s and retracts. Milestones
/// (3/7/14/30) read "N-day streak!" with a burst of embers. Never covers
/// the next card or the buttons; ignores touches.
class _StreakPill extends StatefulWidget {
  const _StreakPill({required this.day});
  final int day;

  @override
  State<_StreakPill> createState() => _StreakPillState();
}

class _StreakPillState extends State<_StreakPill> with SingleTickerProviderStateMixin {
  static const _drop = 260, _hold = 1800, _out = 260;
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: _drop + _hold + _out),
  );
  final _flameKey = GlobalKey();
  bool _started = false;

  bool get _milestone => const {3, 7, 14, 30}.contains(widget.day);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (_milestone) {
      KHaptics.heavy();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final box = _flameKey.currentContext?.findRenderObject();
        if (!mounted || box is! RenderBox || !box.hasSize) return;
        KBurst.show(context, globalPosition: box.localToGlobal(box.size.center(Offset.zero)), kind: BurstKind.embers);
      });
    } else {
      KHaptics.medium();
    }
    unawaited(_c.forward());
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final reduce = context.reduceMotion;
    const total = _drop + _hold + _out;
    final style = KText.bodyStrong.copyWith(color: Colors.white, height: 20 / 15);
    return IgnorePointer(
      child: Center(
        child: AnimatedBuilder(
          animation: _c,
          builder: (context, child) {
            final ms = _c.value * total;
            final inT = (ms / _drop).clamp(0.0, 1.0);
            final outT = ((ms - _drop - _hold) / _out).clamp(0.0, 1.0);
            final y = reduce ? 0.0 : -48 * (1 - KMotion.overshoot.transform(inT)) - 48 * Curves.easeIn.transform(outT);
            final a = reduce ? (inT * (1 - outT)) : (1 - outT);
            final rolled = ms > _drop * 0.6;
            final n = rolled ? widget.day : math.max(0, widget.day - 1);
            return Transform.translate(
              offset: Offset(0, y),
              child: FadeTransition(
                opacity: AlwaysStoppedAnimation(a.clamp(0.0, 1.0)),
                child: Container(
                  constraints: const BoxConstraints(minHeight: 36),
                  padding: const EdgeInsets.fromLTRB(10, 6, 14, 6),
                  decoration: BoxDecoration(
                    color: const Color(0xCC171513),
                    borderRadius: BorderRadius.circular(KRadius.full),
                    border: Border.all(color: const Color(0x1FFFFFFF)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      StreakFlame(key: _flameKey, size: 20, flickerTrigger: rolled ? 1 : 0),
                      const SizedBox(width: 6),
                      Flexible(
                        child: _milestone && rolled
                            ? Text(
                                s.streakMilestone(widget.day),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: KText.forText(style, s.streakMilestone(widget.day)),
                              )
                            : FittedBox(
                                fit: BoxFit.scaleDown,
                                child: OdometerText(
                                  s.streakDayN(n),
                                  style: KText.forText(style, s.streakDayN(n)),
                                  semanticsLabel: s.streakDayN(widget.day),
                                ),
                              ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// "Loved it? Share it": WhatsApp green, with the app logos people
/// recognise at a glance (WhatsApp, Instagram, Facebook, Telegram, +more).
/// Opens the share sheet.
class _StatusPrompt extends StatelessWidget {
  const _StatusPrompt({required this.title, required this.subtitle, required this.onTap});
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  static const _card = KAccent.shareGreen;
  static const _brands = [ShareBrand.whatsapp, ShareBrand.instagram, ShareBrand.facebook, ShareBrand.telegram];

  @override
  Widget build(BuildContext context) {
    final compact = KContentWidth.tight(context, below: 390);
    const badge = 32.0;
    const step = 22.0; // overlap: each badge sits 10 dp over the previous one
    return Pressable(
      onTap: onTap,
      scale: KMotion.cardPressScale,
      semanticLabel: '$title. $subtitle',
      child: Container(
        constraints: const BoxConstraints(minHeight: 64),
        padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
        decoration: BoxDecoration(color: _card, borderRadius: BorderRadius.circular(KRadius.lg)),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(title, style: KText.forText(KText.bodyStrong.copyWith(color: Colors.white), title)),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: KText.forText(KText.caption.copyWith(color: const Color(0xD9FFFFFF)), subtitle),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            if (compact)
              const Icon(Icons.ios_share_rounded, size: 24, color: Colors.white)
            else
              ExcludeSemantics(
                child: SizedBox(
                  width: step * _brands.length + badge,
                  height: badge,
                  child: Stack(
                    children: [
                      for (var i = 0; i < _brands.length; i++)
                        Positioned(
                          left: i * step,
                          child: BrandBadge(_brands[i], size: badge, ring: _card),
                        ),
                      Positioned(
                        left: _brands.length * step,
                        child: Container(
                          width: badge,
                          height: badge,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: const Color(0xFF0E5A30),
                            border: Border.all(color: _card, width: 2),
                          ),
                          child: const Icon(Icons.more_horiz_rounded, color: Colors.white, size: 18),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
