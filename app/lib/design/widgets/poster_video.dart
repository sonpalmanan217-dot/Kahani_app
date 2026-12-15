import 'package:material_ui/material_ui.dart';

import '../motion.dart';
import '../tokens.dart';
import 'k_image.dart';

/// NEVER A BLACK FRAME. The poster (same fit and alignment as the video)
/// sits under the video; when [showVideo] turns true (initialised AND
/// position > 0) the video fades in over [KMotion.videoFade] (180 ms).
/// The video keeps its own RepaintBoundary; this widget adds no layers to it
/// once the fade is done.
///
/// ```dart
/// PosterVideoStack(
///   poster: ep.poster,
///   posterCacheWidth: KImage.cacheWidthFor(context, screenW),
///   showVideo: ready,
///   video: RepaintBoundary(child: VideoPlayer(controller)),
/// )
/// ```
class PosterVideoStack extends StatefulWidget {
  const PosterVideoStack({
    super.key,
    required this.poster,
    required this.video,
    required this.showVideo,
    this.posterCacheWidth,
    this.fit = BoxFit.cover,
    this.alignment = Alignment.center,
  });

  final String poster;

  /// The video surface (null while there is none).
  final Widget? video;
  final bool showVideo;
  final int? posterCacheWidth;
  final BoxFit fit;
  final Alignment alignment;

  @override
  State<PosterVideoStack> createState() => _PosterVideoStackState();
}

class _PosterVideoStackState extends State<PosterVideoStack> with SingleTickerProviderStateMixin {
  late final AnimationController _fade = AnimationController(
    vsync: this,
    duration: KMotion.videoFade,
    value: widget.showVideo ? 1 : 0,
  );

  @override
  void didUpdateWidget(PosterVideoStack old) {
    super.didUpdateWidget(old);
    if (old.showVideo == widget.showVideo) return;
    if (widget.showVideo) {
      _fade.forward();
    } else {
      _fade.value = 0;
    }
  }

  @override
  void dispose() {
    _fade.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        KImage(
          widget.poster,
          fit: widget.fit,
          alignment: widget.alignment,
          cacheWidth: widget.posterCacheWidth,
          placeholderColor: Colors.black,
        ),
        if (widget.video != null) FadeTransition(opacity: _fade, child: widget.video),
      ],
    );
  }
}

/// The ONLY "blur" allowed in UI: the poster decoded 32 px wide and scaled
/// up (soft by nature, no blur filter), under a [tint]. NextUp background,
/// the backdrop behind a video shown whole (VideoBackdrop).
class PosterBlur extends StatelessWidget {
  const PosterBlur({super.key, required this.source, this.tint = KScrim.nextUpTint});

  final String source;
  final Color tint;

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      KImage(source, cacheWidth: 32, fit: BoxFit.cover, placeholderColor: Colors.black),
      ColoredBox(color: tint),
    ],
  );
}
