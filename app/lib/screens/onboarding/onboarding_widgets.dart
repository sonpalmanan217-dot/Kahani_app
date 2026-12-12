// Private building blocks shared by the onboarding screens
// (Splash, Interests, Login). Only used inside lib/screens/onboarding.
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/widgets/widgets.dart';
import '../../l10n/strings.dart';

/// Page frame for onboarding: theme background, status-bar style, design
/// paddings (top [designTop] measured from the screen edge, 20 sides) and a
/// scrollable body whose last child can be pushed to the bottom with
/// [OnboardingPage.footer].
class OnboardingPage extends StatelessWidget {
  const OnboardingPage({
    super.key,
    required this.children,
    this.footer,
    this.stickyFooter = false,
    this.designTop = 52,
    this.designBottom = 36,
    this.gap = 20,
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
  final double designTop;
  final double designBottom;
  final double gap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final pad = MediaQuery.paddingOf(context);
    final top = math.max(designTop, pad.top + 8);
    final bottom = math.max(designBottom, pad.bottom + 16);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final list = SliverList.list(
      children: [
        for (var i = 0; i < children.length; i++) ...[if (i > 0) SizedBox(height: gap), children[i]],
      ],
    );
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: (dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark).copyWith(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: c.bg,
      ),
      child: stickyFooter && footer != null
          ? _StickyFooterPage(top: top, bottom: math.max(24, pad.bottom + 12), gap: gap, list: list, footer: footer!)
          : Scaffold(
              backgroundColor: c.bg,
              body: KContentWidth(
                child: CustomScrollView(
                  physics: const ClampingScrollPhysics(),
                  keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                  slivers: [
                    SliverPadding(padding: EdgeInsets.fromLTRB(20, top, 20, footer == null ? bottom : 0), sliver: list),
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
    );
  }
}

/// Scroll body with the footer pinned in the Scaffold's bottom slot.
class _StickyFooterPage extends StatefulWidget {
  const _StickyFooterPage({
    required this.top,
    required this.bottom,
    required this.gap,
    required this.list,
    required this.footer,
  });

  final double top;
  final double bottom;
  final double gap;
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
      body: KContentWidth(
        child: NotificationListener<ScrollMetricsNotification>(
          onNotification: (n) => n.depth == 0 && _onMetrics(n.metrics),
          child: NotificationListener<ScrollNotification>(
            onNotification: (n) => n.depth == 0 && _onMetrics(n.metrics),
            child: CustomScrollView(
              physics: const ClampingScrollPhysics(),
              slivers: [
                SliverPadding(padding: EdgeInsets.fromLTRB(20, widget.top, 20, widget.gap), sliver: widget.list),
              ],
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
            ValueListenableBuilder<bool>(
              valueListenable: _under,
              builder: (_, under, _) => AnimatedOpacity(
                duration: KMotion.fast,
                opacity: under ? 1 : 0,
                child: SizedBox(height: 1, child: ColoredBox(color: c.border)),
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

/// "STEP 1 OF 2" + title + subtitle. An optional [trailing] widget (e.g.
/// Skip) sits on the step label's line, right-aligned.
class StepHeader extends StatelessWidget {
  const StepHeader({
    super.key,
    this.step,
    this.total = 2,
    required this.title,
    required this.subtitle,
    this.titleSize = 26,
    this.titleHeight = 36,
    this.trailing,
  });

  /// Null hides the step label (Login opened from Profile).
  final int? step;
  final int total;
  final String title;
  final String subtitle;
  final double titleSize;
  final double titleHeight;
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
                style: KText.caption.copyWith(fontWeight: FontWeight.w600, color: c.primary, letterSpacing: 0.78),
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
          child: Text(
            title,
            style: KText.display.copyWith(fontSize: titleSize, height: titleHeight / titleSize, color: c.ink),
          ),
        ),
        const SizedBox(height: 6),
        Text(subtitle, style: KText.body.copyWith(color: c.inkMuted)),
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

/// Back circle (44, surface) on the left and a muted text action on the right.
class OnboardingTopBar extends StatelessWidget {
  const OnboardingTopBar({super.key, this.onBack, this.actionLabel, this.onAction});

  final VoidCallback? onBack;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: KSize.tapTarget),
      child: Row(
        children: [
          if (onBack != null)
            KIconButton(
              icon: Icons.chevron_left_rounded,
              iconSize: 28,
              filled: true,
              leading: true,
              onTap: onBack,
              semanticLabel: s.back,
            ),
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

/// 52-high saffron CTA with a 16/600 label (onboarding design size) that
/// cross-fades when the label changes. Disabled = neutral surface with a
/// muted label (clearly "not yet", still legible), no taps; busy = 70%.
class OnboardingCta extends StatelessWidget {
  const OnboardingCta({super.key, required this.label, this.onTap, this.busy = false});

  final String label;
  final VoidCallback? onTap;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final active = onTap != null;
    final enabled = active && !busy;
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      excludeSemantics: true,
      child: Pressable(
        onTap: enabled ? onTap : null,
        child: AnimatedOpacity(
          duration: KMotion.base,
          opacity: busy ? 0.7 : 1,
          child: AnimatedContainer(
            duration: KMotion.base,
            curve: KMotion.easeOut,
            constraints: const BoxConstraints(minHeight: KSize.buttonHeight),
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
            decoration: BoxDecoration(
              color: active ? c.primary : c.surface,
              borderRadius: BorderRadius.circular(KRadius.md),
            ),
            alignment: Alignment.center,
            child: AnimatedDefaultTextStyle(
              duration: KMotion.base,
              style: KText.bodyStrong.copyWith(fontSize: 16, height: 22 / 16, color: active ? c.onPrimary : c.inkMuted),
              child: AnimatedSwitcher(
                duration: KMotion.base,
                switchInCurve: KMotion.easeOut,
                child: Text(
                  label,
                  key: ValueKey(label),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One-shot entrance: rises 12 px and fades in after [delay]
/// (reduce motion → fade only, no delay stagger beyond 120 ms).
class RiseIn extends StatefulWidget {
  const RiseIn({
    super.key,
    required this.child,
    this.delay = Duration.zero,
    this.duration = const Duration(milliseconds: 450),
    this.offset = 12,
  });

  final Widget child;
  final Duration delay;
  final Duration duration;
  final double offset;

  @override
  State<RiseIn> createState() => _RiseInState();
}

class _RiseInState extends State<RiseIn> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: widget.duration);
  late final Animation<double> _t = CurvedAnimation(parent: _c, curve: KMotion.easeOut);
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    final reduce = context.reduceMotion;
    final delay = reduce ? Duration.zero : widget.delay;
    if (delay == Duration.zero) {
      _c.forward();
    } else {
      Future<void>.delayed(delay, () {
        if (mounted) _c.forward();
      });
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduce = context.reduceMotion;
    return FadeTransition(
      opacity: _t,
      child: reduce
          ? widget.child
          : AnimatedBuilder(
              animation: _t,
              child: widget.child,
              builder: (context, child) =>
                  Transform.translate(offset: Offset(0, widget.offset * (1 - _t.value)), child: child),
            ),
    );
  }
}
