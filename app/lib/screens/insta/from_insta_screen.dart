import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart' hide Thumb;
import 'package:provider/provider.dart';

import '../../app/routes.dart';
import '../../app/shell.dart';
import '../../design/widgets/widgets.dart';
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../state/access.dart';
import '../../state/catalog.dart';
import '../../state/rules.dart';
import '../../state/user_prefs.dart';
import '../series/episode_row.dart';

/// Screen 16 · Arrived from an Instagram reel / share link.
///
/// Big poster with "You watched Part 1 on Instagram", the episode title and
/// app code, a "Play Part 2" button, and the next app-only parts.
class FromInstaScreen extends StatelessWidget {
  const FromInstaScreen({super.key, required this.episodeId});

  final String episodeId;

  static void _close(BuildContext context) {
    final nav = Navigator.of(context);
    if (nav.canPop()) {
      nav.pop();
    } else {
      AppNav.switchTab(context, AppTab.home);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final catalog = context.watch<Catalog>();
    final ep = catalog.episodeById(episodeId) ?? catalog.byCode(episodeId);

    final Widget body;
    if (ep != null) {
      body = _Content(episode: ep, onClose: () => _close(context));
    } else if (!catalog.isReady || catalog.loading) {
      // Still loading (or refreshing a stale cache that predates this link).
      body = _Skeleton(onClose: () => _close(context));
    } else {
      body = _NotFound(onClose: () => _close(context));
    }

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light.copyWith(statusBarColor: Colors.transparent),
      child: Scaffold(
        backgroundColor: c.bg,
        // Tablets / foldables: a centred phone-width column.
        body: KContentWidth(
          child: AnimatedSwitcher(duration: KMotion.base, child: body),
        ),
      ),
    );
  }
}

double _headerHeight(BuildContext context) => math.min(420, MediaQuery.sizeOf(context).height * 0.52);

class _Content extends StatefulWidget {
  const _Content({required this.episode, required this.onClose});

  final Episode episode;
  final VoidCallback onClose;

  @override
  State<_Content> createState() => _ContentState();
}

