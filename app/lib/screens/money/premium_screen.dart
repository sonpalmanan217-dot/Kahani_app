// Screen 11 — Premium paywall (design `Premium`).
//
// Poster collage on near-black, gold accents, perks, yearly/monthly plan
// radio (prices from the store via RevenueCat; placeholders otherwise),
// 7-day trial CTA, restore, Terms & Privacy and the auto-renew disclosure.
// Pops with `true` when the viewer is Premium.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../config.dart';
import '../../design/widgets/widgets.dart';
import '../../l10n/strings.dart';
import '../../services/analytics.dart';
import '../../services/premium_service.dart';

class PremiumScreen extends StatefulWidget {
  const PremiumScreen({super.key});

  @override
  State<PremiumScreen> createState() => _PremiumScreenState();
}

class _PremiumScreenState extends State<PremiumScreen> {
  PlanPeriod _selected = PlanPeriod.yearly;
  bool _loadingPrices = false;
  bool _buying = false;
  bool _restoring = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    Analytics.I.paywallView();
    final premium = context.read<PremiumService>();
    if (premium.available && !premium.isDemo && premium.plans.every((p) => p.package == null)) {
      _refreshPrices();
    }
  }

  Future<void> _refreshPrices() async {
    setState(() {
      _loadingPrices = true;
      _error = null;
    });
    await context.read<PremiumService>().refreshOfferings();
    if (mounted) setState(() => _loadingPrices = false);
  }

  void _finish({String? toast}) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    Navigator.of(context).pop(context.read<PremiumService>().isPremium);
    if (toast != null) {
      messenger
        ?..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(toast), duration: const Duration(seconds: 2)));
    }
  }

  Future<void> _buy(PremiumPlan plan) async {
    if (_buying || _restoring) return;
    final s = S.of(context);
    final premium = context.read<PremiumService>();
    setState(() {
      _buying = true;
      _error = null;
    });
    final outcome = await premium.buy(plan);
    if (!mounted) return;
    setState(() => _buying = false);
    switch (outcome) {
      case PurchaseOutcome.success:
        Analytics.I.premiumPurchase(plan.period.name);
        unawaited(HapticFeedback.mediumImpact());
        _finish(toast: s.welcomePremium);
      case PurchaseOutcome.cancelled:
        break;
      case PurchaseOutcome.failed:
        setState(() => _error = s.purchaseFailed);
      case PurchaseOutcome.unavailable:
        setState(() => _error = s.premiumUnavailable);
    }
  }

  Future<void> _restore() async {
    if (_buying || _restoring) return;
    final s = S.of(context);
    setState(() {
      _restoring = true;
      _error = null;
    });
    final ok = await context.read<PremiumService>().restore();
    if (!mounted) return;
    setState(() => _restoring = false);
    if (ok) {
      _finish(toast: s.welcomePremium);
    } else {
      setState(() => _error = s.nothingToRestore);
    }
  }

  Future<void> _open(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      if (mounted) setState(() => _error = S.of(context).somethingWrong);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.colors;
    final premium = context.watch<PremiumService>();
    final plans = premium.plans;
    final selected = premium.plan(_selected) ?? (plans.isNotEmpty ? plans.first : null);
    final storeMissing = !premium.isDemo && plans.every((p) => p.package == null);
    final canBuy =
        premium.available && !premium.isPremium && selected != null && (premium.isDemo || selected.package != null);
    final busy = _buying || _restoring || premium.busy;

    // No store price (demo, web, offline): show no price rather than "₹—".
    String priceOf(PremiumPlan p) {
      final v = p.price;
      if (v == null) return '';
      return p.isYearly ? s.perYear(v) : s.perMonth(v);
    }

    final bottom = MediaQuery.paddingOf(context).bottom;

    // A trial is only promised when the store confirmed it (real package);
    // placeholder plans never show "free trial".
    final trialDays = selected?.package != null ? selected!.trialDays : 0;
    final ctaLabel = premium.isPremium ? s.premiumActive : (trialDays > 0 ? s.startTrial(trialDays) : s.subscribe);

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) Navigator.of(context).pop(premium.isPremium);
        },
        child: Scaffold(
          backgroundColor: c.bg,
          // The CTA stays pinned so it never scrolls below the fold.
          bottomNavigationBar: premium.available
              ? DecoratedBox(
                  decoration: BoxDecoration(
                    color: c.bg,
                    border: Border(top: BorderSide(color: c.border)),
                  ),
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(20, 12, 20, 12 + bottom),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _GoldCta(
                          label: ctaLabel,
                          busy: _buying || (premium.busy && !_restoring),
                          onTap: canBuy && !busy ? () => _buy(selected) : null,
                        ),
                        if (!premium.isPremium && selected?.price != null) ...[
                          const SizedBox(height: 8),
                          Text(
                            s.thenPrice(priceOf(selected!)),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: KText.caption.copyWith(fontSize: 12, fontWeight: FontWeight.w400, color: c.inkMuted),
                          ),
                        ],
                        AnimatedSize(
                          duration: KMotion.base,
                          curve: KMotion.easeOut,
                          child: _error == null
                              ? const SizedBox(width: double.infinity)
                              : Padding(
                                  padding: const EdgeInsets.only(top: 8),
                                  child: Text(
                                    _error!,
                                    textAlign: TextAlign.center,
                                    style: KText.caption.copyWith(color: c.danger),
                                  ),
                                ),
                        ),
                      ],
                    ),
                  ),
                )
              : null,
          body: CustomScrollView(
            slivers: [
              SliverToBoxAdapter(
                child: _Collage(onClose: () => Navigator.of(context).pop(premium.isPremium), closeLabel: s.close),
              ),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(20, 20, 20, premium.available ? 20 : 28 + bottom),
                sliver: SliverList.list(
                  children: [
                    _Eyebrow(text: s.kahaniPremium),
                    const SizedBox(height: 4),
                    Text(
                      premium.isPremium ? s.youArePremium : s.premiumHeadline,
                      style: KText.display.copyWith(fontSize: 24, height: 32 / 24, color: c.ink),
                    ),
                    const SizedBox(height: 14),
                    for (final perk in [s.perkAllParts, s.perkNoAds, s.perkExclusive, s.perkOffline]) ...[
                      _Perk(text: perk),
                      const SizedBox(height: 10),
                    ],
                    if (premium.available && !premium.isPremium) ...[
                      const SizedBox(height: 4),
                      for (final p in plans) ...[
                        _PlanCard(
                          name: p.isYearly ? s.planYearly : s.planMonthly,
                          note: p.isYearly ? s.bestValueSave(p.savePercent) : s.flexible,
                          price: priceOf(p),
                          selected: p.period == selected?.period,
                          loading: _loadingPrices && p.price == null,
                          onTap: () => setState(() => _selected = p.period),
                        ),
                        const SizedBox(height: 10),
                      ],
                      if (storeMissing && !_loadingPrices)
                        _InlineNote(text: s.pricesUnavailable, action: s.retry, onAction: _refreshPrices),
                      const SizedBox(height: 4),
                    ],
                    if (!premium.available) _InlineNote(text: s.premiumUnavailable),
                    if (premium.isDemo) ...[
                      const SizedBox(height: 8),
                      Text(
                        s.demoPremiumNote,
                        textAlign: TextAlign.center,
                        style: KText.caption.copyWith(fontSize: 12, color: c.inkMuted),
                      ),
                    ],
                    if (premium.available) ...[
                      const SizedBox(height: 6),
                      Center(
                        child: _TextLink(
                          label: s.restorePurchases,
                          busy: _restoring,
                          onTap: busy ? null : _restore,
                          strong: true,
                        ),
                      ),
                    ],
                    const SizedBox(height: 4),
                    Text(
                      s.autoRenewNote,
                      textAlign: TextAlign.center,
                      style: KText.caption.copyWith(
                        fontSize: 11,
                        height: 16 / 11,
                        fontWeight: FontWeight.w400,
                        color: c.inkMuted,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Flexible(
                          child: _TextLink(label: s.termsShort, onTap: () => _open(AppConfig.termsUrl)),
                        ),
                        Text('·', style: KText.caption.copyWith(color: c.inkMuted)),
                        Flexible(
                          child: _TextLink(label: s.privacyShort, onTap: () => _open(AppConfig.privacyUrl)),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 250-high near-black header with three tilted posters and a close button.
class _Collage extends StatelessWidget {
  const _Collage({required this.onClose, required this.closeLabel});

  final VoidCallback onClose;
  final String closeLabel;

  static const _left = 'asset:assets/art/ramayan_lanka.webp';
  static const _right = 'asset:assets/art/motivation_summit.webp';
  static const _center = 'asset:assets/art/mythology_chariot.webp';

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    // Design: 250 high including a 44 px status bar.
    final extra = (top - 44).clamp(0.0, 40.0);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    Widget poster(String src, double w, double h, double r, {List<BoxShadow>? shadow}) => Container(
      width: w,
      height: h,
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(r), boxShadow: shadow),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(r),
        child: KImage(src, cacheWidth: (w * dpr).round()),
      ),
    );
    return SizedBox(
      height: 250 + extra,
      child: ColoredBox(
        color: const Color(0xFF111113),
        child: Stack(
          clipBehavior: Clip.hardEdge,
          children: [
            Positioned(
              left: 24,
              top: 70 + extra,
              child: Transform.rotate(angle: -0.1396, child: poster(_left, 110, 180, 14)),
            ),
            Positioned(
              right: 24,
              top: 70 + extra,
              child: Transform.rotate(angle: 0.1396, child: poster(_right, 110, 180, 14)),
            ),
            Positioned(
              top: 44 + extra,
              left: 0,
              right: 0,
              child: Center(
                child: poster(
                  _center,
                  130,
                  210,
                  16,
                  shadow: const [BoxShadow(color: Color(0x80000000), blurRadius: 24, offset: Offset(0, 8))],
                ),
              ),
            ),
            Positioned(
              top: top,
              right: 8,
              // 48x48 hit area around the 40 translucent circle (same visual spot).
              child: Pressable(
                onTap: onClose,
                semanticLabel: closeLabel,
                child: SizedBox(
                  width: 48,
                  height: 48,
                  child: Center(
                    child: Container(
                      width: 40,
                      height: 40,
                      decoration: const BoxDecoration(color: Color(0x26FFFFFF), shape: BoxShape.circle),
                      alignment: Alignment.center,
                      child: const Icon(Icons.close_rounded, size: 22, color: Colors.white),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Eyebrow extends StatelessWidget {
  const _Eyebrow({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final color = dark ? c.gold : const Color(0xFFC2570D);
    return Row(
      children: [
        CrownIcon(size: 16, color: c.goldBorder),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: KText.label.copyWith(
              fontSize: 12,
              height: 16 / 12,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.72,
              color: color,
            ),
          ),
        ),
      ],
    );
  }
}

class _Perk extends StatelessWidget {
  const _Perk({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Row(
      children: [
        Container(
          width: 22,
          height: 22,
          decoration: BoxDecoration(color: c.surface, shape: BoxShape.circle),
          alignment: Alignment.center,
          child: Icon(Icons.check_rounded, size: 14, color: c.primary),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            style: KText.body.copyWith(fontSize: 14, height: 20 / 14, color: c.ink),
          ),
        ),
      ],
    );
  }
}

class _PlanCard extends StatelessWidget {
  const _PlanCard({
    required this.name,
    required this.note,
    required this.price,
    required this.selected,
    required this.loading,
    required this.onTap,
  });

  final String name;
  final String note;
  final String price;
  final bool selected;
  final bool loading;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Semantics(
      inMutuallyExclusiveGroup: true,
      checked: selected,
      child: Pressable(
        onTap: onTap,
        semanticLabel: price.isEmpty ? '$name. $note' : '$name. $note. $price',
        child: AnimatedContainer(
          duration: KMotion.base,
          curve: KMotion.easeOut,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: selected ? c.goldSoft : c.bg,
            borderRadius: BorderRadius.circular(KRadius.md),
            border: Border.all(color: selected ? c.goldBorder : c.border, width: 1.5),
          ),
          child: Row(
            children: [
              AnimatedContainer(
                duration: KMotion.base,
                curve: KMotion.easeOut,
                width: 20,
                height: 20,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: selected ? c.goldBorder : c.inkMuted, width: selected ? 6 : 1.5),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: KText.bodyStrong.copyWith(color: c.ink),
                    ),
                    Text(
                      note,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: KText.caption.copyWith(
                        fontSize: 12,
                        height: 16 / 12,
                        fontWeight: FontWeight.w400,
                        color: c.inkMuted,
                      ),
                    ),
                  ],
                ),
              ),
              if (loading) ...[
                const SizedBox(width: 10),
                const Shimmer(child: Skeleton(width: 84, height: 18, radius: 6)),
              ] else if (price.isNotEmpty) ...[
                const SizedBox(width: 10),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 140),
                  child: Text(
                    price,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.end,
                    style: KText.bodyStrong.copyWith(fontWeight: FontWeight.w700, color: c.ink),
                  ),
                ),
              ] else ...[
                // No store price (demo, web, offline): a quiet neutral token
                // keeps the card balanced instead of an empty right side.
                const SizedBox(width: 10),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 120),
                  child: Text(
                    S.of(context).priceInStore,
                    maxLines: 2,
                    textAlign: TextAlign.end,
                    style: KText.caption.copyWith(fontWeight: FontWeight.w500, color: c.inkMuted),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Gold 52-high CTA, 16/700 label, no crown (matches the design).
class _GoldCta extends StatefulWidget {
  const _GoldCta({required this.label, required this.busy, required this.onTap});

  final String label;
  final bool busy;
  final VoidCallback? onTap;

  @override
  State<_GoldCta> createState() => _GoldCtaState();
}

class _GoldCtaState extends State<_GoldCta> with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 700));

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(_GoldCta old) {
    super.didUpdateWidget(old);
    _sync();
  }

  void _sync() {
    if (widget.busy && !_pulse.isAnimating) {
      _pulse.repeat(reverse: true);
    } else if (!widget.busy && _pulse.isAnimating) {
      _pulse
        ..stop()
        ..value = 0;
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final enabled = widget.onTap != null;
    return Pressable(
      onTap: widget.busy ? null : widget.onTap,
      semanticLabel: widget.label,
      child: AnimatedOpacity(
        duration: KMotion.base,
        opacity: enabled || widget.busy ? 1 : 0.5,
        child: Container(
          height: KSize.buttonHeight,
          padding: const EdgeInsets.symmetric(horizontal: 20),
          decoration: BoxDecoration(color: c.gold, borderRadius: BorderRadius.circular(KRadius.md)),
          alignment: Alignment.center,
          child: FadeTransition(
            opacity: Tween<double>(begin: 1, end: 0.45).animate(_pulse),
            child: Text(
              widget.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: KText.bodyStrong.copyWith(fontSize: 16, fontWeight: FontWeight.w700, color: c.onGold),
            ),
          ),
        ),
      ),
    );
  }
}

class _InlineNote extends StatelessWidget {
  const _InlineNote({required this.text, this.action, this.onAction});

  final String text;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(KRadius.md)),
      child: Row(
        children: [
          Expanded(
            child: Text(text, style: KText.caption.copyWith(color: c.inkMuted)),
          ),
          if (action != null) ...[
            const SizedBox(width: 10),
            _TextLink(label: action!, onTap: onAction, strong: true, primary: true),
          ],
        ],
      ),
    );
  }
}

class _TextLink extends StatelessWidget {
  const _TextLink({required this.label, this.onTap, this.busy = false, this.strong = false, this.primary = false});

  final String label;
  final VoidCallback? onTap;
  final bool busy;
  final bool strong;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Pressable(
      onTap: onTap,
      semanticLabel: label,
      child: AnimatedOpacity(
        duration: KMotion.base,
        opacity: busy ? 0.5 : 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Center(
              widthFactor: 1,
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: KText.caption.copyWith(
                  fontSize: strong ? 13 : 12,
                  fontWeight: strong ? FontWeight.w600 : FontWeight.w500,
                  color: primary ? c.primary : (strong ? c.ink : c.inkMuted),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
