import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../app/routes.dart';
import '../../design/widgets/widgets.dart';
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../state/catalog.dart';
import '../../state/user_prefs.dart';
import 'onboarding_widgets.dart';

/// 03 Interests (design `Interests`), step 2 of 3. A 3-column grid of genre
/// art tiles; pick at least [_minPicks] to continue, or Skip.
class InterestsScreen extends StatefulWidget {
  const InterestsScreen({super.key});

  @override
  State<InterestsScreen> createState() => _InterestsScreenState();
}

const _minPicks = 3;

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
  const _Topic(this.id, this.primary, this.secondary, this.art);
  final String id;
  final String primary;
  final String secondary;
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
    setState(() => _picked.contains(id) ? _picked.remove(id) : _picked.add(id));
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
    final other = s.isHindi ? 'en' : 'hi';
    if (genres.isNotEmpty) {
      return [for (final g in genres) _Topic(g.id, g.titleFor(s.lang), g.titleFor(other), g.art)];
    }
    final alt = S.forLang(other);
    return [for (final (id, art) in _fallbackGenres) _Topic(id, s.genreName(id), alt.genreName(id), art)];
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final topics = _topics(context, s);
    final n = _picked.where((id) => topics.any((t) => t.id == id)).length;
    final ready = n >= _minPicks;

    return OnboardingPage(
      designTop: 52,
      designBottom: 36,
      gap: 20,
      footer: OnboardingCta(
        label: ready ? s.continueSelected(n) : s.pickMore(_minPicks - n),
        busy: _saving,
        onTap: ready ? _continue : null,
      ),
      children: [
        OnboardingTopBar(
          onBack: () => Navigator.of(context).maybePop(),
          actionLabel: s.skip,
          onAction: () => AppNav.afterInterests(context),
        ),
        RiseIn(
          child: StepHeader(step: 2, title: s.interestsTitle, subtitle: s.interestsSub),
        ),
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
    // Tile height grows a little with large text so labels never clip.
    final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.3);
    final tileHeight = 132 + (scale - 1) * 40;
    return LayoutBuilder(
      builder: (context, box) {
        const gap = 10.0;
        final w = (box.maxWidth - gap * 2) / 3;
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
    final reduce = context.reduceMotion;
    const radius = KRadius.md;
    return Semantics(
      selected: selected,
      button: true,
      label: '${topic.primary}, ${topic.secondary}',
      excludeSemantics: true,
      child: Pressable(
        onTap: onTap,
        child: AnimatedScale(
          scale: selected && !reduce ? 0.95 : 1,
          duration: KMotion.base,
          curve: KMotion.overshoot,
          child: Stack(
            clipBehavior: Clip.none,
            fit: StackFit.expand,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(radius),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    KImage(topic.art, seed: topic.id, cacheWidth: 360),
                    // Flat bottom scrim band (60 px, black 55%) behind the labels.
                    const Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      height: 60,
                      child: ColoredBox(color: Color(0x8C000000)),
                    ),
                    Positioned(
                      left: 10,
                      right: 10,
                      bottom: 10,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            topic.primary,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: KText.bodyStrong.copyWith(height: 20 / 15, color: Colors.white),
                          ),
                          Text(
                            topic.secondary,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: KText.label.copyWith(
                              fontWeight: FontWeight.w400,
                              letterSpacing: 0,
                              color: Colors.white.withValues(alpha: 0.85),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              // 3 px saffron outline, 2 px outside the tile.
              Positioned(
                left: -5,
                top: -5,
                right: -5,
                bottom: -5,
                child: IgnorePointer(
                  child: AnimatedContainer(
                    duration: KMotion.base,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(radius + 5),
                      border: Border.all(color: selected ? c.primary : Colors.transparent, width: 3),
                    ),
                  ),
                ),
              ),
              Positioned(
                left: 8,
                top: 8,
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
