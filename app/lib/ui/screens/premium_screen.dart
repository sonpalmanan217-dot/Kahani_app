import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../services/premium_service.dart';
import '../strings.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// Premium (off at launch; turn on with PREMIUM_ENABLED=true). Real prices
/// come from the store via RevenueCat once keys are set; until then this
/// runs in demo mode.
class PremiumScreen extends StatelessWidget {
  const PremiumScreen({super.key, this.reason, this.asTab = false});

  /// Why the viewer landed here (e.g. a locked story).
  final String? reason;
  final bool asTab;

  @override
  Widget build(BuildContext context) {
    final premium = context.watch<PremiumService>();
    final body = ListView(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 120),
      children: [
        Center(
          child: Container(
            width: 96,
            height: 96,
            decoration: BoxDecoration(shape: BoxShape.circle, gradient: K.goldGradient, boxShadow: K.glow(K.saffron, blur: 50, opacity: 0.6)),
            child: const Icon(Icons.workspace_premium_rounded, size: 52, color: Color(0xFF2A1A06)),
          ),
        ),
        const SizedBox(height: 18),
        Center(child: GoldText(S.premiumTitle, style: const TextStyle(fontFamily: K.display, fontSize: 34))),
        if (reason != null) ...[
          const SizedBox(height: 6),
          Text(reason!, textAlign: TextAlign.center, style: K.label(15, color: K.saffron)),
        ],
        const SizedBox(height: 24),
        for (final b in S.premiumBenefits)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 7),
            child: Row(
              children: [
                const Icon(Icons.check_circle_rounded, color: K.gold, size: 22),
                const SizedBox(width: 12),
                Expanded(child: Text(b, style: K.label(17))),
              ],
            ),
          ),
        const SizedBox(height: 8),
        Text(S.noCoins, textAlign: TextAlign.center, style: K.label(14, color: K.muted, weight: FontWeight.w400)),
        const SizedBox(height: 24),
        if (premium.isPremium) ...[
          Text(S.youArePremium, textAlign: TextAlign.center, style: K.title(22)),
          if (premium.isDemo) TextButton(onPressed: premium.resetDemo, child: const Text('डेमो: प्रीमियम हटाएँ')),
        ] else ...[
          for (final plan in premium.plans)
            Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: K.surface,
                borderRadius: BorderRadius.circular(K.radius),
                border: Border.all(color: K.gold.withValues(alpha: 0.3)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(plan.title, style: K.title(20)),
                        if (plan.note.isNotEmpty) Text(plan.note, style: K.label(13, color: K.goldLight)),
                      ],
                    ),
                  ),
                  GoldButton(
                    label: plan.price,
                    icon: Icons.lock_open_rounded,
                    onPressed: () async {
                      final messenger = ScaffoldMessenger.of(context);
                      final nav = Navigator.of(context);
                      final r = await premium.buy(plan);
                      if (r == PurchaseOutcome.success && !asTab && nav.canPop()) nav.pop();
                      if (r == PurchaseOutcome.failed) {
                        messenger.showSnackBar(const SnackBar(content: Text(S.purchaseFailed)));
                      }
                    },
                  ),
                ],
              ),
            ),
          if (!premium.isDemo) TextButton(onPressed: premium.restore, child: const Text(S.restore)),
        ],
        if (premium.isDemo) ...[
          const SizedBox(height: 12),
          Text(S.demoMode, textAlign: TextAlign.center, style: K.label(12, color: K.faint)),
        ],
      ],
    );
    if (asTab) return SafeArea(child: body);
    return Scaffold(appBar: AppBar(), body: body);
  }
}
