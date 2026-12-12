import 'dart:async';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../tokens.dart';
import 'k_image.dart';

/// The poster's own colour, for art-tinted shadows on paper ("teal under a
/// train story, plum under Shakuni"). The poster is decoded once at 48 px
/// wide (usually already in the image cache from its thumbnail), averaged,
/// and turned into a deep, slightly saturated shadow colour. Results are
/// cached for the session; until one is ready callers use the warm neutral
/// default ([KShadows.art]).
class KArtTint {
  KArtTint._();

  static final _cache = <String, Color>{};
  static final _pending = <String, Future<Color?>>{};

  /// Cached tint for [source], or null (not resolved yet / no art).
  static Color? cached(String source) => _cache[source];

  /// Resolves (and caches) the tint for [source]. Never throws.
  static Future<Color?> resolve(String source) {
    if (source.isEmpty) return Future.value();
    final hit = _cache[source];
    if (hit != null) return Future.value(hit);
    return _pending[source] ??= _compute(source).then((c) {
      _pending.remove(source);
      if (c != null) _cache[source] = c;
      return c;
    });
  }

  static Future<Color?> _compute(String source) async {
    try {
      final provider = KImage.provider(source, cacheWidth: 48);
      if (provider == null) return null;
      final done = Completer<ui.Image?>();
      final stream = provider.resolve(ImageConfiguration.empty);
      late final ImageStreamListener l;
      l = ImageStreamListener(
        (info, _) {
          if (!done.isCompleted) done.complete(info.image.clone());
          info.dispose();
          stream.removeListener(l);
        },
        onError: (_, _) {
          if (!done.isCompleted) done.complete(null);
          stream.removeListener(l);
        },
      );
      stream.addListener(l);
      final img = await done.future;
      if (img == null) return null;
      final data = await img.toByteData();
      final w = img.width, h = img.height;
      img.dispose();
      if (data == null || w == 0 || h == 0) return null;
      var r = 0.0, g = 0.0, b = 0.0, n = 0;
      // Lower two thirds: where cards sit on the page.
      for (var y = h ~/ 3; y < h; y += 2) {
        for (var x = 0; x < w; x += 2) {
          final i = (y * w + x) * 4;
          r += data.getUint8(i);
          g += data.getUint8(i + 1);
          b += data.getUint8(i + 2);
          n++;
        }
      }
      if (n == 0) return null;
      return shadowFrom(Color.fromARGB(255, (r / n).round(), (g / n).round(), (b / n).round()));
    } catch (_) {
      return null;
    }
  }

  /// A deep, saturated shadow colour (about 55 % alpha) from an average.
  static Color shadowFrom(Color avg) {
    final hsl = HSLColor.fromColor(avg);
    return hsl
        .withSaturation((hsl.saturation * 1.3).clamp(0.3, 0.75))
        .withLightness((hsl.lightness * 0.6).clamp(0.16, 0.32))
        .toColor()
        .withValues(alpha: 0.55);
  }
}

/// Wraps a STILL card in a soft shadow tinted by its art (paper only; on
/// dark it adds nothing). The shadow sits outside the child's clip; give
/// the same [borderRadius] as the card. Not for rows that animate.
///
/// ```dart
/// ArtShadow(source: ep.poster, borderRadius: BorderRadius.circular(20),
///   child: Thumb(image: ep.poster, width: 132, height: 232, radius: 20))
/// ```
class ArtShadow extends StatefulWidget {
  const ArtShadow({
    super.key,
    required this.source,
    required this.child,
    this.borderRadius = const BorderRadius.all(Radius.circular(KRadius.lg)),
    this.depth = 1,
  });

  final String source;
  final Widget child;
  final BorderRadius borderRadius;

  /// Scales the shadow (0.6 small thumbs, 1 cards, 1.2 hero).
  final double depth;

  @override
  State<ArtShadow> createState() => _ArtShadowState();
}

class _ArtShadowState extends State<ArtShadow> {
  Color? _tint;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(ArtShadow old) {
    super.didUpdateWidget(old);
    if (old.source != widget.source) _load();
  }

  void _load() {
    final src = widget.source;
    _tint = KArtTint.cached(src);
    if (_tint != null) return;
    KArtTint.resolve(src).then((c) {
      if (mounted && c != null && widget.source == src) setState(() => _tint = c);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!context.colors.isLight) return widget.child;
    final shadows = _tint == null
        ? KShadows.art(const Color(0x4717130F), widget.depth)
        : KShadows.art(_tint!, widget.depth);
    return DecoratedBox(
      decoration: BoxDecoration(borderRadius: widget.borderRadius, boxShadow: shadows),
      child: widget.child,
    );
  }
}
