import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../design/widgets/widgets.dart';
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../services/ad_service.dart';
import '../../state/rules.dart';

/// Episode-end overlay (screen 08), shown by PlayerScreen on top of the
/// finished video. Pure black.
class NextUpOverlay extends StatefulWidget {
  const NextUpOverlay({
    super.key,
    required this.finished,
    required this.next,
    required this.autoplay,
    required this.onPlayNext,
    required this.onClose,
    this.onShare,
  });

  /// The episode that just ended.
  final Episode finished;

  /// Next episode in the series (null = last one: show "all caught up").
  final Episode? next;

  /// Run the 3-second countdown (UserPrefs.autoplay).
  final bool autoplay;

  /// Countdown finished or "Play now" tapped.
  final VoidCallback onPlayNext;

  /// Close (X) / "Back to series": leave the player.
  final VoidCallback onClose;

  /// "Loved it? Put it on your Status".
  final VoidCallback? onShare;

  @override
  State<NextUpOverlay> createState() => _NextUpOverlayState();
}

class _NextUpOverlayState extends State<NextUpOverlay> with TickerProviderStateMixin {
  late final AnimationController _ring = AnimationController(vsync: this, duration: KMotion.autoplay);
  late final AnimationController _enter = AnimationController(vsync: this, duration: const Duration(milliseconds: 500));
  bool _cancelled = false;

  /// When Cancel switched the outline button to "Back to series"; taps in the
  /// next 400 ms are ignored so a double tap on Cancel never leaves the story.
  DateTime? _cancelledAt;

  /// Sponsored card: only an ad that was already loaded while the episode
  /// played, so it never pops in or moves the buttons.
  NativeAd? _ad;

  bool get _counting => widget.autoplay && widget.next != null && !_cancelled;

