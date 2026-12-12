import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../app/routes.dart';
import '../../design/widgets/widgets.dart';
import '../../l10n/strings.dart';
import '../../services/ad_service.dart';
import '../../services/premium_service.dart';
import '../../state/catalog.dart';

/// Seconds before the native fallback can be skipped. Gold is reserved for
/// Premium: here only "Watch without ads · Premium", so the way out of ads
/// stands apart from the ad itself.
const _skipAfter = 5;

enum _Phase { interstitial, waitingNative, native }

/// Screen 09 — ad break between episodes (never mid-story). A dark stage.
///
/// Shows the AdMob interstitial; if none is loaded it falls back to a
/// medium native ad with "Skip in 5". With no ad at all it closes at once.
/// Always pops when done so the player continues.
class AdBreakScreen extends StatefulWidget {
  const AdBreakScreen({super.key, required this.nextEpisodeId, this.previewFallback = false});

  /// Episode that plays after the break ("Up next" card).
  final String nextEpisodeId;

  /// Design QA only: show the fallback layout (native-ad slot loading)
  /// without requesting any ad.
  final bool previewFallback;

  @override
  State<AdBreakScreen> createState() => _AdBreakScreenState();
}

class _AdBreakScreenState extends State<AdBreakScreen> with SingleTickerProviderStateMixin {
  _Phase _phase = _Phase.interstitial;
  NativeAd? _ad;
  bool _done = false;
  bool _canSkip = false;
  Timer? _loadTimeout;
  late final AnimationController _skip = AnimationController(
    vsync: this,
    duration: const Duration(seconds: _skipAfter),
  );

