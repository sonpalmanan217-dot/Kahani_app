import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../app/routes.dart';
import '../../design/widgets/widgets.dart';
import '../../l10n/strings.dart';
import '../../state/user_prefs.dart';
import 'onboarding_widgets.dart';

/// 02 Language (design `Language`), step 1 of 3. Picking a card switches
/// the whole app language at once (`prefs.setLanguage`).
class LanguageScreen extends StatelessWidget {
  const LanguageScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final s = S.of(context);
    final lang = context.select<UserPrefs, String>((p) => p.language);
    void pick(String id) {
      if (id != lang) context.read<UserPrefs>().setLanguage(id);
    }

    return OnboardingPage(
      designTop: 88,
      designBottom: 40,
      gap: 28,
      footer: RiseIn(
        delay: const Duration(milliseconds: 200),
        child: OnboardingCta(label: s.continueLabel, onTap: () => AppNav.afterLanguage(context)),
      ),
      children: [
        RiseIn(
          child: StepHeader(
            step: 1,
            title: s.chooseLanguageTitle,
            subtitle: s.chooseLanguageSub,
            titleSize: 28,
            titleHeight: 38,
          ),
        ),
        RiseIn(
          delay: const Duration(milliseconds: 80),
          child: Column(
            children: [
              _LanguageCard(
                glyph: 'A',
                title: s.languageEnglish,
                note: s.languageEnglishNote,
                selected: lang == 'en',
                onTap: () => pick('en'),
              ),
              const SizedBox(height: 12),
              _LanguageCard(
                glyph: 'अ',
                title: s.languageHindi,
                note: s.languageHindiNote,
                selected: lang == 'hi',
                onTap: () => pick('hi'),
              ),
            ],
          ),
        ),
        RiseIn(
          delay: const Duration(milliseconds: 140),
          child: Text(
            s.changeLanguageLater,
            style: KText.caption.copyWith(fontWeight: FontWeight.w400, color: c.inkMuted),
          ),
        ),
      ],
    );
  }
}

class _LanguageCard extends StatelessWidget {
  const _LanguageCard({
    required this.glyph,
    required this.title,
    required this.note,
    required this.selected,
    required this.onTap,
  });

  final String glyph;
  final String title;
  final String note;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Semantics(
      selected: selected,
      inMutuallyExclusiveGroup: true,
      child: Pressable(
        onTap: onTap,
        scale: 0.97,
        semanticLabel: '$title, $note',
        child: AnimatedContainer(
          duration: KMotion.base,
          curve: KMotion.easeOut,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            color: selected ? c.surface : c.bg,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: selected ? c.primary : c.border, width: 1.5),
          ),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(12)),
                child: Text(
                  glyph,
                  textScaler: TextScaler.noScaling,
                  style: KText.title.copyWith(fontSize: 18, fontWeight: FontWeight.w700, color: c.primary),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: KText.heading.copyWith(color: c.ink),
                    ),
                    Text(
                      note,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: KText.caption.copyWith(fontWeight: FontWeight.w400, color: c.inkMuted),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 14),
              _RadioDot(selected: selected),
            ],
          ),
        ),
      ),
    );
  }
}

/// 22 px ring; selected = 7 px saffron border (springy), else 1.5 px muted.
class _RadioDot extends StatelessWidget {
  const _RadioDot({required this.selected});
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return TweenAnimationBuilder<double>(
      tween: Tween(end: selected ? 1 : 0),
      duration: context.reduceMotion ? Duration.zero : KMotion.base,
      curve: const Cubic(0.3, 1.6, 0.5, 1),
      builder: (_, t, _) {
        final width = (1.5 + (7 - 1.5) * t).clamp(1.0, 9.0);
        return Container(
          width: 22,
          height: 22,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: Color.lerp(c.inkMuted, c.primary, t.clamp(0.0, 1.0))!, width: width),
          ),
        );
      },
    );
  }
}
