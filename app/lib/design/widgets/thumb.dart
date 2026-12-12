import 'package:material_ui/material_ui.dart';

import '../../l10n/strings.dart';
import '../tokens.dart';
import 'art_tint.dart';
import 'badges.dart';
import 'ember.dart';
import 'k_image.dart';
import 'pressable.dart';
import 'veil.dart';

/// The one thumbnail treatment for every genre: rounded corners, art,
/// a soft bottom gradient scrim ([KScrim.bottom]) with white text, optional
/// badges, duration chip, an ember progress bar along the bottom edge, an
/// optional veil + lock for locked parts ([locked]) and, on paper, an
/// optional art-tinted shadow ([artShadow]: still cards only).
///
/// ```dart
/// Thumb(
///   image: ep.poster, width: 112, height: 196,
///   topLeft: KBadge('PART 2', tone: KBadgeTone.primary),
///   title: ep.titleFor(lang), subtitle: s.codeLabel(ep.appCode),
///   heroTag: HeroTags.episode(ep.id),
///   onTap: () => AppNav.openFromInsta(context, ep.id),
/// )
/// ```
class Thumb extends StatelessWidget {
  const Thumb({
    super.key,
    required this.image,
    this.width,
    this.height,
    this.aspectRatio,
    this.radius = KRadius.md,
    this.title,
    this.subtitle,
    this.titleStyle,
    this.topLeft,
    this.topRight,
    this.duration,
    this.durationAtTop = false,
    this.progress,
    this.trailing,
    this.heroTag,
    this.onTap,
    this.onLongPress,
    this.alignment = Alignment.center,
    this.seed,
    this.dim = false,
    this.semanticLabel,
    this.maxTitleLines = 2,
    this.locked = false,
    this.lockPremium = false,
    this.lockSize = 24,
    this.artShadow = false,
  });

  /// `asset:` path or https URL (see [KImage]).
  final String image;
  final double? width;
  final double? height;

  /// Used when only one of width/height is known.
  final double? aspectRatio;
  final double radius;

  /// White text over the scrim. No scrim is drawn when both are null.
  final String? title;
  final String? subtitle;

  /// Defaults to 13/18 semibold white.
  final TextStyle? titleStyle;
  final Widget? topLeft;
  final Widget? topRight;

  /// "1:48" chip; bottom-right by default, top-right with [durationAtTop].
  final String? duration;
  final bool durationAtTop;

  /// 0..1 → 3 px ember progress bar (static ember head) on a translucent
  /// white track along the bottom edge.
  final double? progress;

  /// Widget at the right of the caption (e.g. the round play button on the hero).
  final Widget? trailing;
  final Object? heroTag;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  /// Image focal point (object-position).
  final Alignment alignment;
  final String? seed;

  /// Darkens the whole tile (locked episodes).
  final bool dim;
  final String? semanticLabel;
  final int maxTitleLines;

  /// Locked part: the art sits under a [VeilReveal] (72 % black + lock);
  /// turning it false wipes the veil away.
  final bool locked;

  /// Gold lock (Premium-only part).
  final bool lockPremium;
  final double lockSize;

  /// Paper only: a soft shadow tinted by the art ([ArtShadow]). For STILL
  /// cards (shelves, Part-2 cards), not rows that animate.
  final bool artShadow;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final hasCaption = title != null || subtitle != null || trailing != null;

    Widget artAt(double w) {
      Widget art = KImage(
        image,
        alignment: alignment,
        seed: seed ?? image,
        cacheWidth: KImage.cacheWidthFor(context, w),
      );
      if (heroTag != null) {
        art = Hero(tag: heroTag!, transitionOnUserGestures: true, flightShuttleBuilder: thumbFlightShuttle, child: art);
      }
      return art;
    }

    // No width given (grid cells): decode at the laid-out width, never full size.
    Widget art = width != null
        ? artAt(width!)
        : LayoutBuilder(
            builder: (context, box) => artAt(box.maxWidth.isFinite ? box.maxWidth : MediaQuery.sizeOf(context).width),
          );

