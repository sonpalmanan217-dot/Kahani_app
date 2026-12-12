import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../app/routes.dart';
import '../../design/widgets/widgets.dart';
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../state/catalog.dart';
import '../../state/user_prefs.dart';
import '../insta/reel_code.dart';
import 'onboarding_widgets.dart';

/// 03 Interests (design `Interests`), step 1 of 2. A 3-column grid of genre
/// art tiles; pick at least [_minPicks] to continue (→ Login), or Skip
/// (finishes setup straight to Home). "Came from Instagram?" opens the part
/// for a reel code instead.
class InterestsScreen extends StatefulWidget {
  const InterestsScreen({super.key});

  @override
  State<InterestsScreen> createState() => _InterestsScreenState();
}

const _minPicks = 1;

/// Used only if the catalog has no genres yet (offline first open).
const _fallbackGenres = <(String, String)>[
  ('mythology', 'asset:assets/art/mythology_chariot.webp'),
  ('suspense', 'asset:assets/art/suspense_train.webp'),
  ('romance', 'asset:assets/art/romance_monsoon.webp'),
  ('facts', 'asset:assets/art/facts_space.webp'),
  ('news', 'asset:assets/art/news_today.webp'),
  ('horror', 'asset:assets/art/horror_house.webp'),
  ('history', 'asset:assets/art/history_temple.webp'),
  ('motivation', 'asset:assets/art/motivation_summit.webp'),
  ('devotional', 'asset:assets/art/devotional_diya.webp'),
];

class _Topic {
  const _Topic(this.id, this.primary, this.art);
  final String id;
  final String primary;
  final String art;
}

class _InterestsScreenState extends State<InterestsScreen> {
  /// Selected genre ids, in the order picked.
  late final List<String> _picked;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _picked = List.of(context.read<UserPrefs>().interests);
  }

  void _toggle(String id) {
    HapticFeedback.selectionClick();
    setState(() => _picked.contains(id) ? _picked.remove(id) : _picked.add(id));
  }

  /// Skip finishes setup straight to Home (Login stays reachable from Profile).
  void _skip() {
    if (_saving) return;
    _saving = true;
    AppNav.finishOnboarding(context);
  }

  Future<void> _continue() async {
    if (_saving || _picked.length < _minPicks) return;
    setState(() => _saving = true);
    await context.read<UserPrefs>().setInterests(_picked);
    if (!mounted) return;
    AppNav.afterInterests(context);
    // Allow continuing again if the viewer comes back to this screen.
    setState(() => _saving = false);
  }

  List<_Topic> _topics(BuildContext context, S s) {
    final genres = context.select<Catalog, List<Genre>>((c) => c.genres);
    if (genres.isNotEmpty) {
      return [for (final g in genres) _Topic(g.id, g.titleFor(s.lang), g.art)];
    }
    return [for (final (id, art) in _fallbackGenres) _Topic(id, s.genreName(id), art)];
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final topics = _topics(context, s);
    final n = _picked.where((id) => topics.any((t) => t.id == id)).length;
    final ready = n >= _minPicks;
    // First screen of setup: no back button unless something is underneath.
    final canPop = Navigator.of(context).canPop();
    final top = MediaQuery.paddingOf(context).top;

    return OnboardingPage(
      designTop: canPop ? 52 : math.max(24, top + 8),
      designBottom: 36,
      gap: 20,
      stickyFooter: true,
      footer: OnboardingCta(
        label: ready ? s.continueSelected(n) : s.pickMore(_minPicks - n),
        busy: _saving,
        onTap: ready ? _continue : null,
      ),
      children: [
        if (canPop)
          OnboardingTopBar(onBack: () => Navigator.of(context).maybePop(), actionLabel: s.skip, onAction: _skip),
        RiseIn(
          child: StepHeader(
            step: 1,
            total: 2,
            title: s.interestsTitle,
            subtitle: s.interestsSub,
            // Skip shares the step label's line instead of an empty top-bar row.
            trailing: canPop ? null : OnboardingTextAction(label: s.skip, onTap: _skip),
          ),
        ),
        const RiseIn(delay: Duration(milliseconds: 60), child: ReelCodePrompt()),
        _Grid(topics: topics, picked: _picked, onToggle: _toggle),
      ],
    );
  }
}

