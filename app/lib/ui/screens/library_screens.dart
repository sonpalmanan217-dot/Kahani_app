import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../config.dart';
import '../../services/download_service.dart';
import '../../state/catalog_controller.dart';
import '../actions.dart';
import '../strings.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// Search by title, character or deity, in Hindi or Hinglish.
class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key, this.bottomInset = 0});

  final double bottomInset;

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final _q = TextEditingController();

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  /// Most-used tags across the catalog, for quick taps.
  List<String> _trending(CatalogController c) {
    final counts = <String, int>{};
    for (final e in c.episodes) {
      for (final t in e.tags) {
        counts[t] = (counts[t] ?? 0) + 1;
      }
    }
    final list = counts.keys.toList()..sort((a, b) => counts[b]!.compareTo(counts[a]!));
    return list.take(10).toList();
  }

  @override
  Widget build(BuildContext context) {
    final catalog = context.watch<CatalogController>();
    final query = _q.text.trim();
    final results = query.isEmpty ? catalog.feed : catalog.search(query);
    final top = MediaQuery.paddingOf(context).top;

    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(20, top + 16, 20, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(S.search, style: K.title(32)),
                const SizedBox(height: 14),
                TextField(
                  controller: _q,
                  onChanged: (_) => setState(() {}),
                  style: K.label(17),
                  cursorColor: K.gold,
                  decoration: InputDecoration(
                    hintText: S.searchHint,
                    hintStyle: K.label(15, color: K.faint, weight: FontWeight.w400),
                    prefixIcon: const Icon(Icons.search_rounded, color: K.gold),
                    suffixIcon: query.isEmpty
                        ? null
                        : IconButton(
                            icon: const Icon(Icons.close_rounded, color: K.muted),
                            onPressed: () => setState(_q.clear),
                          ),
                    filled: true,
                    fillColor: K.surface,
                    contentPadding: const EdgeInsets.symmetric(vertical: 16),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(30),
                      borderSide: BorderSide(color: K.gold.withValues(alpha: 0.2)),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(30),
                      borderSide: const BorderSide(color: K.gold, width: 1.4),
                    ),
                  ),
                ),
                if (query.isEmpty) ...[
                  const SizedBox(height: 18),
                  Text(S.trending, style: K.label(14, color: K.muted)),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final t in _trending(catalog))
                        Pressable(
                          onTap: () => setState(() => _q.text = t),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                            decoration: BoxDecoration(
                              color: K.surface2,
                              borderRadius: BorderRadius.circular(30),
                              border: Border.all(color: K.gold.withValues(alpha: 0.18)),
                            ),
                            child: Text('#$t', style: K.label(14, color: K.goldLight)),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                ],
              ],
            ),
          ),
        ),
        if (results.isEmpty)
          const SliverFillRemaining(
            hasScrollBody: false,
            child: EmptyState(icon: Icons.travel_explore_rounded, title: S.noResults, message: S.searchHint),
          )
        else
          SliverList.builder(
            itemCount: results.length,
            itemBuilder: (context, i) => StoryRow(
              episode: results[i],
              onTap: () => openStory(context, results[i], list: results),
            ),
          ),
        SliverToBoxAdapter(child: SizedBox(height: widget.bottomInset + 24)),
      ],
    );
  }
}

/// Stories saved on the phone for offline watching.
class DownloadsScreen extends StatelessWidget {
  const DownloadsScreen({super.key, this.bottomInset = 0});

  final double bottomInset;

  @override
  Widget build(BuildContext context) {
    final catalog = context.watch<CatalogController>();
    final downloads = context.watch<DownloadService>();
    final eps = [for (final id in downloads.downloadedIds) ?catalog.episodeById(id)];
    final top = MediaQuery.paddingOf(context).top;

    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(20, top + 16, 20, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(S.downloads, style: K.title(32)),
                if (!downloads.isPremium() || !AppConfig.premiumEnabled)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      S.freeSlots(downloads.freeSlotsLeft),
                      style: K.label(14, color: K.goldLight, weight: FontWeight.w500),
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (eps.isEmpty)
          const SliverFillRemaining(
            hasScrollBody: false,
            child: EmptyState(icon: Icons.download_for_offline_rounded, title: S.noDownloadsTitle, message: S.noDownloads),
          )
        else
          SliverList.builder(
            itemCount: eps.length,
            itemBuilder: (context, i) => StoryRow(
              episode: eps[i],
              onTap: () => openStory(context, eps[i], list: eps),
              trailing: IconButton(
                icon: const Icon(Icons.delete_outline_rounded, color: K.muted),
                onPressed: () => downloads.remove(eps[i].id),
              ),
            ),
          ),
        SliverToBoxAdapter(child: SizedBox(height: bottomInset + 24)),
      ],
    );
  }
}
