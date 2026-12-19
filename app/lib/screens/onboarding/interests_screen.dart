import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../app/routes.dart';
import '../../design/widgets/widgets.dart';
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../state/catalog.dart';
import '../../state/user_prefs.dart';
import '../insta/reel_code.dart';
import 'legal_notice.dart';
import 'onboarding_widgets.dart';

/// 03 Interests (Jump Cut, follows the theme: paper by default), step 1 of
/// 2. An adaptive grid of genre art tiles with art-tinted shadows; pick at
/// least [interestPicksNeeded] to continue (→ Login), or Skip (finishes setup straight
/// to Home). "Came from Instagram?" opens the part for a reel code instead:
/// it sits under the title. Continue, Skip and a reel code all require the
/// same explicit confirmation before a new viewer can start watching.
class InterestsScreen extends StatefulWidget {
  const InterestsScreen({super.key});

  @override
  State<InterestsScreen> createState() => _InterestsScreenState();
}

const _minPicks = 1;

/// Genres a viewer must pick to continue: [preferred], but never more than
/// the genres that have a story to watch ([available]; the whole grid when
/// none is known yet), so a small catalog (one genre at launch) is never a
/// dead end that only Skip gets out of.
@visibleForTesting
int interestPicksNeeded({required int available, required int shown, int preferred = _minPicks}) {
  final cap = available > 0 ? available : shown;
  return math.max(0, math.min(preferred, cap));
}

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
    KHaptics.selection();
    setState(() => _picked.contains(id) ? _picked.remove(id) : _picked.add(id));
  }

  Future<void> _skip() => _proceed(skip: true);

  Future<void> _continue() => _proceed(skip: false);

  /// Picks needed with the catalog on screen ([interestPicksNeeded]).
  int _needed = _minPicks;

  Future<void> _proceed({required bool skip}) async {
    if (_saving || (!skip && _picked.length < _needed)) return;
    setState(() => _saving = true);
    try {
      if (!await confirmLegal(context) || !mounted) return;
      if (skip) {
        await AppNav.finishOnboarding(context);
      } else {
        await context.read<UserPrefs>().setInterests(_picked);
        if (mounted) AppNav.afterInterests(context);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  List<_Topic> _topics(BuildContext context, S s) {
    final genres = context.select<Catalog, List<Genre>>((c) => c.genres);
    if (genres.isNotEmpty) {
      return [for (final g in genres) _Topic(g.id, g.titleFor(s.lang), g.artOrAsset)];
    }
    // No catalog yet (offline first open): the bundled genres.
    return [for (final id in Genre.bundledArtIds) _Topic(id, s.genreName(id), Genre.bundledArt(id))];
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final topics = _topics(context, s);
    // Genres with at least one visible story (0 before the catalog loads).
    final available = context.select<Catalog, int>((c) => c.genres.where((g) => c.byGenre(g.id).isNotEmpty).length);
    final needed = _needed = interestPicksNeeded(available: available, shown: topics.length);
    final n = _picked.where((id) => topics.any((t) => t.id == id)).length;
    final ready = n >= needed;
    // First screen of setup: no back button unless something is underneath.
    final canPop = Navigator.of(context).canPop();
    final top = MediaQuery.paddingOf(context).top;
    // Leave room for the first row of choices above the pinned action.
    final compact = KContentWidth.tight(context, below: 336) || MediaQuery.sizeOf(context).height < 640;

    return OnboardingPage(
      designTop: canPop ? 52 : math.max(20, top + 4),
      designBottom: 36,
      gap: compact ? 12 : 20,
      stickyFooter: true,
      footer: OnboardingCta(
        label: ready
            ? s.continueSelected(n)
            : n == 0
            ? s.pickGenres(needed)
            : s.pickMore(needed - n),
        busy: _saving,
        onTap: ready ? _continue : null,
      ),
      children: [
        if (canPop)
          OnboardingTopBar(onBack: () => Navigator.of(context).maybePop(), actionLabel: s.skip, onAction: _skip),
        StaggerIn(
          index: 0,
          onceKey: 'interests-head',
          child: StepHeader(
            step: 1,
            total: 2,
            title: s.interestsTitle,
            subtitle: needed > 1 ? s.interestsSubN(needed) : s.interestsSub,
            // Skip shares the kicker's line instead of an empty top-bar row.
            trailing: canPop ? null : OnboardingTextAction(label: s.skip, onTap: _skip),
          ),
        ),
        StaggerIn(
          index: 1,
          onceKey: 'interests-head',
          child: ReelCodePrompt(compact: compact),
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

  static const _gap = 12.0;

  @override
  Widget build(BuildContext context) {
    // 4:5 poster tiles (min 132 high); grows a little with large text so
    // labels never clip.
    final base = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3);
    final scale = base.scale(15) / 15;
    return LayoutBuilder(
      builder: (context, box) {
        final cols = box.maxWidth < 320 * scale ? 2 : 3;
        final w = (box.maxWidth - _gap * (cols - 1)) / cols;
        final tileHeight = math.max(132.0, w * 1.25) + (scale - 1) * 40;
        final cacheW = KImage.cacheWidthFor(context, w);
        final labelScale = _TileLabel.commonScale(topics, w - 20, base);
        return Wrap(
          spacing: _gap,
          runSpacing: _gap,
          // Tiles cast soft shadows below them: room for the last row's.
          clipBehavior: Clip.none,
          children: [
            for (var i = 0; i < topics.length; i++)
              SizedBox(
                width: w,
                height: tileHeight,
                child: StaggerIn(
                  index: i ~/ cols + i % cols,
                  onceKey: 'interests',
                  step: const Duration(milliseconds: 35),
                  duration: const Duration(milliseconds: 320),
                  child: _Tile(
                    topic: topics[i],
                    labelScale: labelScale,
                    cacheWidth: cacheW,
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
  const _Tile({
    required this.labelScale,
    required this.topic,
    required this.cacheWidth,
    required this.selected,
    required this.onTap,
  });

  final _Topic topic;
  final TextScaler labelScale;
  final int cacheWidth;
  final bool selected;
  final VoidCallback onTap;

  static const _radius = 20.0;
  static const _ring = 3.0;
  static const _inner = 2.0;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    const radius = BorderRadius.all(Radius.circular(_radius));
    return Semantics(
      selected: selected,
      button: true,
      label: topic.primary,
      excludeSemantics: true,
      child: Pressable(
        onTap: onTap,
        // The grid calls KHaptics.selection itself.
        haptic: false,
        scale: KMotion.cardPressScale,
        child: ArtShadow(
          source: topic.art,
          borderRadius: radius,
          depth: 0.6,
          child: ClipRRect(
            borderRadius: radius,
            child: Stack(
              fit: StackFit.expand,
              children: [
                // The ring and checkmark are the selection feedback.
                KImage(topic.art, seed: topic.id, cacheWidth: cacheWidth),
                // Soft caption scrim (one gradient draw, no blur).
                const Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  height: 76,
                  child: DecoratedBox(decoration: BoxDecoration(gradient: KScrim.bottom)),
                ),
                Positioned(
                  left: 10,
                  right: 10,
                  bottom: 10,
                  child: _TileLabel(text: topic.primary, labelScale: labelScale),
                ),
                // Saffron ring inside the tile with a thin paper gap between
                // ring and art. Never spills onto neighbours.
                IgnorePointer(
                  child: AnimatedContainer(
                    duration: KMotion.micro,
                    decoration: BoxDecoration(
                      borderRadius: radius,
                      border: Border.all(color: selected ? c.primary : Colors.transparent, width: _ring),
                    ),
                  ),
                ),
                Positioned.fill(
                  left: _ring,
                  top: _ring,
                  right: _ring,
                  bottom: _ring,
                  child: IgnorePointer(
                    child: AnimatedContainer(
                      duration: KMotion.micro,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(_radius - _ring),
                        border: Border.all(color: selected ? c.bg : Colors.transparent, width: _inner),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  right: 10,
                  top: 10,
                  child: AnimatedOpacity(
                    opacity: selected ? 1 : 0,
                    duration: KMotion.fast,
                    child: Container(
                      width: 24,
                      height: 24,
                      decoration: BoxDecoration(
                        color: c.primary,
                        shape: BoxShape.circle,
                        border: Border.all(color: c.bg, width: 1.5),
                      ),
                      alignment: Alignment.center,
                      child: Icon(Icons.check_rounded, size: 15, color: c.onPrimary),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// All tiles use the same size. An unusually long word from the catalog
/// can wrap, but it must not shrink the entire grid below a readable size.
class _TileLabel extends StatelessWidget {
  const _TileLabel({required this.text, required this.labelScale});
  final String text;
  final TextScaler labelScale;

  static TextStyle _style(String text) => KText.forText(
    KText.bodyStrong.copyWith(
      fontSize: 15,
      height: 20 / 15,
      color: Colors.white,
      shadows: const [Shadow(color: Color(0x66000000), blurRadius: 6, offset: Offset(0, 1))],
    ),
    text,
  );

  static TextScaler commonScale(List<_Topic> topics, double width, TextScaler base) {
    var widest = 0.0;
    for (final topic in topics) {
      final style = _style(topic.primary);
      for (final word in topic.primary.split(RegExp(r'\s+'))) {
        if (word.isEmpty) continue;
        final tp = TextPainter(
          text: TextSpan(text: word, style: style),
          textScaler: base,
          textDirection: TextDirection.ltr,
          maxLines: 1,
        )..layout();
        widest = math.max(widest, tp.width);
        tp.dispose();
      }
    }
    if (widest <= width || widest == 0) return base;
    final natural = base.scale(15);
    return TextScaler.linear(math.max(14.0, natural * width / widest * .99) / 15);
  }

  @override
  Widget build(BuildContext context) =>
      Text(text, maxLines: 2, overflow: TextOverflow.ellipsis, textScaler: labelScale, style: _style(text));
}
