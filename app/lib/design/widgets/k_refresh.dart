import 'package:material_ui/material_ui.dart';

import '../tokens.dart';

/// The only pull-to-refresh: saffron arrow on a raised disc.
class KRefresh extends StatelessWidget {
  const KRefresh({super.key, required this.onRefresh, required this.child});

  final Future<void> Function() onRefresh;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return RefreshIndicator(
      onRefresh: onRefresh,
      color: c.primary,
      backgroundColor: c.surfaceRaised,
      strokeWidth: 2.5,
      displacement: 56,
      child: child,
    );
  }
}
