import 'package:material_ui/material_ui.dart';

/// Shared chrome for the full-screen video surfaces (Player, Shorts), so
/// both look the same. All const: no blur, nothing to cost a frame.

/// Bottom scrim behind titles and captions: a long, soft ramp with no
/// visible edge across the video.
const videoBottomScrim = LinearGradient(
  begin: Alignment.topCenter,
  end: Alignment.bottomCenter,
  colors: [Color(0x00000000), Color(0x33000000), Color(0x8C000000), Color(0xB3000000)],
  stops: [0, 0.35, 0.7, 1],
);

/// Right-rail circle: translucent black with a 1 px light hairline so it
/// stays visible over the dark bottom scrim.
const railCircle = BoxDecoration(
  color: Color(0x59000000),
  shape: BoxShape.circle,
  border: Border.fromBorderSide(BorderSide(color: Color(0x33FFFFFF))),
);

/// Gap between rail buttons.
const railGap = 16.0;

/// Shadow under rail labels so they read over bright art.
const railLabelShadows = [Shadow(color: Color(0x80000000), blurRadius: 4)];
