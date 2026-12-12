// Screen 10 — Unlock (design `Unlock`).
//
// A locked episode: the dimmed episode poster fills the screen with a lock
// and the episode line on top, and a sheet slides up (320 ms, small
// overshoot) with two ways in: watch a rewarded ad (free; one ad unlocks this
// part and the next ad-locked ones, AppConfig.adUnlockEpisodes in total) or
// get Premium.
import 'dart:async';

import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../app/routes.dart';
import '../../design/widgets/widgets.dart';
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../services/ad_service.dart';
import '../../services/analytics.dart';
import '../../services/premium_service.dart';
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

/// Full-screen popup: dimmed poster backdrop + lock header + sliding sheet.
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
    final s = S.of(context);
    final top = MediaQuery.paddingOf(context).top;
    final seriesTitle = AppNav.seriesOf(context, episode)?.titleFor(s.lang) ?? '';
    final fade = CurvedAnimation(parent: animation, curve: KMotion.easeOut, reverseCurve: Curves.easeIn);
    final slide = CurvedAnimation(parent: animation, curve: KMotion.overshoot, reverseCurve: Curves.easeInCubic);
    Widget sheet = KBottomSheet(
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
                    KImage(poster, seed: episode.seriesId),
                    const ColoredBox(color: Color(0x8C000000)), // rgba(0,0,0,.55)
                    // Static top scrim so the header reads on bright art.
                    Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      height: top + 160,
                      child: const DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [Color(0xB3000000), Color(0x00000000)],
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      top: top + 12,
                      left: KSpace.s5,
                      right: KSpace.s5,
                      child: _LockHeader(
                        series: seriesTitle,
                        text: s.episodeLine(episode.episodeNumber, episode.titleFor(s.lang)),
                      ),
                    ),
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

class _LockHeader extends StatelessWidget {
  const _LockHeader({required this.series, required this.text});

  final String series;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 64,
          height: 64,
          decoration: const BoxDecoration(color: Color(0x80000000), shape: BoxShape.circle),
          alignment: Alignment.center,
          child: Icon(Icons.lock_outline_rounded, size: 28, color: KahaniColors.light.gold),
        ),
        const SizedBox(height: 10),
        if (series.isNotEmpty) ...[
          Text(
            series.toUpperCase(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: KText.label.copyWith(letterSpacing: 0.6, color: const Color(0xCCFFFFFF)),
          ),
          const SizedBox(height: 2),
        ],
        Text(
          text,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: KText.caption.copyWith(
            fontSize: 15,
            height: 21 / 15,
            fontWeight: FontWeight.w600,
            color: Colors.white,
          ),
        ),
      ],
    );
  }
}

/// The sheet body (inside the sheet chrome).
class UnlockSheet extends StatefulWidget {
  const UnlockSheet({super.key, required this.episodeId});

  final String episodeId;

  @override
  State<UnlockSheet> createState() => _UnlockSheetState();
}

enum _AdState { idle, showing, retrying }

class _UnlockSheetState extends State<UnlockSheet> {
  _AdState _ad = _AdState.idle;
  String? _message;
  bool _openingPremium = false;
  Timer? _retryTimer;

  @override
  void dispose() {
    _retryTimer?.cancel();
    super.dispose();
  }

  /// A rewarded ad can be shown now (debug builds without the ad SDK fake one).
  bool _adPlayable(AdService ads) => ads.rewardedReady || (!kReleaseMode && !ads.ready);

