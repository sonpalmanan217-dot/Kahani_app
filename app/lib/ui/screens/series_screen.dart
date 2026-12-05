import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../models/models.dart';
import '../../state/catalog_controller.dart';
import '../actions.dart';
import '../strings.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// One series: big artwork header, then its parts in order.
class SeriesScreen extends StatelessWidget {
  const SeriesScreen({super.key, required this.series});

  final Series series;

  @override
  Widget build(BuildContext context) {
    final catalog = context.watch<CatalogController>();
    final eps = catalog.episodesOf(series.id);
    final page = PageInfo.byId(series.page);
    final firstUnwatched = eps.where((e) => !catalog.isCompleted(e.id)).firstOrNull ?? eps.firstOrNull;
    final top = MediaQuery.paddingOf(context).top;

    return Scaffold(
      body: CustomScrollView(
        slivers: [
          SliverAppBar(
            expandedHeight: 420 - top,
            pinned: true,
            backgroundColor: K.bg,
            leading: Padding(
              padding: const EdgeInsets.all(6),
              child: GlassChip(
                padding: EdgeInsets.zero,
                child: IconButton(
                  icon: const Icon(Icons.arrow_back_rounded, color: K.cream),
                  onPressed: () => Navigator.of(context).maybePop(),
                ),
              ),
            ),
            flexibleSpace: FlexibleSpaceBar(
              collapseMode: CollapseMode.parallax,
              background: Stack(
                fit: StackFit.expand,
                children: [
                  Poster(seed: series.id, url: series.posterUrl),
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        stops: [0.3, 1],
                        colors: [Colors.transparent, K.bg],
                      ),
                    ),
                  ),
                  Positioned(
                    left: 20,
                    right: 20,
                    bottom: 18,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Pill('@${page.instagram}', color: Color(page.colorValue)),
                        const SizedBox(height: 10),
                        Text(series.title, style: K.title(34, height: 1.2)),
                        if (series.description.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Text(series.description, style: K.label(15, color: K.muted, weight: FontWeight.w400)),
                        ],
                        const SizedBox(height: 14),
                        Row(
                          children: [
                            if (firstUnwatched != null)
                              GoldButton(
                                label: firstUnwatched == eps.first ? S.watchFromStart : '${S.episode} ${firstUnwatched.episodeNumber ?? ''} ${S.watch}',
                                onPressed: () => openStory(context, firstUnwatched, list: eps),
                              ),
                            const SizedBox(width: 14),
                            Text('${eps.length} ${S.episodes}', style: K.label(14, color: K.muted)),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.only(top: 8, bottom: 40),
            sliver: SliverList.builder(
              itemCount: eps.length,
              itemBuilder: (context, i) => StoryRow(
                episode: eps[i],
                number: eps[i].episodeNumber ?? i + 1,
                onTap: () => openStory(context, eps[i], list: eps),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Wide card for a series on the home screen.
class SeriesCard extends StatelessWidget {
  const SeriesCard({super.key, required this.series, required this.count});

  final Series series;
  final int count;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => SeriesScreen(series: series))),
      child: Container(
        width: 270,
        height: 170,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(K.radius),
          boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 18, offset: Offset(0, 10))],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(K.radius),
          child: Stack(
            fit: StackFit.expand,
            children: [
              Poster(seed: series.id, url: series.posterUrl),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.centerRight,
                    end: Alignment.centerLeft,
                    stops: [0.2, 1],
                    colors: [Colors.transparent, Color(0xE60A0706)],
                  ),
                ),
              ),
              Positioned(
                left: 16,
                top: 16,
                bottom: 16,
                width: 170,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    Text(series.title, maxLines: 3, overflow: TextOverflow.ellipsis, style: K.title(21, height: 1.25)),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        const Icon(Icons.video_library_rounded, size: 14, color: K.goldLight),
                        const SizedBox(width: 5),
                        Text('$count ${S.episodes}', style: K.label(13, color: K.goldLight, weight: FontWeight.w600)),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