  @override
  void initState() {
    super.initState();
    _skip.addStatusListener((st) {
      if (st != AnimationStatus.completed || !mounted || _canSkip) return;
      KHaptics.light();
      setState(() => _canSkip = true);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _start());
  }

  Future<void> _start() async {
    if (widget.previewFallback) {
      setState(() => _phase = _Phase.waitingNative);
      unawaited(_skip.forward());
      return;
    }
    final ads = context.read<AdService>();
    final shown = await ads.showInterstitial();
    if (!mounted) return;
    if (shown) return _finish();
    final ad = ads.createNativeAd(
      templateType: TemplateType.medium,
      onLoaded: (_) {
        _loadTimeout?.cancel();
        if (!mounted || _done) return;
        setState(() => _phase = _Phase.native);
        _skip.forward();
      },
      onFailed: () {
        _ad = null;
        _finish();
      },
    );
    if (ad == null) return _finish();
    _ad = ad;
    setState(() => _phase = _Phase.waitingNative);
    // Don't hold the story hostage to a slow ad network.
    _loadTimeout = Timer(const Duration(seconds: 4), () {
      if (_phase == _Phase.waitingNative) _finish();
    });
  }

  void _finish() {
    if (_done || !mounted) return;
    _done = true;
    Navigator.of(context).pop();
  }

  Future<void> _goPremium() async {
    final premium = await AppNav.openPremium(context);
    if (premium && mounted) _finish();
  }

  @override
  void dispose() {
    _loadTimeout?.cancel();
    _skip.dispose();
    _ad?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final media = MediaQuery.of(context);
    final catalog = context.read<Catalog>();
    final premium = context.watch<PremiumService>();
    final next = catalog.episodeById(widget.nextEpisodeId);
    final showFallback = _phase != _Phase.interstitial;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      // Always a dark stage: token-driven widgets use the warm-dark palette.
      child: KStage(
        child: PopScope(
          canPop: _canSkip || _done,
          child: Scaffold(
            backgroundColor: Colors.black,
            body: !showFallback
                ? const SizedBox.expand()
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: EdgeInsets.fromLTRB(KSpace.gutter, media.padding.top + 4, KSpace.s3, 8),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: 56),
                          child: Row(
                            children: [
                              KBadge(s.adBadge, tone: KBadgeTone.gold),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  s.shortBreak,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: KText.forText(
                                    KText.caption.copyWith(color: const Color(0xCCFFFFFF)),
                                    s.shortBreak,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              _SkipControl(
                                progress: _skip,
                                canSkip: _canSkip,
                                skipLabel: s.skipAd,
                                waitLabel: s.skipIn,
                                onSkip: _finish,
                              ),
                            ],
                          ),
                        ),
                      ),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: KSpace.gutter),
                          child: _AdArea(ad: _phase == _Phase.native ? _ad : null),
                        ),
                      ),
                      Padding(
                        padding: EdgeInsets.fromLTRB(
                          KSpace.gutter,
                          KSpace.s4,
                          KSpace.gutter,
                          (media.padding.bottom + KSpace.s4).clamp(32.0, double.infinity),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            EmberProgress(listenable: _skip, height: 3, onVideo: true),
                            if (next != null) ...[
                              const SizedBox(height: KSpace.s4),
                              _UpNext(
                                poster: next.poster,
                                kicker: s.upNextLower(next.episodeNumber),
                                title: next.titleFor(s.lang),
                                progress: _skip,
                              ),
                            ],
                            if (premium.available && !premium.isPremium) ...[
                              const SizedBox(height: KSpace.s4),
                              Sheen(
                                maxRuns: 1,
                                borderRadius: BorderRadius.circular(KRadius.full),
                                child: KButton(
                                  label: s.watchWithoutAds,
                                  onTap: _goPremium,
                                  variant: KButtonVariant.gold,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}

/// Skip: for 5 s a 40 dp countdown ring with the seconds left (not
/// tappable); then it grows into a white "Skip ad ›" pill (220 ms
/// overshoot). The light haptic fires when it becomes available.
class _SkipControl extends StatelessWidget {
  const _SkipControl({
    required this.progress,
    required this.canSkip,
    required this.skipLabel,
    required this.waitLabel,
    required this.onSkip,
  });

  final AnimationController progress;
  final bool canSkip;
  final String skipLabel;
  final String Function(int sec) waitLabel;
  final VoidCallback onSkip;

  @override
  Widget build(BuildContext context) {
    final reduce = context.reduceMotion;
    final Widget child;
    if (!canSkip) {
      child = AnimatedBuilder(
        animation: progress,
        builder: (context, _) {
          final sec = (_skipAfter * (1 - progress.value)).ceil().clamp(1, _skipAfter);
          return Semantics(
            label: waitLabel(sec),
            liveRegion: true,
            child: ExcludeSemantics(
              child: SizedBox.square(
                dimension: KSize.tapTarget,
                child: Center(
                  child: CountdownRing(
                    progress: progress,
                    color: KAccent.emberOnVideo,
                    child: OdometerText('$sec', style: KText.countdown.copyWith(color: Colors.white)),
                  ),
                ),
              ),
            ),
          );
        },
      );
    } else {
      child = Pressable(
        onTap: onSkip,
        semanticLabel: skipLabel,
        child: Container(
          constraints: const BoxConstraints(minWidth: 112, minHeight: KSize.tapTarget),
          padding: const EdgeInsets.fromLTRB(18, 4, 12, 4),
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(KRadius.full)),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Flexible(
                child: Text(
                  skipLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: KText.forText(KText.bodyStrong.copyWith(color: const Color(0xFF17130F)), skipLabel),
                ),
              ),
              const Icon(Icons.chevron_right_rounded, size: 20, color: Color(0xFF17130F)),
            ],
          ),
        ),
      );
    }
    return AnimatedSize(
      duration: reduce ? Duration.zero : const Duration(milliseconds: 220),
      curve: KMotion.overshoot,
      alignment: Alignment.centerRight,
      child: KeyedSubtree(key: ValueKey(canSkip), child: child),
    );
  }
}

/// Up next: a 64x112 poster whose veil lifts (75 % → 20 % black) across the
/// 5 s break, "Up next · Episode N" and the title.
class _UpNext extends StatelessWidget {
  const _UpNext({required this.poster, required this.kicker, required this.title, required this.progress});
  final String poster;
  final String kicker;
  final String title;
  final Animation<double> progress;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(KRadius.sm),
          child: SizedBox(
            width: 64,
            height: 112,
            child: Stack(
              fit: StackFit.expand,
              children: [
                KImage(poster, cacheWidth: KImage.cacheWidthFor(context, 64)),
                AnimatedBuilder(
                  animation: progress,
                  builder: (context, _) =>
                      ColoredBox(color: Color.fromRGBO(0, 0, 0, 0.75 - 0.55 * progress.value.clamp(0.0, 1.0))),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: KSpace.s3),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                kicker,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: KText.forText(KText.caption.copyWith(color: const Color(0xB3FFFFFF)), kicker),
              ),
              const SizedBox(height: 2),
              Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: KText.forText(KText.heading.copyWith(color: Colors.white), title),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The 9:16 area: the native ad centred in a radius-20 frame with a
/// hairline edge, or a warm shimmer while it loads (never a spinner). The
/// ad itself is static: never transformed, faded or clipped by an animation.
class _AdArea extends StatelessWidget {
  const _AdArea({required this.ad});
  final NativeAd? ad;

  @override
  Widget build(BuildContext context) {
    // The frame hugs the 320 px medium ad (plus padding) instead of filling
    // the screen with an empty box.
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 344),
        child: Container(
          decoration: BoxDecoration(
            color: const Color(0xFF171513),
            borderRadius: BorderRadius.circular(KRadius.lg),
            border: Border.all(color: const Color(0x1FFFFFFF)),
          ),
          clipBehavior: Clip.antiAlias,
          alignment: Alignment.center,
          padding: const EdgeInsets.all(KSpace.s3),
          child: ad == null
              ? const Stack(
                  alignment: Alignment.center,
                  children: [
                    Shimmer(child: Skeleton(height: 320)),
                    // A muted glyph so the loading card never reads as empty.
                    Icon(Icons.play_circle_outline_rounded, size: 44, color: Color(0x47FFFFFF)),
                  ],
                )
              : SizedBox(
                  height: 320,
                  width: double.infinity,
                  child: AdWidget(ad: ad!),
                ),
        ),
      ),
    );
  }
}
