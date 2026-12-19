import 'package:material_ui/material_ui.dart';

import '../motion.dart';
import '../tokens.dart';
import 'cinema_ticket.dart';
import 'ember.dart';
import 'k_image.dart';
import 'play_button.dart';
import 'pressable.dart';
import 'thumb.dart';

/// The big "Continue watching" card (Home; reusable for My List / History):
/// a 60×80 poster, a tracked eyebrow (series), the part title, a saffron
/// meta line ("Ep 3 · 1:12 left"), an ember progress bar and the gradient
/// play button within thumb reach. A ticket with a detachable play stub. Grows with large text (min 96 dp).
///
/// ```dart
/// ResumeCard(
///   image: ep.poster, heroTag: HeroTags.episode(ep.id),
///   eyebrow: series.titleFor(l).toUpperCase(),
///   title: s.partTitle(part, ep.titleFor(l)),
///   meta: s.dotJoin([s.epShort(n), s.timeLeft(left)]),
///   progress: prefs.progressFraction(ep.id, ep.durationSec),
///   playLabel: s.play,
///   onTap: () => AppNav.openPlayer(context, ep.id),
/// )
/// ```
class ResumeCard extends StatelessWidget {
  const ResumeCard({
    super.key,
    required this.image,
    required this.eyebrow,
    required this.title,
    required this.meta,
    required this.progress,
    required this.onTap,
    required this.playLabel,
    this.onPlay,
    this.onTapDown,
    this.heroTag,
    this.semanticLabel,
  });

  final String image;
  final String eyebrow;
  final String title;
  final String meta;

  /// 0..1.
  final double progress;
  final VoidCallback? onTap;

  /// Play button semantics ("Play").
  final String playLabel;

  /// Play button tap; defaults to [onTap].
  final VoidCallback? onPlay;

  /// Finger down on the card (before [onTap]), e.g. NetWarmup.warmTapDown.
  final VoidCallback? onTapDown;
  final Object? heroTag;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final light = c.isLight;
    Widget art = KImage(image, cacheWidth: KImage.cacheWidthFor(context, 60));
    if (heroTag != null) {
      art = Hero(tag: heroTag!, transitionOnUserGestures: true, flightShuttleBuilder: thumbFlightShuttle, child: art);
    }
    final card = CinemaTicket(
      stub: 68,
      child: Container(
        constraints: const BoxConstraints(minHeight: 96),
        padding: const EdgeInsets.fromLTRB(8, 8, 10, 8),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(KRadius.poster),
              child: SizedBox(width: 60, height: 80, child: art),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    eyebrow,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: KText.forText(
                      KText.kicker.copyWith(letterSpacing: KText.hasDevanagari(eyebrow) ? 0 : 1.2, color: c.inkMuted),
                      eyebrow,
                    ),
                  ),
                  Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: KText.forText(KText.bodyStrong.copyWith(height: 20 / 15, color: c.ink), title),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    meta,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: KText.caption.copyWith(color: c.primary),
                  ),
                  const SizedBox(height: 7),
                  EmberProgress(value: progress, height: 4, trackColor: light ? const Color(0xFFEFE5D8) : c.border),
                ],
              ),
            ),
            const SizedBox(width: 18),
            KPlayButton(onTap: onPlay ?? onTap, semanticLabel: playLabel, size: 46, shadow: false),
          ],
        ),
      ),
    );
    return Pressable(
      onTapDown: onTapDown,
      onTap: onTap,
      scale: KMotion.cardPressScale,
      semanticLabel: semanticLabel ?? '$eyebrow, $title, $meta',
      child: card,
    );
  }
}
