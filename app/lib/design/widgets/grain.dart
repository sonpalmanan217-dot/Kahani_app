import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../tokens.dart';

/// A barely visible, STATIC film grain over paper screens: the "printed
/// paper" feel of the light edition. One 128 px noise tile is generated
/// once per app run (no asset, no shader) and tiled by a single
/// `drawRect` in its own RepaintBoundary: it is painted once and then only
/// composited, so scrolling under it costs one textured quad per frame.
/// Never animated; skipped on dark (paper only) unless [onDark].
///
/// Put it on top of a page as a non-interactive overlay:
/// ```dart
/// Stack(children: [page, const Positioned.fill(child: KGrain())])
/// ```
class KGrain extends StatefulWidget {
  const KGrain({super.key, this.intensity = 1, this.onDark = false});

  /// 1 = the mockup's strength (about 4 % ink at the darkest speck).
  final double intensity;

  /// Also on the dark palette (very faint light specks).
  final bool onDark;

  static ui.Image? _tile;
  static Future<ui.Image>? _loading;

  /// Generates the tile (once). Safe to call early (e.g. from the shell).
  static Future<ui.Image> tile() {
    if (_tile != null) return Future.value(_tile);
    return _loading ??= _make().then((img) => _tile = img);
  }

  static const _n = 128;

  static Future<ui.Image> _make() {
    final rnd = math.Random(7);
    // Two octaves: fine speck noise + soft 4 px blotches (closer to film than
    // plain white noise).
    const cells = _n ~/ 4;
    final coarse = List<double>.generate(cells * cells, (_) => rnd.nextDouble());
    double smooth(int x, int y) {
      final fx = x / 4, fy = y / 4;
      final x0 = fx.floor() % cells, y0 = fy.floor() % cells;
      final x1 = (x0 + 1) % cells, y1 = (y0 + 1) % cells;
      final tx = fx - fx.floor(), ty = fy - fy.floor();
      double at(int a, int b) => coarse[b * cells + a];
      final top = at(x0, y0) * (1 - tx) + at(x1, y0) * tx;
      final bot = at(x0, y1) * (1 - tx) + at(x1, y1) * tx;
      return top * (1 - ty) + bot * ty;
    }

    final px = Uint8List(_n * _n * 4);
    for (var y = 0; y < _n; y++) {
      for (var x = 0; x < _n; x++) {
        final v = 0.65 * rnd.nextDouble() + 0.35 * smooth(x, y); // 0..1
        final i = (y * _n + x) * 4;
        // Premultiplied-free RGBA: colour stays 255 (white) and the painter
        // tints it with a ColorFilter, so one tile serves paper and dark.
        px[i] = 255;
        px[i + 1] = 255;
        px[i + 2] = 255;
        px[i + 3] = (v * 255).round();
      }
    }
    final c = Completer<ui.Image>();
    ui.decodeImageFromPixels(px, _n, _n, ui.PixelFormat.rgba8888, c.complete);
    return c.future;
  }

  @override
  State<KGrain> createState() => _KGrainState();
}

class _KGrainState extends State<KGrain> {
  ui.Image? _img = KGrain._tile;

  @override
  void initState() {
    super.initState();
    if (_img == null) {
      KGrain.tile().then((img) {
        if (mounted) setState(() => _img = img);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final img = _img;
    if (img == null || (!c.isLight && !widget.onDark)) return const SizedBox.shrink();
    // Paper: warm ink specks, up to ~4.5 %. Dark: light specks, up to ~3 %.
    final tint = c.isLight
        ? Color.fromRGBO(23, 19, 15, (0.045 * widget.intensity).clamp(0.0, 1.0))
        : Color.fromRGBO(255, 244, 230, (0.03 * widget.intensity).clamp(0.0, 1.0));
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return IgnorePointer(
      child: ExcludeSemantics(
        child: RepaintBoundary(
          child: CustomPaint(painter: _GrainPainter(img, tint, 1.5 / dpr), size: Size.infinite),
        ),
      ),
    );
  }
}

class _GrainPainter extends CustomPainter {
  _GrainPainter(this.img, this.tint, this.texel);
  final ui.Image img;
  final Color tint;

  /// Logical size of one noise texel.
  final double texel;

  @override
  void paint(Canvas canvas, Size size) {
    final m = Matrix4.diagonal3Values(texel, texel, 1);
    final paint = Paint()
      ..shader = ImageShader(img, TileMode.repeated, TileMode.repeated, m.storage, filterQuality: FilterQuality.low)
      // Alpha of the tile × tint alpha, in the tint colour.
      ..colorFilter = ColorFilter.mode(tint, BlendMode.srcIn);
    canvas.drawRect(Offset.zero & size, paint);
  }

  @override
  bool shouldRepaint(_GrainPainter old) => old.img != img || old.tint != tint || old.texel != texel;
}
