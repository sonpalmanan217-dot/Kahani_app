import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../app/routes.dart';
import '../../app/shell.dart';
import '../../config.dart';
import '../../design/widgets/widgets.dart';
import '../../design/widgets/cinema_ticket.dart';
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../services/download_service.dart';
import '../../services/premium_service.dart';
import '../../state/catalog.dart';
import '../../state/user_prefs.dart';

enum _Tab { saved, downloads, history }

/// Screen 14 — My List with Saved / Downloads / History tabs (Jump Cut:
/// follows the theme, paper by default).
class MyListScreen extends StatefulWidget {
  const MyListScreen({super.key});

  @override
  State<MyListScreen> createState() => _MyListScreenState();
}

class _MyListScreenState extends State<MyListScreen> {
  _Tab _tab = _Tab.saved;

  /// +1 when the last switch went right (the new page slides in from the
  /// right), -1 when it went left.
  int _dir = 1;
  final _scroll = <_Tab, ScrollController>{for (final t in _Tab.values) t: ScrollController()};
  int _lastReselect = 0;

  /// Rows the user swiped away whose removal is still in flight. Keeps a
  /// dismissed [Dismissible] out of the tree until the provider catches up.
  final Set<String> _hidden = {};

  /// The swipe / long-press hint above Saved shows once per session: it is
  /// retired as soon as the viewer leaves the Saved tab or removes a row.
  bool _swipeHintSeen = false;

  @override
  void initState() {
    super.initState();
    _lastReselect = context.read<ShellController>().reselectCount;
  }

