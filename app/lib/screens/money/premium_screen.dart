// Screen 11 — Premium paywall (design `Premium`, Jump Cut light edition).
//
// Real series posters in a tilted collage melt into the paper page; gold
// appears only here. Perks, yearly/monthly plan cards (prices from the store
// via RevenueCat; in demo mode the AppConfig.demoPrices constant), a gold
// CTA with the price and how to cancel right under it, restore, Terms &
// Privacy and the auto-renew disclosure. Pops with `true` when the viewer is
// Premium (after the crowning on a purchase).
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../config.dart';
import '../../design/widgets/widgets.dart';
import '../../l10n/strings.dart';
import '../../services/analytics.dart';
import '../../services/premium_service.dart';
import '../../state/catalog.dart';

class PremiumScreen extends StatefulWidget {
  const PremiumScreen({super.key});

  @override
  State<PremiumScreen> createState() => _PremiumScreenState();
}

class _PremiumScreenState extends State<PremiumScreen> with SingleTickerProviderStateMixin {
  PlanPeriod _selected = PlanPeriod.yearly;
  bool _loadingPrices = false;
  bool _buying = false;
  bool _restoring = false;
  String? _error;

  /// A neutral status line (e.g. "Waiting for approval"), not an error.
  String? _note;

  /// Premium crowning (§7.9): the crown drops onto the CTA, gold flecks
  /// burst, the label becomes "You're Premium now", then the screen pops.
  late final AnimationController _crown = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );
  bool _crowned = false;
  bool _burst = false;
  final _crownKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    Analytics.I.paywallView();
    final premium = context.read<PremiumService>();
    if (premium.available && !premium.isDemo && premium.plans.every((p) => p.package == null)) {
      _refreshPrices();
    }
    _crown
      ..addListener(_onCrownTick)
      ..addStatusListener((st) {
        if (st == AnimationStatus.completed) _finish();
      });
  }

  @override
  void dispose() {
    _crown.dispose();
    super.dispose();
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
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    Navigator.of(context).pop(context.read<PremiumService>().isPremium);
    if (toast != null) {
      messenger
        ?..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(toast), duration: const Duration(seconds: 2)));
    }
  }

  /// Gold flecks when the crown lands on the CTA (300 ms in).
  void _onCrownTick() {
    if (_burst || _crown.value < 300 / 1400) return;
    _burst = true;
    final box = _crownKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.attached) return;
    KBurst.show(context, globalPosition: box.localToGlobal(box.size.center(Offset.zero)), kind: BurstKind.gold);
  }

  Future<void> _buy(PremiumPlan plan) async {
    if (_buying || _restoring || _crowned) return;
    final s = S.of(context);
    final premium = context.read<PremiumService>();
    setState(() {
      _buying = true;
      _error = null;
      _note = null;
    });
    final outcome = await premium.buy(plan);
    if (!mounted) return;
    setState(() => _buying = false);
    switch (outcome) {
      case PurchaseOutcome.success:
        Analytics.I.premiumPurchase(plan.period.name);
        KHaptics.heavy();
        setState(() => _crowned = true);
        _crown.duration = Duration(milliseconds: context.reduceMotion ? 800 : 1400);
        unawaited(_crown.forward(from: 0));
      case PurchaseOutcome.cancelled:
        break;
      case PurchaseOutcome.pending:
        // Not an error: Premium starts by itself once approved.
        setState(() => _note = s.purchasePending);
      case PurchaseOutcome.failed:
        setState(() => _error = s.purchaseFailed);
      case PurchaseOutcome.unavailable:
        setState(() => _error = s.premiumUnavailable);
    }
  }

  Future<void> _restore() async {
    if (_buying || _restoring || _crowned) return;
    final s = S.of(context);
    setState(() {
      _restoring = true;
      _error = null;
      _note = null;
    });
    final r = await context.read<PremiumService>().restore();
    if (!mounted) return;
    setState(() => _restoring = false);
    switch (r) {
      case RestoreOutcome.restored:
        _finish(toast: s.welcomePremium);
      case RestoreOutcome.none:
        setState(() => _error = s.nothingToRestore);
      case RestoreOutcome.error:
        setState(() => _error = s.restoreFailed);
    }
  }

  /// Opens the store page where the subscription is managed or cancelled.
  Future<void> _manage() async {
    final uri = await context.read<PremiumService>().manageSubscriptionUri();
    if (!mounted || uri == null) return;
    await _open(uri);
  }

  Future<void> _open(Uri uri) async {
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
    final termsUri = AppConfig.termsUri;
    final privacyUri = AppConfig.privacyUri;
    final storeMissing = !premium.isDemo && plans.every((p) => p.package == null);
    final canBuy =
        premium.available && !premium.isPremium && selected != null && (premium.isDemo || selected.package != null);
    final busy = _buying || _restoring || premium.busy || _crowned;

    // Store prices always win. Demo mode (no store) shows the demo prices
    // (one constant) so the paywall has its real feel; otherwise no price
    // rather than "₹—".
    bool demoFor(PremiumPlan p) => premium.isDemo && p.package == null;
    String? rawPrice(PremiumPlan p) =>
        p.price ?? (demoFor(p) ? (p.isYearly ? AppConfig.demoPrices.yearly : AppConfig.demoPrices.monthly) : null);
    String priceOf(PremiumPlan p) {
      final v = rawPrice(p);
      if (v == null) return '';
      return p.isYearly ? s.perYear(v) : s.perMonth(v);
    }

    String? perMonthOf(PremiumPlan p) {
      if (!p.isYearly) return null;
      final v = p.monthlyEquivalent ?? (demoFor(p) ? AppConfig.demoPrices.yearlyPerMonth : null);
      return v == null ? null : s.perMonthApprox(v);
    }

    int? saveOf(PremiumPlan p) => p.savePercent ?? (demoFor(p) ? AppConfig.demoPrices.savePercent : null);

    // A trial is only promised when the store confirmed it (real package);
    // placeholder and demo plans never show "free trial".
    int trialOf(PremiumPlan? p) => p?.package != null ? p!.trialDays : 0;
    final trialDays = trialOf(selected);
    final ctaLabel = premium.isPremium && !_crowned
        ? s.premiumActive
        : (trialDays > 0 ? s.startTrial(trialDays) : s.subscribe);
    final selectedPrice = selected == null ? '' : priceOf(selected);
    final ctaNote = premium.isPremium || selectedPrice.isEmpty
        ? null
        : (trialDays > 0 ? s.thenPrice(selectedPrice) : s.renewsAt(selectedPrice));

    final media = MediaQuery.of(context);
    final bottom = media.padding.bottom;
    final collageH = (media.size.height * 0.44).clamp(280.0, 400.0);

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && !_crowned) Navigator.of(context).pop(premium.isPremium);
        },
        // Paper grain over the whole page, the pinned CTA included.
        child: Stack(
          children: [
            Scaffold(
              backgroundColor: c.bg,
              // The CTA stays pinned so price, trial and how to cancel are all
              // visible before the tap.
              bottomNavigationBar: premium.available
                  ? ColoredBox(
                      color: c.bg,
                      child: KContentWidth(
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(20, 10, 20, 12 + bottom),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _GoldCta(
                                label: _crowned ? s.welcomePremium : ctaLabel,
                                busy: _buying || (premium.busy && !_restoring),
                                onTap: canBuy && !busy ? () => _buy(selected) : null,
                                crown: _crowned ? _crown : null,
                                crownKey: _crownKey,
                              ),
                              AnimatedSwitcher(
                                duration: const Duration(milliseconds: 200),
                                child: ctaNote == null
                                    ? const SizedBox(width: double.infinity)
                                    : Padding(
                                        key: ValueKey(ctaNote),
                                        padding: const EdgeInsets.only(top: 10),
                                        child: Text(
                                          ctaNote,
                                          maxLines: 3,
                                          overflow: TextOverflow.ellipsis,
                                          textAlign: TextAlign.center,
                                          style: KText.forText(
                                            KText.captionSoft.copyWith(
                                              fontSize: 13,
                                              height: 18 / 13,
                                              color: c.inkMuted,
                                            ),
                                            ctaNote,
                                          ),
                                        ),
                                      ),
                              ),
                              AnimatedSize(
                                duration: KMotion.base,
                                curve: KMotion.easeOut,
                                child: _error == null && _note == null
                                    ? const SizedBox(width: double.infinity)
                                    : Padding(
                                        padding: const EdgeInsets.only(top: 8),
                                        child: Semantics(
                                          liveRegion: true,
                                          child: Text(
                                            _error ?? _note!,
                                            textAlign: TextAlign.center,
                                            style: KText.caption.copyWith(
                                              color: _error != null ? c.danger : c.inkMuted,
                                            ),
                                          ),
                                        ),
                                      ),
                              ),
                              // Subscribed: where to manage or cancel it (App Review 3.1.2).
                              if (premium.isPremium && !_crowned && !premium.isDemo)
                                Center(
                                  child: _TextLink(
                                    key: const ValueKey('manage-subscription'),
                                    label: s.manageSubscription,
                                    onTap: _manage,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    )
                  : null,
              body: Stack(
                children: [
                  CustomScrollView(
                    slivers: [
                      SliverToBoxAdapter(
                        child: Stack(
                          children: [
                            Positioned(
                              top: 0,
                              left: 0,
                              right: 0,
                              height: collageH,
                              child: _Collage(
                                onClose: () {
                                  if (!_crowned) Navigator.of(context).pop(premium.isPremium);
                                },
                                closeLabel: s.close,
                              ),
                            ),
                            // A soft gold wash behind the plans (static).
                            Positioned(
                              top: collageH * 0.89,
                              left: 0,
                              right: 0,
                              height: 420,
                              child: IgnorePointer(
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    gradient: RadialGradient(
                                      center: const Alignment(0.6, 0),
                                      radius: 0.75,
                                      colors: [
                                        c.gold.withValues(alpha: c.isLight ? 0.22 : 0.08),
                                        c.gold.withAlpha(0),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            KContentWidth(
                              child: Padding(
                                padding: EdgeInsets.fromLTRB(
                                  20,
                                  collageH * 0.81,
                                  20,
                                  premium.available ? 20 : 28 + bottom,
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  children: [
                                    _Eyebrow(text: s.kahaniPremium),
                                    const SizedBox(height: 4),
                                    Semantics(
                                      header: true,
                                      child: KDisplayText(
                                        premium.isPremium && !_crowned ? s.youArePremium : s.premiumHeadline,
                                        maxLines: 2,
                                        style: KText.marquee.copyWith(color: c.ink),
                                      ),
                                    ),
                                    const Align(alignment: AlignmentDirectional.centerStart, child: _Underline()),
                                    const SizedBox(height: 8),
                                    for (final (i, perk) in [
                                      s.perkAllParts,
                                      s.perkNoAds,
                                      s.perkExclusive,
                                      s.perkOffline,
                                    ].indexed)
                                      StaggerIn(
                                        index: i,
                                        onceKey: 'premium-perk',
                                        step: const Duration(milliseconds: 50),
                                        child: _Perk(text: perk),
                                      ),
                                    if (premium.available && !premium.isPremium) ...[
                                      const SizedBox(height: 22),
                                      for (final p in plans) ...[
                                        _PlanCard(
                                          name: p.isYearly ? s.planYearly : s.planMonthly,
                                          note: p.isYearly
                                              ? (trialOf(p) > 0 ? s.trialThenYearly(trialOf(p)) : s.billedYearly)
                                              : s.flexible,
                                          price: priceOf(p),
                                          perMonth: perMonthOf(p),
                                          tab: p.isYearly ? s.bestValueSave(saveOf(p)) : null,
                                          selected: p.period == selected?.period,
                                          loading: _loadingPrices && p.price == null,
                                          onTap: () {
                                            if (_selected == p.period) return;
                                            KHaptics.selection();
                                            setState(() => _selected = p.period);
                                          },
                                        ),
                                        const SizedBox(height: 14),
                                      ],
                                      if (storeMissing && !_loadingPrices)
                                        _InlineNote(
                                          text: s.pricesUnavailable,
                                          action: s.retry,
                                          onAction: _refreshPrices,
                                        ),
                                    ],
                                    if (!premium.available) ...[
                                      const SizedBox(height: 16),
                                      _InlineNote(text: s.premiumUnavailable),
                                    ],
                                    if (premium.isDemo) ...[
                                      const SizedBox(height: 2),
                                      Text(
                                        s.demoPremiumNote,
                                        textAlign: TextAlign.center,
                                        style: KText.caption.copyWith(color: c.inkMuted),
                                      ),
                                    ],
                                    if (premium.available)
                                      Center(
                                        child: _TextLink(
                                          label: s.restorePurchases,
                                          busy: _restoring,
                                          onTap: busy ? null : _restore,
                                          strong: true,
                                        ),
                                      ),
                                    Text(
                                      s.autoRenewNote,
                                      textAlign: TextAlign.center,
                                      style: KText.forText(
                                        KText.caption.copyWith(fontWeight: FontWeight.w400, color: c.inkMuted),
                                        s.autoRenewNote,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    // Only configured pages (never a dead link).
                                    if (termsUri != null || privacyUri != null)
                                      Row(
                                        mainAxisAlignment: MainAxisAlignment.center,
                                        children: [
                                          if (termsUri != null)
                                            Flexible(
                                              child: _TextLink(label: s.termsShort, onTap: () => _open(termsUri)),
                                            ),
                                          if (termsUri != null && privacyUri != null)
                                            ExcludeSemantics(child: KStar(size: 8, color: c.inkMuted)),
                                          if (privacyUri != null)
                                            Flexible(
                                              child: _TextLink(label: s.privacyShort, onTap: () => _open(privacyUri)),
                                            ),
                                        ],
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  // The scroll fades into the pinned CTA (no hard edge).
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    height: 24,
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [c.bg.withAlpha(0), c.bg],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const Positioned.fill(child: IgnorePointer(child: KGrain())),
          ],
        ),
      ),
    );
  }
}

/// The living collage: three columns of real series posters, the group
/// tilted -4°, melting into the page. With ambient motion on, the columns
/// drift (middle up, outer down) for at most two slow cycles, then hold.
class _Collage extends StatefulWidget {
  const _Collage({required this.onClose, required this.closeLabel});

  final VoidCallback onClose;
  final String closeLabel;

  @override
  State<_Collage> createState() => _CollageState();
}

class _CollageState extends State<_Collage> with SingleTickerProviderStateMixin {
  /// Two 24 s drift cycles on one controller, then it holds at rest.
  AnimationController? _drift;

  static const _fallback = [
    'asset:assets/art/ramayan_lanka.webp',
    'asset:assets/art/mythology_chariot.webp',
    'asset:assets/art/motivation_summit.webp',
  ];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_drift != null || !KPerf.ambient(context)) return;
    _drift = AnimationController(vsync: this, duration: const Duration(seconds: 48))..forward();
  }

  @override
  void dispose() {
    _drift?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final top = MediaQuery.paddingOf(context).top;
    final posters = [
      for (final se in context.read<Catalog>().series)
        if (se.poster.isNotEmpty) se.poster,
    ];
    final list = posters.isEmpty ? _fallback : posters;
    return Stack(
      fit: StackFit.expand,
      clipBehavior: Clip.none,
      children: [
        RepaintBoundary(
          child: ClipRect(
            child: LayoutBuilder(
              builder: (context, box) {
                final w = box.maxWidth;
                final groupW = w * 1.13;
                final colW = (groupW - 16) / 3;
                final ph = colW * 1.71;
                final cacheW = KImage.cacheWidthFor(context, colW);
                // Column start (in poster heights) and drift (dp, + = down).
                const starts = [-0.544, -0.859, -0.419];
                const drift = [26.0, -34.0, 20.0];
                Widget column(int j) {
                  return Column(
                    children: [
                      for (var k = 0; k < 4; k++)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: SizedBox(
                              width: colW,
                              height: ph,
                              child: KImage(list[(j + k * 3) % list.length], cacheWidth: cacheW),
                            ),
                          ),
                        ),
                    ],
                  );
                }

                final d = _drift;
                return OverflowBox(
                  alignment: Alignment.topCenter,
                  minWidth: groupW,
                  maxWidth: groupW,
                  minHeight: 0,
                  maxHeight: double.infinity,
                  child: Transform.rotate(
                    angle: -4 * math.pi / 180,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (var j = 0; j < 3; j++) ...[
                          if (j > 0) const SizedBox(width: 8),
                          d == null
                              ? Transform.translate(offset: Offset(0, starts[j] * ph), child: column(j))
                              : AnimatedBuilder(
                                  animation: d,
                                  builder: (context, child) {
                                    // 0 → 1 → 0, twice, smooth at both ends.
                                    final wave = (1 - math.cos(d.value * 4 * math.pi)) / 2;
                                    return Transform.translate(
                                      offset: Offset(0, starts[j] * ph + drift[j] * wave),
                                      child: child,
                                    );
                                  },
                                  child: column(j),
                                ),
                        ],
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        // Dark at the very top (status bar, close), then the art melts into
        // the page. It reaches 2 dp past the posters' clip edge, so the
        // anti-aliased last pixel row never shows as a hairline.
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          bottom: -2,
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    const Color(0x660B0A09),
                    const Color(0x000B0A09),
                    c.bg.withAlpha(0),
                    c.bg.withValues(alpha: 0.82),
                    c.bg,
                    c.bg,
                  ],
                  stops: const [0, 0.22, 0.42, 0.7, 0.93, 1],
                ),
              ),
            ),
          ),
        ),
        Positioned(
          top: top + 4,
          right: 12,
          child: Pressable(
            onTap: widget.onClose,
            semanticLabel: widget.closeLabel,
            child: SizedBox(
              width: 48,
              height: 48,
              child: Center(
                child: Container(
                  width: 44,
                  height: 44,
                  decoration: const BoxDecoration(color: Color(0x66000000), shape: BoxShape.circle),
                  alignment: Alignment.center,
                  child: const Icon(Icons.close_rounded, size: 24, color: Colors.white),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Crown + "KAHANI PREMIUM" (gold text: #8A6100 on paper).
class _Eyebrow extends StatelessWidget {
  const _Eyebrow({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Row(
      children: [
        CrownIcon(size: 16, color: c.goldText),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            text.toUpperCase(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: KText.forText(
              KText.kicker.copyWith(color: c.goldText, letterSpacing: KText.hasDevanagari(text) ? 0 : null),
              text,
              minHeight: 1.45,
            ),
          ),
        ),
      ],
    );
  }
}

/// The hand-drawn saffron underline under the headline.
class _Underline extends StatelessWidget {
  const _Underline();

  @override
  Widget build(BuildContext context) => const ExcludeSemantics(
    child: CustomPaint(size: Size(132, 12), painter: _UnderlinePainter()),
  );
}

class _UnderlinePainter extends CustomPainter {
  const _UnderlinePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final main = Path()
      ..moveTo(2, 8.2)
      ..cubicTo(24, 3.6, 52, 2.4, 78, 4.2)
      ..cubicTo(104, 6, 118, 7.6, 130, 3.6);
    canvas.drawPath(
      main,
      Paint()
        ..color = const Color(0xFFF08A3C)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4
        ..strokeCap = StrokeCap.round,
    );
    final thin = Path()
      ..moveTo(14, 10.2)
      ..quadraticBezierTo(60, 6.6, 104, 8.4);
    canvas.drawPath(
      thin,
      Paint()
        ..color = const Color(0xB3F4A23E)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.1
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_UnderlinePainter old) => false;
}

class _Perk extends StatelessWidget {
  const _Perk({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Container(
            width: 24,
            height: 24,
            decoration: BoxDecoration(color: c.goldSoft, shape: BoxShape.circle),
            alignment: Alignment.center,
            child: Icon(Icons.check_rounded, size: 15, color: c.goldText),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: KText.forText(KText.body.copyWith(color: c.ink), text),
            ),
          ),
        ],
      ),
    );
  }
}

/// A plan: 76 dp (min), radius 24. Selected = goldSoft + 2 dp gold border +
/// a gold glow on paper; unselected = white with a soft shadow on paper
/// (surface + hairline on dark). The yearly "Best value" tab slides out from
/// behind the card's top edge on first view.
class _PlanCard extends StatelessWidget {
  const _PlanCard({
    required this.name,
    required this.note,
    required this.price,
    required this.perMonth,
    required this.tab,
    required this.selected,
    required this.loading,
    required this.onTap,
  });

  final String name;
  final String note;
  final String price;
  final String? perMonth;
  final String? tab;
  final bool selected;
  final bool loading;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.colors;
    final light = c.isLight;
    final label = [name, note, if (price.isNotEmpty) price, ?perMonth, ?tab].join('. ');
    final card = AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      curve: KMotion.easeOut,
      constraints: const BoxConstraints(minHeight: 76),
      padding: EdgeInsets.fromLTRB(18, tab == null ? 12 : 16, 18, 12),
      decoration: BoxDecoration(
        color: selected ? c.goldSoft : (light ? c.surfaceRaised : c.surface),
        borderRadius: BorderRadius.circular(KRadius.xl),
        border: selected
            ? Border.all(color: c.goldBorder, width: 2)
            : (light ? Border.all(color: Colors.transparent, width: 2) : Border.all(color: c.border)),
        boxShadow: !light
            ? null
            : selected
            ? const [BoxShadow(color: Color(0xB3C89614), blurRadius: 30, spreadRadius: -20, offset: Offset(0, 18))]
            : KShadows.soft,
      ),
      child: Row(
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            width: 22,
            height: 22,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: selected ? c.goldBorder : c.border, width: 2),
            ),
            child: PopIn(
              visible: selected,
              duration: const Duration(milliseconds: 220),
              child: Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(color: c.goldBorder, shape: BoxShape.circle),
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: KText.forText(KText.button.copyWith(color: c.ink), name),
                ),
                Text(
                  note,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: KText.forText(KText.caption.copyWith(color: c.inkMuted), note),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          if (loading)
            const Shimmer(child: Skeleton(width: 84, height: 18, radius: 6))
          else
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 150),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    price.isEmpty ? s.priceInStore : price,
                    maxLines: price.isEmpty ? 2 : 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.end,
                    style: price.isEmpty
                        ? KText.caption.copyWith(color: c.inkMuted)
                        : KText.forText(
                            KText.heading.copyWith(
                              fontSize: 17,
                              height: 22 / 17,
                              fontWeight: FontWeight.w700,
                              color: c.ink,
                            ),
                            price,
                          ),
                  ),
                  if (perMonth != null && price.isNotEmpty)
                    Text(
                      perMonth!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: KText.forText(KText.caption.copyWith(color: c.inkMuted), perMonth!),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
    return Semantics(
      inMutuallyExclusiveGroup: true,
      checked: selected,
      child: Pressable(
        onTap: onTap,
        haptic: false,
        scale: KMotion.cardPressScale,
        semanticLabel: label,
        child: tab == null
            ? card
            : Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    card,
                    Positioned(
                      top: -12,
                      left: 16,
                      right: 16,
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: _SlideUp(
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                            decoration: BoxDecoration(color: c.gold, borderRadius: BorderRadius.circular(10)),
                            child: Text(
                              tab!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.15),
                              style: KText.forText(
                                KText.badge.copyWith(fontWeight: FontWeight.w700, letterSpacing: 0.3, color: c.onGold),
                                tab!,
                                minHeight: 1.3,
                              ),
                            ),
                          ),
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

/// The "Best value" tab rising from behind the card edge (translateY 12 → 0,
/// 300 ms) on first build. It is clipped at its own bottom, so it looks
/// tucked under the card while it rises.
class _SlideUp extends StatelessWidget {
  const _SlideUp({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (context.reduceMotion) return child;
    return ClipRect(
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 1, end: 0),
        duration: const Duration(milliseconds: 300),
        curve: KMotion.emphasized,
        builder: (context, t, child) =>
            t == 0 ? child! : FractionalTranslation(translation: Offset(0, t * 0.5), child: child),
        child: child,
      ),
    );
  }
}

/// The 56 dp gold pill CTA (gold gradient + glow on paper), with up to three
/// sheens. [crown] runs the crowning: a 40 dp crown drops onto the CTA.
class _GoldCta extends StatefulWidget {
  const _GoldCta({required this.label, required this.busy, required this.onTap, this.crown, required this.crownKey});

  final String label;
  final bool busy;
  final VoidCallback? onTap;
  final Animation<double>? crown;
  final GlobalKey crownKey;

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
    final crowning = widget.crown != null;
    const radius = BorderRadius.all(Radius.circular(KRadius.full));
    Widget pill = Container(
      constraints: const BoxConstraints(minHeight: KSize.ctaHeight),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
      decoration: BoxDecoration(
        color: c.isLight ? null : c.gold,
        gradient: c.isLight ? KGradients.gold : null,
        borderRadius: radius,
        boxShadow: c.isLight && (enabled || crowning) ? KShadows.gold : null,
      ),
      foregroundDecoration: const BoxDecoration(
        borderRadius: radius,
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0x80FFFFFF), Color(0x00FFFFFF)],
          stops: [0, 0.08],
        ),
      ),
      alignment: Alignment.center,
      child: FadeTransition(
        opacity: Tween<double>(begin: 1, end: 0.45).animate(_pulse),
        child: AnimatedSwitcher(
          duration: KMotion.base,
          child: Text(
            widget.label,
            key: ValueKey(widget.label),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: KText.forText(KText.button.copyWith(color: c.onGold), widget.label),
          ),
        ),
      ),
    );
    if (widget.busy) {
      pill = ClipRRect(
        borderRadius: radius,
        child: Stack(
          children: [
            pill,
            const Positioned(left: 0, right: 0, bottom: 0, child: EmberSweep(height: 3)),
          ],
        ),
      );
    }
    pill = Sheen(borderRadius: radius, maxRuns: 3, child: pill);
    final crown = widget.crown;
    return Pressable(
      onTap: widget.busy || crowning ? null : widget.onTap,
      strongHaptic: true,
      scale: KMotion.cardPressScale,
      semanticLabel: widget.label,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          AnimatedOpacity(duration: KMotion.base, opacity: enabled || widget.busy || crowning ? 1 : 0.5, child: pill),
          if (crown != null)
            Positioned(
              top: -22,
              left: 0,
              right: 0,
              child: Center(
                child: AnimatedBuilder(
                  animation: crown,
                  builder: (context, child) {
                    // Drops from -40 dp with overshoot over the first 300 ms.
                    final t = (crown.value * 1400 / 300).clamp(0.0, 1.0);
                    final y = -40 * (1 - KMotion.overshoot.transform(t));
                    return Transform.translate(
                      offset: Offset(0, y),
                      child: FadeTransition(opacity: AlwaysStoppedAnimation(math.min(1.0, t * 3)), child: child),
                    );
                  },
                  child: ExcludeSemantics(
                    child: CrownIcon(key: widget.crownKey, size: 40, color: c.goldBorder),
                  ),
                ),
              ),
            ),
        ],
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
      decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(KRadius.lg)),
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
  const _TextLink({super.key, required this.label, this.onTap, this.busy = false, this.strong = false, this.primary = false});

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
