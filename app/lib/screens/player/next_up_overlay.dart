import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart' hide Thumb;

import '../../design/widgets/widgets.dart';
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../state/rules.dart';
import 'video_chrome.dart';

/// Decode width of the full-screen poster: the player page, its next-part
/// precache and NextUp's "turn the page" poster all use it, so the
/// expanding poster and the next page share one decoded image.
const nextPosterCacheWidth = 720;

/// Decode width of NextUp's soft background (the finished poster): the
/// same decode as the player's [VideoBackdrop], so one image serves both.
const nextUpBlurWidth = videoBackdropCacheWidth;

/// Episode-end overlay (screen 08), shown by PlayerScreen on top of the
/// finished video. A dark stage over the finished poster (soft, no blur).
///
/// The next card and its countdown are there from the first frame. When the
/// countdown ends or Play now is tapped, the card's poster expands to full
/// screen ("turn the page", 380 ms) and then [onPlayNext] runs, so the next
/// page appears under an identical poster.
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

  /// Run the 3-second countdown (UserPrefs.autoplay).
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

  /// When Cancel switched the outline button to "Back to series"; taps in the
  /// next 400 ms are ignored so a double tap on Cancel never leaves the story.
  DateTime? _cancelledAt;

  bool get _counting => widget.autoplay && widget.next != null && !_cancelled;

  @override
  void initState() {
    super.initState();
    _ring.addStatusListener((st) {
      if (st == AnimationStatus.completed) _playNext();
    });
    if (_counting) _ring.forward();
    if (widget.streakDay != null && widget.streakDay! > 0 && !_streakShownThisSession) {
      _streakShownThisSession = true;
      _streak = widget.streakDay;
    }
  }

  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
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
        _ring.forward();
      } else if (!_counting) {
        _ring.stop();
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
    setState(() => _cancelled = true);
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
    final s = S.of(context);
    final media = MediaQuery.of(context);
    final next = widget.next;
    final cliff = _cliffText(s);
    final detail = next != null
        ? s.findOutNext
        : widget.morePartsComing
        ? s.morePartsComing
        : widget.finished.titleFor(s.lang);
    final bottomPad = math.max(media.padding.bottom, 16.0) + 8;

    final cardRise = CurvedAnimation(
      parent: _enter,
      curve: const Interval(0, 0.4, curve: KMotion.emphasized),
    );
    final promptIn = CurvedAnimation(
      parent: _enter,
      curve: const Interval(0.43, 1, curve: KMotion.emphasized),
    );

    final back = AnimatedSwitcher(
      duration: KMotion.micro,
      child: KButton(
        key: ValueKey(_counting),
        label: _counting ? s.cancel : s.backToSeries,
        onTap: _counting ? _cancel : _backToSeries,
        variant: KButtonVariant.outline,
      ),
    );
    final play = next == null
        ? null
        : CountdownBorder(
            progress: _ring,
            radius: 26,
            color: KAccent.emberOnVideo,
            child: KButton(
              label: s.playNow,
              icon: Icons.play_arrow_rounded,
              onTap: _playNext,
              variant: KButtonVariant.video,
            ),
          );
    final actions = play == null
        ? back
        : KContentWidth.tight(context, below: 362)
        ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [play, const SizedBox(height: 10), back])
        : Row(
            children: [
              Expanded(child: back),
              const SizedBox(width: 10),
              Expanded(child: play),
            ],
          );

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
                if (next == null) ...[_CaughtUpBlock(finished: widget.finished), const SizedBox(height: 20)],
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
                if (next != null) ...[
                  AnimatedBuilder(
                    animation: cardRise,
                    builder: (context, child) =>
                        Transform.translate(offset: Offset(0, 24 * (1 - cardRise.value)), child: child),
                    child: _NextCard(
                      next: next,
                      posterKey: _posterKey,
                      ring: _ring,
                      counting: _counting,
                      onTap: _playNext,
                    ),
                  ),
                  const SizedBox(height: 16),
                ],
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
    final from = _expandFrom;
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
          if (from != null && next != null)
            Positioned.fill(
              child: IgnorePointer(
                child: _ExpandingPoster(animation: _expand, from: from, next: next),
              ),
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

/// Up next: poster (its rect is where "turn the page" starts), "UP NEXT ·
/// EPISODE N", the title, its length and "Playing in 3 sec".
class _NextCard extends StatelessWidget {
  const _NextCard({
    required this.next,
    required this.posterKey,
    required this.ring,
    required this.counting,
    required this.onTap,
  });

  final Episode next;
  final GlobalKey posterKey;
  final AnimationController ring;
  final bool counting;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final title = next.titleFor(s.lang);
    final compact = KContentWidth.tight(context);
    final kicker = compact ? s.partN(next.episodeNumber) : s.upNextEpisode(next.episodeNumber);
    final coverWidth = compact ? 66.0 : 96.0;
    final coverHeight = compact ? 100.0 : 140.0;
    return Pressable(
      onTap: onTap,
      scale: KMotion.cardPressScale,
      semanticLabel: '$kicker $title',
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: const Color(0xE6171513),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: const Color(0x1FFFFFFF)),
        ),
        child: Row(
          children: [
            SizedBox(
              key: posterKey,
              width: coverWidth,
              height: coverHeight,
              child: Thumb(image: next.poster, width: coverWidth, height: coverHeight, radius: 14),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    kicker,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: KText.forText(KText.kickerSmall.copyWith(color: const Color(0xB3FFFFFF)), kicker),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    title,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: KText.forText(
                      (compact ? KText.bodyStrong : KText.heading).copyWith(color: Colors.white),
                      title,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(formatDuration(next.duration), style: KText.caption.copyWith(color: const Color(0xB3FFFFFF))),
                  AnimatedSize(
                    duration: KMotion.base,
                    curve: KMotion.easeOut,
                    alignment: Alignment.topLeft,
                    child: counting
                        ? Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: AnimatedBuilder(
                              animation: ring,
                              builder: (context, _) {
                                final left = (KMotion.autoplay.inMilliseconds * (1 - ring.value) / 1000).ceil();
                                final sec = left.clamp(1, KMotion.autoplay.inSeconds);
                                final text = s.playingIn(sec);
                                return Semantics(
                                  liveRegion: true,
                                  child: Text(
                                    text,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: KText.forText(
                                      KText.caption.copyWith(color: KAccent.emberOnVideo, fontWeight: FontWeight.w600),
                                      text,
                                    ),
                                  ),
                                );
                              },
                            ),
                          )
                        : const SizedBox(width: double.infinity),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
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