  @override
  void dispose() {
    for (final c in _scroll.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _onReselect() {
    final c = _scroll[_tab]!;
    if (!c.hasClients) return;
    if (context.reduceMotion) {
      c.jumpTo(0);
    } else {
      c.animateTo(0, duration: KMotion.slow, curve: KMotion.easeOut);
    }
  }

  Future<void> _hideWhile(String key, Future<void> Function() op) async {
    setState(() => _hidden.add(key));
    try {
      await op();
    } finally {
      if (mounted) setState(() => _hidden.remove(key));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.colors;
    final top = MediaQuery.paddingOf(context).top;
    final reduce = context.reduceMotion;

    final reselect = context.select<ShellController, (AppTab, int)>((sh) => (sh.tab, sh.reselectCount));
    if (reselect.$1 == AppTab.myList && reselect.$2 != _lastReselect) {
      _lastReselect = reselect.$2;
      WidgetsBinding.instance.addPostFrameCallback((_) => _onReselect());
    } else {
      _lastReselect = reselect.$2;
    }

    final body = switch (_tab) {
      _Tab.saved => _SavedList(key: const ValueKey(_Tab.saved), controller: _scroll[_Tab.saved]!, state: this),
      _Tab.downloads => _DownloadsList(
        key: const ValueKey(_Tab.downloads),
        controller: _scroll[_Tab.downloads]!,
        state: this,
      ),
      _Tab.history => _HistoryList(key: const ValueKey(_Tab.history), controller: _scroll[_Tab.history]!),
    };

    return ColoredBox(
      color: c.bg,
      // Tablets / foldables: a centred phone-width column.
      child: KContentWidth(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(KSpace.gutter, math.max(52, top + 8), KSpace.gutter, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Semantics(
                    header: true,
                    child: KDisplayText(s.myListTitle, maxLines: 1, style: KText.marquee.copyWith(color: c.ink)),
                  ),
                  const SizedBox(height: 14),
                  KSegmented(
                    labels: [s.tabSaved, s.tabDownloads, s.tabHistory],
                    index: _tab.index,
                    onChanged: (i) => setState(() {
                      if (_tab == _Tab.saved) _swipeHintSeen = true;
                      _dir = i > _tab.index ? 1 : -1;
                      _tab = _Tab.values[i];
                    }),
                  ),
                ],
              ),
            ),
            Expanded(
              // Pages switch with a crossfade + a 12 dp shift (200 ms).
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 200),
                switchInCurve: KMotion.easeOut,
                switchOutCurve: Curves.easeIn,
                transitionBuilder: (child, anim) {
                  final incoming = child.key == body.key;
                  final fade = FadeTransition(opacity: anim, child: child);
                  if (reduce) return fade;
                  return AnimatedBuilder(
                    animation: anim,
                    builder: (context, child) => Transform.translate(
                      offset: Offset((incoming ? _dir : -_dir) * 12 * (1 - anim.value), 0),
                      child: child,
                    ),
                    child: fade,
                  );
                },
                layoutBuilder: (current, previous) =>
                    Stack(alignment: Alignment.topCenter, children: [...previous, ?current]),
                child: body,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ------------------------------------------------------------------ rows

/// Text heights of a list row at the current text scale (row extents are
/// fixed per scale, so the list never measures rows while scrolling).
class _RowMetrics {
  _RowMetrics(BuildContext context) : scaler = MediaQuery.textScalerOf(context);

  final TextScaler scaler;

  static const thumbW = 72.0;
  static const thumbH = 112.0;
  static const gap = 14.0;

  /// Kicker + 2-line title + 1-line meta + the "new part today" line, with
  /// Devanagari line heights (the taller case), plus a little air.
  double get textHeight =>
      scaler.scale(13) * 1.45 +
      2 +
      2 * scaler.scale(15) * 1.5 +
      2 +
      scaler.scale(13) * 1.5 +
      4 +
      scaler.scale(13) * 1.5 +
      6;

  double get extent => math.max(thumbH, textHeight) + 16 + gap;
}

class _ItemRow extends StatelessWidget {
  const _ItemRow({
    required this.image,
    required this.seed,
    required this.kicker,
    required this.title,
    required this.meta,
    required this.progress,
    required this.onTap,
    this.isNewToday = false,
    this.onLongPress,
    this.onPlay,
    this.playLabel,
    this.downloading,
    this.metaLines = 2,
  });

  final String image;
  final String seed;

  /// Genre (Saved, Downloads) or series (History), shown as a kicker.
  final String kicker;
  final String title;
  final String meta;
  final double progress;
  final bool isNewToday;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  /// One-tap play / resume. Shows a saffron play disc at the row's end.
  final VoidCallback? onPlay;
  final String? playLabel;

  /// 0..1 while a download of this row is running (a ring replaces play).
  final double? downloading;

  /// Fixed-extent lists (Saved, Downloads) keep the meta to one line.
  final int metaLines;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.colors;
    final art = KImage(image, seed: seed, cacheWidth: KImage.cacheWidthFor(context, _RowMetrics.thumbW));
    return Pressable(
      onTap: onTap,
      onLongPress: onLongPress,
      scale: KMotion.cardPressScale,
      semanticLabel: isNewToday ? s.dotJoin([title, s.newEpToday]) : title,
      child: CinemaTicket(
        stub: 64,
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Row(
            children: [
              RepaintBoundary(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: SizedBox(
                    width: _RowMetrics.thumbW,
                    height: _RowMetrics.thumbH,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        art,
                        if (progress > 0)
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: 0,
                            child: EmberProgress(value: progress, height: 3, trackColor: const Color(0x8C000000)),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (kicker.isNotEmpty)
                      Text(
                        kicker.toUpperCase(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: KText.forText(
                          KText.kickerSmall.copyWith(
                            fontSize: 13,
                            height: 18 / 13,
                            color: c.inkMuted,
                            // Devanagari is never letter-spaced.
                            letterSpacing: KText.hasDevanagari(kicker) ? 0 : null,
                          ),
                          kicker,
                          minHeight: 1.45,
                        ),
                      ),
                    const SizedBox(height: 2),
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: KText.forText(KText.bodyStrong.copyWith(color: c.ink), title),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      meta,
                      maxLines: metaLines,
                      overflow: TextOverflow.ellipsis,
                      style: KText.forText(
                        KText.caption.copyWith(fontWeight: FontWeight.w400, color: c.inkMuted),
                        meta,
                      ),
                    ),
                    if (isNewToday) ...[
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          const EmberDot(size: 6),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              s.newEpToday,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: KText.forText(
                                KText.caption.copyWith(fontWeight: FontWeight.w600, color: c.primary),
                                s.newEpToday,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 16),
              if (downloading != null)
                SizedBox(
                  width: 48,
                  child: Center(child: _DownloadRing(value: downloading!)),
                )
              else
                _PlayButton(onTap: onPlay ?? onTap, label: playLabel ?? s.dotJoin([s.play, title])),
            ],
          ),
        ),
      ),
    );
  }
}

/// 48x48 hit area around a 44 saffron-tint play disc.
class _PlayButton extends StatelessWidget {
  const _PlayButton({required this.onTap, required this.label});

  final VoidCallback onTap;
  final String label;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Pressable(
      onTap: onTap,
      scale: 0.9,
      semanticLabel: label,
      child: SizedBox(
        width: 48,
        height: 48,
        child: Center(
          child: DecoratedBox(
            decoration: BoxDecoration(color: c.primarySoft, shape: BoxShape.circle),
            child: SizedBox(width: 44, height: 44, child: Icon(Icons.play_arrow_rounded, size: 26, color: c.primary)),
          ),
        ),
      ),
    );
  }
}

/// A 28 dp ring for a download in progress ([DownloadService.progressOf]).
class _DownloadRing extends StatelessWidget {
  const _DownloadRing({required this.value});

  final double value;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Semantics(
      value: '${(value * 100).round()}%',
      child: SizedBox(
        width: 48,
        height: 48,
        child: Center(
          child: CustomPaint(
            size: const Size.square(28),
            painter: _RingPainter(value: value, track: c.border, fill: c.primary),
          ),
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter({required this.value, required this.track, required this.fill});

  final double value;
  final Color track;
  final Color fill;

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 3.0;
    final rect = (Offset.zero & size).deflate(stroke / 2);
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(rect, 0, 2 * math.pi, false, p..color = track);
    canvas.drawArc(rect, -math.pi / 2, 2 * math.pi * value.clamp(0.0, 1.0), false, p..color = fill);
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.value != value || old.track != track || old.fill != fill;
}

/// Swipe left to remove: a soft danger tint with a trash icon that grows as
/// the drag passes the threshold (medium haptic once on crossing).
class _Removable extends StatefulWidget {
  const _Removable({
    required this.id,
    required this.onRemove,
    required this.child,
    this.threshold = 0.35,
    this.confirm,
  });

  final String id;
  final VoidCallback onRemove;
  final Widget child;
  final double threshold;

  /// Optional confirmation before the row is dismissed.
  final Future<bool> Function()? confirm;

  @override
  State<_Removable> createState() => _RemovableState();
}

class _RemovableState extends State<_Removable> {
  final _progress = ValueNotifier<double>(0);

  @override
  void dispose() {
    _progress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.colors;
    return Dismissible(
      key: ValueKey('dismiss-${widget.id}'),
      direction: DismissDirection.endToStart,
      dismissThresholds: {DismissDirection.endToStart: widget.threshold},
      confirmDismiss: widget.confirm == null ? null : (_) => widget.confirm!(),
      movementDuration: KMotion.base,
      resizeDuration: context.reduceMotion ? null : KMotion.base,
      onUpdate: (d) {
        _progress.value = d.progress;
        if (d.reached && !d.previousReached) KHaptics.medium();
      },
      onDismissed: (_) => widget.onRemove(),
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: KSpace.s5),
        decoration: BoxDecoration(
          color: c.danger.withValues(alpha: 0.15),
          borderRadius: BorderRadius.circular(KRadius.poster),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ValueListenableBuilder<double>(
              valueListenable: _progress,
              builder: (context, p, child) {
                final k = p < widget.threshold ? 0.8 + 0.2 * (p / widget.threshold) : 1.1;
                return Transform.scale(scale: k, child: child);
              },
              child: Icon(Icons.delete_outline_rounded, size: 22, color: c.danger),
            ),
            const SizedBox(width: 6),
            Text(
              s.remove,
              style: KText.caption.copyWith(fontWeight: FontWeight.w600, color: c.danger),
            ),
          ],
        ),
      ),
      child: widget.child,
    );
  }
}

/// Long-press menu: open / remove.
Future<void> _showRowMenu(
  BuildContext context, {
  required String title,
  required String openLabel,
  required VoidCallback onOpen,
  required VoidCallback onRemove,
}) {
  final s = S.of(context);
  return showKSheet<void>(
    context,
    builder: (ctx) {
      final c = ctx.colors;
      Widget option(IconData icon, String label, VoidCallback onTap) => Pressable(
        onTap: () {
          Navigator.of(ctx).pop();
          onTap();
        },
        scale: 0.98,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(12)),
                child: Icon(icon, size: 20, color: c.ink),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: KText.forText(KText.body.copyWith(fontWeight: FontWeight.w500, color: c.ink), label),
                ),
              ),
            ],
          ),
        ),
      );
      return Padding(
        padding: const EdgeInsets.fromLTRB(KSpace.s5, KSpace.s2, KSpace.s5, KSpace.s4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: KText.forText(KText.heading.copyWith(color: c.ink), title),
            ),
            const SizedBox(height: KSpace.s2),
            option(Icons.play_arrow_rounded, openLabel, onOpen),
            option(Icons.delete_outline_rounded, s.remove, onRemove),
          ],
        ),
      );
    },
  );
}