    // Always in the tree, so locked → unlocked wipes the veil away.
    art = VeilReveal(locked: locked, premium: lockPremium, lockSize: lockSize, child: art);

    Widget tile = ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: Stack(
        fit: StackFit.expand,
        children: [
          art,
          if (dim) const ColoredBox(color: Color(0x66000000)),
          if (hasCaption)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Container(
                decoration: const BoxDecoration(gradient: KScrim.bottom),
                padding: EdgeInsets.fromLTRB(10, 40, 10, progress != null ? 14 : 10),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (title != null)
                            Text(
                              title!,
                              maxLines: maxTitleLines,
                              overflow: TextOverflow.ellipsis,
                              style:
                                  titleStyle ?? KText.caption.copyWith(color: c.onVideo, fontWeight: FontWeight.w600),
                            ),
                          if (subtitle != null)
                            Text(
                              subtitle!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: KText.label.copyWith(
                                color: c.onVideo.withValues(alpha: 0.85),
                                fontWeight: FontWeight.w500,
                                letterSpacing: 0,
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (trailing != null) ...[const SizedBox(width: 10), trailing!],
                  ],
                ),
              ),
            ),
          if (topLeft != null)
            Positioned(
              top: 8,
              left: 8,
              // Room for a top-right chip only when there is one.
              right: topRight != null || (duration != null && durationAtTop) ? 48 : 8,
              child: Align(alignment: Alignment.topLeft, child: topLeft!),
            ),
          if (topRight != null) Positioned(top: 8, right: 8, child: topRight!),
          if (duration != null)
            Positioned(
              top: durationAtTop ? 8 : null,
              bottom: durationAtTop ? null : (progress != null ? 12 : 8),
              right: 8,
              child: KBadge(duration!, tone: KBadgeTone.dark),
            ),
          if (progress != null)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: EmberProgress(value: progress!, height: 3, radius: 0, onVideo: true),
            ),
        ],
      ),
    );

    if (width != null || height != null) {
      tile = SizedBox(width: width, height: height, child: tile);
    } else if (aspectRatio != null) {
      tile = AspectRatio(aspectRatio: aspectRatio!, child: tile);
    }
    tile = RepaintBoundary(child: tile);
    if (artShadow) {
      tile = ArtShadow(source: image, borderRadius: BorderRadius.circular(radius), child: tile);
    }

    final label = locked
        ? [semanticLabel ?? title, S.of(context).lockedLabel].whereType<String>().join(', ')
        : semanticLabel ?? title;
    if (onTap == null && onLongPress == null) {
      return locked ? Semantics(label: label, child: tile) : tile;
    }
    return Pressable(onTap: onTap, onLongPress: onLongPress, semanticLabel: label, scale: 0.97, child: tile);
  }
}

/// Hero flight that shows the thumbnail's art (already decoded) both ways,
/// instead of the bigger destination image that may still be loading.
Widget thumbFlightShuttle(
  BuildContext flight,
  Animation<double> animation,
  HeroFlightDirection direction,
  BuildContext from,
  BuildContext to,
) {
  final hero = (direction == HeroFlightDirection.push ? from.widget : to.widget) as Hero;
  return hero.child;
}

/// Legacy flat progress bar (saffron on a translucent white track). New UI
/// uses [EmberProgress].
class ProgressLine extends StatelessWidget {
  const ProgressLine({super.key, required this.value, this.height = 4, this.track});
  final double value;
  final double height;
  final Color? track;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return SizedBox(
      height: height,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(color: track ?? const Color(0x59FFFFFF)),
          FractionallySizedBox(
            alignment: Alignment.centerLeft,
            widthFactor: value.clamp(0.0, 1.0),
            child: ColoredBox(color: c.primary),
          ),
        ],
      ),
    );
  }
}
