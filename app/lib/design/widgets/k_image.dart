import 'dart:async';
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
///
/// Uploaded posters (`…/p/<kind>/<id>/<hash>.jpg`) are never fetched at full
/// size: the server keeps `<hash>_w240.webp` (~10 KB) and `<hash>_w720.webp`
/// (~70 KB) next to each one ([posterVariant]); the original is only the
/// fallback while a variant is missing.
///
/// A failed network load keeps the placeholder and tries again after 3 s (at
/// most [maxRetries] times; never for a 404) and whenever downloads start
/// working again ([ImageDiskCache.networkBack]). [retryFailed] (app resumed,
/// connection back) bumps [retryEpoch]: every image that gave up loads again
/// with a fresh set of timed retries. A failed asset (e.g. a genre with no
/// bundled tile) is not retried.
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

  /// Largest decode of a network image: the biggest poster variant.
  static const maxNetworkWidth = 720;

  /// Up to this many physical px the small (240 px) variant is used: at most
  /// 1.2× upscaled, invisible on a poster, and a ~10 KB download instead of
  /// ~70 KB (a 132 dp card at 2× is 264 px).
  static const smallVariantMaxPx = 288;

  /// Decode width of the preview layer under big network images (matches
  /// the small variant, so the preview is that 10 KB file).
  static const previewWidth = 240;

  static final _posterRe = RegExp(r'^(/p/(?:[^/?#]+/)+[A-Za-z0-9-]+)\.(?:jpe?g|png|webp)$', caseSensitive: false);

  /// The server-side variant of an uploaded poster for a [px]-wide decode:
  /// `<hash>_w240.webp` up to [smallVariantMaxPx], else `<hash>_w720.webp`.
  /// Null when [url] is not an uploaded poster (`/p/…/<hash>.<ext>` without
  /// a query), e.g. an `asset:` image or another host's picture.
  static String? posterVariant(String url, int? px) {
    if (!url.startsWith('http')) return null;
    final u = Uri.tryParse(url);
    if (u == null || u.hasQuery || u.hasFragment) return null;
    final m = _posterRe.firstMatch(u.path);
    if (m == null) return null;
    final w = px != null && px <= smallVariantMaxPx ? 240 : 720;
    return u.replace(path: '${m[1]}_w$w.webp').toString();
  }

  /// Resolves a content image string into an [ImageProvider] (null if empty).
  ///
  /// [cacheWidth] is the decode width in physical px. Network images are
  /// capped at [maxNetworkWidth] (and at 240 when the small variant is
  /// used), so every caller asking for a similar size gets the same cache
  /// key. [background]: a precache, downloaded after images on screen.
  static ImageProvider? provider(String source, {int? cacheWidth, bool background = false}) {
    if (source.isEmpty) return null;
    ImageProvider p;
    var width = cacheWidth == null ? null : decodeWidth(cacheWidth);
    if (source.startsWith('asset:')) {
      p = AssetImage(source.substring(6));
    } else if (source.startsWith('assets/')) {
      p = AssetImage(source);
    } else if (kIsWeb) {
      p = NetworkImage(source);
    } else {
      final variant = posterVariant(source, cacheWidth);
      p = variant == null
          ? CachedNetImage(source, background: background)
          : CachedNetImage(variant, fallbackUrl: source, background: background);
      if (width != null) {
        width = math.min(width, variant != null && variant.endsWith('_w240.webp') ? 240 : maxNetworkWidth);
      }
    }
    return width == null ? p : ResizeImage(p, width: width, policy: ResizeImagePolicy.fit);
  }

  /// Warms the memory (and disk) cache with [urls] decoded at [width]
  /// physical px: pass the same `cacheWidth` the drawing widget uses (e.g.
  /// `KImage.cacheWidthFor(context, 132)`) so the keys match. Network
  /// downloads queue behind images already on screen. Empty, repeated and
  /// already decoded entries are skipped; failures are dropped from the cache
  /// (the widget tries again). Never throws.
  static Future<void> precacheUrls(BuildContext context, Iterable<String> urls, {required int width}) {
    final seen = <String>{};
    final jobs = <Future<void>>[];
    for (final u in urls) {
      if (u.isEmpty || !seen.add(u)) continue;
      final p = provider(u, cacheWidth: width, background: true);
      if (p == null || inMemory(p)) continue;
      jobs.add(precacheImage(p, context, onError: (_, _) => unawaited(p.evict().catchError((Object _) => false))));
    }
    return Future.wait(jobs).then((_) {}, onError: (Object _) {});
  }

  /// Global retry epoch: bumped by [retryFailed]. Every image waiting after a
  /// failure listens to it and loads again (with fresh timed retries).
  static final retryEpoch = ValueNotifier<int>(0);

  /// Asks every image that gave up to load again. main.dart calls it when the
  /// app is resumed and when a catalog fetch succeeds (the connection is back).
  static void retryFailed() => retryEpoch.value++;

  /// Retries per image after a failure (a 404 is not retried).
  static const maxRetries = 3;

  /// The disk-cache URL behind [p] (null for assets and web).
  static String? _netUrl(ImageProvider? p) {
    final inner = p is ResizeImage ? p.imageProvider : p;
    return inner is CachedNetImage ? inner.url : null;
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
  static const _retryAfter = Duration(seconds: 3);
  final _since = Stopwatch()..start();
  bool? _instant;

  /// Bumped on each retry: a new key gives the image a fresh stream.
  int _generation = 0;

  /// Timed retries used for the current source (capped at [KImage.maxRetries]).
  int _timedRetries = 0;

  /// Generation whose error was already handled.
  int _handled = -1;
  Timer? _retryTimer;
  bool _listening = false;
  ImageProvider? _main;

  /// The preview layer under [_main] (null when none is drawn).
  ImageProvider? _preview;

  /// Generation whose failed preview was already evicted (once per
  /// generation: a rebuild must not evict an entry another card of this
  /// poster has loaded since).
  int _previewEvicted = -1;

  @override
  void didUpdateWidget(KImage old) {
    super.didUpdateWidget(old);
    if (old.source != widget.source) {
      _since.reset();
      _instant = null;
      _timedRetries = 0;
      _handled = -1;
      _retryTimer?.cancel();
      _retryTimer = null;
      _unlisten();
    }
  }

  @override
  void dispose() {
    _retryTimer?.cancel();
    _unlisten();
    super.dispose();
  }

  void _unlisten() {
    if (!_listening) return;
    _listening = false;
    ImageDiskCache.instance.networkBack.removeListener(_onNetworkBack);
    KImage.retryEpoch.removeListener(_onRetryEpoch);
  }

  /// Called from the error builder (once per generation): plan a retry.
  void _onError(Object error) {
    if (_handled == _generation) return;
    _handled = _generation;
    // The file is not there (404), or an asset the app does not ship: no
    // retry can help.
    if (isPermanentImageError(error) || !KImage._isNetwork(widget.source)) return;
    if (!_listening) {
      _listening = true;
      ImageDiskCache.instance.networkBack.addListener(_onNetworkBack);
      KImage.retryEpoch.addListener(_onRetryEpoch);
    }
    if (_timedRetries >= KImage.maxRetries) return;
    _timedRetries++;
    _retryTimer = Timer(_retryAfter, _retry);
  }

  void _onNetworkBack() => _retry();

  /// App resumed / connection back: try again with a fresh set of retries.
  void _onRetryEpoch() {
    _timedRetries = 0;
    _retry();
  }

  void _retry() {
    _retryTimer?.cancel();
    _retryTimer = null;
    _unlisten();
    if (!mounted) return;
    // The failed entries sit in the image cache under the (resized) keys:
    // the main image and the preview layer (which cards share), so both
    // load again.
    Future.wait([
      for (final x in [_main, _preview])
        if (x != null) x.evict().catchError((Object _) => false),
    ]).then((_) {
      if (mounted) setState(() => _generation++);
    });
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
    final p = _main = KImage.provider(w.source, cacheWidth: target)!;
    final mainW = p is ResizeImage ? (p.width ?? 0) : 0;
    final cached = KImage.inMemory(p);
    final preview = _preview = network && mainW > KImage.previewWidth && !cached
        ? KImage.provider(w.source, cacheWidth: KImage.previewWidth)
        : null;
    if (network && !cached) {
      // Precached but still queued: it is on screen now, move it up.
      final url = KImage._netUrl(p);
      if (url != null) ImageDiskCache.instance.promote(url);
      final pu = KImage._netUrl(preview);
      if (pu != null) ImageDiskCache.instance.promote(pu);
    }
    final reduce = context.reduceMotion;
    return Stack(
      fit: StackFit.expand,
      children: [
        placeholder,
        KeyedSubtree(
          key: ValueKey(_generation),
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (preview != null)
                Image(
                  image: preview,
                  fit: w.fit,
                  alignment: w.alignment,
                  gaplessPlayback: true,
                  filterQuality: FilterQuality.low,
                  errorBuilder: (_, _, _) {
                    // Do not leave the failed preview in the image cache: cards
                    // of this poster use the same key and would fail at once.
                    // Once per generation only (see [_previewEvicted]).
                    if (_previewEvicted != _generation) {
                      _previewEvicted = _generation;
                      final pv = preview;
                      scheduleMicrotask(() => pv.evict().ignore());
                    }
                    return const SizedBox.expand();
                  },
                ),
              Image(
                image: p,
                fit: w.fit,
                alignment: w.alignment,
                gaplessPlayback: true,
                filterQuality: FilterQuality.medium,
                errorBuilder: (_, error, _) {
                  _onError(error);
                  // Keep the placeholder (and any preview) showing.
                  return const SizedBox.expand();
                },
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
          ),
        ),
      ],
    );
  }
}