  void _close(bool result, {String? toast}) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    Navigator.of(context).pop(result);
    if (toast != null && messenger != null) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(toast), duration: const Duration(seconds: 2)));
    }
  }

  Future<void> _watchAd() async {
    if (_ad != _AdState.idle) return;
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
      final ids = await access.unlockWithAd(widget.episodeId);
      _close(true, toast: ids.length > 1 ? s.unlockedPartsToast(ids.length) : s.unlockedToast);
      return;
    }
    setState(() {
      _ad = _AdState.idle;
      _message = _adPlayable(ads) ? s.adNotFinished : s.adNotReady;
    });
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
    if (_openingPremium) return;
    setState(() => _openingPremium = true);
    final premiumNow = await AppNav.openPremium(context);
    if (!mounted) return;
    setState(() => _openingPremium = false);
    final ep = context.read<Catalog>().episodeById(widget.episodeId);
    final playable = ep != null && context.read<AccessController>().canPlay(ep);
    if (premiumNow || playable) _close(true);
  }

  @override
  Widget build(BuildContext context) {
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
    final gate = access.gate(ep);
    final sub = gate == Gate.premiumOnly
        ? (access.isExclusive(ep) ? s.unlockExclusiveSub : s.unlockPremiumSub)
        : s.unlockSub;
    // Never for Premium-only episodes (incl. exclusive series).
    final adOption = gate == Gate.adOrPremium;
    // How many parts this one ad opens (fewer near the end of the series).
    final adParts = adOption ? access.adBatch(ep).length : 1;
    final adReady = _adPlayable(ads) && _ad != _AdState.retrying;
    final monthly = premium.plan(PlanPeriod.monthly);
    final yearly = premium.plan(PlanPeriod.yearly);
    // No store price (demo, web, offline): show a chevron rather than "₹—/mo".
    final price = monthly?.price ?? yearly?.monthlyEquivalent;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 36),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            s.unlockTitle,
            style: KText.title.copyWith(fontSize: 22, height: 30 / 22, fontWeight: FontWeight.w700, color: c.ink),
          ),
          const SizedBox(height: 4),
          Text(
            sub,
            style: KText.body.copyWith(fontSize: 14, height: 20 / 14, color: c.inkMuted),
          ),
          const SizedBox(height: 14),
          if (adOption) ...[
            _AdOption(
              title: adParts > 1 ? s.watchOneAd : s.watchShortAd,
              subtitle: !adReady
                  ? s.adNotReady
                  : adParts > 1
                  ? s.unlockNextPartsFree(adParts)
                  : s.unlockEpisodeFree(ep.episodeNumber),
              trailing: adReady ? s.freeBadge : s.retry,
              ready: adReady,
              busy: _ad != _AdState.idle,
              onTap: adReady ? _watchAd : _retryAd,
            ),
            const SizedBox(height: 14),
          ],
          if (premium.available && !premium.isPremium) ...[
            _PremiumOption(
              title: s.getPremium,
              subtitle: s.allEpisodesNoAds,
              price: price == null ? null : s.perMonth(price),
              busy: _openingPremium,
              onTap: _getPremium,
            ),
            const SizedBox(height: 14),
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
          AnimatedSize(
            duration: KMotion.base,
            curve: KMotion.easeOut,
            alignment: Alignment.topCenter,
            child: _message == null
                ? const SizedBox(width: double.infinity)
                : Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      _message!,
                      textAlign: TextAlign.center,
                      style: KText.caption.copyWith(color: c.danger),
                    ),
                  ),
          ),
          Center(
            child: Pressable(
              onTap: () => _close(false),
              semanticLabel: s.notNow,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48, minWidth: 120),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Center(
                    widthFactor: 1,
                    child: Text(s.notNow, style: KText.bodyStrong.copyWith(fontSize: 14, color: c.inkMuted)),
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

/// "Watch a short ad · FREE" (saffron outline on surface).
class _AdOption extends StatelessWidget {
  const _AdOption({
    required this.title,
    required this.subtitle,
    required this.trailing,
    required this.ready,
    required this.busy,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final String trailing;
  final bool ready;
  final bool busy;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final accent = dark ? c.primary : const Color(0xFFC2570D);
    return Pressable(
      onTap: busy ? null : onTap,
      semanticLabel: '$title. $subtitle',
      child: _Pulse(
        active: busy,
        child: AnimatedContainer(
          duration: KMotion.base,
          curve: KMotion.easeOut,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: c.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: ready ? c.primary : c.border, width: 1.5),
          ),
          child: Row(
            children: [
              AnimatedContainer(
                duration: KMotion.base,
                curve: KMotion.easeOut,
                width: 44,
                height: 44,
                decoration: BoxDecoration(color: ready ? c.primary : c.border, borderRadius: BorderRadius.circular(12)),
                alignment: Alignment.center,
                child: Icon(Icons.smart_display_outlined, size: 24, color: ready ? c.onPrimary : c.inkMuted),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: KText.bodyStrong.copyWith(color: c.ink),
                    ),
                    Text(
                      subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: KText.caption.copyWith(fontWeight: FontWeight.w400, color: c.inkMuted),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              if (!ready) ...[Icon(Icons.refresh_rounded, size: 18, color: accent), const SizedBox(width: 4)],
              Text(
                trailing,
                style: KText.caption.copyWith(fontWeight: FontWeight.w700, color: accent),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "Get Premium · ₹99/mo" (near-black card, gold crown tile).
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
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Pressable(
      onTap: busy ? null : onTap,
      semanticLabel: price == null ? '$title. $subtitle' : '$title. $subtitle. $price',
      child: _Pulse(
        active: busy,
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: dark ? c.surface : const Color(0xFF111113),
            borderRadius: BorderRadius.circular(16),
            border: dark ? Border.all(color: c.border) : null,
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
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: KText.bodyStrong.copyWith(color: Colors.white),
                    ),
                    Text(
                      subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: KText.caption.copyWith(fontWeight: FontWeight.w400, color: const Color(0xCCFFFFFF)),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              if (price == null)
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
                      style: KText.caption.copyWith(fontWeight: FontWeight.w700, color: c.gold),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Gentle opacity pulse while something is in progress (never a spinner).
class _Pulse extends StatefulWidget {
  const _Pulse({required this.active, required this.child});

  final bool active;
  final Widget child;

  @override
  State<_Pulse> createState() => _PulseState();
}

class _PulseState extends State<_Pulse> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 700));

  @override
  void initState() {
    super.initState();
    if (widget.active) _c.repeat(reverse: true);
  }

  @override
  void didUpdateWidget(_Pulse old) {
    super.didUpdateWidget(old);
    if (widget.active && !_c.isAnimating) {
      _c.repeat(reverse: true);
    } else if (!widget.active && _c.isAnimating) {
      _c
        ..stop()
        ..value = 0;
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      FadeTransition(opacity: Tween<double>(begin: 1, end: 0.55).animate(_c), child: widget.child);
}
