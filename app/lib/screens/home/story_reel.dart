import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../app/routes.dart';
import '../../design/widgets/poster_atmosphere.dart';
import '../../design/widgets/widgets.dart';
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../state/catalog.dart';
import '../../state/access.dart';
import '../../state/rules.dart';
import '../../state/user_prefs.dart';

/// The first frame belongs to the editor. The others are entry points into
/// different series, in the viewer's preferred order. Only use published
/// episodes, and don't send someone into the middle of an unfamiliar story.
List<Episode> storyFrames(Catalog catalog, Episode pick, Iterable<Series> ordered) {
  final frames = [pick];
  final seen = {pick.seriesId};
  for (final series in ordered) {
    if (!seen.add(series.id)) continue;
    final first = catalog.firstEpisode(series.id);
    if (first == null) continue;
    frames.add(first);
    if (frames.length == 5) break;
  }
  return frames;
}

String _poster(Catalog catalog, Episode e) => e.poster.isEmpty ? catalog.seriesOf(e)?.poster ?? '' : e.poster;

/// Scrub the contact sheet or swipe across the projected picture. Time
/// never advances the reel: the story can't move out from under a tap.
class StoryReel extends StatefulWidget {
  const StoryReel({super.key, required this.frames, required this.badge, required this.heroTags})
    : assert(frames.length > 0 && frames.length <= 5),
      assert(frames.length == heroTags.length);

  final List<Episode> frames;
  final String badge;
  final List<Object?> heroTags;

  @override
  State<StoryReel> createState() => _StoryReelState();
}

class _StoryReelState extends State<StoryReel> {
  int _index = 0;
  double _drag = 0;

  @override
  void didUpdateWidget(StoryReel oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Keep a viewer's choice through a refresh, unless the curated pick
    // changed while they were on frame one, or their story disappeared.
    if (_index == 0) return;
    final id = oldWidget.frames[_index].id;
    _index = math.max(0, widget.frames.indexWhere((e) => e.id == id));
  }

  void _select(int index) {
    if (_index == index) return;
    KHaptics.selection();
    setState(() => _index = index);
  }

  void _swipe(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    final delta = velocity.abs() >= 260 ? velocity : _drag;
    if (delta.abs() < 32) return;
    _select((_index - delta.sign.toInt()) % widget.frames.length);
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final catalog = context.read<Catalog>();
    final frames = widget.frames;
    final ep = frames[_index];
    final series = catalog.seriesOf(ep);
    final poster = _poster(catalog, ep);
    final hasStrip = frames.length > 1;
    final gate = context.select<AccessController, Gate>((a) => a.gate(ep));
    final gateLabel = switch (gate) {
      Gate.adOrPremium => s.premiumOrAd,
      Gate.premiumOnly => s.premiumOnlyLabel,
      _ => '',
    };
    final badge = _index == 0 ? widget.badge : catalog.genreById(series?.genre)?.labelFor(s.lang) ?? s.forYou;
    final w = math.min(MediaQuery.sizeOf(context).width, KContentWidth.maxWidth) - 2 * KSpace.gutter;
    final height = (w * 0.74).clamp(244.0, 354.0);
    const radius = BorderRadius.all(Radius.circular(26));
    final motion = KPerf.ambient(context);
    final picture = ClipRect(
      child: AnimatedSwitcher(
        duration: motion ? const Duration(milliseconds: 410) : Duration.zero,
        switchInCurve: Curves.easeOutCubic,
        transitionBuilder: _iris,
        child: KenBurns(
          key: ValueKey(ep.id),
          child: KImage(poster, alignment: const Alignment(0, -0.74), cacheWidth: KImage.cacheWidthFor(context, w)),
        ),
      ),
    );
    final tag = widget.heroTags[_index];
    void play() => AppNav.openPlayer(context, ep.id);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: KSpace.gutter),
      child: ArtShadow(
        source: poster,
        borderRadius: radius,
        depth: 1.3,
        child: ClipRRect(
          borderRadius: radius,
          child: ColoredBox(
            color: const Color(0xFF15120F),
            child: Column(
              children: [
                GestureDetector(
                  onHorizontalDragStart: hasStrip ? (_) => _drag = 0 : null,
                  onHorizontalDragUpdate: hasStrip ? (d) => _drag += d.delta.dx : null,
                  onHorizontalDragEnd: hasStrip ? _swipe : null,
                  child: SizedBox(
                    height: height,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (tag == null) picture else Hero(tag: tag, transitionOnUserGestures: true, child: picture),
                        PosterAtmosphere(key: ValueKey(ep.id), genre: series?.genre ?? ''),
                        const DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Color(0x48000000),
                                Color(0x00000000),
                                Color(0x14000000),
                                Color(0xBD0F0C09),
                                Color(0xFF15120F),
                              ],
                              stops: [0, 0.22, 0.38, 0.78, 1],
                            ),
                          ),
                        ),
                        Pressable(
                          semanticLabel: s.dotJoin([
                            gateLabel.isEmpty ? s.play : gateLabel,
                            badge,
                            ep.titleFor(s.lang),
                            series?.titleFor(s.lang) ?? '',
                            s.epShort(ep.episodeNumber),
                            formatDuration(ep.duration),
                          ]),
                          onTap: play,
                          strongHaptic: true,
                          child: ExcludeSemantics(
                            child: _Billing(episode: ep, series: series, badge: badge, gate: gate),
                          ),
                        ),
                        if (series != null) Positioned(top: 6, right: 7, child: _Save(series: series)),
                      ],
                    ),
                  ),
                ),
                if (hasStrip) _FilmStrip(frames: frames, index: _index, onSelect: _select),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The projector opens on the new still; the old one remains underneath.
