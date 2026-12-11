import 'package:material_ui/material_ui.dart';

import '../motion.dart';
import '../tokens.dart';

/// Image from content: `asset:assets/art/x.webp`, an https URL, or empty.
///
/// Shows one neutral charcoal placeholder (both themes; keeps white
/// captions legible while loading) and fades the image in over 200 ms. Network errors keep the placeholder (no broken icons).
class KImage extends StatelessWidget {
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

  /// Default placeholder: neutral charcoal, same in both themes.
  static const defaultPlaceholder = Color(0xFF26262A);

  /// Resolves a content image string into an [ImageProvider] (null if empty).
  static ImageProvider? provider(String source, {int? cacheWidth}) {
    if (source.isEmpty) return null;
    ImageProvider p;
    if (source.startsWith('asset:')) {
      p = AssetImage(source.substring(6));
    } else if (source.startsWith('assets/')) {
      p = AssetImage(source);
    } else {
      p = NetworkImage(source);
    }
    return cacheWidth == null ? p : ResizeImage(p, width: cacheWidth, policy: ResizeImagePolicy.fit);
  }

  @override
  Widget build(BuildContext context) {
    final bg = placeholderColor ?? defaultPlaceholder;
    final p = provider(source, cacheWidth: cacheWidth);
    final placeholder = ColoredBox(color: bg, child: const SizedBox.expand());
    if (p == null) return placeholder;
    final reduce = context.reduceMotion;
    return Stack(
      fit: StackFit.expand,
      children: [
        placeholder,
        Image(
          image: p,
          fit: fit,
          alignment: alignment,
          gaplessPlayback: true,
          filterQuality: FilterQuality.medium,
          errorBuilder: (_, _, _) => const SizedBox.shrink(),
          frameBuilder: (context, child, frame, sync) {
            if (sync || reduce) return child;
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