/// Bottom-sheet confirmation (same pattern as "Clear history").
Future<bool> _confirmSheet(
  BuildContext context, {
  required String title,
  required String body,
  required String action,
}) async {
  final s = S.of(context);
  final ok = await showKSheet<bool>(
    context,
    builder: (ctx) {
      final c = ctx.colors;
      return Padding(
        padding: const EdgeInsets.fromLTRB(KSpace.s5, KSpace.s2, KSpace.s5, KSpace.s4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: KText.title.copyWith(color: c.ink)),
            const SizedBox(height: KSpace.s1),
            Text(body, style: KText.body.copyWith(color: c.inkMuted)),
            const SizedBox(height: KSpace.s5),
            KButton(label: action, onTap: () => Navigator.of(ctx).pop(true)),
            const SizedBox(height: KSpace.s2),
            KButton(label: s.cancel, variant: KButtonVariant.secondary, onTap: () => Navigator.of(ctx).pop(false)),
          ],
        ),
      );
    },
  );
  return ok == true;
}

// ------------------------------------------------------------------ helpers

String _genreLabel(Catalog catalog, Series? series, String lang) {
  if (series == null) return '';
  return catalog.genreOfSeries(series)?.labelFor(lang) ?? '';
}

/// Highest episode number the viewer has reached in a series (0 = not started).
int _reached(Catalog catalog, UserPrefs prefs, String seriesId) {
  final eps = catalog.episodesOf(seriesId);
  var started = false;
  for (final e in eps) {
    if (prefs.isCompleted(e.id) || prefs.positionOf(e.id) > Duration.zero) {
      started = true;
      break;
    }
  }
  if (!started) return 0;
  return catalog.resumeEpisode(seriesId, prefs)?.episodeNumber ?? 0;
}

