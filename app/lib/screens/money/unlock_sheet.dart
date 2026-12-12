// Screen 10 — Unlock (design `Unlock`, Jump Cut).
//
// A locked episode: the dimmed episode poster fills the screen behind a dark
// stage sheet (it opens over video). The sheet shows the poster under a veil
// and a lock, the story thread of the parts this unlock opens, and two ways
// in: watch a rewarded ad (free; one ad unlocks this part and the next
// ad-locked ones, AppConfig.adUnlockEpisodes in total) or get Premium.
//
// Seal Break: when the ad is earned the lock springs open, the veil wipes off
// the poster and the fanned parts, the title turns into "3 parts unlocked",
// and the sheet closes on its own (no toast: the sheet is the celebration).
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter/semantics.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../app/routes.dart';
import '../../config.dart';
import '../../design/widgets/widgets.dart';
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../services/ad_service.dart';
import '../../services/analytics.dart';
import '../../services/premium_service.dart';
import '../../services/video_pool.dart';
import '../../state/access.dart';
import '../../state/catalog.dart';

/// Shows the locked-episode sheet (screen 10). Completes with true if the
/// episode is playable afterwards (unlocked with an ad, or Premium bought).
Future<bool> showUnlockSheet(BuildContext context, {required String episodeId}) async {
  final ep = context.read<Catalog>().episodeById(episodeId);
  if (ep == null) return false;
  final access = context.read<AccessController>();
  if (access.canPlay(ep)) return true;
  if (access.gate(ep) == Gate.hidden) return false;
  final series = context.read<Catalog>().seriesOf(ep);
  final poster = ep.poster.isNotEmpty ? ep.poster : (series?.poster ?? '');
  final r = await Navigator.of(context, rootNavigator: true).push<bool>(
    _UnlockRoute(
      episode: ep,
      poster: poster,
      reduceMotion: context.reduceMotion,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    ),
  );
  return r ?? false;
}

/// Full-screen popup: the dimmed poster backdrop + a sliding dark sheet.
/// (Like `showKSheet`, but the backdrop is part of the design here.)
class _UnlockRoute extends PopupRoute<bool> {
  _UnlockRoute({required this.episode, required this.poster, required this.reduceMotion, required this.barrierLabel});

  final Episode episode;
  final String poster;
  final bool reduceMotion;

  @override
  final String? barrierLabel;

  @override
  Color? get barrierColor => null;

  @override
  bool get barrierDismissible => true;

  @override
  Duration get transitionDuration => KMotion.sheet;

  @override
  Duration get reverseTransitionDuration => KMotion.base;

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) {
    final fade = CurvedAnimation(parent: animation, curve: KMotion.easeOut, reverseCurve: Curves.easeIn);
    final slide = CurvedAnimation(parent: animation, curve: KMotion.overshoot, reverseCurve: Curves.easeInCubic);
    Widget sheet = KBottomSheet(
      dark: true,
      onDismiss: () => Navigator.of(context).maybePop(false),
      child: UnlockSheet(episodeId: episode.id),
    );
    sheet = reduceMotion
        ? FadeTransition(opacity: fade, child: sheet)
        : SlideTransition(
            position: Tween(begin: const Offset(0, 1), end: Offset.zero).animate(slide),
            child: sheet,
          );
    return Material(
      type: MaterialType.transparency,
      child: Stack(
        fit: StackFit.expand,
        children: [
          FadeTransition(
            opacity: fade,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => Navigator.of(context).maybePop(false),
              child: Semantics(
                label: barrierLabel,
                button: true,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    const ColoredBox(color: Colors.black),
                    KImage(
                      poster,
                      seed: episode.seriesId,
                      cacheWidth: KImage.cacheWidthFor(context, MediaQuery.sizeOf(context).width),
                    ),
                    // The video's veil (72 %) under the sheet barrier (55 %).
                    const ColoredBox(color: Color(0xDE000000)),
                  ],
                ),
              ),
            ),
          ),
          Positioned.fill(child: sheet),
        ],
      ),
    );
  }
}