class _ContentState extends State<_Content> {
  UserPrefs? _prefs;
  ModalRoute<dynamic>? _route;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Same as the Series page: UserPrefs notifies every second while the
    // player (pushed on top for a next part) saves progress. Listen by hand
    // and only rebuild while this page is showing; ModalRoute.of makes us
    // rebuild anyway when the player pops, so the part rows show their
    // Watched / progress state.
    _route = ModalRoute.of(context);
    if (_prefs == null) {
      _prefs = context.read<UserPrefs>();
      _prefs!.addListener(_onPrefs);
    }
  }

  void _onPrefs() {
    if (!mounted) return;
    if (_route?.isCurrent ?? true) setState(() {});
  }

  @override
  void dispose() {
    _prefs?.removeListener(_onPrefs);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final episode = widget.episode;
    final onClose = widget.onClose;
    final s = S.of(context);
    final c = context.colors;
    final l = s.lang;
    final catalog = context.watch<Catalog>();
    final access = context.watch<AccessController>();
    final prefs = context.read<UserPrefs>();
    final newViewer = context.select<UserPrefs, bool>((p) => !p.hasHistory);
    final series = catalog.seriesOf(episode);
    final genre = series == null ? null : catalog.genreOfSeries(series);
    final part = episode.partLabelFor(l);
    final nextParts = catalog
        .episodesOf(episode.seriesId)
        .where((e) => e.episodeNumber > episode.episodeNumber)
        .take(3)
        .toList();
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final playLabel = part.isEmpty ? s.play : s.playPart(part);
    void play() => AppNav.openPlayer(context, episode.id, replace: true);

    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
      padding: EdgeInsets.only(bottom: 28 + bottomInset),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Header(
            episode: episode,
            part: part,
            meta: s.dotJoin([
              genre?.titleFor(l) ?? '',
              formatDuration(episode.duration),
              if (episode.hasCode) s.appCode(episode.appCode),
            ]),
            onPlay: play,
            onClose: onClose,
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
            child: _Rise(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  KButton(label: playLabel, icon: Icons.play_arrow_rounded, onTap: play),
                  if (newViewer) ...[
                    const SizedBox(height: 14),
                    Text(
                      s.skipSetupNote,
                      textAlign: TextAlign.center,
                      style: KText.caption.copyWith(fontSize: 12, fontWeight: FontWeight.w400, color: c.inkMuted),
                    ),
                  ],
                  if (series != null && nextParts.isNotEmpty) ...[
                    // The header's 48 dp "Full series" hit area reaches up into this gap.
                    SizedBox(height: 26 - SectionHeader.slopAbove(KSpace.s2)),
                    SectionHeader(
                      title: s.alsoOnlyOnApp,
                      actionLabel: s.fullSeries,
                      onAction: () => AppNav.openSeries(context, series.id),
                      padding: EdgeInsets.zero,
                      gap: KSpace.s2,
                    ),
                    // Same row as the series page: gold crown + "Premium or watch 1 ad" when locked.
                    for (final e in nextParts)
                      EpisodeRow(
                        episode: e,
                        info: EpisodeRowInfo.of(s, e, prefs, access),
                        title: s.partTitle(
                          e.partLabelFor(l).isNotEmpty ? e.partLabelFor(l) : s.partN(e.episodeNumber),
                          e.titleFor(l),
                        ),
                        onTap: () => AppNav.openPlayer(context, e.id),
                      ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.episode,
    required this.part,
    required this.meta,
    required this.onPlay,
    required this.onClose,
  });

  final Episode episode;
  final String part;
  final String meta;

  /// The poster is the biggest target on the page: tapping it plays.
  final VoidCallback onPlay;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final top = MediaQuery.paddingOf(context).top;
    final title = s.titleWithPart(episode.titleFor(s.lang), part);
    return SizedBox(
      height: _headerHeight(context),
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Screen readers get the caption once, as text; the Play action is
          // the "Play Part 2" button below, not this poster shortcut.
          Positioned.fill(
            child: Semantics(
              container: true,
              label: s.dotJoin([if (part.isNotEmpty) s.watchedPart1, title, meta]),
              child: const SizedBox.expand(),
            ),
          ),
          ExcludeSemantics(
            child: Pressable(
              onTap: onPlay,
              scale: 0.99,
              button: false,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  const ColoredBox(color: Color(0xFF3A140C)),
                  Hero(
                    tag: HeroTags.episode(episode.id),
                    child: KImage(episode.poster, seed: episode.id, placeholderColor: const Color(0xFF3A140C)),
                  ),
                  // Top scrim behind the close button and the Instagram pill.
                  Positioned(
                    left: 0,
                    right: 0,
                    top: 0,
                    height: top + 96,
                    child: const DecoratedBox(decoration: BoxDecoration(gradient: KScrim.top)),
                  ),
                  // Play mark over the open art, above the caption.
                  Positioned(
                    left: 0,
                    right: 0,
                    top: top + 48,
                    bottom: 170,
                    child: const Center(child: _PlayMark()),
                  ),
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: Container(
                      // Soft gradient scrim (no hard edge); the fade starts well above the text.
                      decoration: const BoxDecoration(gradient: KScrim.bottomStrong),
                      constraints: const BoxConstraints(minHeight: 170),
                      alignment: Alignment.bottomLeft,
                      padding: const EdgeInsets.fromLTRB(20, 48, 20, 20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (part.isNotEmpty) ...[
                            Row(
                              children: [
                                const Icon(Icons.check_rounded, size: 16, color: Color(0xFF4ADE80)),
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    s.watchedPart1,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: KText.caption.copyWith(
                                      fontWeight: FontWeight.w400,
                                      color: Colors.white.withValues(alpha: 0.9),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                          ],
                          Text(
                            title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: KText.display.copyWith(fontSize: 26, height: 34 / 26, color: Colors.white),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            meta,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: KText.caption.copyWith(
                              fontWeight: FontWeight.w400,
                              color: Colors.white.withValues(alpha: 0.85),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Positioned(
            // 48 dp tap target around the 40 pt circle.
            top: top + 2,
            left: 14,
            right: 16,
            child: Row(
              children: [
                _CloseButton(onTap: onClose),
                const Spacer(),
                const _FromInstagramPill(),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CloseButton extends StatelessWidget {
  const _CloseButton({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      semanticLabel: S.of(context).close,
      child: SizedBox(
        width: KSize.tapTarget,
        height: KSize.tapTarget,
        child: Center(
          child: Container(
            width: 40,
            height: 40,
            // 60% black + a faint light rim so it reads on dark, busy art.
            decoration: BoxDecoration(
              color: const Color(0x99000000),
              shape: BoxShape.circle,
              border: Border.all(color: const Color(0x40FFFFFF)),
            ),
            alignment: Alignment.center,
            child: const Icon(Icons.close_rounded, size: 22, color: Colors.white),
          ),
        ),
      ),
    );
  }
}

class _FromInstagramPill extends StatelessWidget {
  const _FromInstagramPill();

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return Container(
      height: 32,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(KRadius.full)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const CustomPaint(size: Size.square(14), painter: _InstagramGlyph()),
          const SizedBox(width: 6),
          Text(
            s.fromInstagram,
            style: KText.caption.copyWith(fontSize: 12, fontWeight: FontWeight.w600, color: const Color(0xFF111113)),
          ),
        ],
      ),
    );
  }
}

/// Outline camera glyph (rounded square, lens, dot).
class _InstagramGlyph extends CustomPainter {
  const _InstagramGlyph();

  static const _color = Color(0xFFC13584);

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final stroke = Paint()
      ..color = _color
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.11;
    final inset = w * 0.08;
    canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromLTWH(inset, inset, w - inset * 2, w - inset * 2), Radius.circular(w * 0.28)),
      stroke,
    );
    canvas.drawCircle(Offset(w / 2, w / 2), w * 0.2, stroke);
    canvas.drawCircle(Offset(w * 0.74, w * 0.26), w * 0.055, Paint()..color = _color);
  }

  @override
  bool shouldRepaint(_InstagramGlyph oldDelegate) => false;
}

/// 64 px dark circle with a white play glyph (the poster plays). Solid
/// enough to read on light art; quieter than the saffron Play button.
class _PlayMark extends StatelessWidget {
  const _PlayMark();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 64,
      height: 64,
      decoration: BoxDecoration(
        color: const Color(0x80000000),
        shape: BoxShape.circle,
        border: Border.all(color: const Color(0xB3FFFFFF), width: 2),
      ),
      alignment: Alignment.center,
      child: const Icon(Icons.play_arrow_rounded, size: 38, color: Colors.white),
    );
  }
}

class _Skeleton extends StatelessWidget {
  const _Skeleton({required this.onClose});
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    return Stack(
      children: [
        Shimmer(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Skeleton(height: _headerHeight(context), radius: 0),
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 18, 20, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Skeleton(height: KSize.buttonHeight),
                    SizedBox(height: 28),
                    Skeleton.line(width: 160, height: 14),
                    SizedBox(height: 16),
                    Row(
                      children: [
                        Skeleton(width: 52, height: 72, radius: 10),
                        SizedBox(width: 12),
                        Skeleton.line(width: 180),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        Positioned(
          top: top + 4,
          left: 16,
          child: _CloseButton(onTap: onClose),
        ),
      ],
    );
  }
}

class _NotFound extends StatelessWidget {
  const _NotFound({required this.onClose});
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.colors;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Icon(Icons.movie_filter_outlined, size: 44, color: c.inkMuted),
            const SizedBox(height: 14),
            Text(
              s.episodeNotFound,
              textAlign: TextAlign.center,
              style: KText.bodyStrong.copyWith(color: c.ink),
            ),
            const SizedBox(height: 20),
            KButton(label: s.close, variant: KButtonVariant.secondary, onTap: onClose),
          ],
        ),
      ),
    );
  }
}

/// Body entrance: rise 14 px + fade, 500 ms ease-out (reduce motion → fade).
class _Rise extends StatefulWidget {
  const _Rise({required this.child});
  final Widget child;

  @override
  State<_Rise> createState() => _RiseState();
}

class _RiseState extends State<_Rise> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 500))
    ..forward();
  late final Animation<double> _t = CurvedAnimation(parent: _c, curve: KMotion.easeOut);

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
              builder: (context, child) => Transform.translate(offset: Offset(0, 14 * (1 - _t.value)), child: child),
            ),
    );
  }
}