class _Grid extends StatelessWidget {
  const _Grid({required this.topics, required this.picked, required this.onToggle});

  final List<_Topic> topics;
  final List<String> picked;
  final ValueChanged<String> onToggle;

  @override
  Widget build(BuildContext context) {
    // 4:5 poster tiles (min 132 high); grows a little with large text so
    // labels never clip.
    final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.3);
    return LayoutBuilder(
      builder: (context, box) {
        const gap = 10.0;
        final w = (box.maxWidth - gap * 2) / 3;
        final tileHeight = math.max(132.0, w * 1.25) + (scale - 1) * 40;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (var i = 0; i < topics.length; i++)
              SizedBox(
                width: w,
                height: tileHeight,
                child: RiseIn(
                  delay: Duration(milliseconds: 80 + i * 40),
                  offset: 16,
                  child: _Tile(
                    topic: topics[i],
                    selected: picked.contains(topics[i].id),
                    onTap: () => onToggle(topics[i].id),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({required this.topic, required this.selected, required this.onTap});

  final _Topic topic;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    const radius = KRadius.md;
    const ring = 3.0;
    const inner = 2.0;
    return Semantics(
      selected: selected,
      button: true,
      label: topic.primary,
      excludeSemantics: true,
      // Selected tiles keep their size (labels stay on one baseline);
      // Pressable's press scale is the touch response.
      child: Pressable(
        onTap: onTap,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(radius),
          child: Stack(
            fit: StackFit.expand,
            children: [
              KImage(topic.art, seed: topic.id, cacheWidth: 360),
              // Soft gradient scrim behind the label (cheap, no blur).
              const Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: 72,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Color(0x00000000), Color(0xA6000000)],
                    ),
                  ),
                ),
              ),
              Positioned(
                left: 10,
                right: 8,
                bottom: 10,
                // Long names ("Motivation") shrink slightly on narrow phones
                // instead of being cut off.
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    topic.primary,
                    maxLines: 1,
                    style: KText.bodyStrong.copyWith(
                      fontSize: 15,
                      height: 20 / 15,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
              // Saffron ring drawn inside the tile, with a thin page-colour
              // gap between ring and art. Never spills onto neighbours.
              IgnorePointer(
                child: AnimatedContainer(
                  duration: KMotion.base,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(radius),
                    border: Border.all(color: selected ? c.primary : Colors.transparent, width: ring),
                  ),
                ),
              ),
              Positioned.fill(
                left: ring,
                top: ring,
                right: ring,
                bottom: ring,
                child: IgnorePointer(
                  child: AnimatedContainer(
                    duration: KMotion.base,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(radius - ring),
                      border: Border.all(color: selected ? c.bg : Colors.transparent, width: inner),
                    ),
                  ),
                ),
              ),
              Positioned(
                left: 10,
                top: 10,
                child: _CheckBadge(visible: selected, color: c.primary, onColor: c.onPrimary),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Saffron check that pops in (0 → 1.25 → 1, 300 ms).
class _CheckBadge extends StatelessWidget {
  const _CheckBadge({required this.visible, required this.color, required this.onColor});
  final bool visible;
  final Color color;
  final Color onColor;

  @override
  Widget build(BuildContext context) {
    final reduce = context.reduceMotion;
    return TweenAnimationBuilder<double>(
      tween: Tween(end: visible ? 1 : 0),
      duration: visible ? KMotion.like : KMotion.fast,
      curve: visible && !reduce ? const Cubic(0.3, 1.6, 0.5, 1) : Curves.easeOut,
      builder: (_, t, child) {
        if (t <= 0) return const SizedBox.shrink();
        return reduce ? Opacity(opacity: t.clamp(0.0, 1.0), child: child) : Transform.scale(scale: t, child: child);
      },
      child: Container(
        width: 24,
        height: 24,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        alignment: Alignment.center,
        child: Icon(Icons.check_rounded, size: 16, color: onColor),
      ),
    );
  }
}