/// The sheet body (inside the sheet chrome). Always a dark stage: it opens
/// over the video.
class UnlockSheet extends StatefulWidget {
  const UnlockSheet({super.key, required this.episodeId});

  final String episodeId;

  @override
  State<UnlockSheet> createState() => _UnlockSheetState();
}

enum _AdState { idle, showing, retrying }

class _UnlockSheetState extends State<UnlockSheet> with SingleTickerProviderStateMixin {
  _AdState _ad = _AdState.idle;
  String? _message;
  bool _openingPremium = false;
  Timer? _retryTimer;

  /// "Watch the full ad" → the ad card shakes.
  int _shake = 0;

  // ---- Seal Break -------------------------------------------------------
  static const _sealMs = 900;
  static const _sealReduceMs = 600;

  /// The Seal Break timeline (900 ms; 600 ms with reduce motion).
  late final AnimationController _seal =
      AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: _sealMs),
        )
        ..addListener(_onSealTick)
        ..addStatusListener(_onSealStatus);

  /// The ad was earned: the veil wipes, the lock opens.
  bool _sealing = false;

  /// Parts `unlockWithAd` opened (null until it resolves).
  List<String>? _unlockedIds;
  bool _preloaded = false;
  bool _closed = false;

  /// The ad batch as it was before the unlock (the sheet keeps showing it).
  List<Episode> _batchSnap = const [];

  @override
  void dispose() {
    _retryTimer?.cancel();
    _seal.dispose();
    super.dispose();
  }

  /// A rewarded ad can be shown now (debug builds without the ad SDK fake one).
  bool _adPlayable(AdService ads) => ads.rewardedReady || (!kReleaseMode && !ads.ready);

  void _close(bool result) {
    if (!mounted || _closed) return;
    _closed = true;
    Navigator.of(context).pop(result);
  }

  Future<void> _watchAd() async {
    if (_ad != _AdState.idle || _sealing) return;
    final s = S.of(context);
    final ads = context.read<AdService>();
    final access = context.read<AccessController>();
    if (!_adPlayable(ads)) {
      setState(() => _message = s.adNotReady);
      return;
    }
    setState(() {
      _ad = _AdState.showing;
      _message = null;
    });
    final earned = await ads.showRewarded(episodeId: widget.episodeId);
    if (!mounted) return;
    if (earned) {
      Analytics.I.adUnlock();
      _sealBreak(access);
      return;
    }
    final finishedNot = _adPlayable(ads);
    if (finishedNot) KHaptics.medium();
    setState(() {
      _ad = _AdState.idle;
      _message = finishedNot ? s.adNotFinished : s.adNotReady;
      if (finishedNot) _shake++;
    });
  }

  /// Seal Break (§7.3): the unlock is recorded in parallel with the reveal;
  /// nothing plays before it is recorded.
  void _sealBreak(AccessController access) {
    KHaptics.heavy();
    final reduce = context.reduceMotion;
    setState(() {
      _sealing = true;
      _message = null;
    });
    _seal.duration = Duration(milliseconds: reduce ? _sealReduceMs : _sealMs);
    _seal.forward(from: 0);
    access
        .unlockWithAd(widget.episodeId)
        .then(
          (ids) {
            if (!mounted) return;
            setState(() => _unlockedIds = ids);
            final s = S.of(context);
            final n = ids.length;
            unawaited(
              SemanticsService.sendAnnouncement(
                View.of(context),
                n > 1 ? s.unlockedPartsToast(n) : s.unlockedToast,
                Directionality.of(context),
              ),
            );
            _onSealTick();
            if (_seal.isCompleted) _finishSeal();
          },
          onError: (Object _) {
            if (!mounted) return;
            // Roll back: the veil wipes back over, the lock closes.
            _seal.stop();
            unawaited(_seal.animateBack(0, duration: const Duration(milliseconds: 280)));
            setState(() {
              _sealing = false;
              _ad = _AdState.idle;
              _message = S.of(context).somethingWrong;
            });
          },
        );
  }

  double get _sealMsNow => _seal.value * (_seal.duration?.inMilliseconds ?? _sealMs);

  void _onSealTick() {
    if (_preloaded || _unlockedIds == null || !_sealing) return;
    final reduce = _seal.duration?.inMilliseconds == _sealReduceMs;
    if (!reduce && _sealMsNow < 650) return;
    _preloaded = true;
    final ep = context.read<Catalog>().episodeById(widget.episodeId);
    try {
      context.read<VideoPool>().preloadEpisode(ep);
    } catch (_) {
      // No pool in this tree (previews): the player loads it.
    }
  }

  void _onSealStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && _unlockedIds != null) _finishSeal();
  }

  void _finishSeal() {
    if (!_sealing) return;
    _onSealTick();
    _close(true);
  }

  /// Asks the ad SDK to load again; the option turns on when it arrives.
  void _retryAd() {
    if (_ad != _AdState.idle) return;
    final ads = context.read<AdService>();
    setState(() {
      _ad = _AdState.retrying;
      _message = null;
    });
    // Not ready → showRewarded() only kicks off a new load and returns false.
    if (!_adPlayable(ads)) unawaited(ads.showRewarded());
    _retryTimer?.cancel();
    _retryTimer = Timer(const Duration(seconds: 5), () {
      if (!mounted) return;
      setState(() {
        _ad = _AdState.idle;
        if (!_adPlayable(context.read<AdService>())) _message = S.of(context).adNotReady;
      });
    });
  }

  Future<void> _getPremium() async {
    if (_openingPremium || _sealing) return;
    setState(() => _openingPremium = true);
    final premiumNow = await AppNav.openPremium(context);
    if (!mounted) return;
    setState(() => _openingPremium = false);
    final ep = context.read<Catalog>().episodeById(widget.episodeId);
    final playable = ep != null && context.read<AccessController>().canPlay(ep);
    if (premiumNow || playable) _close(true);
  }

  @override
  Widget build(BuildContext context) => KStage(child: Builder(builder: _build));

  Widget _build(BuildContext context) {
    final s = S.of(context);
    final c = context.colors;
    final catalog = context.watch<Catalog>();
    final access = context.watch<AccessController>();
    final premium = context.watch<PremiumService>();
    final ads = context.watch<AdService>();
    final ep = catalog.episodeById(widget.episodeId);
    if (ep == null) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 36),
        child: Text(
          s.episodeNotFound,
          textAlign: TextAlign.center,
          style: KText.body.copyWith(color: c.inkMuted),
        ),
      );
    }
    final series = catalog.seriesOf(ep);
    final gate = access.gate(ep);
    final sub = gate == Gate.premiumOnly
        ? (access.isExclusive(ep) ? s.unlockExclusiveSub : s.unlockPremiumSub)
        : s.unlockSub;
    // Never for Premium-only episodes (incl. exclusive series).
    final adOption = gate == Gate.adOrPremium || _sealing;
    // The parts this one ad opens (fewer near the end of the series).
    // (Snapshot while sealing: once unlocked, the batch is no longer locked.)
    final batch = _sealing ? _batchSnap : (adOption ? access.adBatch(ep) : const <Episode>[]);
    if (!_sealing) _batchSnap = batch;
    final adParts = adOption ? math.max(1, batch.length) : 1;
    final adReady = _adPlayable(ads) && _ad != _AdState.retrying;
    final monthly = premium.plan(PlanPeriod.monthly);
    final yearly = premium.plan(PlanPeriod.yearly);
    // No store price (web, offline): a chevron rather than "₹—/mo". Demo
    // mode shows the demo price so the sheet has its real feel.
    final price = monthly?.price ?? yearly?.monthlyEquivalent ?? (premium.isDemo ? AppConfig.demoPrices.monthly : null);
    String posterOf(Episode e) => e.poster.isNotEmpty ? e.poster : (series?.poster ?? '');

    // The story thread: one stop per part this ad opens, or the
    // Premium-only parts from here (a thread needs at least two stops).
    final stops = <ThreadStop>[
      if (adOption)
        for (final e in batch) ThreadStop(label: s.partN(partNumberOf(e)), state: SpineState.ad)
      else
        for (final e
            in catalog
                .episodesOf(ep.seriesId)
                .where((e) => e.episodeNumber >= ep.episodeNumber && access.gate(e) == Gate.premiumOnly)
                .take(3))
          ThreadStop(label: s.partN(partNumberOf(e)), state: SpineState.premium),
    ];
    final seriesTitle = series?.titleFor(s.lang) ?? '';
    final epLine = s.episodeLine(ep.episodeNumber, ep.titleFor(s.lang));
    final screenH = MediaQuery.sizeOf(context).height;
    final headerH = (screenH * 0.24).clamp(120.0, 180.0);
    final reduce = context.reduceMotion;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          _SealHeader(
            poster: posterOf(ep),
            height: headerH,
            sealing: _sealing,
            seal: _seal,
            premium: gate == Gate.premiumOnly && !_sealing,
            semanticLabel: s.dotJoin([epLine, s.lockedLabel]),
          ),
          if (stops.length >= 2)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
              child: StoryThread(stops: stops, animate: !reduce),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 14, 4, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (seriesTitle.isNotEmpty)
                  Text(
                    seriesTitle.toUpperCase(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: KText.forText(
                      KText.kickerSmall.copyWith(
                        color: c.inkMuted,
                        // Devanagari is never letter-spaced.
                        letterSpacing: KText.hasDevanagari(seriesTitle) ? 0 : null,
                      ),
                      seriesTitle,
                      minHeight: 1.45,
                    ),
                  ),
                const SizedBox(height: 4),
                Text(
                  epLine,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: KText.forText(KText.bodyStrong.copyWith(color: c.ink), epLine),
                ),
                _TitleArea(seal: _seal, count: _unlockedIds?.length, reduce: reduce),
                const SizedBox(height: 4),
                Text(
                  sub,
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                  style: KText.forText(KText.body.copyWith(fontSize: 14, height: 20 / 14, color: c.inkMuted), sub),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          if (adOption) ...[
            ShakeX(
              trigger: _shake,
              child: _AdOption(
                posters: [for (final e in batch.take(3)) posterOf(e)],
                fallbackPoster: posterOf(ep),
                seal: _seal,
                sealing: _sealing,
                title: adParts > 1 ? s.watchOneAd : s.watchShortAd,
                subtitle: !adReady && !_sealing
                    ? s.adNotReady
                    : adParts > 1
                    ? s.unlockNextPartsFree(adParts)
                    : s.unlockEpisodeFree(ep.episodeNumber),
                trailing: adReady || _sealing ? s.freeBadge : s.retry,
                ready: adReady || _sealing,
                busy: _ad != _AdState.idle && !_sealing,
                onTap: _sealing ? null : (adReady ? _watchAd : _retryAd),
              ),
            ),
            _InlineMessage(text: _message),
            const SizedBox(height: 12),
          ] else
            _InlineMessage(text: _message),
          if (premium.available && !premium.isPremium) ...[
            _PremiumOption(
              title: s.getPremium,
              subtitle: s.allEpisodesNoAds,
              price: price == null ? null : s.perMonth(price),
              busy: _openingPremium,
              onTap: _sealing ? null : _getPremium,
            ),
            const SizedBox(height: 6),
          ],
          if (!adOption && !premium.available)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                s.premiumUnavailable,
                textAlign: TextAlign.center,
                style: KText.caption.copyWith(color: c.inkMuted),
              ),
            ),
          Center(
            child: Pressable(
              onTap: _sealing ? null : () => _close(false),
              semanticLabel: s.notNow,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48, minWidth: 120),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Center(
                    widthFactor: 1,
                    child: Text(s.notNow, style: KText.bodyStrong.copyWith(color: c.inkMuted)),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Inline error / hint under the ad option (no toasts; stays until the next
/// action).
class _InlineMessage extends StatelessWidget {
  const _InlineMessage({required this.text});

  final String? text;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return AnimatedSize(
      duration: KMotion.base,
      curve: KMotion.easeOut,
      alignment: Alignment.topCenter,
      child: text == null
          ? const SizedBox(width: double.infinity)
          : Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  text!,
                  textAlign: TextAlign.center,
                  style: KText.caption.copyWith(color: c.danger),
                ),
              ),
            ),
    );
  }
}

