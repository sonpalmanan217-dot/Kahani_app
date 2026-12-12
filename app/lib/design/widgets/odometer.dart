import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../motion.dart';
import '../tokens.dart';

/// Text whose digits roll like an odometer when it changes ("Episode 2 of
/// 32" → "3 of 32", like counts, the streak). Each changed digit rolls in a
/// ClipRect (up when the number grows, down when it shrinks) with the
/// emphasized curve. Digits sit in fixed-width slots (the widest of 0-9,
/// measured once), so a roll never relayouts. A different length → a 160 ms
/// crossfade instead. Clamps text scale to 1.15 when the font is ≥ 26 sp.
/// Reduce motion → instant swap. Rebuilds only its own box.
class OdometerText extends StatefulWidget {
  const OdometerText(
    this.text, {
    super.key,
    required this.style,
    this.semanticsLabel,
    this.duration = KMotion.odometer,
    this.textAlign,
  });

  final String text;
  final TextStyle style;
  final String? semanticsLabel;
  final Duration duration;
  final TextAlign? textAlign;

  @override
  State<OdometerText> createState() => _OdometerTextState();
}

class _OdometerTextState extends State<OdometerText> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: widget.duration, value: 1);
  String? _from;
  bool _up = true;

  static bool _isDigit(int u) => u >= 0x30 && u <= 0x39;

  @override
  void didUpdateWidget(OdometerText old) {
    super.didUpdateWidget(old);
    if (old.text == widget.text) return;
    if (context.reduceMotion) {
      _from = null;
      _c.value = 1;
      return;
    }
    _from = old.text;
    final a = int.tryParse(old.text.replaceAll(RegExp(r'[^0-9]'), ''));
    final b = int.tryParse(widget.text.replaceAll(RegExp(r'[^0-9]'), ''));
    _up = a == null || b == null || b >= a;
    _c
      ..duration = old.text.length == widget.text.length ? widget.duration : KMotion.micro
      ..forward(from: 0);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    // Digit slots are re-measured when bundled fonts finish loading.
    listenable: PaintingBinding.instance.systemFonts,
    builder: (context, _) => _build(context),
  );

  Widget _build(BuildContext context) {
    final style = DefaultTextStyle.of(context).style.merge(widget.style);
    final scaler = MediaQuery.textScalerOf(context);
    final clamped = (style.fontSize ?? 14) >= 26 ? scaler.clamp(maxScaleFactor: 1.15) : scaler;
    final digitStyle = style.copyWith(fontFeatures: [...?style.fontFeatures, const FontFeature.tabularFigures()]);
    final slot = _digitSlot(digitStyle, clamped);
    final text = widget.text;
    final from = _from;
    Widget glyphs;
    if (from != null && from.length != text.length) {
      // Different length: a short crossfade, no roll.
      glyphs = Stack(
        children: [
          FadeTransition(opacity: ReverseAnimation(_c), child: _plain(from, digitStyle, clamped, slot)),
          FadeTransition(opacity: _c, child: _plain(text, digitStyle, clamped, slot)),
        ],
      );
    } else {
      glyphs = AnimatedBuilder(
        animation: _c,
        builder: (context, _) {
          final t = KMotion.emphasized.transform(_c.value);
          final children = <Widget>[];
          final run = StringBuffer();
          void flush() {
            if (run.isEmpty) return;
            children.add(Text(run.toString(), style: digitStyle, textScaler: clamped, maxLines: 1, softWrap: false));
            run.clear();
          }

          for (var i = 0; i < text.length; i++) {
            final ch = text[i];
            if (!_isDigit(ch.codeUnitAt(0))) {
              run.write(ch);
              continue;
            }
            flush();
            final old = from == null || _c.value >= 1 ? ch : from[i];
            if (old == ch) {
              children.add(_cell(ch, digitStyle, clamped, slot));
              continue;
            }
            final dir = _up ? -1.0 : 1.0;
            children.add(
              ClipRect(
                child: SizedBox(
                  width: slot.width,
                  height: slot.height,
                  child: Stack(
                    children: [
                      Transform.translate(
                        offset: Offset(0, dir * t * slot.height),
                        child: _cell(old, digitStyle, clamped, slot),
                      ),
                      Transform.translate(
                        offset: Offset(0, -dir * (1 - t) * slot.height),
                        child: _cell(ch, digitStyle, clamped, slot),
                      ),
                    ],
                  ),
                ),
              ),
            );
          }
          flush();
          return Row(mainAxisSize: MainAxisSize.min, children: children);
        },
      );
    }
    return Semantics(
      label: widget.semanticsLabel ?? text,
      excludeSemantics: true,
      child: Align(
        alignment: switch (widget.textAlign) {
          TextAlign.center => Alignment.center,
          TextAlign.right || TextAlign.end => AlignmentDirectional.centerEnd,
          _ => AlignmentDirectional.centerStart,
        },
        widthFactor: 1,
        heightFactor: 1,
        // Never overflows: a tight slot scales the glyphs down instead.
        child: RepaintBoundary(
          child: FittedBox(fit: BoxFit.scaleDown, alignment: AlignmentDirectional.centerStart, child: glyphs),
        ),
      ),
    );
  }

  Widget _plain(String s, TextStyle style, TextScaler scaler, Size slot) {
    final children = <Widget>[];
    final run = StringBuffer();
    void flush() {
      if (run.isEmpty) return;
      children.add(Text(run.toString(), style: style, textScaler: scaler, maxLines: 1, softWrap: false));
      run.clear();
    }

    for (final ch in s.split('')) {
      if (_isDigit(ch.codeUnitAt(0))) {
        flush();
        children.add(_cell(ch, style, scaler, slot));
      } else {
        run.write(ch);
      }
    }
    flush();
    return Row(mainAxisSize: MainAxisSize.min, children: children);
  }

  Widget _cell(String ch, TextStyle style, TextScaler scaler, Size slot) => SizedBox(
    width: slot.width,
    height: slot.height,
    child: Center(
      child: Text(ch, style: style, textScaler: scaler, maxLines: 1, softWrap: false),
    ),
  );

  static final _slots = <Object, Size>{};
  static bool _listening = false;

  /// The widest digit 0-9 at this style and scale (measured once).
  Size _digitSlot(TextStyle style, TextScaler scaler) {
    if (!_listening) {
      _listening = true;
      PaintingBinding.instance.systemFonts.addListener(_slots.clear);
    }
    final key = Object.hash(
      style.fontFamily,
      style.fontSize,
      style.fontWeight,
      style.height,
      style.letterSpacing,
      scaler.scale(100),
    );
    return _slots.putIfAbsent(key, () {
      var w = 0.0, h = 0.0;
      for (var d = 0; d <= 9; d++) {
        final tp = TextPainter(
          text: TextSpan(text: '$d', style: style),
          textDirection: TextDirection.ltr,
          textScaler: scaler,
          maxLines: 1,
        )..layout();
        w = math.max(w, tp.width);
        h = math.max(h, tp.height);
        tp.dispose();
      }
      return Size(w.ceilToDouble(), h.ceilToDouble());
    });
  }
}
