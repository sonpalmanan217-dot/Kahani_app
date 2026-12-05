import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../config.dart';
import '../models/models.dart';
import '../services/ad_service.dart';
import '../services/download_service.dart';
import '../state/catalog_controller.dart';
import '../state/rules.dart';
import 'screens/premium_screen.dart';
import 'screens/story_feed_screen.dart';
import 'strings.dart';
import 'theme.dart';
import 'widgets/common.dart';

/// Opens a story full screen in the swipeable feed.
/// [list] is what the viewer can swipe through next (a series, a shelf,
/// search results); defaults to just this story.
Future<void> openStory(BuildContext context, Episode e, {List<Episode>? list}) async {
  final nav = Navigator.of(context);
  final playlist = (list == null || list.isEmpty) ? [e] : list;
  final index = playlist.indexWhere((x) => x.id == e.id);
  await nav.push(
    PageRouteBuilder<void>(
      transitionDuration: const Duration(milliseconds: 350),
      pageBuilder: (_, _, _) => StoryFeedScreen(episodes: playlist, initialIndex: index < 0 ? 0 : index),
      transitionsBuilder: (_, anim, _, child) => FadeTransition(
        opacity: anim,
        child: ScaleTransition(scale: Tween(begin: 0.96, end: 1.0).animate(anim), child: child),
      ),
    ),
  );
}

/// Unlocks a locked story if the viewer agrees (rewarded ad, or Premium).
/// Returns true when the story can now be watched.
Future<bool> unlockStory(BuildContext context, Episode e) async {
  final catalog = context.read<CatalogController>();
  final nav = Navigator.of(context);
  switch (catalog.access(e)) {
    case EpisodeAccess.open:
    case EpisodeAccess.openEarly:
      return true;
    case EpisodeAccess.hidden:
      return false;
    case EpisodeAccess.lockedPremium:
      await nav.push(MaterialPageRoute(builder: (_) => const PremiumScreen(reason: S.lockedPremium)));
      return catalog.access(e) == EpisodeAccess.open;
    case EpisodeAccess.lockedEarly:
      return _offerEarlyUnlock(context, e);
  }
}

Future<bool> _offerEarlyUnlock(BuildContext context, Episode e) async {
  final ads = context.read<AdService>();
  final catalog = context.read<CatalogController>();
  final messenger = ScaffoldMessenger.of(context);
  final nav = Navigator.of(context);

  final choice = await showModalBottomSheet<String>(
    context: context,
    builder: (ctx) => EarlyUnlockSheet(episode: e),
  );

  if (choice == 'premium') {
    await nav.push(MaterialPageRoute(builder: (_) => const PremiumScreen(reason: S.lockedEarly)));
    return catalog.access(e) == EpisodeAccess.openEarly;
  }
  if (choice == 'ad') {
    if (!ads.rewardedReady) {
      messenger.showSnackBar(const SnackBar(content: Text(S.adNotReady)));
      return false;
    }
    final earned = await ads.showRewarded();
    if (earned) await catalog.unlockWithAd(e);
    return earned;
  }
  return false;
}

/// Bottom sheet that offers a rewarded ad to watch tomorrow's story today.
class EarlyUnlockSheet extends StatelessWidget {
  const EarlyUnlockSheet({super.key, required this.episode});

  final Episode episode;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: SizedBox(width: 72, height: 110, child: Poster(seed: episode.id, url: episode.posterUrl)),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Pill(S.early, icon: Icons.bolt_rounded, color: K.saffron, solid: true),
                      const SizedBox(height: 8),
                      Text(episode.title, style: K.title(22)),
                      const SizedBox(height: 4),
                      Text(S.lockedEarly, style: K.label(14, color: K.muted, weight: FontWeight.w400)),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 22),
            Center(
              child: GoldButton(
                label: S.watchAdToUnlock,
                icon: Icons.ondemand_video_rounded,
                onPressed: () => Navigator.pop(context, 'ad'),
              ),
            ),
            if (AppConfig.premiumEnabled) ...[
              const SizedBox(height: 10),
              TextButton.icon(
                icon: const Icon(Icons.workspace_premium_rounded, color: K.gold),
                label: Text(S.getPremium, style: K.label(15, color: K.gold)),
                onPressed: () => Navigator.pop(context, 'premium'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Downloads a story for offline watching and tells the viewer how it went.
Future<void> downloadStory(BuildContext context, Episode e) async {
  final downloads = context.read<DownloadService>();
  final messenger = ScaffoldMessenger.of(context);
  if (downloads.isDownloaded(e.id)) {
    await downloads.remove(e.id);
    return;
  }
  final r = await downloads.download(e);
  final msg = switch (r) {
    DownloadResult.done => S.downloaded,
    DownloadResult.failed => S.downloadFailed,
    DownloadResult.limitReached => AppConfig.premiumEnabled ? S.downloadLimit : S.downloadLimitNoPremium,
  };
  messenger.showSnackBar(SnackBar(content: Text(msg)));
}

/// Share a story as a link. Uses SHARE_BASE_URL (Branch/OneLink or your
/// own site) when set; otherwise the kahani:// link, which only works
/// for people who already have the app.
Future<void> shareEpisode(Episode e) async {
  final link = AppConfig.shareBaseUrl.isNotEmpty
      ? '${AppConfig.shareBaseUrl}/${e.id}'
      : '${AppConfig.deepLinkScheme}://episode/${e.id}';
  await SharePlus.instance.share(ShareParams(text: S.shareText(e.title, link), subject: e.title));
}

/// Pulls the episode id out of `kahani://episode/<id>` or `https://.../e/<id>`.
String? episodeIdFromLink(Uri uri) {
  if (uri.scheme == AppConfig.deepLinkScheme && uri.host == 'episode' && uri.pathSegments.isNotEmpty) {
    return uri.pathSegments.first;
  }
  final segs = uri.pathSegments;
  final i = segs.indexOf('e');
  if (i >= 0 && i + 1 < segs.length) return segs[i + 1];
  final q = uri.queryParameters['episode'];
  return (q != null && q.isNotEmpty) ? q : null;
}
