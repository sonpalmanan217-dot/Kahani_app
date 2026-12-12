import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../tokens.dart';
import 'ember.dart';
import 'pressable.dart';

/// THE round play button: the saffron → marigold gradient ([KGradients.play])
/// with a dark play glyph, an inset top highlight and a warm static shadow.
/// One per screen, in the lower half (Home hero 64, resume card 48). With
/// [glow] a pre-painted ember glow sits behind it (the hero). Hit area is
/// always ≥ 48 dp.
class KPlayButton extends StatelessWidget {
  const KPlayButton({
    super.key,
    required this.onTap,
    required this.semanticLabel,
    this.size = 64,
    this.glow = false,
    this.shadow = true,
  });

  final VoidCallback? onTap;
  final String semanticLabel;
  final double size;
  final bool glow;
  final bool shadow;

  @override
  Widget build(BuildContext context) {
    final light = context.colors.isLight;
    final disc = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: KGradients.play,
        boxShadow: shadow && light ? KShadows.play : null,
      ),
      foregroundDecoration: const BoxDecoration(
        shape: BoxShape.circle,
        // Inset highlight along the top edge.
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0x59FFFFFF), Color(0x00FFFFFF)],
          stops: [0, 0.12],
        ),
      ),
      alignment: Alignment.center,
      child: Padding(
        padding: EdgeInsets.only(left: size * 0.05),
        child: Icon(Icons.play_arrow_rounded, size: size * 0.5, color: KAccent.onPlay),
      ),
    );
    final hit = math.max(size, 48.0);
    Widget child = SizedBox.square(
      dimension: hit,
      child: Center(child: disc),
    );
    if (glow) {
      child = Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.center,
        children: [
          Positioned(
            left: hit / 2 - size * 0.875,
            top: hit / 2 - size * 0.875,
            child: KEmberGlow(size: size * 1.75, opacity: 0.6),
          ),
          child,
        ],
      );
    }
    return Pressable(onTap: onTap, semanticLabel: semanticLabel, strongHaptic: true, child: child);
  }
}
