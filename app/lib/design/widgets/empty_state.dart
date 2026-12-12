import 'package:material_ui/material_ui.dart';

import '../tokens.dart';
import 'display_text.dart';
import 'k_button.dart';

/// Shared empty / error state (My List tabs, empty catalog, offline):
/// a 72 px primary-tinted circle with an icon (or a custom [illustration]),
/// an optional Rozha title, a short
/// message, an optional compact button and an optional secondary button. Sits a little above centre and scrolls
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
    this.secondaryLabel,
    this.onSecondary,
    this.padding = const EdgeInsets.symmetric(horizontal: KSpace.gutter, vertical: KSpace.s6),
    this.illustration,
  });

  final IconData icon;

  /// Replaces the icon disc (e.g. three fanned posters). Keep it ≤ 140 high.
  final Widget? illustration;
  final String message;
  final String? title;
  final String? actionLabel;
  final VoidCallback? onAction;
  final IconData? actionIcon;
  final KButtonVariant actionVariant;

  /// Optional second, lower-emphasis action under the first.
  final String? secondaryLabel;
  final VoidCallback? onSecondary;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final content = ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 300),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          illustration ??
              Container(
                width: 72,
                height: 72,
                decoration: BoxDecoration(color: c.primarySoft, shape: BoxShape.circle),
                alignment: Alignment.center,
                child: Icon(icon, size: 32, color: c.primary),
              ),
          const SizedBox(height: KSpace.s4),
          if (title != null) ...[
            KDisplayText(
              title!,
              maxLines: 2,
              textAlign: TextAlign.center,
              style: KText.section.copyWith(color: c.ink),
            ),
            const SizedBox(height: 6),
          ],
          Text(
            message,
            textAlign: TextAlign.center,
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
            style: KText.body.copyWith(fontSize: 14, height: 20 / 14, color: c.inkMuted),
          ),
          if (actionLabel != null && onAction != null) ...[
            const SizedBox(height: KSpace.s5),
            KButton(label: actionLabel!, icon: actionIcon, onTap: onAction, variant: actionVariant, expand: false),
          ],
          if (secondaryLabel != null && onSecondary != null) ...[
            const SizedBox(height: KSpace.s2),
            KButton(label: secondaryLabel!, onTap: onSecondary, variant: KButtonVariant.secondary, expand: false),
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
