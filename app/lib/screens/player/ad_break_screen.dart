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

/// Gold is reserved for Premium: here only "Watch without ads · Premium",
/// so the way out of ads stands apart from the ad itself.
const _premiumGold = KAccent.goldOnBlack;
const _skipAfter = 5;

enum _Phase { interstitial, waitingNative, native }

/// Screen 09 — ad break between episodes (never mid-story). Pure black.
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
  Timer? _loadTimeout;
  late final AnimationController _skip = AnimationController(
    vsync: this,
    duration: const Duration(seconds: _skipAfter),
  );

  @override
  void initState() {
    super.initState();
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
      child: Theme(
        // Always black: token-driven widgets use the video palette.
        data: Theme.of(context).copyWith(extensions: const [KahaniColors.video]),
        child: AnimatedBuilder(
          animation: _skip,
          builder: (context, _) {
            final canSkip = _skip.isCompleted;
            return PopScope(
              canPop: canSkip || _done,
              child: Scaffold(
                backgroundColor: Colors.black,
                body: !showFallback
                    ? const SizedBox.expand()
                    : AnimatedOpacity(
                        opacity: 1,
                        duration: KMotion.base,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Padding(
                              padding: EdgeInsets.fromLTRB(KSpace.gutter, media.padding.top + 8, KSpace.gutter, 12),
                              child: Row(
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: const Color(0x29FFFFFF),
                                      borderRadius: BorderRadius.circular(KRadius.xs),
                                    ),
                                    child: Text(
                                      s.adBadge,
                                      style: KText.caption.copyWith(color: Colors.white, fontWeight: FontWeight.w600),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      s.shortBreak,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      // Slightly tight so the English line fits beside "Skip in 5" on 390 pt.
                                      style: KText.caption.copyWith(
                                        color: Colors.white,
                                        fontWeight: FontWeight.w600,
                                        letterSpacing: -0.15,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  _SkipButton(
                                    label: canSkip
                                        ? s.skipAd
                                        : s.skipIn((_skipAfter * (1 - _skip.value)).ceil().clamp(1, _skipAfter)),
                                    onTap: canSkip ? _finish : null,
                                  ),
                                ],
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
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(KRadius.full),
                                    child: SizedBox(
                                      height: 4,
                                      child: LinearProgressIndicator(
                                        value: _skip.value,
                                        backgroundColor: const Color(0x33FFFFFF),
                                        color: Colors.white,
                                      ),
                                    ),
                                  ),
                                  if (next != null) ...[
                                    const SizedBox(height: KSpace.s3),
                                    Row(
                                      children: [
                                        SizedBox(
                                          width: 52,
                                          height: 72,
                                          child: ClipRRect(
                                            borderRadius: BorderRadius.circular(10),
                                            child: KImage(
                                              next.poster,
                                              seed: next.id,
                                              cacheWidth: (52 * media.devicePixelRatio).round(),
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: KSpace.s3),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                s.upNextLower(next.episodeNumber),
                                                style: KText.caption.copyWith(
                                                  fontSize: 12,
                                                  color: const Color(0xBFFFFFFF),
                                                  fontWeight: FontWeight.w400,
                                                ),
                                              ),
                                              Text(
                                                next.titleFor(s.lang),
                                                maxLines: 2,
                                                overflow: TextOverflow.ellipsis,
                                                style: KText.bodyStrong.copyWith(color: Colors.white),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                  if (premium.available && !premium.isPremium) ...[
                                    const SizedBox(height: KSpace.s3),
                                    Pressable(
                                      onTap: _goPremium,
                                      semanticLabel: s.watchWithoutAds,
                                      child: Container(
                                        height: 48,
                                        padding: const EdgeInsets.symmetric(horizontal: KSpace.s4),
                                        decoration: BoxDecoration(
                                          color: _premiumGold,
                                          borderRadius: BorderRadius.circular(KRadius.md),
                                        ),
                                        child: Row(
                                          mainAxisAlignment: MainAxisAlignment.center,
                                          children: [
                                            const CrownIcon(size: 18, color: Color(0xFF111113)),
                                            const SizedBox(width: 8),
                                            Flexible(
                                              child: Text(
                                                s.watchWithoutAds,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: KText.bodyStrong.copyWith(
                                                  fontSize: 14,
                                                  color: const Color(0xFF111113),
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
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
            );
          },
        ),
      ),
    );
  }
}

class _SkipButton extends StatelessWidget {
  const _SkipButton({required this.label, this.onTap});
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    return Pressable(
      onTap: onTap,
      semanticLabel: label,
      child: AnimatedContainer(
        duration: KMotion.base,
        height: KSize.chipHeight,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          color: enabled ? Colors.white : const Color(0x24FFFFFF),
          borderRadius: BorderRadius.circular(KRadius.full),
        ),
        alignment: Alignment.center,
        child: Text(
          label,
          style: KText.caption.copyWith(
            color: enabled ? const Color(0xFF111113) : Colors.white,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

/// The 9:16 area: the native ad centred on a dark card, or a shimmer
/// while it loads (never a spinner).
class _AdArea extends StatelessWidget {
  const _AdArea({required this.ad});
  final NativeAd? ad;

  @override
  Widget build(BuildContext context) {
    // The card hugs the 320 px medium ad (plus padding) instead of filling
    // the screen with an empty box.
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 344),
        child: Container(
          // Darker than the skeleton (0xFF1C1C1F) and with a hairline edge,
          // so the card and its loading shimmer both read on black.
          decoration: BoxDecoration(
            color: const Color(0xFF111113),
            borderRadius: BorderRadius.circular(KRadius.lg),
            border: Border.all(color: const Color(0x1FFFFFFF)),
          ),
          clipBehavior: Clip.antiAlias,
          alignment: Alignment.center,
          padding: const EdgeInsets.all(KSpace.s3),
          child: AnimatedSwitcher(
            duration: KMotion.base,
            child: ad == null
                ? Theme(
                    key: const ValueKey('loading'),
                    // Shimmer picks its greys from the brightness: dark on black.
                    data: Theme.of(context).copyWith(brightness: Brightness.dark),
                    child: const Stack(
                      alignment: Alignment.center,
                      children: [
                        Shimmer(child: Skeleton(height: 320)),
                        // A muted glyph so the loading card never reads as empty.
                        Icon(Icons.play_circle_outline_rounded, size: 44, color: Color(0x47FFFFFF)),
                      ],
                    ),
                  )
                : SizedBox(
                    key: const ValueKey('ad'),
                    height: 320,
                    width: double.infinity,
                    child: AdWidget(ad: ad!),
                  ),
          ),
        ),
      ),
    );
  }
}