Widget _iris(Widget child, Animation<double> animation) => AnimatedBuilder(
  animation: animation,
  child: child,
  builder: (context, child) {
    if (animation.status != AnimationStatus.forward) return child!;
    return ClipOval(clipper: _IrisClipper(animation.value), child: child);
  },
);

class _IrisClipper extends CustomClipper<Rect> {
  const _IrisClipper(this.t);
  final double t;

  @override
  Rect getClip(Size size) {
    final center = Offset(size.width / 2, size.height * 0.72);
    return Rect.fromCircle(center: center, radius: center.distance * t);
  }

  @override
  bool shouldReclip(_IrisClipper old) => t != old.t;
}

class _Billing extends StatelessWidget {
  const _Billing({required this.episode, required this.series, required this.badge, required this.gate});
  final Gate gate;
  final Episode episode;
  final Series? series;
  final String badge;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final title = episode.titleFor(s.lang);
    final compact = MediaQuery.sizeOf(context).width < 365;
    return Padding(
      padding: const EdgeInsets.fromLTRB(17, 16, 17, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(right: 48),
            child: DecoratedBox(
              decoration: const ShapeDecoration(color: Color(0xFFFFE4BA), shape: TicketBorder(radius: 6, notch: 3)),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const KStar(color: Color(0xFFA64509), size: 12),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        badge,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.25),
                        style: KText.forText(
                          KText.label.copyWith(color: const Color(0xFF46230F), letterSpacing: 1),
                          badge,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const Spacer(),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (series != null)
                      Text(
                        series!.titleFor(s.lang).toUpperCase(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.2),
                        style: KText.forText(
                          KText.kickerSmall.copyWith(
                            color: const Color(0xFFFFD297),
                            letterSpacing: KText.hasDevanagari(series!.titleFor(s.lang)) ? 0 : null,
                          ),
                          series!.titleFor(s.lang),
                        ),
                      ),
                    const SizedBox(height: 3),
                    _ReelTitle(
                      title,
                      style: KText.marquee.copyWith(
                        fontSize: compact ? 27 : 32,
                        height: 1.03,
                        color: Colors.white,
                        letterSpacing: -0.4,
                      ),
                    ),
                    const SizedBox(height: 5),
                    KStarLine(
                      [
                        s.epShort(episode.episodeNumber),
                        formatDuration(episode.duration),
                        if (gate == Gate.premiumOnly) s.premiumOnlyLabel,
                      ],
                      style: KText.caption.copyWith(color: const Color(0xFFE6E0D9)),
                      starColor: KAccent.emberOnVideo,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: KPlayButton(
                  onTap: null,
                  semanticLabel: s.play,
                  glow: true,
                  shadow: false,
                  size: compact ? 50 : 58,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Avoid a single short word on a line of its own (e.g. “Sea”). Narrow
/// the measure only when the entire headline still fits in two lines.
class _ReelTitle extends StatelessWidget {
  const _ReelTitle(this.title, {required this.style});
  final String title;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final text = KDisplayText(title, style: style);
    if (KPerf.lowEnd || !title.contains(' ')) return text;
    return LayoutBuilder(
      builder: (context, box) {
        final probe = TextPainter(
          text: TextSpan(text: title, style: KText.forText(style, title)),
          maxLines: 2,
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.15),
        )..layout(maxWidth: box.maxWidth);
        final lines = probe.computeLineMetrics();
        var width = box.maxWidth;
        if (!probe.didExceedMaxLines && lines.length == 2 && lines.last.width < lines.first.width * 0.55) {
          final candidate = width * 0.8;
          probe.layout(maxWidth: candidate);
          if (!probe.didExceedMaxLines) width = candidate;
        }
        probe.dispose();
        return SizedBox(width: width, child: text);
      },
    );
  }
}

class _Save extends StatelessWidget {
  const _Save({required this.series});
  final Series series;

  @override
  Widget build(BuildContext context) {
    final saved = context.select<UserPrefs, bool>((p) => p.inMyList(series.id));
    final s = S.of(context);
    return Semantics(
      toggled: saved,
      child: Pressable(
        semanticLabel: s.dotJoin([saved ? s.remove : s.save, series.titleFor(s.lang), s.myList]),
        onTap: () async {
          final added = await context.read<UserPrefs>().toggleMyList(series.id);
          if (context.mounted) AppNav.toast(context, added ? s.addedToMyList : s.removedFromMyList);
        },
        child: SizedBox.square(
          dimension: 48,
          child: Center(
            child: Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: const Color(0x94000000),
                border: Border.all(color: Colors.white30),
              ),
              child: PopIn(
                key: ValueKey(saved),
                child: Icon(
                  saved ? Icons.bookmark_rounded : Icons.bookmark_border_rounded,
                  color: saved ? KAccent.emberOnVideo : Colors.white,
                  size: 21,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Each negative is also a button. Drag selection uses local coordinates
/// rather than swipe distance, so a finger can reverse course mid-gesture.
class _FilmStrip extends StatelessWidget {
  const _FilmStrip({required this.frames, required this.index, required this.onSelect});
  final List<Episode> frames;
  final int index;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final catalog = context.read<Catalog>();
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth / frames.length;
          void scrub(Offset p) => onSelect((p.dx / width).floor().clamp(0, frames.length - 1));
          return GestureDetector(
            onHorizontalDragStart: (d) => scrub(d.localPosition),
            onHorizontalDragUpdate: (d) => scrub(d.localPosition),
            child: CustomPaint(
              painter: const _Perforations(),
              child: SizedBox(
                height: 65,
                child: Stack(
                  children: [
                    Row(
                      children: [
                        for (final (i, ep) in frames.indexed)
                          Expanded(
                            child: Semantics(
                              selected: index == i,
                              child: Pressable(
                                haptic: false,
                                semanticLabel: s.dotJoin([
                                  catalog.seriesOf(ep)?.titleFor(s.lang) ?? '',
                                  ep.titleFor(s.lang),
                                ]),
                                onTap: () => onSelect(i),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 3),
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(5),
                                    child: Stack(
                                      fit: StackFit.expand,
                                      children: [
                                        KImage(
                                          _poster(catalog, ep),
                                          alignment: const Alignment(0, -0.68),
                                          cacheWidth: KImage.cacheWidthFor(context, width),
                                        ),
                                        if (i != index) const ColoredBox(color: Color(0x45000000)),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                    AnimatedPositioned(
                      left: width * index,
                      top: 9,
                      bottom: 9,
                      width: width,
                      duration: context.reduceMotion ? Duration.zero : const Duration(milliseconds: 175),
                      curve: Curves.easeOutCubic,
                      child: IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(width: 2, color: KAccent.emberOnVideo),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _Perforations extends CustomPainter {
  const _Perforations();

  @override
  void paint(Canvas canvas, Size size) {
    final count = math.max(1, (size.width / 11).floor());
    final pitch = size.width / count;
    final paint = Paint()..color = const Color(0x55FFF1DB);
    for (var i = 0; i < count; i++) {
      final x = (i + 0.5) * pitch;
      for (final y in [3.0, size.height - 3]) {
        final rect = Rect.fromCenter(center: Offset(x, y), width: 5, height: 3);
        canvas.drawRRect(RRect.fromRectAndRadius(rect, const Radius.circular(0.8)), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_Perforations old) => false;
}
