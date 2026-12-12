import 'package:material_ui/material_ui.dart';

import '../motion.dart';
import '../tokens.dart';
import 'ember.dart';
import 'k_image.dart';
import 'play_button.dart';
import 'pressable.dart';
import 'thumb.dart';

/// The big "Continue watching" card (Home; reusable for My List / History):
/// a 60×80 poster, a tracked eyebrow (series), the part title, a saffron
/// meta line ("Ep 3 · 1:12 left"), an ember progress bar and the gradient
/// play button within thumb reach. White on paper with a warm static shadow
/// (surface + hairline on dark). Grows with large text (min 96 dp).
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
  final Object? heroTag;
  final String? semanticLabel;

  static const _shadowLight = <BoxShadow>[
    BoxShadow(color: Color(0x0A17130F), blurRadius: 2, offset: Offset(0, 1)),
    BoxShadow(color: Color(0x80964F1E), blurRadius: 34, spreadRadius: -20, offset: Offset(0, 20)),
  ];

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final light = c.isLight;
    Widget art = KImage(image, cacheWidth: KImage.cacheWidthFor(context, 60));
    if (heroTag != null) {
      art = Hero(tag: heroTag!, transitionOnUserGestures: true, flightShuttleBuilder: thumbFlightShuttle, child: art);
    }
    final card = Container(
      constraints: const BoxConstraints(minHeight: 96),
      padding: const EdgeInsets.fromLTRB(8, 8, 12, 8),
      decoration: BoxDecoration(
        color: light ? c.surfaceRaised : c.surface,
        borderRadius: BorderRadius.circular(KRadius.xl),
        border: light ? null : Border.all(color: c.border),
        boxShadow: light ? _shadowLight : null,
      ),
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
                  style: KText.forText(KText.kicker.copyWith(letterSpacing: 1.2, color: c.inkMuted), eyebrow),
                ),
                Text(
                  title,
                  maxLines: 1,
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
          const SizedBox(width: 8),
          KPlayButton(onTap: onPlay ?? onTap, semanticLabel: playLabel, size: 48),
        ],
      ),
    );
    return Pressable(
      onTap: onTap,
      scale: KMotion.cardPressScale,
      semanticLabel: semanticLabel ?? '$eyebrow, $title, $meta',
      child: card,
    );
  }
}