bool _newEpToday(Catalog catalog, Series series) {
  if (!series.newEpDaily) return false;
  final now = catalog.now.toLocal();
  for (final e in catalog.episodesOf(series.id)) {
    final at = e.publishAt.toLocal();
    if (!e.publishAt.isAfter(catalog.now) && at.year == now.year && at.month == now.month && at.day == now.day) {
      return true;
    }
  }
  return false;
}

class _ListPadding {
  static const EdgeInsets value = EdgeInsets.fromLTRB(KSpace.gutter, 18, KSpace.gutter, KSpace.s6);
}

// ------------------------------------------------------------------ saved

/// Share of a series watched: completed episodes plus the partial one, over all.
double _seriesProgress(Catalog catalog, UserPrefs prefs, String seriesId, int total) {
  if (total == 0) return 0;
  var sum = 0.0;
  for (final e in catalog.episodesOf(seriesId)) {
    sum += prefs.isCompleted(e.id) ? 1 : prefs.progressFraction(e.id, e.durationSec);
  }
  return (sum / total).clamp(0.0, 1.0);
}

class _SavedList extends StatelessWidget {
  const _SavedList({super.key, required this.controller, required this.state});

  final ScrollController controller;
  final _MyListScreenState state;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.colors;
    final catalog = context.watch<Catalog>();
    // Rebuild only when the list, the reached episode or the progress bar
    // (in 2% steps) changes, not on every progress tick.
    context.select<UserPrefs, String>(
      (p) => p.myList
          .map((id) {
            final series = catalog.seriesById(id);
            final total = series == null ? 0 : catalog.episodeCount(series);
            return '$id:${_reached(catalog, p, id)}:${(_seriesProgress(catalog, p, id, total) * 50).round()}';
          })
          .join(','),
    );
    final prefs = context.read<UserPrefs>();

    if (!catalog.isReady) return _SkeletonList(controller: controller);

