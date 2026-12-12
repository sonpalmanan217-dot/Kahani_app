import 'package:material_ui/material_ui.dart';

import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../tokens.dart';
import 'odometer.dart';

/// The part number to show for [ep]: the digits of its English part label
/// ("Part 2" → 2) when it has one, else its episode number.
int partNumberOf(Episode ep) {
  final m = RegExp(r'\d+').firstMatch(ep.partLabelFor('en'));
  return m == null ? ep.episodeNumber : int.parse(m.group(0)!);
}

enum PartNumeralSize {
  /// "2" at 44/42 (Part-2 cards, NextUp card).
  card,

  /// "2" at 64/60 (FromInsta, NextUp all-caught-up).
  hero,
}

/// The part title card: a tracked "PART" kicker over a big Rozha numeral and
/// a short saffron underline bar. With [rollFrom] the number rolls
/// odometer-style from [rollFrom] to [number] after [rollDelay]. Text scale
/// is clamped to 1.15; screen readers hear one label (`s.partN(number)`).
///
/// ```dart
/// PartNumeral(number: partNumberOf(ep))                              // card, white
/// PartNumeral(number: 2, size: PartNumeralSize.hero, rollFrom: 1,
///   color: c.ink, kickerColor: c.inkMuted)                           // FromInsta on paper
/// ```
class PartNumeral extends StatefulWidget {
  const PartNumeral({
    super.key,
    required this.number,
    this.size = PartNumeralSize.card,
    this.rollFrom,
    this.rollDelay = Duration.zero,
    this.color = Colors.white,
    this.kickerColor,
    this.barColor,
    this.shadow = false,
  });

  final int number;
  final PartNumeralSize size;
  final int? rollFrom;
  final Duration rollDelay;

  /// Numeral colour (white on art; `c.ink` on paper).
  final Color color;

  /// "PART" colour; defaults to [color] at 80 %.
  final Color? kickerColor;

  /// Underline bar; defaults to the ember on art (white numeral), else `c.primary`.
  final Color? barColor;

  /// A soft text shadow for numerals on busy art (`0 1px 8px black@35%`).
  final bool shadow;

  @override
  State<PartNumeral> createState() => _PartNumeralState();
}

class _PartNumeralState extends State<PartNumeral> with SingleTickerProviderStateMixin {
  late int _shown = widget.rollFrom ?? widget.number;
  bool _scheduled = false;

  // The roll delay runs on a ticker (no Timer: tests never end with one pending).
  late final AnimationController _delay = AnimationController(vsync: this, duration: widget.rollDelay);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_scheduled || widget.rollFrom == null || widget.rollFrom == widget.number) return;
    _scheduled = true;
    if (context.reduceMotion || widget.rollDelay == Duration.zero) {
      // Next frame, so the odometer sees a change and rolls (or swaps).
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _shown = widget.number);
      });
      return;
    }
    _delay.forward().whenCompleteOrCancel(() {
      if (mounted) setState(() => _shown = widget.number);
    });
  }

  @override
  void dispose() {
    _delay.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(PartNumeral old) {
    super.didUpdateWidget(old);
    if (old.number != widget.number) _shown = widget.number;
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.colors;
    final hero = widget.size == PartNumeralSize.hero;
    final shadows = widget.shadow
        ? const [Shadow(color: Color(0x59000000), blurRadius: 8, offset: Offset(0, 1))]
        : null;
    final numStyle = (hero ? KText.numeral : KText.numeralCard).copyWith(color: widget.color, shadows: shadows);
    final kickerStyle = KText.kicker.copyWith(
      color: widget.kickerColor ?? widget.color.withValues(alpha: 0.8),
      shadows: shadows,
    );
    return Semantics(
      label: s.partN(widget.number),
      excludeSemantics: true,
      child: MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.15,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(s.partWord, maxLines: 1, style: kickerStyle),
            const SizedBox(height: 2),
            OdometerText('$_shown', style: numStyle),
            SizedBox(height: hero ? 2 : 4),
            Container(
              width: 22,
              height: 3,
              decoration: BoxDecoration(
                color: widget.barColor ?? (widget.color == Colors.white ? c.ember : c.primary),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
