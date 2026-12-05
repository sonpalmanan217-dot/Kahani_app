import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../config.dart';
import '../../models/models.dart';
import '../../state/catalog_controller.dart';
import '../actions.dart';
import '../strings.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'library_screens.dart';
import 'premium_screen.dart';
import 'series_screen.dart';
import 'story_feed_screen.dart';

/// Tabs: home, the swipeable stories feed, search, downloads (+ Premium
/// only when PREMIUM_ENABLED is on).
class HomeShell extends StatefulWidget {
  const HomeShell({super.key, this.initialTab = 0});

  final int initialTab;

  @override
  State<HomeShell> createState() => HomeShellState();
}

class HomeShellState extends State<HomeShell> {
  late int tab = widget.initialTab;

  void goTo(int i) => setState(() => tab = i);

  static const _navHeight = 74.0;

  @override
  Widget build(BuildContext context) {
    final catalog = context.watch<CatalogController>();
    final feed = catalog.feed;
    final items = [
      (Icons.home_rounded, S.home),
      (Icons.slow_motion_video_rounded, S.reels),
      (Icons.search_rounded, S.search),
      (Icons.download_rounded, S.downloads),
      if (AppConfig.premiumEnabled) (Icons.workspace_premium_rounded, S.premium),
    ];
    final bottomInset = _navHeight + MediaQuery.paddingOf(context).bottom;

    return Scaffold(
      extendBody: true,
      body: IndexedStack(
        index: tab,
        children: [
          HomeScreen(bottomInset: bottomInset),
          ColoredBox(
            color: Colors.black,
            child: feed.isEmpty
                ? const SizedBox.shrink()
                : StoryFeed(
                    key: ValueKey(feed.map((e) => e.id).join(',')),
                    episodes: feed,
                    active: tab == 1,
                    bottomInset: _navHeight,
                  ),
          ),
          SearchScreen(bottomInset: bottomInset),
          DownloadsScreen(bottomInset: bottomInset),
          if (AppConfig.premiumEnabled) const PremiumScreen(asTab: true),
        ],
      ),
      bottomNavigationBar: ClipRect(
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
          child: Container(
            decoration: BoxDecoration(
              color: K.bg.withValues(alpha: tab == 1 ? 0.55 : 0.82),
              border: Border(top: BorderSide(color: K.gold.withValues(alpha: 0.12))),
            ),
            child: SafeArea(
              top: false,
              child: SizedBox(
                height: _navHeight,
                child: Row(
                  children: [
                    for (var i = 0; i < items.length; i++)
                      Expanded(
                        child: _NavItem(icon: items[i].$1, label: items[i].$2, selected: tab == i, onTap: () => goTo(i)),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({required this.icon, required this.label, required this.selected, required this.onTap});

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOut,
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 4),
            decoration: BoxDecoration(
              color: selected ? K.gold.withValues(alpha: 0.16) : Colors.transparent,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Icon(icon, size: 26, color: selected ? K.gold : K.muted),
          ),
          const SizedBox(height: 3),
          Text(
            label,
            style: K.label(12, color: selected ? K.goldLight : K.muted, weight: selected ? FontWeight.w700 : FontWeight.w500),
          ),
        ],
      ),
    );
  }
}

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key, this.bottomInset = 0});

  final double bottomInset;

  @override
  Widget build(BuildContext context) {
    final catalog = context.watch<CatalogController>();
    final today = catalog.today;
    final early = catalog.comingEarly.firstOrNull;
    final cont = catalog.continueWatching.where((e) => e.id != today?.id).toList();

    return RefreshIndicator(
      onRefresh: catalog.refresh,
      child: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(child: _Header(offline: catalog.offline)),
          if (catalog.episodes.isEmpty && catalog.loading)
            const SliverFillRemaining(child: Center(child: CircularProgressIndicator())),
          if (today != null) SliverToBoxAdapter(child: _HeroCard(episode: today)),
          if (cont.isNotEmpty) ...[
            const SliverToBoxAdapter(child: SectionHeader(title: S.continueWatching)),
            SliverToBoxAdapter(
              child: _Rail(
                height: 150 * 16 / 9,
                children: [
                  for (final e in cont)
                    StoryCard(
                      episode: e,
                      progress: catalog.progressOf(e),
                      onTap: () => openStory(context, e, list: cont),
                    ),
                ],
              ),
            ),
          ],
          if (early != null) SliverToBoxAdapter(child: _EarlyCard(episode: early)),
          const SliverToBoxAdapter(child: AdBanner()),
          for (final page in PageInfo.all) ..._pageShelf(context, catalog, page),
          SliverToBoxAdapter(child: SizedBox(height: bottomInset + 24)),
        ],
      ),
    );
  }

  List<Widget> _pageShelf(BuildContext context, CatalogController catalog, PageInfo page) {
    final latest = catalog.latestForPage(page.id);
    final series = catalog.seriesForPage(page.id);
    if (latest.isEmpty && series.isEmpty) return const [];
    final color = Color(page.colorValue);
    return [
      SliverToBoxAdapter(
        child: SectionHeader(title: page.title, subtitle: '@${page.instagram} · ${page.tagline}', accent: color),
      ),
      SliverToBoxAdapter(
        child: _Rail(
          height: 150 * 16 / 9,
          children: [for (final e in latest) StoryCard(episode: e, onTap: () => openStory(context, e, list: latest))],
        ),
      ),
      if (series.isNotEmpty) ...[
        const SliverToBoxAdapter(child: SizedBox(height: 16)),
        SliverToBoxAdapter(
          child: _Rail(
            height: 170,
            children: [for (final s in series) SeriesCard(series: s, count: catalog.episodesOf(s.id).length)],
          ),
        ),
      ],
    ];
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.offline});

  final bool offline;

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, top + 14, 12, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  GoldText(AppConfig.appName, style: const TextStyle(fontFamily: K.display, fontSize: 40, height: 1.1)),
                  Text(S.tagline, style: K.label(14, color: K.muted, weight: FontWeight.w400)),
                ],
              ),
              const Spacer(),
              IconButton(
                icon: const Icon(Icons.search_rounded, color: K.cream, size: 28),
                onPressed: () => context.findAncestorStateOfType<HomeShellState>()?.goTo(2),
              ),
            ],
          ),
          if (offline)
            Container(
              margin: const EdgeInsets.only(top: 12, right: 8),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(color: K.maroon.withValues(alpha: 0.5), borderRadius: BorderRadius.circular(14)),
              child: Row(
                children: [
                  const Icon(Icons.wifi_off_rounded, size: 18, color: K.cream),
                  const SizedBox(width: 8),
                  Expanded(child: Text(S.offlineBanner, style: K.label(13))),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// Big cinematic card for today's story.
class _HeroCard extends StatelessWidget {
  const _HeroCard({required this.episode});

  final Episode episode;

  @override
  Widget build(BuildContext context) {
    final catalog = context.watch<CatalogController>();
    final series = catalog.seriesById(episode.seriesId);
    final page = PageInfo.byId(episode.page);
    final progress = catalog.progressOf(episode);
    final list = catalog.feed;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
      child: Pressable(
        onTap: () => openStory(context, episode, list: list),
        child: Container(
          height: 500,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(28),
            boxShadow: [...K.glow(Color(page.colorValue), blur: 50, opacity: 0.35)],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(28),
            child: Stack(
              fit: StackFit.expand,
              children: [
                Poster(seed: episode.id, url: episode.posterUrl),
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      stops: [0, 0.35, 1],
                      colors: [Color(0x66000000), Colors.transparent, Color(0xF50A0706)],
                    ),
                  ),
                ),
                DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(28),
                    border: Border.all(color: K.gold.withValues(alpha: 0.25)),
                  ),
                ),
                Positioned(
                  top: 16,
                  left: 16,
                  right: 16,
                  child: Row(
                    children: [
                      const Pill(S.todaysStory, icon: Icons.auto_awesome_rounded, solid: true),
                      const Spacer(),
                      Pill('@${page.instagram}', color: Color(page.colorValue)),
                    ],
                  ),
                ),
                Positioned(
                  left: 20,
                  right: 20,
                  bottom: 20,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (series != null)
                        Text(
                          episode.episodeNumber != null ? '${series.title} · ${S.episode} ${episode.episodeNumber}' : series.title,
                          style: K.label(14, color: K.goldLight, weight: FontWeight.w600),
                        ),
                      const SizedBox(height: 4),
                      Text(episode.title, style: K.title(36, height: 1.2)),
                      if (episode.summary.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(
                          episode.summary,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: K.label(15, color: K.cream.withValues(alpha: 0.85), weight: FontWeight.w400),
                        ),
                      ],
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          GoldButton(label: S.watch, onPressed: () => openStory(context, episode, list: list)),
                          const SizedBox(width: 14),
                          const Icon(Icons.schedule_rounded, size: 16, color: K.muted),
                          const SizedBox(width: 4),
                          Text(minutesLabel(episode.duration), style: K.label(14, color: K.muted)),
                        ],
                      ),
                      if (progress > 0 && progress < 1) ...[
                        const SizedBox(height: 14),
                        WatchProgress(value: progress),
                      ],
                    ],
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

/// "Tomorrow's story, today" with a rewarded-ad unlock.
class _EarlyCard extends StatelessWidget {
  const _EarlyCard({required this.episode});

  final Episode episode;

  @override
  Widget build(BuildContext context) {
    final catalog = context.watch<CatalogController>();
    final unlocked = catalog.access(episode).name == 'openEarly';
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 28, 16, 0),
      child: Pressable(
        onTap: () async {
          if (await unlockStory(context, episode) && context.mounted) {
            await openStory(context, episode);
          }
        },
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(K.radius),
            gradient: LinearGradient(
              colors: [K.maroon.withValues(alpha: 0.9), K.surface2],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            border: Border.all(color: K.saffron.withValues(alpha: 0.35)),
            boxShadow: K.glow(K.maroon, blur: 30, opacity: 0.5),
          ),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: SizedBox(
                  width: 78,
                  height: 118,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Poster(seed: episode.id, url: episode.posterUrl),
                      if (!unlocked)
                        Container(
                          color: Colors.black.withValues(alpha: 0.35),
                          child: const Icon(Icons.lock_rounded, color: K.goldLight, size: 26),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Pill(S.early, icon: Icons.bolt_rounded, color: K.saffron, solid: true),
                    const SizedBox(height: 8),
                    Text(S.comingTomorrow, style: K.label(13, color: K.goldLight, weight: FontWeight.w600)),
                    Text(episode.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: K.title(21)),
                    const SizedBox(height: 4),
                    Text(
                      unlocked ? S.watch : S.comingTomorrowNote,
                      style: K.label(13, color: K.muted, weight: FontWeight.w400),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded, color: K.goldLight, size: 30),
            ],
          ),
        ),
      ),
    );
  }
}

class _Rail extends StatelessWidget {
  const _Rail({required this.height, required this.children});

  final double height;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height + 24,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
        itemCount: children.length,
        separatorBuilder: (_, _) => const SizedBox(width: 14),
        itemBuilder: (_, i) => children[i],
      ),
    );
  }
}
