// Episode list row shared by the Series page, FromInsta and the player's
// Episodes sheet.
import 'package:material_ui/material_ui.dart';

import '../../design/widgets/widgets.dart';
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../services/net_warmup.dart';
import '../../state/access.dart';
import '../../state/rules.dart';
import '../../state/user_prefs.dart';

/// What the small thumbnail shows.
enum EpisodeMark { play, watched, inProgress, locked }

/// How the state part of the meta line is coloured.
enum EpisodeStateTone {
  /// Watched or available.
  muted,

  /// Saffron, semibold ("1:03 left").
  accent,
}

/// Everything a row needs, worked out once from prefs + access.
class EpisodeRowInfo {
  const EpisodeRowInfo({
    required this.mark,
    required this.meta,
    this.progress,
    this.locked = false,
    this.duration,
    this.state,
    this.tone = EpisodeStateTone.muted,
  });

  final EpisodeMark mark;

  /// Duration and optional watch progress for accessibility.
  final String meta;

  /// 0..1 for an episode in progress.
  final double? progress;
  final bool locked;

  /// "1:48": the first part of the meta line.
  final String? duration;

  /// For example, "1:03 left" or "Watched".
  final String? state;
  final EpisodeStateTone tone;

  /// State and playback progress for a released part.
  static EpisodeRowInfo of(S s, Episode e, UserPrefs prefs, AccessController access, {bool onInstagram = false}) {
    final dur = formatDuration(e.duration);
    final gate = access.gate(e);
    final locked = gate != Gate.open;
    if (prefs.isCompleted(e.id)) {
      return EpisodeRowInfo(
        mark: EpisodeMark.watched,
        meta: s.dotJoin([dur, s.watched]),
        locked: locked,
        duration: dur,
        state: s.watched,
      );
    }
    final pos = prefs.positionOf(e.id);
    if (!locked && pos > Duration.zero && e.durationSec > 0) {
      final left = e.duration - pos;
      final state = s.timeLeft(left.isNegative ? Duration.zero : left);
      return EpisodeRowInfo(
        mark: EpisodeMark.inProgress,
        meta: s.dotJoin([dur, state]),
        progress: prefs.progressFraction(e.id, e.durationSec),
        duration: dur,
        state: state,
        tone: EpisodeStateTone.accent,
      );
    }
    if (onInstagram && !locked) {
      return EpisodeRowInfo(
        mark: EpisodeMark.play,
        meta: s.dotJoin([dur, s.watchedOnInstagram]),
        duration: dur,
        state: s.watchedOnInstagram,
      );
    }
    final state = locked ? s.lockedLabel : '';
    return EpisodeRowInfo(
      mark: locked ? EpisodeMark.locked : EpisodeMark.play,
      meta: s.dotJoin([dur, state]),
      locked: locked,
      duration: dur,
      state: state,
    );
  }
}