    // Newest saved first.
    final ids = prefs.myList.toList().reversed.where((id) => !state._hidden.contains('saved:$id'));
    final items = ids.map(catalog.seriesById).whereType<Series>().toList();
    if (items.isEmpty) {
      return _Empty(
        icon: Icons.bookmark_border_rounded,
        title: s.emptySavedTitle,
        message: s.emptySaved,
        playTodaysPick: true,
      );
    }

    final hint = !state._swipeHintSeen;
    final m = _RowMetrics(context);
    final list = ListView.builder(
      controller: controller,
      padding: _ListPadding.value.copyWith(top: hint ? 10 : 18),
      itemCount: items.length,
      itemExtent: m.extent,
      itemBuilder: (context, i) {
        final series = items[i];
        final total = catalog.episodeCount(series);
        final n = _reached(catalog, prefs, series.id);
        final meta = n == 0 ? s.notStarted(total) : s.epOfTotal(n, total);
        final progress = _seriesProgress(catalog, prefs, series.id, total);
        void remove() {
          final p = context.read<UserPrefs>();
          final messenger = ScaffoldMessenger.maybeOf(context);
          state._swipeHintSeen = true;
          state._hideWhile('saved:${series.id}', () async {
            await p.toggleMyList(series.id);
          });
          messenger
            ?..hideCurrentSnackBar()
            ..showSnackBar(
              SnackBar(
                content: Text(s.removedFromMyList),
                duration: const Duration(seconds: 4),
                action: SnackBarAction(
                  label: s.undo,
                  onPressed: () {
                    if (!p.inMyList(series.id)) p.toggleMyList(series.id);
                  },
                ),
              ),
            );
        }

        void open() => AppNav.openSeries(context, series.id);
        void play() {
          final eps = catalog.episodesOf(series.id);
          final ep = catalog.resumeEpisode(series.id, prefs) ?? (eps.isEmpty ? null : eps.first);
          if (ep == null) return open();
          AppNav.openPlayer(context, ep.id);
        }

        return Padding(
          padding: const EdgeInsets.only(bottom: _RowMetrics.gap),
          child: _Removable(
            id: 'saved-${series.id}',
            onRemove: remove,
            child: _ItemRow(
              image: series.poster,
              seed: series.id,
              kicker: _genreLabel(catalog, series, s.lang),
              title: series.titleFor(s.lang),
              meta: meta,
              isNewToday: _newEpToday(catalog, series),
              metaLines: 1,
              progress: progress >= 0.02 ? progress : 0,
              onTap: open,
              onPlay: play,
              playLabel: s.dotJoin([n == 0 ? s.play : s.resume, series.titleFor(s.lang)]),
              onLongPress: () => _showRowMenu(
                context,
                title: series.titleFor(s.lang),
                openLabel: s.openSeries,
                onOpen: open,
                onRemove: remove,
              ),
            ),
          ),
        );
      },
    );
    if (!hint) return list;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(KSpace.gutter, 14, KSpace.gutter, 0),
          child: Row(
            children: [
              Icon(Icons.swipe_left_rounded, size: 16, color: c.inkMuted),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  s.swipeHint,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: KText.forText(
                    KText.captionSoft.copyWith(fontSize: 13, height: 18 / 13, color: c.inkMuted),
                    s.swipeHint,
                  ),
                ),
              ),
            ],
          ),
        ),
        Expanded(child: list),
      ],
    );
  }
}

// ------------------------------------------------------------------ downloads

class _DownloadsList extends StatelessWidget {
  const _DownloadsList({super.key, required this.controller, required this.state});

  final ScrollController controller;
  final _MyListScreenState state;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.colors;
    final catalog = context.watch<Catalog>();
    final downloads = context.watch<DownloadService>();
    final isPremium = context.select<PremiumService, bool>((p) => p.isPremium);
    context.select<UserPrefs, String>(
      (p) => downloads.downloadedIds.map((id) => '$id:${(p.progressFraction(id, 100) * 20).round()}').join(','),
    );
    final prefs = context.read<UserPrefs>();

    if (!catalog.isReady) return _SkeletonList(controller: controller);

