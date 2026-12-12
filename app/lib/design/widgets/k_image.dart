import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';

import '../motion.dart';
import '../tokens.dart';
import 'cached_net_image.dart';

/// Image from content: `asset:assets/art/x.webp`, an https URL, or empty.
///
/// Shows one warm charcoal placeholder (both themes; keeps white
/// captions legible while loading) and fades the image in over 200 ms (no
/// fade when it arrives at once). Network errors keep the placeholder (no
/// broken icons).
///
/// Network images are kept on disk ([CachedNetImage]) and always decoded at a
/// bounded size: [cacheWidth] when given, else the screen width. Widths are
/// rounded up to a few steps ([decodeWidth]) so the same poster at nearby
/// sizes shares one memory-cache entry. A big network image shows the
/// thumbnail-size decode underneath while it loads, so a Hero landing on it
/// is never an empty box.
class KImage extends StatefulWidget {
  const KImage(
    this.source, {
    super.key,
    this.fit = BoxFit.cover,
    this.alignment = Alignment.center,
    this.seed,
    this.placeholderColor,
    this.cacheWidth,
  });

  final String source;
  final BoxFit fit;
  final Alignment alignment;

  /// Kept for API compatibility; no longer affects the placeholder colour.
  final String? seed;
  final Color? placeholderColor;

  /// Decode width in physical pixels (saves memory for small thumbs).
  final int? cacheWidth;

  /// Default placeholder: warm charcoal, same in both themes.
  static const defaultPlaceholder = Color(0xFF1E1B18);

  /// Decode width (physical px) for an image drawn [logicalWidth] wide:
  /// the device pixel ratio is capped at 2 (sharp enough for posters, half
  /// the memory on 3x phones). EVERY KImage / Thumb / precache passes this,
  /// so precache keys match what is drawn.
  static int cacheWidthFor(BuildContext c, double logicalWidth) =>
      (logicalWidth * math.min(MediaQuery.devicePixelRatioOf(c), 2.0)).round();

  /// Width of the shelf thumbnails (dp); their decode doubles as the preview
  /// layer of big images.
  static const thumbDp = 112.0;

  static const _steps = [48, 120, 240, 360, 480, 720, 1080];

  /// Decode width for [px] physical pixels, rounded up to a step (max 1080).
  static int decodeWidth(num px) {
    for (final s in _steps) {
      if (px <= s) return s;
    }
    return _steps.last;
  }

  /// Resolves a content image string into an [ImageProvider] (null if empty).
  static ImageProvider? provider(String source, {int? cacheWidth}) {
    if (source.isEmpty) return null;
    ImageProvider p;
    if (source.startsWith('asset:')) {
      p = AssetImage(source.substring(6));
    } else if (source.startsWith('assets/')) {
      p = AssetImage(source);
    } else {
      p = kIsWeb ? NetworkImage(source) : CachedNetImage(source);
    }
    return cacheWidth == null ? p : ResizeImage(p, width: decodeWidth(cacheWidth), policy: ResizeImagePolicy.fit);
  }

  static bool _isNetwork(String source) => source.startsWith('http');

  /// Already decoded in the memory cache (sync check; false when unknown).
  static bool inMemory(ImageProvider p) {
    Object? key;
    p.obtainKey(ImageConfiguration.empty).then((k) => key = k);
    return key != null && PaintingBinding.instance.imageCache.containsKey(key!);
  }

  @override
  State<KImage> createState() => _KImageState();
}

class _KImageState extends State<KImage> {
  /// Frames that arrive this soon after the first build skip the fade (disk
  /// hits): fewer opacity layers while a page fills in.
  static const _noFadeWithin = Duration(milliseconds: 120);
  final _since = Stopwatch()..start();
  bool? _instant;

  @override
  void didUpdateWidget(KImage old) {
    super.didUpdateWidget(old);
    if (old.source != widget.source) {
      _since.reset();
      _instant = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final w = widget;
    final bg = w.placeholderColor ?? KImage.defaultPlaceholder;
    final placeholder = ColoredBox(color: bg, child: const SizedBox.expand());
    if (w.source.isEmpty) return placeholder;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final network = KImage._isNetwork(w.source);
    final target = w.cacheWidth ?? (MediaQuery.sizeOf(context).width * dpr).round();
    final p = KImage.provider(w.source, cacheWidth: target)!;
    final previewW = KImage.decodeWidth(KImage.thumbDp * dpr);
    final preview = network && KImage.decodeWidth(target) > previewW && !KImage.inMemory(p)
        ? KImage.provider(w.source, cacheWidth: previewW)
        : null;
    final reduce = context.reduceMotion;
    return Stack(
      fit: StackFit.expand,
      children: [
        placeholder,
        if (preview != null)
          Image(
            image: preview,
            fit: w.fit,
            alignment: w.alignment,
            gaplessPlayback: true,
            filterQuality: FilterQuality.low,
            errorBuilder: (_, _, _) => const SizedBox.shrink(),
          ),
        Image(
          image: p,
          fit: w.fit,
          alignment: w.alignment,
          gaplessPlayback: true,
          filterQuality: FilterQuality.medium,
          errorBuilder: (_, _, _) => const SizedBox.shrink(),
          frameBuilder: (context, child, frame, sync) {
            if (frame != null) _instant ??= sync || _since.elapsed < _noFadeWithin;
            if (sync || reduce || (_instant ?? false)) return child;
            return AnimatedOpacity(
              opacity: frame == null ? 0 : 1,
              duration: KMotion.imageFade,
              curve: Curves.easeOut,
              child: child,
            );
          },
        ),
      ],
    );
  }
}
