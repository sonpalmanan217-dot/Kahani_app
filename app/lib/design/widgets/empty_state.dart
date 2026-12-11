import 'package:material_ui/material_ui.dart';

import '../tokens.dart';
import 'k_button.dart';

/// Shared empty / error state (My List tabs, empty catalog, offline):
/// a 64 px surface circle with an icon, an optional title, a short message
/// and an optional compact button. Sits a little above centre and scrolls
/// if large text makes it taller than the space.
///
/// ```dart
/// KEmptyState(
///   icon: Icons.download_rounded,
///   message: s.emptyDownloads,
///   actionLabel: s.browseStories,
///   onAction: () => AppNav.switchTab(context, AppTab.home),
/// )
/// ```
class KEmptyState extends StatelessWidget {
  const KEmptyState({
    super.key,
    required this.icon,
    required this.message,
    this.title,
    this.actionLabel,
    this.onAction,
    this.actionIcon,
    this.actionVariant = KButtonVariant.primary,
    this.padding = const EdgeInsets.symmetric(horizontal: KSpace.gutter, vertical: KSpace.s6),
  });

  final IconData icon;
  final String message;
  final String? title;
  final String? actionLabel;
  final VoidCallback? onAction;
  final IconData? actionIcon;
  final KButtonVariant actionVariant;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final content = ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 300),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(color: c.surface, shape: BoxShape.circle),
            alignment: Alignment.center,
            child: Icon(icon, size: 28, color: c.inkMuted),
          ),
          const SizedBox(height: KSpace.s4),
          if (title != null) ...[
            Text(
              title!,
              textAlign: TextAlign.center,
              style: KText.heading.copyWith(color: c.ink),
            ),
            const SizedBox(height: KSpace.s2),
          ],
          Text(
            message,
            textAlign: TextAlign.center,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: KText.body.copyWith(color: c.inkMuted),
          ),
          if (actionLabel != null && onAction != null) ...[
            const SizedBox(height: KSpace.s5),
            KButton(label: actionLabel!, icon: actionIcon, onTap: onAction, variant: actionVariant, expand: false),
          ],
        ],
      ),
    );
    return LayoutBuilder(
      builder: (context, box) => SingleChildScrollView(
        padding: padding,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minWidth: box.hasBoundedWidth ? box.maxWidth - padding.horizontal : 0,
            minHeight: box.hasBoundedHeight ? (box.maxHeight - padding.vertical).clamp(0, double.infinity) : 0,
          ),
          child: Align(alignment: const Alignment(0, -0.3), child: content),
        ),
      ),
    );
  }
}