    // Group downloaded (and downloading) episodes by series, keeping
    // download order.
    final groups = <String, List<Episode>>{};
    final done = downloads.downloadedIds.toSet();
    final ids = [
      ...downloads.downloadedIds,
      for (final e in catalog.episodes)
        if (!done.contains(e.id) && downloads.progressOf(e.id) != null) e.id,
    ];
    for (final id in ids) {
      final e = catalog.episodeById(id);
      if (e == null) continue;
      if (state._hidden.contains('dl:${e.seriesId}')) continue;
      groups.putIfAbsent(e.seriesId, () => []).add(e);
    }
    for (final list in groups.values) {
      list.sort((a, b) => a.episodeNumber.compareTo(b.episodeNumber));
    }
    final entries = groups.entries.where((g) => catalog.seriesById(g.key) != null).toList();
    if (entries.isEmpty) {
      return _Empty(icon: Icons.download_for_offline_outlined, title: s.emptyDownloadsTitle, message: s.emptyDownloads);
    }

    final count = entries.fold<int>(0, (a, g) => a + g.value.where((e) => done.contains(e.id)).length);
    final bytes = entries.fold<int>(0, (a, g) => a + g.value.fold<int>(0, (b, e) => b + downloads.bytesOf(e.id)));
    const limit = AppConfig.freeDownloadLimit;
    final m = _RowMetrics(context);

