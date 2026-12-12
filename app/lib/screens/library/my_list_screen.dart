import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../app/routes.dart';
import '../../app/shell.dart';
import '../../design/widgets/widgets.dart';
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../services/download_service.dart';
import '../../state/catalog.dart';
import '../../state/user_prefs.dart';

enum _Tab { saved, downloads, history }

/// Screen 14 — My List with Saved / Downloads / History tabs.
class MyListScreen extends StatefulWidget {
  const MyListScreen({super.key});

  @override
  State<MyListScreen> createState() => _MyListScreenState();
}

class _MyListScreenState extends State<MyListScreen> {
  _Tab _tab = _Tab.saved;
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
                  child: Text(
                    s.myListTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: KText.display.copyWith(fontSize: 24, height: 32 / 24, color: c.ink),
                  ),
                ),
                const SizedBox(height: 18),
                _Segmented(
                  labels: [s.tabSaved, s.tabDownloads, s.tabHistory],
                  index: _tab.index,
                  onChanged: (i) => setState(() {
                    if (_tab == _Tab.saved) _swipeHintSeen = true;
                    _tab = _Tab.values[i];
                  }),
                ),
              ],
            ),
          ),
          Expanded(
            child: AnimatedSwitcher(
              duration: KMotion.base,
              switchInCurve: KMotion.easeOut,
              switchOutCurve: Curves.easeIn,
              transitionBuilder: (child, anim) => FadeTransition(opacity: anim, child: child),
              layoutBuilder: (current, previous) =>
                  Stack(alignment: Alignment.topCenter, children: [...previous, ?current]),
              child: body,
            ),
          ),
        ],
      ),
    );
  }
}

// ------------------------------------------------------------------ segmented

class _Segmented extends StatelessWidget {
  const _Segmented({required this.labels, required this.index, required this.onChanged});

