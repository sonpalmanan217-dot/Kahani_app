// Episode list row shared by the Series page and the player's Episodes sheet.
import 'package:material_ui/material_ui.dart';

import '../../design/widgets/widgets.dart';
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../state/access.dart';
import '../../state/rules.dart';
import '../../state/user_prefs.dart';

/// What the small thumbnail shows.
enum EpisodeMark { play, watched, inProgress, locked }

/// Everything a row needs, worked out once from prefs + access.
class EpisodeRowInfo {
  const EpisodeRowInfo({required this.mark, required this.meta, this.progress, this.locked = false});

  final EpisodeMark mark;

  /// "1:48 · 40 sec left", "1:30 · Premium or watch 1 ad".
  final String meta;

  /// 0..1 for an episode in progress.
  final double? progress;
  final bool locked;

  /// Row state for [e] (Series.dc.html: Watched / X sec left / Free /
  /// Premium or watch 1 ad / Premium).
  static EpisodeRowInfo of(S s, Episode e, UserPrefs prefs, AccessController access) {
    final dur = formatDuration(e.duration);
    final gate = access.gate(e);
    final locked = gate != Gate.open;
    if (prefs.isCompleted(e.id)) {
      return EpisodeRowInfo(mark: EpisodeMark.watched, meta: s.dotJoin([dur, s.watched]), locked: locked);
    }
    final pos = prefs.positionOf(e.id);
    if (!locked && pos > Duration.zero && e.durationSec > 0) {
      final left = e.duration - pos;
      return EpisodeRowInfo(
        mark: EpisodeMark.inProgress,
        meta: s.dotJoin([dur, s.timeLeft(left.isNegative ? Duration.zero : left)]),
        progress: prefs.progressFraction(e.id, e.durationSec),
      );
    }
    final String state = switch (gate) {
      Gate.open => e.access == EpisodeAccess.free && !access.isExclusive(e) ? s.free : '',
      Gate.adOrPremium => s.premiumOrAd,
      Gate.premiumOnly => s.premiumOnlyLabel,
      Gate.hidden => s.premiumOnlyLabel,
    };
    return EpisodeRowInfo(
      mark: locked ? EpisodeMark.locked : EpisodeMark.play,
      meta: s.dotJoin([dur, state]),
      locked: locked,
    );
  }
}

/// 64x88 thumb + "9. Karna's Last Gift" + "1:48 · 40 sec left".
/// [highlight] paints the title saffron (episode to continue / now playing).
/// [onVideo] = white text for the black Episodes sheet in the player.
class EpisodeRow extends StatelessWidget {
  const EpisodeRow({
    super.key,
    required this.episode,
    required this.info,
    required this.title,
    this.highlight = false,
    this.onVideo = false,
    this.onTap,
    this.heroTag,
  });

  final Episode episode;
  final EpisodeRowInfo info;

  /// Already numbered: `s.numberedTitle(n, title)`.
  final String title;
  final bool highlight;
  final bool onVideo;
  final VoidCallback? onTap;
  final Object? heroTag;

  @override
  Widget build(BuildContext context) {
    final c = onVideo ? KahaniColors.video : context.colors;
    final ink = onVideo ? Colors.white : c.ink;
    final muted = onVideo ? const Color(0xB3FFFFFF) : c.inkMuted;
    final dim = info.mark == EpisodeMark.watched || info.mark == EpisodeMark.locked;
    final icon = switch (info.mark) {
      EpisodeMark.watched => Icons.check_rounded,
      _ => Icons.play_arrow_rounded,
    };
    final dpr = MediaQuery.devicePixelRatioOf(context);

    Widget art = KImage(episode.poster, seed: episode.id, cacheWidth: (64 * dpr).round());
    if (heroTag != null) art = Hero(tag: heroTag!, child: art);

    final thumb = SizedBox(
      width: 64,
      height: 88,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: Stack(
          fit: StackFit.expand,
          children: [
            art,
            if (dim) const ColoredBox(color: Color(0x73000000)),
            Center(
              // Locked = Premium content: the gold crown (gold is only ever Premium).
              child: info.mark == EpisodeMark.locked
                  ? const CrownIcon(size: 20, color: KAccent.goldOnBlack)
                  : Icon(
                      icon,
                      size: 28,
                      color: Colors.white,
                      shadows: const [Shadow(color: Color(0x66000000), blurRadius: 6)],
                    ),
            ),
            if (info.progress != null)
              Positioned(left: 0, right: 0, bottom: 0, child: ProgressLine(value: info.progress!)),
          ],
        ),
      ),
    );

    return Pressable(
      onTap: onTap,
      scale: 0.97,
      semanticLabel: '$title, ${info.meta}',
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: KSpace.s2),
        child: Row(
          children: [
            RepaintBoundary(child: thumb),
            const SizedBox(width: KSpace.s3),
            Expanded(
              child: LayoutBuilder(
                builder: (context, box) {
                  // Fixed-height rows (the player's Episodes sheet) at very large
                  // text: the title gets one line so the meta line still fits.
                  final scale = MediaQuery.textScalerOf(context);
                  final twoLines = scale.scale(22) * 2 + 2 + scale.scale(18);
                  final titleLines = box.maxHeight.isFinite && box.maxHeight < twoLines ? 1 : 2;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        title,
                        maxLines: titleLines,
                        overflow: TextOverflow.ellipsis,
                        style: KText.bodyStrong.copyWith(color: highlight ? c.primary : ink),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        info.meta,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: KText.caption.copyWith(color: muted, fontWeight: FontWeight.w400),
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
