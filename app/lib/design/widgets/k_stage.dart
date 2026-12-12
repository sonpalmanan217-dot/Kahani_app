import 'package:material_ui/material_ui.dart';

import '../theme.dart';

/// A dark stage: forces the dark theme (warm black, [KahaniColors.dark]) on
/// a subtree, whatever the app theme. ONLY for video contexts: Player,
/// Shorts, the NextUp overlay, AdBreak, and sheets that sit over video (the
/// Unlock sheet, `showKSheet(dark: true)`). Every other screen follows the
/// theme (paper by default).
///
/// Inside, `context.colors` is the dark palette and `Theme.of` is
/// [KahaniTheme.darkCached] (built once, so wrapping costs nothing).
class KStage extends StatelessWidget {
  const KStage({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final dark = KahaniTheme.darkCached;
    if (identical(Theme.of(context), dark)) return child;
    return Theme(
      data: dark,
      child: DefaultTextStyle.merge(
        style: TextStyle(color: dark.colorScheme.onSurface),
        child: IconTheme.merge(data: dark.iconTheme, child: child),
      ),
    );
  }
}
