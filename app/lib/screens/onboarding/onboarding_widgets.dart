// Private building blocks shared by the onboarding screens
// (Splash, Interests, Login). Only used inside lib/screens/onboarding.
//
// Jump Cut, light edition: warm paper (follows the theme, light by
// default), a barely visible static grain, one soft saffron wash behind the
// content, Rozha One titles, tracked kickers and pill CTAs.
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/widgets/widgets.dart';
import '../../l10n/strings.dart';

/// Page frame for onboarding: paper background with a static grain and a
/// soft warm wash, status-bar style, design paddings (top [designTop]
/// measured from the screen edge, 20 sides) and a scrollable body whose
/// last child can be pushed to the bottom with [OnboardingPage.footer].
class OnboardingPage extends StatelessWidget {
  const OnboardingPage({
    super.key,
    required this.children,
    this.footer,
    this.stickyFooter = false,
    this.designTop = 52,
    this.designBottom = 36,
    this.gap = 20,
    this.hero,
    this.wash = true,
  });

  /// Top content, stacked with [gap] between items.
  final List<Widget> children;

  /// Pushed to the bottom of the viewport. Scrolls with the content (so the
  /// keyboard can push it) unless [stickyFooter] is true.
  final Widget? footer;

  /// Pins [footer] below the scroll view so it is always visible (small
  /// phones, large text). A hairline fades in while content runs under it.
  final bool stickyFooter;

  /// Top padding in the 390x844 design, measured from the screen top.
  /// Ignored when [hero] is set (the hero owns the top of the page).
  final double designTop;
  final double designBottom;
  final double gap;

  /// Full-bleed art at the top of the scroll content (Login's poster fan).
  /// It scrolls with the page and handles the safe area itself.
  final Widget? hero;

  /// The soft warm washes behind the page. Off when [hero] brings its own
  /// light (its fade must meet plain paper, or an edge would show).
  final bool wash;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final pad = MediaQuery.paddingOf(context);
    final top = hero != null ? 0.0 : math.max(designTop - pad.top, 8.0);
    final bottom = math.max(designBottom - pad.bottom, 16.0);
    final list = SliverList.list(
      children: [
        for (var i = 0; i < children.length; i++) ...[if (i > 0) SizedBox(height: gap), children[i]],
      ],
    );
    final heroSliver = hero == null ? null : SliverToBoxAdapter(child: hero);
    final Widget page = stickyFooter && footer != null
        ? _StickyFooterPage(
            top: top,
            bottom: math.max(24, pad.bottom + 12),
            gap: gap,
            wash: wash,
            hero: heroSliver,
            list: list,
            footer: footer!,
          )
        : Scaffold(
            backgroundColor: c.bg,
            body: _Paper(
              wash: wash,
              child: KContentWidth(
                child: SafeArea(
                  child: CustomScrollView(
                    physics: const ClampingScrollPhysics(),
                    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                    slivers: [
                      ?heroSliver,
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(20, top, 20, footer == null ? bottom : 0),
                        sliver: list,
                      ),
                      if (footer != null)
                        SliverFillRemaining(
                          hasScrollBody: false,
                          child: Padding(
                            padding: EdgeInsets.fromLTRB(20, gap, 20, bottom),
                            child: Align(alignment: Alignment.bottomCenter, child: footer),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          );
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: (c.isLight ? SystemUiOverlayStyle.dark : SystemUiOverlayStyle.light).copyWith(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: c.bg,
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          page,
          // Printed-paper grain over everything (static, painted once).
          const Positioned.fill(child: KGrain()),
        ],
      ),
    );
  }
}

/// Paper with one soft, static warm wash (the mockup's radial washes): a
/// saffron glow behind the top right and a marigold one lower left. Two
/// gradient draws, never animated.
class _Paper extends StatelessWidget {
  const _Paper({required this.child, this.wash = true});
  final Widget child;
  final bool wash;

  @override
  Widget build(BuildContext context) {
    if (!wash) return child;
    final c = context.colors;
    final light = c.isLight;
    return Stack(
      fit: StackFit.expand,
      children: [
        IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: const Alignment(0.9, -0.85),
                radius: 0.9,
                colors: [
                  c.ember.withValues(alpha: light ? 0.13 : 0.10),
                  c.ember.withValues(alpha: 0),
                ],
              ),
            ),
          ),
        ),
        IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: const Alignment(-1, 0.55),
                radius: 0.8,
                colors: [
                  c.gold.withValues(alpha: light ? 0.12 : 0.05),
                  c.gold.withValues(alpha: 0),
                ],
              ),
            ),
          ),
        ),
        child,
      ],
    );
  }
}

/// Scroll body with the footer pinned in the Scaffold's bottom slot.
class _StickyFooterPage extends StatefulWidget {
  const _StickyFooterPage({
    required this.top,
    required this.bottom,
    required this.gap,
    required this.wash,
    required this.hero,
    required this.list,
    required this.footer,
  });