/// The locked poster (radius 20) under a veil with a lock in a 72 dp disc.
/// It settles from 1.04 as the sheet arrives; on Seal Break the shackle
/// springs open (0–220 ms) and the veil wipes off left → right.
class _SealHeader extends StatelessWidget {
  const _SealHeader({
    required this.poster,
    required this.height,
    required this.sealing,
    required this.seal,
    required this.premium,
    required this.semanticLabel,
  });

  final String poster;
  final double height;
  final bool sealing;
  final Animation<double> seal;
  final bool premium;
  final String semanticLabel;

  @override
  Widget build(BuildContext context) {
    final reduce = context.reduceMotion;
    final lockColor = premium ? context.colors.gold : Colors.white;
    return Semantics(
      label: semanticLabel,
      image: true,
      excludeSemantics: true,
      child: SizedBox(
        height: height,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(KRadius.lg),
          child: Stack(
            fit: StackFit.expand,
            children: [
              VeilReveal(
                locked: !sealing,
                showLock: false,
                child: TweenAnimationBuilder<double>(
                  tween: Tween(begin: reduce ? 1 : 1.04, end: 1),
                  duration: KMotion.sheet,
                  curve: Curves.easeOutCubic,
                  builder: (context, k, child) => k == 1 ? child! : Transform.scale(scale: k, child: child),
                  child: KImage(
                    poster,
                    alignment: const Alignment(0, -0.44),
                    cacheWidth: KImage.cacheWidthFor(context, MediaQuery.sizeOf(context).width),
                  ),
                ),
              ),
              Center(
                child: AnimatedBuilder(
                  animation: seal,
                  builder: (context, _) {
                    final ms = seal.value * (reduce ? 600 : 900);
                    // Shackle 0–220 ms; the lock fades with the wipe (220–500).
                    final open = reduce ? 0.0 : (ms / 220).clamp(0.0, 1.0);
                    final alpha = reduce ? 1 - (ms / 160).clamp(0.0, 1.0) : 1 - ((ms - 220) / 280).clamp(0.0, 1.0);
                    if (alpha <= 0) return const SizedBox.shrink();
                    return Container(
                      width: 72,
                      height: 72,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(shape: BoxShape.circle, color: Color.fromRGBO(0, 0, 0, 0.35 * alpha)),
                      child: AnimatedLockGlyph(
                        open: sealing,
                        progress: open,
                        size: 44,
                        color: lockColor.withValues(alpha: alpha),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "Unlock this episode" (Rozha), which crossfades at 600 ms of the Seal
/// Break into the big unlocked count: "3 parts unlocked".
class _TitleArea extends StatelessWidget {
  const _TitleArea({required this.seal, required this.count, required this.reduce});

  final Animation<double> seal;
  final int? count;
  final bool reduce;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.colors;
    return AnimatedBuilder(
      animation: seal,
      builder: (context, _) {
        final n = count;
        final done = n != null && (reduce || seal.value >= 600 / 900);
        final Widget child = done
            ? Row(
                key: const ValueKey('unlocked'),
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  KDisplayText(
                    '$n',
                    maxLines: 1,
                    semanticsLabel: s.dotJoin(['$n', s.partsUnlocked(n)]),
                    style: KText.numeral.copyWith(color: c.ink),
                  ),
                  const SizedBox(width: 10),
                  Flexible(
                    child: ExcludeSemantics(
                      child: KDisplayText(s.partsUnlocked(n), maxLines: 2, style: KText.cliff.copyWith(color: c.ink)),
                    ),
                  ),
                ],
              )
            : Align(
                key: const ValueKey('title'),
                alignment: AlignmentDirectional.bottomStart,
                child: Semantics(
                  header: true,
                  child: KDisplayText(s.unlockTitle, maxLines: 2, style: KText.cliff.copyWith(color: c.ink)),
                ),
              );
        return ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 62),
          child: AnimatedSwitcher(
            duration: reduce ? KMotion.micro : const Duration(milliseconds: 260),
            switchInCurve: KMotion.emphasized,
            switchOutCurve: Curves.easeIn,
            transitionBuilder: (child, anim) {
              final incoming = child.key == const ValueKey('unlocked');
              return FadeTransition(
                opacity: anim,
                child: reduce
                    ? child
                    : SlideTransition(
                        position: Tween(begin: Offset(0, incoming ? 0.16 : -0.12), end: Offset.zero).animate(anim),
                        child: child,
                      ),
              );
            },
            layoutBuilder: (current, previous) =>
                Stack(alignment: AlignmentDirectional.bottomStart, children: [...previous, ?current]),
            child: child,
          ),
        );
      },
    );
  }
}

/// "Watch one ad · FREE": primarySoft card with a primary border and the
/// fanned parts this ad opens (each under its own veil). On Seal Break the
/// fan spreads (-44 / 0 / +44, 60 ms apart) while each veil wipes off.
class _AdOption extends StatelessWidget {
  const _AdOption({
    required this.posters,
    required this.fallbackPoster,
    required this.seal,
    required this.sealing,
    required this.title,
    required this.subtitle,
    required this.trailing,
    required this.ready,
    required this.busy,
    required this.onTap,
  });

  final List<String> posters;
  final String fallbackPoster;
  final AnimationController seal;
  final bool sealing;
  final String title;
  final String subtitle;
  final String trailing;
  final bool ready;
  final bool busy;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final list = posters.isEmpty ? [fallbackPoster] : posters;
    return Pressable(
      onTap: busy ? null : onTap,
      strongHaptic: true,
      scale: KMotion.cardPressScale,
      semanticLabel: '$title. $subtitle',
      child: AnimatedContainer(
        duration: KMotion.base,
        curve: KMotion.easeOut,
        constraints: const BoxConstraints(minHeight: 96),
        decoration: BoxDecoration(
          color: ready ? c.primarySoft : c.surfaceRaised,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: ready ? c.primary : c.border, width: 1.5),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(16.5),
          child: Stack(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 0, 14, 0),
                child: Row(
                  children: [
                    _Fan(posters: list, seal: seal, sealing: sealing, ring: ready ? c.primarySoft : c.surfaceRaised),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: KText.forText(KText.bodyStrong.copyWith(color: c.ink), title),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              subtitle,
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                              style: KText.forText(KText.caption.copyWith(color: c.inkMuted), subtitle),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    if (ready)
                      KBadge(trailing, tone: KBadgeTone.primary)
                    else
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.refresh_rounded, size: 18, color: c.primary),
                          const SizedBox(width: 4),
                          Text(
                            trailing,
                            style: KText.caption.copyWith(fontWeight: FontWeight.w700, color: c.primary),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
              if (busy) const Positioned(left: 0, right: 0, bottom: 0, child: EmberSweep(height: 2)),
            ],
          ),
        ),
      ),
    );
  }
}

/// Up to three 36×64 part thumbs fanned (-6° / 0 / +6°, 16 dp overlap),
/// each under a veil.
class _Fan extends StatelessWidget {
  const _Fan({required this.posters, required this.seal, required this.sealing, required this.ring});

  final List<String> posters;
  final Animation<double> seal;
  final bool sealing;
  final Color ring;

  static const _w = 36.0, _h = 64.0;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final reduce = context.reduceMotion;
    final n = posters.length;
    // Slot per thumb: -1 left, 0 centre, 1 right. Centre is drawn last.
    final slots = switch (n) {
      1 => const [0],
      2 => const [-1, 1],
      _ => const [-1, 1, 0],
    };
    final order = switch (n) {
      1 => const [0],
      2 => const [0, 1],
      _ => const [0, 2, 1],
    };
    final cacheW = KImage.cacheWidthFor(context, _w);
    return ExcludeSemantics(
      child: SizedBox(
        // One part needs no fan room; three spread to the full 124 dp.
        width: n == 1 ? 60 : 124,
        height: 96,
        child: AnimatedBuilder(
          animation: seal,
          builder: (context, _) {
            final ms = seal.value * (reduce ? 600 : 900);
            return Stack(
              clipBehavior: Clip.none,
              children: [
                for (final i in order)
                  Builder(
                    builder: (context) {
                      final slot = slots[i];
                      // 120–600 ms, 60 ms apart (left, centre, right).
                      final start = 120 + 60 * (slot + 1);
                      final t = !sealing && seal.value == 0
                          ? 0.0
                          : reduce
                          ? (ms / 160).clamp(0.0, 1.0)
                          : KMotion.emphasized.transform(((ms - start) / 360).clamp(0.0, 1.0));
                      final spread = n == 2 ? 14.0 : 20.0;
                      final dx = slot * (spread + (44 - spread) * (reduce ? 0 : t));
                      return Positioned(
                        left: (n == 1 ? 12 : 44) + dx,
                        top: 16,
                        width: _w,
                        height: _h,
                        child: Transform.rotate(
                          angle: slot * 6 * math.pi / 180,
                          child: DecoratedBox(
                            position: DecorationPosition.foreground,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(color: ring, width: 1.5),
                            ),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(6),
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  KImage(posters[i], cacheWidth: cacheW),
                                  if (t < 1)
                                    reduce
                                        ? ColoredBox(color: c.veil.withValues(alpha: c.veil.a * (1 - t)))
                                        : ClipRect(
                                            child: Align(
                                              alignment: Alignment.centerRight,
                                              widthFactor: 1 - t,
                                              child: ColoredBox(color: c.veil, child: const SizedBox.expand()),
                                            ),
                                          ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// "Get Premium · ₹199/mo" (stage-black card, gold border, gold crown tile).
class _PremiumOption extends StatelessWidget {
  const _PremiumOption({
    required this.title,
    required this.subtitle,
    required this.price,
    required this.busy,
    required this.onTap,
  });

  final String title;
  final String subtitle;

  /// Null when the store has no price: a gold chevron stands in.
  final String? price;
  final bool busy;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Pressable(
      onTap: busy ? null : onTap,
      scale: KMotion.cardPressScale,
      semanticLabel: price == null ? '$title. $subtitle' : '$title. $subtitle. $price',
      child: Container(
        constraints: const BoxConstraints(minHeight: 80),
        padding: const EdgeInsets.fromLTRB(18, 12, 16, 12),
        decoration: BoxDecoration(
          color: KAccent.stageBlack,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: c.gold, width: 1.5),
        ),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(color: c.gold, borderRadius: BorderRadius.circular(12)),
              alignment: Alignment.center,
              child: CrownIcon(size: 24, color: c.onGold),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: KText.forText(KText.bodyStrong.copyWith(color: Colors.white), title),
                  ),
                  Text(
                    subtitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: KText.forText(KText.caption.copyWith(color: c.inkMuted), subtitle),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            if (busy)
              const SizedBox(width: 28, child: EmberSweep(height: 2))
            else if (price == null)
              Icon(Icons.chevron_right_rounded, size: 22, color: c.gold)
            else
              Flexible(
                flex: 0,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 110),
                  child: Text(
                    price!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.end,
                    style: KText.bodyStrong.copyWith(color: c.gold),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
