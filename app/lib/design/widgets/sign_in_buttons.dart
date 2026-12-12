import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart' show AppleLogoPainter;

import '../motion.dart';
import '../tokens.dart';
import 'ember.dart';
import 'pressable.dart';

/// Which brand button to draw.
enum SignInBrand { apple, google }

/// "Continue with Apple" / "Continue with Google" in the providers' own
/// colours (brand rules, so not theme tokens):
/// * Apple (HIG): black with a white logo on light pages, white with a black
///   logo on dark pages.
/// * Google (Sign-In branding): white fill, #747775 outline, #1F1F1F label on
///   light pages; #131314 fill, #8E918F outline, #E3E3E3 label on dark pages;
///   the four-colour "G" in both.
///
/// Both are the same size (52 high, full width), so Apple is never less
/// prominent than Google (App Store guideline 4.8). Busy = 60 %, an ember
/// sweep along the bottom edge (no spinner) and no taps.
class SignInButton extends StatelessWidget {
  const SignInButton({super.key, required this.brand, required this.label, this.onTap, this.busy = false});

  final SignInBrand brand;
  final String label;
  final VoidCallback? onTap;

  /// This button's sign-in is running.
  final bool busy;

  static const _googleLightBorder = Color(0xFF747775);
  static const _googleLightText = Color(0xFF1F1F1F);
  static const _googleDarkFill = Color(0xFF131314);
  static const _googleDarkBorder = Color(0xFF8E918F);
  static const _googleDarkText = Color(0xFFE3E3E3);

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final (Color fill, Color fg, Color border) = switch (brand) {
      // Apple: no visible outline, but the same 1 dp border width as Google
      // so both buttons are always exactly the same size (guideline 4.8).
      SignInBrand.apple =>
        dark ? (Colors.white, Colors.black, Colors.white) : (Colors.black, Colors.white, Colors.black),
      SignInBrand.google =>
        dark
            ? (_googleDarkFill, _googleDarkText, _googleDarkBorder)
            : (Colors.white, _googleLightText, _googleLightBorder),
    };
    final enabled = onTap != null && !busy;
    final logo = switch (brand) {
      // The Apple glyph's box is a bit taller than wide (the leaf).
      SignInBrand.apple => SizedBox(
        width: 17,
        height: 20,
        child: CustomPaint(painter: AppleLogoPainter(color: fg)),
      ),
      SignInBrand.google => const SizedBox.square(dimension: 20, child: CustomPaint(painter: GoogleGPainter())),
    };
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      excludeSemantics: true,
      child: Pressable(
        onTap: enabled ? onTap : null,
        child: AnimatedOpacity(
          duration: KMotion.base,
          opacity: busy ? 0.6 : 1,
          child: _BusySweep(
            busy: busy,
            child: Container(
              constraints: const BoxConstraints(minHeight: KSize.buttonHeight),
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
              decoration: BoxDecoration(
                color: fill,
                borderRadius: BorderRadius.circular(KRadius.md),
                border: Border.all(color: border),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  logo,
                  const SizedBox(width: 12),
                  // Brand rules want the whole label: at large text sizes on a
                  // narrow phone it wraps to a second line instead of "Goo…".
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 2,
                      textAlign: TextAlign.center,
                      overflow: TextOverflow.ellipsis,
                      style: KText.bodyStrong.copyWith(fontSize: 16, height: 22 / 16, color: fg),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Ember sweep along the bottom edge of a busy sign-in button (inside its
/// corners). The button's look is otherwise untouched (brand rules).
class _BusySweep extends StatelessWidget {
  const _BusySweep({required this.busy, required this.child});
  final bool busy;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!busy) return child;
    return ClipRRect(
      borderRadius: BorderRadius.circular(KRadius.md),
      child: Stack(
        children: [
          child,
          const Positioned(left: 0, right: 0, bottom: 0, child: EmberSweep(height: 3)),
        ],
      ),
    );
  }
}

/// Google's four-colour "G", drawn (no image assets): a thick ring open at
/// the upper right, split blue / green / yellow / red, plus the blue bar.
class GoogleGPainter extends CustomPainter {
  const GoogleGPainter();

  static const blue = Color(0xFF4285F4);
  static const green = Color(0xFF34A853);
  static const yellow = Color(0xFFFBBC05);
  static const red = Color(0xFFEA4335);

  @override
  void paint(Canvas canvas, Size size) {
    final d = math.min(size.width, size.height);
    final stroke = d * 0.2;
    final center = Offset(size.width / 2, size.height / 2);
    final r = (d - stroke) / 2;
    final rect = Rect.fromCircle(center: center, radius: r);
    Paint p(Color c) => Paint()
      ..color = c
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke;
    double deg(double v) => v * math.pi / 180;
    // Angles are clockwise from 3 o'clock.
    canvas.drawArc(rect, deg(0), deg(45), false, p(blue));
    canvas.drawArc(rect, deg(45), deg(95), false, p(green));
    canvas.drawArc(rect, deg(140), deg(80), false, p(yellow));
    canvas.drawArc(rect, deg(220), deg(98), false, p(red));
    // The bar: from the centre to the outer edge, at the ring's 3 o'clock.
    canvas.drawRect(
      Rect.fromLTRB(
        center.dx - stroke * 0.1,
        center.dy - stroke / 2,
        center.dx + r + stroke / 2,
        center.dy + stroke / 2,
      ),
      Paint()..color = blue,
    );
  }

  @override
  bool shouldRepaint(GoogleGPainter oldDelegate) => false;
}
