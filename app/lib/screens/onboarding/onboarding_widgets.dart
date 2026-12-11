// Private building blocks shared by the four onboarding screens
// (Splash, Language, Interests, Login). Only used inside lib/screens/onboarding.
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
    this.designTop = 52,
    this.designBottom = 36,
    this.gap = 20,
  });

  /// Top content, stacked with [gap] between items.
  final List<Widget> children;

  /// Pinned to the bottom of the viewport (scrolls with content when the
  /// keyboard is up or text is large).
  final Widget? footer;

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
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: (dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark).copyWith(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: c.bg,
      ),
      child: Scaffold(
        backgroundColor: c.bg,
        body: CustomScrollView(
          physics: const ClampingScrollPhysics(),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(20, top, 20, footer == null ? bottom : 0),
              sliver: SliverList.list(
                children: [
                  for (var i = 0; i < children.length; i++) ...[if (i > 0) SizedBox(height: gap), children[i]],
                ],
              ),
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
    );
  }
}

/// "STEP 1 OF 3" + title + subtitle.
class StepHeader extends StatelessWidget {
  const StepHeader({
    super.key,
    this.step,
    this.total = 2,
    required this.title,
    required this.subtitle,
    this.titleSize = 26,
    this.titleHeight = 36,
  });

  /// Null hides the step label (Login opened from Profile).
  final int? step;
  final int total;
  final String title;
  final String subtitle;
  final double titleSize;
  final double titleHeight;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final s = S.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (step != null) ...[
          Semantics(
            label: s.stepOf(step!, total),
            child: ExcludeSemantics(
              child: Text(
                s.stepOf(step!, total),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: KText.caption.copyWith(fontWeight: FontWeight.w600, color: c.primary, letterSpacing: 0.78),
              ),
            ),
          ),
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

/// Back circle (44, surface) on the left and a muted text action on the right.
class OnboardingTopBar extends StatelessWidget {
  const OnboardingTopBar({super.key, this.onBack, this.actionLabel, this.onAction});

  final VoidCallback? onBack;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final s = S.of(context);
    return SizedBox(
      height: KSize.tapTarget,
      child: Row(
        children: [
          if (onBack != null)
            KIconButton(
              icon: Icons.chevron_left_rounded,
              iconSize: 28,
              filled: true,
              onTap: onBack,
              semanticLabel: s.back,
            ),
          if (onBack == null || actionLabel == null) const Spacer(),
          if (actionLabel != null)
            Expanded(
              child: Align(
                alignment: Alignment.centerRight,
                child: Pressable(
                  onTap: onAction,
                  semanticLabel: actionLabel,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
                    child: Text(
                      actionLabel!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: KText.bodyStrong.copyWith(color: c.inkMuted),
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

/// 52-high saffron CTA with a 16/600 label (onboarding design size) that
/// cross-fades when the label changes. Disabled = 45% opacity, no taps.
class OnboardingCta extends StatelessWidget {
  const OnboardingCta({super.key, required this.label, this.onTap, this.busy = false});

  final String label;
  final VoidCallback? onTap;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final enabled = onTap != null && !busy;
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      excludeSemantics: true,
      child: Pressable(
        onTap: enabled ? onTap : null,
        child: AnimatedOpacity(
          duration: KMotion.base,
          opacity: onTap == null ? 0.45 : (busy ? 0.7 : 1),
          child: Container(
            height: KSize.buttonHeight,
            padding: const EdgeInsets.symmetric(horizontal: 20),
            decoration: BoxDecoration(color: c.primary, borderRadius: BorderRadius.circular(KRadius.md)),
            alignment: Alignment.center,
            child: AnimatedSwitcher(
              duration: KMotion.base,
              switchInCurve: KMotion.easeOut,
              child: Text(
                label,
                key: ValueKey(label),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: KText.bodyStrong.copyWith(fontSize: 16, height: 22 / 16, color: c.onPrimary),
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
