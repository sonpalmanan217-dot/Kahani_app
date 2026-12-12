import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../app/routes.dart';
import '../../design/widgets/skyline.dart';
import '../../design/widgets/widgets.dart';
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../state/catalog.dart';
import '../../state/access.dart';
import '../../state/user_prefs.dart';

/// Don't offer an unpublished series or a Premium exclusive in a
/// market where Premium is unavailable.
Iterable<Series> wheelStories(BuildContext context, Catalog catalog) {
  final allowed = context.select<AccessController, bool>((a) => a.isPremium || a.premiumAvailable);
  return catalog.series.where((s) => (allowed || !s.exclusive) && catalog.firstEpisode(s.id) != null);
}

/// An invitation in the genre rail. No new tab and no autoplay.
class SurpriseMe extends StatelessWidget {
  const SurpriseMe({super.key});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final s = S.of(context);
    return Pressable(
      onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const StoryWheel())),
      child: Center(
        child: Container(
          height: KSize.chipHeight,
          padding: const EdgeInsets.symmetric(horizontal: 13),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(KRadius.full),
            color: c.primarySoft,
            border: Border.all(color: c.ember.withValues(alpha: 0.48)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.shuffle_rounded, color: c.primary, size: 18),
              const SizedBox(width: 6),
              Text(
                s.surpriseMe,
                style: KText.caption.copyWith(color: c.primary, fontWeight: FontWeight.w600),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A hand-operated carousel of series with at least one published episode.
/// Only neighbouring posters are built, even with a large catalog.
class StoryWheel extends StatelessWidget {
  const StoryWheel({super.key});

  @override
  Widget build(BuildContext context) {
    context.select<Catalog, int>((c) => c.version);
    final catalog = context.read<Catalog>();
    final stories = wheelStories(context, catalog).toList();
    return Scaffold(
      backgroundColor: context.colors.bg,
      body: SafeArea(
        child: KContentWidth(
          child: stories.isEmpty
              ? Column(
                  children: [
                    const _TopBar(),
                    Expanded(child: Center(child: Text(S.of(context).seriesNotFound))),
                  ],
                )
              : _Wheel(stories: stories),
        ),
      ),
    );
  }
}

class _TopBar extends StatefulWidget {
  const _TopBar({this.series, this.moving = false});
  final Series? series;
  final bool moving;

  @override
  State<_TopBar> createState() => _TopBarState();
}

class _TopBarState extends State<_TopBar> {
  Timer? _feedback;

  @override
  void didUpdateWidget(_TopBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.moving || widget.series?.id != oldWidget.series?.id) {
      _feedback?.cancel();
      _feedback = null;
    }
  }

  @override
  void dispose() {
    _feedback?.cancel();
    super.dispose();
  }

  // Confirm the change beside the bookmark. A floating snack bar would
  // block the next spin and follow the viewer back to Home.
  void _toggle(String id) {
    unawaited(context.read<UserPrefs>().toggleMyList(id));
    _feedback?.cancel();
    setState(() {
      _feedback = Timer(const Duration(seconds: 2), () => setState(() => _feedback = null));
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.colors;
    final story = widget.series;
    final saved = context.select<UserPrefs, bool>((p) => story != null && p.inMyList(story.id));
    final confirming = _feedback != null;
    final label = confirming ? (saved ? s.addedToMyList : s.removedFromMyList) : s.storyWheel.toUpperCase();
    final style = confirming
        ? KText.caption.copyWith(color: c.primary, fontWeight: FontWeight.w600)
        : KText.kicker.copyWith(color: c.ink);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
      child: Row(
        children: [
          KIconButton(icon: Icons.close_rounded, onTap: () => Navigator.of(context).maybePop(), semanticLabel: s.close),
          Expanded(
            child: Semantics(
              liveRegion: confirming,
              child: Text(
                label,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: KText.forText(style, label),
              ),
            ),
          ),
          if (story == null)
            const SizedBox(width: 48)
          else
            IgnorePointer(
              ignoring: widget.moving,
              child: Semantics(
                toggled: saved,
                child: KIconButton(
                  icon: saved ? Icons.bookmark_rounded : Icons.bookmark_border_rounded,
                  semanticLabel: s.dotJoin([saved ? s.remove : s.save, story.titleFor(s.lang), s.myList]),
                  onTap: () => _toggle(story.id),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _Wheel extends StatefulWidget {
  const _Wheel({required this.stories});
  final List<Series> stories;

  @override
  State<_Wheel> createState() => _WheelState();
}

class _WheelState extends State<_Wheel> {
  final _random = math.Random();
  late List<Series> _stories = List.of(widget.stories)..shuffle(_random);
  // Leave room to turn backwards. No repeated list or extra page widgets.
  int _page = 100000;
  late final _turn = PageController(initialPage: _page, viewportFraction: 0.57, keepPage: false);
  bool _moving = false;
  int _offset = 0;
  Series _at(int page) => _stories[(page + _offset) % _stories.length];

  @override
  void didUpdateWidget(_Wheel oldWidget) {
    super.didUpdateWidget(oldWidget);
    // An editorial refresh can withdraw a title while the wheel is open.
    // Replace metadata in place, preserving the order and current poster.
    final id = _at(_page).id;
    final fresh = {for (final item in widget.stories) item.id: item};
    _stories = [
      for (final item in _stories)
        if (fresh.containsKey(item.id)) fresh.remove(item.id)!,
      ...fresh.values,
    ];
    _offset = math.max(0, _stories.indexWhere((s) => s.id == id)) - _page;
  }

  @override
  void dispose() {
    _turn.dispose();
    super.dispose();
  }

  // Treat the wheel like a selector. A page crossing the centre during a
  // flick is not a selection. Read the actual landing position so a drag
  // that interrupts a programmatic spin also commits the correct story.
  bool _onScroll(ScrollNotification n) {
    if (n.depth != 0 || n.metrics is! PageMetrics) return false;
    if (n is ScrollStartNotification && !_moving) {
      setState(() => _moving = true);
    } else if (n is ScrollEndNotification) {
      final page = (n.metrics as PageMetrics).page?.round() ?? _page;
      if (page != _page && KPerf.ambient(context)) KHaptics.selection();
      setState(() {
        _page = page;
        _moving = false;
      });
    }
    return false;
  }

  void _go(int page) {
    if (_moving || !_turn.hasClients || page < 0 || page == _page) return;
    if (!KPerf.ambient(context)) {
      _turn.jumpToPage(page);
      return;
    }
    final distance = (page - _page).abs();
    _turn.animateToPage(
      page,
      duration: Duration(milliseconds: distance == 1 ? 310 : 350 + 70 * distance),
      curve: const Cubic(0.26, 0.07, 0.23, 1),
    );
  }

  void _spin() {
    if (_stories.length < 2 || _moving) return;
    final limit = math.min(3, _stories.length - 1);
    _go(_page + (limit == 1 ? 1 : 2 + _random.nextInt(limit - 1)));
  }

  @override
  Widget build(BuildContext context) {
    final series = _at(_page);
    final multiple = _stories.length > 1;
    final s = S.of(context);
    final c = context.colors;
    final catalog = context.read<Catalog>();
    final genre = catalog.genreOfSeries(series)?.titleFor(s.lang);
    final title = series.titleFor(s.lang);
    final description = series.descriptionFor(s.lang);
    final (ep, resume) = context.select<UserPrefs, (Episode?, bool)>((prefs) {
      final e = catalog.resumeEpisode(series.id, prefs);
      return (e, e != null && (prefs.positionOf(e.id) > Duration.zero || e != catalog.firstEpisode(series.id)));
    });
    final locked = context.select<AccessController, bool>((a) => ep != null && a.gate(ep) != Gate.open);
    void details() => AppNav.openSeries(context, series.id);
    return Column(
      children: [
        _TopBar(series: series, moving: _moving),
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) {
              final height = math.min(box.maxWidth * 1.06, (box.maxHeight * 0.66).clamp(226.0, 490.0));
              return SingleChildScrollView(
                child: Column(
                  children: [
                    SizedBox(
                      height: height,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          const Positioned(
                            left: 0,
                            right: 0,
                            bottom: 0,
                            height: 154,
                            child: KahaniSkyline(sunset: true),
                          ),
                          RepaintBoundary(child: CustomPaint(painter: _Dial(_turn, c.ember, c.isLight))),
                          Semantics(
                            container: true,
                            label: s.storyWheel,
                            value: title,
                            increasedValue: multiple ? _at(_page + 1).titleFor(s.lang) : null,
                            decreasedValue: multiple ? _at(_page - 1).titleFor(s.lang) : null,
                            onIncrease: multiple && !_moving ? () => _go(_page + 1) : null,
                            onDecrease: multiple && !_moving ? () => _go(_page - 1) : null,
                            child: NotificationListener<ScrollNotification>(
                              onNotification: _onScroll,
                              child: PageView.builder(
                                controller: _turn,
                                physics: multiple
                                    ? const BouncingScrollPhysics()
                                    : const NeverScrollableScrollPhysics(),
                                itemBuilder: (context, p) {
                                  if (!multiple && p != _page) return const SizedBox.shrink();
                                  final item = _at(p);
                                  final selected = p == _page;
                                  return _Poster(
                                    key: ValueKey(p),
                                    controller: _turn,
                                    index: p,
                                    series: item,
                                    selected: selected && !_moving,
                                    onTap: _moving
                                        ? null
                                        : selected
                                        ? details
                                        : () => _go(p),
                                  );
                                },
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    AnimatedOpacity(
                      opacity: _moving ? 0.38 : 1,
                      duration: KPerf.ambient(context) ? KMotion.fast : Duration.zero,
                      curve: Curves.easeOut,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(22, 18, 22, 12),
                        child: Column(
                          children: [
                            Text(
                              s.dotJoin([?genre, s.episodesCount(catalog.episodeCount(series))]),
                              textAlign: TextAlign.center,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: KText.caption.copyWith(fontWeight: FontWeight.w600, color: c.primary),
                            ),
                            const SizedBox(height: 7),
                            Semantics(
                              liveRegion: true,
                              header: true,
                              child: KDisplayText(
                                title,
                                style: KText.marquee.copyWith(fontSize: 34, color: c.ink, height: 1.08),
                                textAlign: TextAlign.center,
                              ),
                            ),
                            if (description.isNotEmpty) ...[
                              const SizedBox(height: 8),
                              Text(
                                description,
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.center,
                                style: KText.forText(KText.body.copyWith(color: c.inkMuted), description),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
        IgnorePointer(
          ignoring: _moving,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 6, 20, 6),
            child: Column(
              children: [
                KButton(
                  icon: locked ? Icons.lock_outline_rounded : null,
                  label: locked
                      ? s.unlockTitle
                      : ep == null
                      ? s.play
                      : resume
                      ? s.continueEpisode(ep.episodeNumber)
                      : s.playEpisode(ep.episodeNumber),
                  variant: KButtonVariant.play,
                  height: KSize.ctaHeight,
                  onTap: ep == null ? null : () => AppNav.openPlayer(context, ep.id),
                ),
                if (multiple) ...[
                  const SizedBox(height: 2),
                  KButton(label: s.spinAgain, variant: KButtonVariant.text, icon: Icons.shuffle_rounded, onTap: _spin),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _Poster extends StatelessWidget {
  const _Poster({
    super.key,
    required this.controller,
    required this.index,
    required this.series,
    required this.selected,
    required this.onTap,
  });
  final PageController controller;
  final int index;
  final Series series;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final poster = series.poster.isNotEmpty
        ? series.poster
        : context.read<Catalog>().firstEpisode(series.id)?.poster ?? '';
    final width = math.min(KContentWidth.maxWidth, MediaQuery.sizeOf(context).width) * 0.57;
    final ambient = KPerf.ambient(context);
    return AnimatedBuilder(
      animation: controller,
      child: Pressable(
        onTap: onTap,
        scale: KMotion.cardPressScale,
        semanticLabel: s.dotJoin([if (selected) s.openSeries, series.titleFor(s.lang)]),
        child: Container(
          decoration: BoxDecoration(
            color: context.colors.isLight ? const Color(0xFFFFFAF2) : const Color(0xFF655343),
            borderRadius: BorderRadius.circular(19),
            boxShadow: const [
              BoxShadow(color: Color(0x55190D05), offset: Offset(0, 14), blurRadius: 22, spreadRadius: -6),
            ],
          ),
          padding: const EdgeInsets.all(1.5),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(17.5),
            child: Stack(
              fit: StackFit.expand,
              children: [
                KImage(poster, cacheWidth: KImage.cacheWidthFor(context, width), alignment: const Alignment(0, -0.5)),
                // Shade with distance, rather than flashing the poster
                // as the centre passes from one card to another.
                Positioned.fill(
                  child: IgnorePointer(child: CustomPaint(painter: _Shade(controller, index))),
                ),
                if (selected) ...[
                  Positioned(
                    left: 8,
                    right: 8,
                    bottom: 14,
                    child: Center(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: const Color(0xBA0E0B09),
                          borderRadius: BorderRadius.circular(22),
                          border: Border.all(color: Colors.white38),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(12, 7, 8, 7),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Flexible(
                                child: Text(
                                  s.fullSeries,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.25),
                                  style: KText.caption.copyWith(color: Colors.white),
                                ),
                              ),
                              const Icon(Icons.chevron_right_rounded, size: 18, color: Colors.white),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
                if (series.exclusive)
                  Positioned(
                    top: 12,
                    left: 12,
                    right: 12,
                    child: Align(alignment: Alignment.topLeft, child: ExclusiveBadge(s.premiumExclusiveBadge)),
                  ),
              ],
            ),
          ),
        ),
      ),
      builder: (context, child) {
        final page = _position(controller);
        final d = (index - page).clamp(-1.0, 1.0);
        return Align(
          child: FractionallySizedBox(
            widthFactor: 0.95,
            heightFactor: 0.78,
            child: Transform.translate(
              offset: Offset(-d * width * 0.07, d.abs() * 16),
              child: Transform.rotate(
                angle: ambient ? d * 0.115 : 0,
                child: Transform.scale(scale: 1 - d.abs() * 0.18, child: child),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _Shade extends CustomPainter {
  _Shade(this.controller, this.index) : super(repaint: controller);
  final PageController controller;
  final int index;

  @override
  void paint(Canvas canvas, Size size) {
    final distance = (index - _position(controller)).abs().clamp(0.0, 1.0);
    if (distance == 0) return;
    canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFF100D09).withValues(alpha: 0.26 * distance));
  }

  @override
  bool shouldRepaint(_Shade old) => controller != old.controller || index != old.index;
}

double _position(PageController controller) => controller.hasClients && controller.position.hasContentDimensions
    ? controller.page!
    : controller.initialPage.toDouble();

/// A calibrated brass ring underneath the posters. Coupled directly to the
/// scroll offset: no free-running ticker, and no rebuild during the spin.
class _Dial extends CustomPainter {
  _Dial(this.controller, this.accent, this.light) : super(repaint: controller);
  final PageController controller;
  final Color accent;
  final bool light;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final r = size.height * 0.465;
    final angle = (_position(controller) % 12) * math.pi / 6;
    final line = Paint()
      ..color = accent.withValues(alpha: 0.45)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.85;
    final glow = Rect.fromCircle(center: center, radius: r * 1.26);
    canvas.drawOval(
      glow,
      Paint()
        ..shader = RadialGradient(
          colors: [
            accent.withValues(alpha: light ? 0.26 : 0.16),
            accent.withAlpha(0),
          ],
        ).createShader(glow),
    );
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.drawCircle(Offset.zero, r * 0.98, line);
    canvas.rotate(angle);
    for (var i = 0; i < 72; i++) {
      final major = i % 6 == 0;
      line.strokeWidth = major ? 1.8 : 0.85;
      canvas.drawLine(Offset(0, r * (major ? 0.91 : 0.96)), Offset(0, r), line);
      if (major) canvas.drawCircle(Offset(0, r + 4), 1.8, line);
      canvas.rotate(math.pi / 36);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Dial old) => controller != old.controller || accent != old.accent || light != old.light;
}