  @override
  void initState() {
    super.initState();
    _ring.addStatusListener((st) {
      if (st == AnimationStatus.completed) _playNext();
    });
    if (_counting) _ring.forward();
    // Card rises in after 200 ms (NextUp.dc.html "rise .5s .2s").
    Future<void>.delayed(const Duration(milliseconds: 200), () {
      if (mounted) _enter.forward();
    });
    _ad = context.read<AdService>().takeNextUpAd();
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

  void _playNext() {
    _ring.stop();
    // Countdown runs once; "Play now" can be tapped again (e.g. after the
    // viewer closed the Unlock sheet for a locked next episode).
    if (!_cancelled) setState(() => _cancelled = true);
    widget.onPlayNext();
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
    _ring.dispose();
    _enter.dispose();
    _ad?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final lang = s.lang;
    final media = MediaQuery.of(context);
    final reduce = context.reduceMotion;
    final next = widget.next;
    final cliff = widget.finished.cliffhangerFor(lang);

    final ad = _ad;
    final bottomPad = math.max(media.padding.bottom, 16.0) + 8;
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
            padding: EdgeInsets.fromLTRB(20, media.padding.top + 12, 20, bottomPad),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: Pressable(
                    onTap: widget.onClose,
                    semanticLabel: s.close,
                    child: Container(
                      width: KSize.tapTarget,
                      height: KSize.tapTarget,
                      decoration: const BoxDecoration(color: Color(0x1FFFFFFF), shape: BoxShape.circle),
                      child: const Icon(Icons.close_rounded, color: Colors.white, size: 22),
                    ),
                  ),
                ),
                const SizedBox(height: 24),
                const Spacer(),
                Text(
                  s.episodeComplete(widget.finished.episodeNumber),
                  style: KText.caption.copyWith(
                    color: KahaniColors.video.primary,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.8,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  next == null ? s.allCaughtUp : (cliff.isNotEmpty ? cliff : widget.finished.titleFor(lang)),
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                  style: KText.display.copyWith(fontSize: 26, height: 34 / 26, color: Colors.white),
                ),
                const SizedBox(height: 6),
                Text(
                  next == null ? s.newEpisodeTomorrow : s.findOutNext,
                  style: KText.body.copyWith(fontSize: 14, color: const Color(0xD9FFFFFF)),
                ),
                const SizedBox(height: 20),
                if (next != null) ...[
                  _Rise(
                    animation: _enter,
                    reduce: reduce,
                    child: _NextCard(next: next, ring: _ring, counting: _counting, onTap: _playNext),
                  ),
                  const SizedBox(height: 20),
                ],
                Row(
                  children: [
                    Expanded(
                      flex: 10,
                      child: _OutlineButton(
                        label: _counting ? s.cancel : s.backToSeries,
                        onTap: _counting ? _cancel : _backToSeries,
                      ),
                    ),
                    if (next != null) ...[
                      const SizedBox(width: 10),
                      Expanded(
                        flex: 14,
                        child: Pressable(
                          onTap: _playNext,
                          semanticLabel: s.playNow,
                          child: Container(
                            height: KSize.buttonHeight,
                            decoration: BoxDecoration(
                              color: KahaniColors.light.primary,
                              borderRadius: BorderRadius.circular(KRadius.md),
                            ),
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 22),
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    s.playNow,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: KText.bodyStrong.copyWith(color: Colors.white),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                if (widget.onShare != null) ...[
                  const SizedBox(height: 20),
                  _StatusPrompt(title: s.lovedItStatus, subtitle: s.statusTargets, onTap: _share),
                ],
                if (ad != null) ...[
                  // Clear gap so a tap meant for the buttons never lands on the ad.
                  const SizedBox(height: _SponsoredCard.gap),
                  FadeTransition(
                    opacity: _enter,
                    child: _SponsoredCard(ad: ad, label: s.sponsored),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );

    return Theme(
      data: Theme.of(context).copyWith(extensions: const [KahaniColors.video]),
      child: Stack(
        fit: StackFit.expand,
        children: [
          const ColoredBox(color: Colors.black),
          // Soft still of the finished episode behind a 72% black veil: a tiny
          // decode stretched to full screen reads as blurred, with no blur pass
          // on every frame of the countdown (slow GPUs).
          KImage(widget.finished.poster, seed: widget.finished.id, cacheWidth: 48),
          const ColoredBox(color: Color(0xB8000000)),
          DefaultTextStyle.merge(
            style: const TextStyle(color: Colors.white),
            child: content,
          ),
        ],
      ),
    );
  }
}

class _Rise extends StatelessWidget {
  const _Rise({required this.animation, required this.reduce, required this.child});
  final Animation<double> animation;
  final bool reduce;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final curved = CurvedAnimation(parent: animation, curve: KMotion.easeOut);
    if (reduce) return FadeTransition(opacity: curved, child: child);
    return FadeTransition(
      opacity: curved,
      child: SlideTransition(
        position: Tween(begin: const Offset(0, 0.15), end: Offset.zero).animate(curved),
        child: child,
      ),
    );
  }
}

class _NextCard extends StatelessWidget {
  const _NextCard({required this.next, required this.ring, required this.counting, required this.onTap});

  final Episode next;
  final AnimationController ring;
  final bool counting;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return Pressable(
      onTap: onTap,
      scale: 0.97,
      semanticLabel: '${s.upNextEpisode(next.episodeNumber)} ${next.titleFor(s.lang)}',
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: const Color(0x1AFFFFFF),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: const Color(0x2EFFFFFF)),
        ),
        child: Row(
          children: [
            SizedBox(
              width: 96,
              height: 140,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    KImage(next.poster, seed: next.id, cacheWidth: (96 * dpr).round()),
                    Positioned(right: 6, bottom: 6, child: KBadge(formatDuration(next.duration))),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    s.upNextEpisode(next.episodeNumber),
                    style: KText.caption.copyWith(
                      fontSize: 12,
                      color: const Color(0xCCFFFFFF),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    next.titleFor(s.lang),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: KText.heading.copyWith(color: Colors.white),
                  ),
                  AnimatedSize(
                    duration: KMotion.base,
                    curve: KMotion.easeOut,
                    child: counting
                        ? Padding(
                            padding: const EdgeInsets.only(top: 12),
                            child: AnimatedBuilder(
                              animation: ring,
                              builder: (context, _) {
                                final left = (KMotion.autoplay.inMilliseconds * (1 - ring.value) / 1000).ceil();
                                final sec = left.clamp(1, KMotion.autoplay.inSeconds);
                                return Row(
                                  children: [
                                    _Ring(value: ring.value),
                                    const SizedBox(width: 8),
                                    Flexible(
                                      child: Text(
                                        s.playingIn(sec),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: KText.caption.copyWith(color: Colors.white, fontWeight: FontWeight.w400),
                                      ),
                                    ),
                                  ],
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

/// 22 px countdown ring: saffron arc filling over 3 s on a faint track.
/// No number inside: "Playing in N sec" beside it already says it.
class _Ring extends StatelessWidget {
  const _Ring({required this.value});
  final double value;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 22,
      height: 22,
      child: CustomPaint(painter: _RingPainter(value, KahaniColors.video.primary)),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter(this.value, this.color);
  final double value;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final r = Rect.fromLTWH(1.5, 1.5, size.width - 3, size.height - 3);
    canvas.drawArc(
      r,
      0,
      math.pi * 2,
      false,
      Paint()
        ..color = const Color(0x40FFFFFF)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3,
    );
    canvas.drawArc(
      r,
      -math.pi / 2,
      math.pi * 2 * value.clamp(0.0, 1.0),
      false,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 3,
    );
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.value != value || old.color != color;
}

class _OutlineButton extends StatelessWidget {
  const _OutlineButton({required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      semanticLabel: label,
      child: Container(
        height: KSize.buttonHeight,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(KRadius.md),
          border: Border.all(color: const Color(0x66FFFFFF), width: 1.5),
        ),
        alignment: Alignment.center,
        child: AnimatedSwitcher(
          duration: KMotion.base,
          child: Text(
            label,
            key: ValueKey(label),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: KText.bodyStrong.copyWith(color: Colors.white),
          ),
        ),
      ),
    );
  }
}

/// "Loved it? Share it": the app logos people recognise at a glance
/// (WhatsApp, Instagram, Facebook, Telegram, +more). Opens the share sheet.
class _StatusPrompt extends StatelessWidget {
  const _StatusPrompt({required this.title, required this.subtitle, required this.onTap});
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  static const _card = Color(0xFF1C1C1F);
  static const _brands = [ShareBrand.whatsapp, ShareBrand.instagram, ShareBrand.facebook, ShareBrand.telegram];

  @override
  Widget build(BuildContext context) {
    const badge = 34.0;
    const step = 24.0; // overlap: each badge sits 10 dp over the previous one
    return Pressable(
      onTap: onTap,
      scale: 0.97,
      semanticLabel: '$title. $subtitle',
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
        decoration: BoxDecoration(
          color: _card,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: const Color(0x1FFFFFFF)),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: KText.bodyStrong.copyWith(color: Colors.white),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: KText.caption.copyWith(
                      fontSize: 12,
                      color: const Color(0xB3FFFFFF),
                      fontWeight: FontWeight.w400,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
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
                          color: const Color(0xFF3A3A3F),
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

/// Small native ad (Google's small template, white, rounded by the template
/// itself), labelled SPONSORED. Not clipped: the template draws AdChoices in
/// its corner. Size follows Google's small-template guidance (min 320 x 90).
class _SponsoredCard extends StatelessWidget {
  const _SponsoredCard({required this.ad, required this.label});
  final NativeAd ad;
  final String label;

  /// Space between the buttons above and the ad.
  static const gap = 32.0;

  /// Template height: above Google's 90 minimum so no asset gets squeezed.
  static const height = 112.0;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 6),
          child: Text(label, style: KText.label.copyWith(color: const Color(0x99FFFFFF))),
        ),
        // Wider than the gutters allow on very narrow phones: keep 320.
        SizedBox(
          height: height,
          child: LayoutBuilder(
            builder: (context, box) {
              final w = math.min(400.0, math.max(box.maxWidth, 320.0));
              return OverflowBox(
                minWidth: w,
                maxWidth: w,
                child: AdWidget(ad: ad),
              );
            },
          ),
        ),
      ],
    );
  }
}