  final double top;
  final double bottom;
  final double gap;
  final bool wash;
  final Widget? hero;
  final Widget list;
  final Widget footer;

  @override
  State<_StickyFooterPage> createState() => _StickyFooterPageState();
}

class _StickyFooterPageState extends State<_StickyFooterPage> {
  /// True while content runs under the footer (more below the viewport).
  final _under = ValueNotifier<bool>(false);

  bool _onMetrics(ScrollMetrics m) {
    _under.value = m.extentAfter > 0.5;
    return false;
  }

  @override
  void dispose() {
    _under.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Scaffold(
      backgroundColor: c.bg,
      body: _Paper(
        wash: widget.wash,
        child: KContentWidth(
          child: SafeArea(
            bottom: false,
            child: NotificationListener<ScrollMetricsNotification>(
              onNotification: (n) => n.depth == 0 && _onMetrics(n.metrics),
              child: NotificationListener<ScrollNotification>(
                onNotification: (n) => n.depth == 0 && _onMetrics(n.metrics),
                child: CustomScrollView(
                  physics: const ClampingScrollPhysics(),
                  slivers: [
                    ?widget.hero,
                    SliverPadding(padding: EdgeInsets.fromLTRB(20, widget.top, 20, widget.gap), sliver: widget.list),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
      bottomNavigationBar: ColoredBox(
        color: c.bg,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Content running under the CTA: a soft paper fade instead of a
            // hard edge (plus a hairline on dark, where a fade is invisible).
            ValueListenableBuilder<bool>(
              valueListenable: _under,
              builder: (_, under, _) => AnimatedOpacity(
                duration: KMotion.fast,
                opacity: under ? 1 : 0,
                child: SizedBox(
                  height: 1,
                  child: ColoredBox(color: c.border.withValues(alpha: c.isLight ? 0.7 : 1)),
                ),
              ),
            ),
            KContentWidth(
              child: Padding(padding: EdgeInsets.fromLTRB(20, 12, 20, widget.bottom), child: widget.footer),
            ),
          ],
        ),
      ),
    );
  }
}

/// "STEP 1 OF 2" kicker + Rozha title + subtitle. An optional [trailing]
/// widget (e.g. Skip) sits on the kicker's line, right-aligned.
class StepHeader extends StatelessWidget {
  const StepHeader({super.key, this.step, this.total = 2, required this.title, required this.subtitle, this.trailing});

  /// Null hides the step label (Login opened from Profile).
  final int? step;
  final int total;
  final String title;
  final String subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final s = S.of(context);
    final label = step == null
        ? null
        : Semantics(
            label: s.stepOf(step!, total),
            child: ExcludeSemantics(
              child: Text(
                s.stepOf(step!, total),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: KText.forText(KText.kicker.copyWith(color: c.primary), s.stepOf(step!, total)),
              ),
            ),
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (trailing != null)
          Row(
            children: [
              Expanded(child: label ?? const SizedBox.shrink()),
              const SizedBox(width: 12),
              trailing!,
            ],
          )
        else if (label != null) ...[
          label,
          const SizedBox(height: 6),
        ],
        Semantics(
          header: true,
          child: KDisplayText(title, style: KText.marquee.copyWith(color: c.ink), maxLines: 3),
        ),
        const SizedBox(height: 8),
        Text(subtitle, style: KText.forText(KText.body.copyWith(color: c.inkMuted), subtitle)),
      ],
    );
  }
}

/// Muted text action ("Skip", "Later") with at least a 48x48 hit area. The
/// label stays flush with the right page gutter; the extra target extends
/// left and above/below it.
class OnboardingTextAction extends StatelessWidget {
  const OnboardingTextAction({super.key, required this.label, this.onTap});

  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Pressable(
      onTap: onTap,
      semanticLabel: label,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: KSize.tapTarget, minHeight: KSize.tapTarget),
        child: Padding(
          padding: const EdgeInsets.only(left: 16),
          child: Align(
            alignment: Alignment.centerRight,
            widthFactor: 1,
            heightFactor: 1,
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: KText.bodyStrong.copyWith(color: c.inkMuted),
            ),
          ),
        ),
      ),
    );
  }
}

/// Back disc on the left and a muted text action on the right.
class OnboardingTopBar extends StatelessWidget {
  const OnboardingTopBar({super.key, this.onBack, this.actionLabel, this.onAction});

  final VoidCallback? onBack;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: KSize.tapTarget),
      child: Row(
        children: [
          if (onBack != null) OnboardingBackButton(onTap: onBack!),
          if (onBack == null || actionLabel == null) const Spacer(),
          if (actionLabel != null)
            Expanded(
              child: Align(
                alignment: Alignment.centerRight,
                child: OnboardingTextAction(label: actionLabel!, onTap: onAction),
              ),
            ),
        ],
      ),
    );
  }
}

