import 'package:material_ui/material_ui.dart';

/// Tablets and unfolded foldables: keeps phone-designed content at a
/// readable width, centred. Phones (under [max] dp) are unchanged.
class KContentWidth extends StatelessWidget {
  const KContentWidth({super.key, required this.child, this.max = KContentWidth.maxWidth});

  final Widget child;
  final double max;

  /// Content column on wide screens.
  static const maxWidth = 600.0;

  /// Bottom sheets on wide screens.
  static const sheetMaxWidth = 640.0;

  /// Use stacked actions or shorter labels where type would crowd a phone row.
  static bool tight(BuildContext context, {double below = 350}) {
    final width = MediaQuery.sizeOf(context).width.clamp(0.0, maxWidth);
    return width < below * MediaQuery.textScalerOf(context).scale(16) / 16;
  }

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topCenter,
    heightFactor: 1,
    child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: max),
      child: child,
    ),
  );
}