  final List<String> labels;
  final int index;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final pill = dark ? c.border : c.bg;
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(KRadius.md)),
      child: LayoutBuilder(
        builder: (context, box) {
          final n = labels.length;
          final w = (box.maxWidth - 4 * (n - 1)) / n;
          return SizedBox(
            height: 40,
            child: Stack(
              children: [
                AnimatedPositioned(
                  duration: context.reduceMotion ? Duration.zero : KMotion.base,
                  curve: KMotion.easeOut,
                  left: index * (w + 4),
                  top: 0,
                  bottom: 0,
                  width: w,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: pill,
                      borderRadius: BorderRadius.circular(10),
                      boxShadow: dark
                          ? null
                          : const [BoxShadow(color: Color(0x14000000), blurRadius: 8, offset: Offset(0, 2))],
                    ),
                  ),
                ),
                Row(
                  children: [
                    for (var i = 0; i < n; i++) ...[
                      if (i > 0) const SizedBox(width: 4),
                      Expanded(
                        child: Semantics(
                          selected: i == index,
                          button: true,
                          child: Pressable(
                            onTap: i == index ? null : () => onChanged(i),
                            scale: 0.96,
                            child: Center(
                              child: AnimatedDefaultTextStyle(
                                duration: KMotion.base,
                                style: KText.caption.copyWith(
                                  fontWeight: FontWeight.w600,
                                  color: i == index ? c.ink : c.inkMuted,
                                ),
                                child: Text(labels[i], maxLines: 1, overflow: TextOverflow.ellipsis),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

// ------------------------------------------------------------------ rows

class _ItemRow extends StatelessWidget {
  const _ItemRow({
    required this.image,
    required this.seed,
    required this.genre,
    required this.title,
    required this.meta,
    required this.progress,
    required this.onTap,
    this.onLongPress,
    this.onPlay,
    this.playLabel,
  });

  final String image;
  final String seed;
  final String genre;
  final String title;
  final String meta;
  final double progress;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  /// One-tap play / resume. Shows a saffron play circle at the row's end.
  final VoidCallback? onPlay;
  final String? playLabel;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final cacheW = (72 * MediaQuery.devicePixelRatioOf(context)).round();
    final art = KImage(image, seed: seed, cacheWidth: cacheW);
    return Pressable(
      onTap: onTap,
      onLongPress: onLongPress,
      scale: 0.97,
      semanticLabel: title,
      child: ColoredBox(
        color: c.bg,
        child: Row(
          children: [
            RepaintBoundary(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: SizedBox(
                  width: 72,
                  height: 104,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      art,
                      if (progress > 0)
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          child: ProgressLine(value: progress, track: const Color(0x8C000000)),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (genre.isNotEmpty)
                    Text(
                      genre,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      // Saffron as TEXT on light uses the darker #C2570D (AA contrast), as in the design.
                      style: KText.label.copyWith(
                        color: Theme.of(context).brightness == Brightness.dark ? c.primary : const Color(0xFFC2570D),
                      ),
                    ),
                  const SizedBox(height: 2),
                  Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: KText.bodyStrong.copyWith(height: 21 / 15, color: c.ink),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    meta,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: KText.caption.copyWith(fontWeight: FontWeight.w400, color: c.inkMuted),
                  ),
                ],
              ),
            ),
            if (onPlay != null) ...[
              const SizedBox(width: 4),
              _PlayButton(onTap: onPlay!, label: playLabel ?? title),
            ] else
              const SizedBox(width: 8),
          ],
        ),
      ),
    );
  }
}

/// 48x48 hit area around a 36 saffron play circle (no shadow).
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
            decoration: BoxDecoration(color: c.primary, shape: BoxShape.circle),
            child: SizedBox(width: 36, height: 36, child: Icon(Icons.play_arrow_rounded, size: 22, color: c.onPrimary)),
          ),
        ),
      ),
    );
  }
}

/// Swipe left to remove: red-free neutral background with a "Remove" label.
class _Removable extends StatelessWidget {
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
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.colors;
    return Dismissible(
      key: ValueKey('dismiss-$id'),
      direction: DismissDirection.endToStart,
      dismissThresholds: {DismissDirection.endToStart: threshold},
      confirmDismiss: confirm == null ? null : (_) => confirm!(),
      movementDuration: KMotion.base,
      resizeDuration: context.reduceMotion ? null : KMotion.base,
      onDismissed: (_) => onRemove(),
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: KSpace.s5),
        decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(12)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.delete_outline_rounded, size: 20, color: c.ink),
            const SizedBox(width: 6),
            Text(
              s.remove,
              style: KText.caption.copyWith(fontWeight: FontWeight.w600, color: c.ink),
            ),
          ],
        ),
      ),
      child: child,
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
        child: SizedBox(
          height: 52,
          child: Row(
            children: [
              Icon(icon, size: 22, color: c.ink),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: KText.body.copyWith(color: c.ink),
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
              style: KText.heading.copyWith(color: c.ink),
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
    // Rebuild only when the list or the reached episode changes (not on every progress tick).
    context.select<UserPrefs, String>((p) => p.myList.map((id) => '$id:${_reached(catalog, p, id)}').join(','));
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
    final offset = hint ? 1 : 0;
    return ListView.separated(
      controller: controller,
      padding: _ListPadding.value,
      itemCount: items.length + offset,
      separatorBuilder: (_, i) => SizedBox(height: hint && i == 0 ? 12 : 14),
      itemBuilder: (context, i) {
        if (hint && i == 0) {
          return Row(
            children: [
              Icon(Icons.swipe_left_rounded, size: 16, color: c.inkMuted),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  s.swipeHint,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: KText.caption.copyWith(fontWeight: FontWeight.w400, color: c.inkMuted),
                ),
              ),
            ],
          );
        }
        final series = items[i - offset];
        final total = catalog.episodeCount(series);
        final n = _reached(catalog, prefs, series.id);
        final meta = n == 0
            ? s.notStarted(total)
            : s.dotJoin([s.epOfTotal(n, total), if (_newEpToday(catalog, series)) s.newEpToday]);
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

        return _Removable(
          id: 'saved-${series.id}',
          onRemove: remove,
          child: _ItemRow(
            image: series.poster,
            seed: series.id,
            genre: _genreLabel(catalog, series, s.lang),
            title: series.titleFor(s.lang),
            meta: meta,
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
        );
      },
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
    context.select<UserPrefs, String>(
      (p) => downloads.downloadedIds.map((id) => '$id:${(p.progressFraction(id, 100) * 20).round()}').join(','),
    );
    final prefs = context.read<UserPrefs>();

    if (!catalog.isReady) return _SkeletonList(controller: controller);

    // Group downloaded episodes by series, keeping download order.
    final groups = <String, List<Episode>>{};
    for (final id in downloads.downloadedIds) {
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

    final count = entries.fold<int>(0, (a, g) => a + g.value.length);
    final bytes = entries.fold<int>(0, (a, g) => a + g.value.fold<int>(0, (b, e) => b + downloads.bytesOf(e.id)));

    return ListView.separated(
      controller: controller,
      padding: _ListPadding.value,
      itemCount: entries.length + 1,
      separatorBuilder: (_, i) => SizedBox(height: i == 0 ? 18 : 14),
      itemBuilder: (context, i) {
        if (i == 0) {
          return Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(KRadius.md)),
            child: Row(
              children: [
                Icon(Icons.download_rounded, size: 20, color: c.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    s.downloadsSummary(count, s.fileSize(bytes)),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: KText.caption.copyWith(fontWeight: FontWeight.w400, color: c.ink),
                  ),
                ),
              ],
            ),
          );
        }
        final g = entries[i - 1];
        final series = catalog.seriesById(g.key)!;
        final eps = g.value;
        final size = eps.fold<int>(0, (a, e) => a + downloads.bytesOf(e.id));
        final watched = eps.fold<double>(0, (a, e) => a + prefs.progressFraction(e.id, e.durationSec));
        final progress = watched / eps.length;
        final target = eps.firstWhere((e) => !prefs.isCompleted(e.id), orElse: () => eps.first);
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
        return _Removable(
          id: 'dl-${series.id}',
          onRemove: remove,
          threshold: 0.5,
          confirm: confirm,
          child: _ItemRow(
            image: series.poster,
            seed: series.id,
            genre: _genreLabel(catalog, series, s.lang),
            title: series.titleFor(s.lang),
            meta: s.epsDownloaded(eps.length, s.fileSize(size)),
            progress: progress >= 0.02 ? progress : 0,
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
        );
      },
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
            padding: EdgeInsets.only(top: row.first ? 0 : 8),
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
                        style: KText.label.copyWith(color: c.inkMuted),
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
                              style: KText.caption.copyWith(fontWeight: FontWeight.w600, color: c.inkMuted),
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
          padding: const EdgeInsets.only(bottom: 14),
          child: _ItemRow(
            image: ep.poster.isNotEmpty ? ep.poster : (series?.poster ?? ''),
            seed: ep.id,
            genre: '',
            title: epTitle.isNotEmpty ? epTitle : s.dotJoin([seriesTitle, s.epShort(ep.episodeNumber)]),
            // The latest entry keeps a relative time on its own line; the day headers cover the rest.
            meta: [
              s.dotJoin([seriesTitle, s.epShort(ep.episodeNumber)]),
              if (isLatest) s.watchedAgo(h.at, now),
            ].join('\n'),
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
    final c = context.colors;
    final pick = playTodaysPick ? context.read<Catalog>().todaysPick(context.read<UserPrefs>().interests) : null;
    void browse() => AppNav.switchTab(context, AppTab.home);
    return LayoutBuilder(
      builder: (context, box) => SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: box.maxHeight),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: KSpace.s8, vertical: KSpace.s6),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  width: 72,
                  height: 72,
                  decoration: BoxDecoration(color: c.primary.withValues(alpha: 0.12), shape: BoxShape.circle),
                  child: Icon(icon, size: 32, color: c.primary),
                ),
                const SizedBox(height: KSpace.s4),
                Text(
                  title,
                  textAlign: TextAlign.center,
                  style: KText.heading.copyWith(color: c.ink),
                ),
                const SizedBox(height: 6),
                Text(
                  message,
                  textAlign: TextAlign.center,
                  style: KText.body.copyWith(fontSize: 14, height: 20 / 14, color: c.inkMuted),
                ),
                const SizedBox(height: KSpace.s5),
                if (pick != null) ...[
                  KButton(
                    label: s.watchTodaysPick,
                    icon: Icons.play_arrow_rounded,
                    expand: false,
                    onTap: () => AppNav.openPlayer(context, pick.id),
                  ),
                  const SizedBox(height: KSpace.s2),
                  KButton(label: s.browseStories, variant: KButtonVariant.secondary, expand: false, onTap: browse),
                ] else
                  KButton(label: s.browseStories, expand: false, onTap: browse),
              ],
            ),
          ),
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
        separatorBuilder: (_, _) => const SizedBox(height: 14),
        itemBuilder: (_, _) => const Row(
          children: [
            Skeleton(width: 72, height: 104, radius: 12),
            SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Skeleton(width: 70, height: 10, radius: 4),
                  SizedBox(height: 8),
                  Skeleton(height: 16, radius: 4),
                  SizedBox(height: 8),
                  Skeleton(width: 120, height: 12, radius: 4),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