/// 44 dp back disc in a 48 dp target: white paper with a soft shadow on
/// light (like the mockup's pills), surface on dark.
class OnboardingBackButton extends StatelessWidget {
  const OnboardingBackButton({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final s = S.of(context);
    return Pressable(
      onTap: onTap,
      semanticLabel: s.back,
      child: SizedBox.square(
        dimension: KSize.tapTarget,
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: c.isLight ? c.surfaceRaised : c.surface,
              shape: BoxShape.circle,
              boxShadow: c.cardShadow,
            ),
            alignment: Alignment.center,
            child: Icon(Icons.chevron_left_rounded, size: 28, color: c.ink),
          ),
        ),
      ),
    );
  }
}

/// The onboarding CTA: a 56 dp pill. Disabled = surface with a muted label
/// (clearly "not yet", still legible); when it becomes active a saffron
/// layer wipes in left → right (300 ms) and the label rolls up to the new
/// text. Busy = an ember sweep along the bottom, no taps.
class OnboardingCta extends StatefulWidget {
  const OnboardingCta({super.key, required this.label, this.onTap, this.busy = false});

  final String label;
  final VoidCallback? onTap;
  final bool busy;

  @override
  State<OnboardingCta> createState() => _OnboardingCtaState();
}

class _OnboardingCtaState extends State<OnboardingCta> with SingleTickerProviderStateMixin {
  late final AnimationController _wipe = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 300),
    value: widget.onTap != null ? 1 : 0,
  );

  @override
  void didUpdateWidget(OnboardingCta old) {
    super.didUpdateWidget(old);
    final active = widget.onTap != null;
    if (active == (old.onTap != null)) return;
    if (context.reduceMotion) {
      _wipe.value = active ? 1 : 0;
    } else if (active) {
      _wipe.forward();
    } else {
      _wipe.animateBack(0, duration: KMotion.micro);
    }
  }

  @override
  void dispose() {
    _wipe.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final active = widget.onTap != null;
    final enabled = active && !widget.busy;
    final reduce = context.reduceMotion;
    const radius = BorderRadius.all(Radius.circular(KRadius.full));
    final curve = CurvedAnimation(parent: _wipe, curve: KMotion.emphasized);

    final label = AnimatedSwitcher(
      duration: KMotion.base,
      switchInCurve: KMotion.emphasized,
      switchOutCurve: Curves.easeIn,
      layoutBuilder: (current, previous) => Stack(alignment: Alignment.center, children: [...previous, ?current]),
      // The new label rolls up from below, the old one leaves upwards.
      transitionBuilder: (child, anim) {
        if (reduce) return FadeTransition(opacity: anim, child: child);
        final incoming = child.key == ValueKey(widget.label);
        final slide = Tween<Offset>(begin: Offset(0, incoming ? 0.6 : -0.6), end: Offset.zero).animate(anim);
        return FadeTransition(
          opacity: anim,
          child: SlideTransition(position: slide, child: child),
        );
      },
      child: AnimatedBuilder(
        key: ValueKey(widget.label),
        animation: curve,
        builder: (context, _) => Text(
          widget.label,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: KText.forText(
            KText.button.copyWith(color: Color.lerp(c.inkMuted, c.onPrimary, curve.value)),
            widget.label,
          ),
        ),
      ),
    );

    return Semantics(
      button: true,
      enabled: enabled,
      label: widget.label,
      excludeSemantics: true,
      child: Pressable(
        onTap: enabled ? widget.onTap : null,
        scale: KMotion.cardPressScale,
        child: AnimatedContainer(
          duration: KMotion.base,
          decoration: BoxDecoration(
            borderRadius: radius,
            // A warm lift only once it can be tapped (paper only).
            boxShadow: active && c.isLight && !widget.busy
                ? [
                    BoxShadow(
                      color: c.primary.withValues(alpha: 0.45),
                      blurRadius: 22,
                      spreadRadius: -12,
                      offset: const Offset(0, 12),
                    ),
                  ]
                : [
                    BoxShadow(
                      color: c.primary.withValues(alpha: 0),
                      blurRadius: 22,
                      spreadRadius: -12,
                      offset: const Offset(0, 12),
                    ),
                  ],
          ),
          child: ClipRRect(
            borderRadius: radius,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: KSize.ctaHeight, minWidth: double.infinity),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Positioned.fill(child: ColoredBox(color: c.surface)),
                  Positioned.fill(
                    child: AnimatedBuilder(
                      animation: curve,
                      builder: (context, _) => curve.value <= 0
                          ? const SizedBox.shrink()
                          : FractionallySizedBox(
                              alignment: AlignmentDirectional.centerStart,
                              widthFactor: curve.value,
                              child: ColoredBox(color: c.primary),
                            ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 10),
                    child: AnimatedOpacity(duration: KMotion.base, opacity: widget.busy ? 0.7 : 1, child: label),
                  ),
                  if (widget.busy)
                    Positioned(
                      left: 24,
                      right: 24,
                      bottom: 6,
                      child: EmberSweep(height: 3, color: active ? c.onPrimary : c.ember),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