/// 64x88 thumb + "9. Karna's Last Gift" + "1:48 · 40 sec left".
/// [highlight] paints the title saffron (episode to continue / now playing).
/// [onVideo] = white text for the black Episodes sheet in the player.
///
/// The Series page passes a [leading] story-spine gutter (then the row
/// needs a bounded height, so the spine line runs edge to edge), a 64x96
/// [thumbSize] and a soft [shadow] under the thumb.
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
    this.leading,
    this.thumbSize = const Size(64, 88),
    this.shadow = false,
  });

  final Episode episode;
  final EpisodeRowInfo info;

  /// Already numbered: `s.numberedTitle(n, title)`.
  final String title;
  final bool highlight;
  final bool onVideo;
  final VoidCallback? onTap;
  final Object? heroTag;

  /// Full-height widget before the thumb (the Series page's [SpineGutter]).
  final Widget? leading;
  final Size thumbSize;

  /// A soft warm shadow under the thumb (paper only).
  final bool shadow;

  @override
  Widget build(BuildContext context) {
    final c = onVideo ? KahaniColors.video : context.colors;
    final ink = onVideo ? Colors.white : c.ink;
    final muted = onVideo ? const Color(0xB3FFFFFF) : c.inkMuted;
    final spine = leading != null;
    // With the spine the node already says watched / playable: the art stays clean.
    final dim = !spine && info.mark == EpisodeMark.watched;
    final radius = BorderRadius.circular(shadow ? 14 : 10);

    Widget art = KImage(episode.poster, seed: episode.id, cacheWidth: KImage.cacheWidthFor(context, thumbSize.width));
    if (heroTag != null) art = Hero(tag: heroTag!, child: art);
    art = VeilReveal(locked: info.locked, lockSize: 20, child: art);

    Widget thumb = SizedBox.fromSize(
      size: thumbSize,
      child: ClipRRect(
        borderRadius: radius,
        child: Stack(
          fit: StackFit.expand,
          children: [
            art,
            if (dim) const ColoredBox(color: Color(0x73000000)),
            if (!spine && !info.locked)
              Center(
                child: Icon(
                  info.mark == EpisodeMark.watched ? Icons.check_rounded : Icons.play_arrow_rounded,
                  size: 28,
                  color: Colors.white,
                  shadows: const [Shadow(color: Color(0x66000000), blurRadius: 6)],
                ),
              ),
            if (info.progress != null)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: EmberProgress(value: info.progress!, height: 3, radius: 0, onVideo: true),
              ),
          ],
        ),
      ),
    );
    thumb = RepaintBoundary(child: thumb);
    if (shadow && !onVideo && c.isLight) {
      thumb = DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: radius,
          boxShadow: const [
            BoxShadow(color: Color(0x6B5A321E), blurRadius: 16, spreadRadius: -10, offset: Offset(0, 10)),
          ],
        ),
        child: thumb,
      );
    }

    final text = LayoutBuilder(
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
              style: KText.forText(KText.bodyStrong.copyWith(color: highlight ? c.primary : ink), title),
            ),
            const SizedBox(height: 2),
            _MetaLine(info: info, muted: muted, accent: onVideo ? KAccent.emberOnVideo : c.primary),
          ],
        );
      },
    );

    final semantics = [title, info.meta, if (info.locked) S.of(context).lockedLabel].join(', ');
    if (!spine) {
      return Pressable(
        onTapDown: onTap == null ? null : NetWarmup.warmTapDown,
        onTap: onTap,
        scale: 0.97,
        semanticLabel: semantics,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: KSpace.s2),
          child: Row(
            children: [
              thumb,
              const SizedBox(width: KSpace.s3),
              Expanded(child: text),
            ],
          ),
        ),
      );
    }
    return Pressable(
      onTapDown: onTap == null ? null : NetWarmup.warmTapDown,
      onTap: onTap,
      scale: 0.98,
      semanticLabel: semantics,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          leading!,
          const SizedBox(width: 8),
          Center(child: thumb),
          const SizedBox(width: 14),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(right: KSpace.gutter),
              child: Align(alignment: Alignment.centerLeft, child: text),
            ),
          ),
        ],
      ),
    );
  }
}

/// Duration and state on one line. Saffron marks progress.
class _MetaLine extends StatelessWidget {
  const _MetaLine({required this.info, required this.muted, required this.accent});

  final EpisodeRowInfo info;
  final Color muted;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final base = KText.forText(KText.caption.copyWith(color: muted), info.meta, minHeight: 1.4);
    final duration = info.duration;
    final state = info.state;
    if (duration == null || state == null || state.isEmpty) {
      return Text(info.meta, maxLines: 1, overflow: TextOverflow.ellipsis, style: base);
    }
    final stateStyle = switch (info.tone) {
      EpisodeStateTone.muted => base,
      EpisodeStateTone.accent => base.copyWith(color: accent, fontWeight: FontWeight.w600),
    };
    return Text.rich(
      TextSpan(
        style: base,
        children: [
          TextSpan(text: '$duration · '),
          TextSpan(text: state, style: stateStyle),
        ],
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      semanticsLabel: info.meta,
    );
  }
}