    return CustomScrollView(
      controller: controller,
      slivers: [
        SliverPadding(
          padding: _ListPadding.value.copyWith(bottom: 18),
          sliver: SliverToBoxAdapter(
            child: Container(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
              decoration: BoxDecoration(
                color: c.isLight ? c.surfaceRaised : c.surface,
                borderRadius: BorderRadius.circular(KRadius.lg),
                border: c.isLight ? null : Border.all(color: c.border),
                boxShadow: c.cardShadow,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(color: c.primarySoft, borderRadius: BorderRadius.circular(12)),
                        child: Icon(Icons.download_rounded, size: 20, color: c.primary),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          s.downloadsSummary(count, s.fileSize(bytes)),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: KText.forText(
                            KText.body.copyWith(fontWeight: FontWeight.w500, color: c.ink),
                            s.downloadsSummary(count, s.fileSize(bytes)),
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (!isPremium) ...[
                    const SizedBox(height: 12),
                    EmberProgress(
                      value: (downloads.usedSlots / limit).clamp(0.0, 1.0),
                      height: 6,
                      radius: 3,
                      head: false,
                      trackColor: c.isLight ? c.surface : c.surfaceRaised,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      s.freeDownloadsLeft(downloads.freeSlotsLeft, limit),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: KText.caption.copyWith(fontWeight: FontWeight.w400, color: c.inkMuted),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
        SliverPadding(
          padding: _ListPadding.value.copyWith(top: 0),
          sliver: SliverFixedExtentList.builder(
            itemExtent: m.extent,
            itemCount: entries.length,
            itemBuilder: (context, i) {
              final g = entries[i];
              final series = catalog.seriesById(g.key)!;
              final eps = g.value;
              final saved = eps.where((e) => done.contains(e.id)).toList();
              final running = eps.map((e) => downloads.progressOf(e.id)).whereType<double>().toList();
              final size = eps.fold<int>(0, (a, e) => a + downloads.bytesOf(e.id));
              final watched = eps.fold<double>(0, (a, e) => a + prefs.progressFraction(e.id, e.durationSec));
              final progress = watched / eps.length;
              final target = (saved.isEmpty ? eps : saved).firstWhere(
                (e) => !prefs.isCompleted(e.id),
                orElse: () => (saved.isEmpty ? eps : saved).first,
              );
              void remove() {
                state._hideWhile('dl:${series.id}', () async {
                  final dl = context.read<DownloadService>();
                  for (final e in eps) {
                    await dl.remove(e.id);
                  }
                });
                AppNav.toast(context, s.downloadRemoved);
              }

              // Re-downloading costs data: removal is confirmed first.
              Future<bool> confirm() =>
                  _confirmSheet(context, title: s.remove, body: s.removeDownloadConfirm, action: s.remove);

              void open() => AppNav.openPlayer(context, target.id);
              return Padding(
                padding: const EdgeInsets.only(bottom: _RowMetrics.gap),
                child: _Removable(
                  id: 'dl-${series.id}',
                  onRemove: remove,
                  threshold: 0.5,
                  confirm: confirm,
                  child: _ItemRow(
                    image: series.poster,
                    seed: series.id,
                    kicker: _genreLabel(catalog, series, s.lang),
                    title: series.titleFor(s.lang),
                    meta: s.epsDownloaded(saved.length, s.fileSize(size)),
                    metaLines: 1,
                    progress: progress >= 0.02 ? progress : 0,
                    downloading: running.isEmpty ? null : running.reduce((a, b) => a + b) / running.length,
                    onTap: open,
                    onPlay: open,
                    playLabel: s.dotJoin([s.play, series.titleFor(s.lang)]),
                    onLongPress: () => _showRowMenu(
                      context,
                      title: series.titleFor(s.lang),
                      openLabel: s.play,
                      onOpen: open,
                      onRemove: () async {
                        if (await confirm()) remove();
                      },
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

// ------------------------------------------------------------------ history

/// Day bucket header in the History list.
class _DayHeader {
  const _DayHeader(this.label, {required this.first});

  final String label;
  final bool first;
}

class _HistoryList extends StatelessWidget {
  const _HistoryList({super.key, required this.controller});

  final ScrollController controller;

  Future<void> _confirmClear(BuildContext context) async {
    final s = S.of(context);
    final ok = await _confirmSheet(context, title: s.clearHistory, body: s.clearHistoryConfirm, action: s.clearHistory);
    if (ok && context.mounted) await context.read<UserPrefs>().clearHistory();
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.colors;
    final catalog = context.watch<Catalog>();
    // Minute-level signature: entries + rounded progress (avoid per-tick rebuilds).
    context.select<UserPrefs, String>(
      (p) => p.history
          .take(200)
          .map(
            (h) =>
                '${h.episodeId}@${h.at.millisecondsSinceEpoch ~/ 60000}'
                '/${p.isCompleted(h.episodeId) ? -1 : p.positionOf(h.episodeId).inSeconds ~/ 10}',
          )
          .join(','),
    );
    final prefs = context.read<UserPrefs>();

    if (!catalog.isReady) return _SkeletonList(controller: controller);

    final now = DateTime.now();
    final items = prefs.history
        .map((h) => (h, catalog.episodeById(h.episodeId)))
        .where((x) => x.$2 != null)
        .map((x) => (x.$1, x.$2!))
        .toList();
    if (items.isEmpty) {
      return _Empty(
        icon: Icons.history_rounded,
        title: s.emptyHistoryTitle,
        message: s.emptyHistory,
        playTodaysPick: true,
      );
    }

    // Flat list: day headers ("Today" / "Yesterday" / "Earlier") + rows.
    final today = DateTime(now.year, now.month, now.day);
    final rows = <Object>[];
    String? bucket;
    for (final it in items) {
      final at = it.$1.at.toLocal();
      final days = today.difference(DateTime(at.year, at.month, at.day)).inDays;
      final label = days <= 0 ? s.historyToday : (days == 1 ? s.historyYesterday : s.historyEarlier);
      if (label != bucket) {
        rows.add(_DayHeader(label, first: bucket == null));
        bucket = label;
      }
      rows.add(it);
    }

    return ListView.builder(
      controller: controller,
      padding: _ListPadding.value.copyWith(top: 6),
      itemCount: rows.length,
      itemBuilder: (context, i) {
        final row = rows[i];
        if (row is _DayHeader) {
          return Padding(
            padding: EdgeInsets.only(top: row.first ? 0 : 6, bottom: 2),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Row(
                children: [
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: Text(
                        row.label.toUpperCase(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: KText.forText(
                          KText.kicker.copyWith(
                            color: c.inkMuted,
                            letterSpacing: KText.hasDevanagari(row.label) ? 0 : null,
                          ),
                          row.label,
                          minHeight: 1.45,
                        ),
                      ),
                    ),
                  ),
                  if (row.first)
                    Pressable(
                      onTap: () => _confirmClear(context),
                      semanticLabel: s.clearHistory,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
                        child: Padding(
                          padding: const EdgeInsets.only(left: KSpace.s3),
                          child: Center(
                            widthFactor: 1,
                            child: Text(
                              s.clearHistory,
                              style: KText.caption.copyWith(fontWeight: FontWeight.w600, color: c.primary),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );
        }
        final (h, ep) = row as (HistoryEntry, Episode);
        final series = catalog.seriesOf(ep);
        final epTitle = ep.titleFor(s.lang);
        final seriesTitle = series?.titleFor(s.lang) ?? '';
        final isLatest = identical(h, items.first.$1);
        final progress = prefs.progressFraction(ep.id, ep.durationSec);
        return Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: _ItemRow(
            image: ep.poster.isNotEmpty ? ep.poster : (series?.poster ?? ''),
            seed: ep.id,
            kicker: seriesTitle,
            title: epTitle.isNotEmpty ? epTitle : s.dotJoin([seriesTitle, s.epShort(ep.episodeNumber)]),
            // The latest entry keeps a relative time; the day headers cover the rest.
            meta: s.dotJoin([s.epShort(ep.episodeNumber), if (isLatest) s.watchedAgo(h.at, now)]),
            progress: progress,
            onTap: () => AppNav.openPlayer(context, ep.id),
          ),
        );
      },
    );
  }
}

// ------------------------------------------------------------------ empty + loading

class _Empty extends StatelessWidget {
  const _Empty({required this.icon, required this.title, required this.message, this.playTodaysPick = false});

  final IconData icon;
  final String title;
  final String message;

  /// Primary action plays today's pick (browse becomes the secondary action).
  final bool playTodaysPick;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final catalog = context.read<Catalog>();
    final interests = context.read<UserPrefs>().interests;
    final pick = playTodaysPick ? catalog.todaysPick(interests) : null;
    final posters = [
      for (final se in catalog.forYou(interests))
        if (se.poster.isNotEmpty) se.poster,
    ].take(3).toList();
    void browse() => AppNav.switchTab(context, AppTab.home);
    // One shared empty-state look across the app.
    return KEmptyState(
      icon: icon,
      illustration: posters.length < 3 ? null : _PosterFan(posters: posters),
      title: title,
      message: message,
      padding: const EdgeInsets.symmetric(horizontal: KSpace.s8, vertical: KSpace.s6),
      actionLabel: pick != null ? s.watchTodaysPick : s.browseStories,
      actionIcon: pick != null ? Icons.play_arrow_rounded : null,
      onAction: pick != null ? () => AppNav.openPlayer(context, pick.id) : browse,
      secondaryLabel: pick != null ? s.browseStories : null,
      onSecondary: pick != null ? browse : null,
    );
  }
}

/// Three posters fanned (-7° / 0 / +7°), 56×100, radius 10.
class _PosterFan extends StatelessWidget {
  const _PosterFan({required this.posters});

  final List<String> posters;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final cacheW = KImage.cacheWidthFor(context, 56);
    Widget poster(String src) => DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        boxShadow: c.isLight ? KShadows.art(const Color(0x5917130F), 0.6) : null,
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: SizedBox(width: 56, height: 100, child: KImage(src, cacheWidth: cacheW)),
      ),
    );
    return ExcludeSemantics(
      child: SizedBox(
        width: 150,
        height: 116,
        child: Stack(
          alignment: Alignment.center,
          clipBehavior: Clip.none,
          children: [
            Transform.translate(
              offset: const Offset(-40, 6),
              child: Transform.rotate(angle: -7 * math.pi / 180, child: poster(posters[0])),
            ),
            Transform.translate(
              offset: const Offset(40, 6),
              child: Transform.rotate(angle: 7 * math.pi / 180, child: poster(posters[2])),
            ),
            poster(posters[1]),
          ],
        ),
      ),
    );
  }
}

class _SkeletonList extends StatelessWidget {
  const _SkeletonList({required this.controller});

  final ScrollController controller;

  @override
  Widget build(BuildContext context) {
    return Shimmer(
      child: ListView.separated(
        controller: controller,
        physics: const NeverScrollableScrollPhysics(),
        padding: _ListPadding.value,
        itemCount: 4,
        separatorBuilder: (_, _) => const SizedBox(height: _RowMetrics.gap),
        itemBuilder: (_, _) => const Row(
          children: [
            Skeleton(width: _RowMetrics.thumbW, height: _RowMetrics.thumbH, radius: 12),
            SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Skeleton(width: 70, height: 12, radius: 6),
                  SizedBox(height: 10),
                  Skeleton(height: 16, radius: 8),
                  SizedBox(height: 10),
                  Skeleton(width: 120, height: 12, radius: 6),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
