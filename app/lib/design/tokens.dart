/// Design tokens from ds/kahani/tokens.json (v3).
///
/// Usage:
/// ```dart
/// final c = context.colors;              // KahaniColors for the current theme
/// Text('Hi', style: KText.title.copyWith(color: c.ink));
/// const SizedBox(height: KSpace.s4);
/// BorderRadius.circular(KRadius.md);
/// ```
library;

import 'package:material_ui/material_ui.dart';

/// Colour tokens. Chrome is neutral (white/grey/near-black). Saffron
/// [primary] only for play, progress, active tab and links. [gold] only
/// for Premium. Videos/players/ads are pure black ([Colors.black]).
@immutable
class KahaniColors extends ThemeExtension<KahaniColors> {
  const KahaniColors({
    required this.bg,
    required this.surface,
    required this.border,
    required this.ink,
    required this.inkMuted,
    required this.primary,
    required this.onPrimary,
    required this.primarySoft,
    required this.gold,
    required this.onGold,
    required this.goldSoft,
    required this.goldBorder,
    required this.scrim,
    required this.onVideo,
    required this.danger,
    required this.artMaroon,
    required this.artIndigo,
    required this.artTeal,
    required this.toggleOff,
    required this.cardShadow,
  });

  /// App background.
  final Color bg;

  /// Cards, chips, search field, bottom sheets.
  final Color surface;

  /// Hairline dividers and outlines.
  final Color border;

  /// Primary text and icons.
  final Color ink;

  /// Secondary text: duration, views, captions.
  final Color inkMuted;

  /// Saffron: play buttons, progress, active tab, links. Small doses.
  final Color primary;
  final Color onPrimary;

  /// Rare tiny highlights.
  final Color primarySoft;

  /// Premium only (crown badge, Premium button fill).
  final Color gold;

  /// Text/icons on gold (#1b1712).
  final Color onGold;

  /// Selected Premium plan background / border (Premium.dc.html).
  final Color goldSoft;
  final Color goldBorder;

  /// Black overlay on every thumbnail and video.
  final Color scrim;

  /// Text and icons over video or scrim (white).
  final Color onVideo;

  /// Errors and failed payments only.
  final Color danger;

  /// Placeholder thumbnail colours (behind images while they load).
  final Color artMaroon;
  final Color artIndigo;
  final Color artTeal;

  /// Toggle track when off.
  final Color toggleOff;

  /// shadow-card.
  final List<BoxShadow> cardShadow;

  /// Placeholder colour for a thumbnail, stable per id.
  Color artFor(String id) {
    final list = [artMaroon, artIndigo, artTeal];
    return list[id.hashCode.abs() % list.length];
  }

  static const light = KahaniColors(
    bg: Color(0xFFFFFFFF),
    surface: Color(0xFFF4F4F5),
    border: Color(0xFFE6E6E8),
    ink: Color(0xFF111113),
    inkMuted: Color(0xFF6B6B70),
    primary: Color(0xFFD2600F),
    onPrimary: Color(0xFFFFFFFF),
    primarySoft: Color(0xFFFFF1E6),
    gold: Color(0xFFF5C451),
    onGold: Color(0xFF1B1712),
    goldSoft: Color(0xFFFFFAEB),
    goldBorder: Color(0xFFE0A82E),
    scrim: Color(0x8C000000), // rgba(0,0,0,0.55)
    onVideo: Color(0xFFFFFFFF),
    danger: Color(0xFFC62F24),
    artMaroon: Color(0xFF6E1D26),
    artIndigo: Color(0xFF23305E),
    artTeal: Color(0xFF0F5E58),
    toggleOff: Color(0xFFD4D4D8),
    cardShadow: [BoxShadow(color: Color(0x14000000), blurRadius: 16, offset: Offset(0, 4))],
  );

  static const dark = KahaniColors(
    bg: Color(0xFF000000),
    surface: Color(0xFF18181B),
    border: Color(0xFF2A2A2E),
    ink: Color(0xFFF4F4F5),
    inkMuted: Color(0xFFA1A1AA),
    primary: Color(0xFFF08A3C),
    onPrimary: Color(0xFF1B1712),
    primarySoft: Color(0xFF3A2414),
    gold: Color(0xFFE8B93F),
    onGold: Color(0xFF1B1712),
    goldSoft: Color(0xFF2A2310),
    goldBorder: Color(0xFFE8B93F),
    scrim: Color(0x99000000), // rgba(0,0,0,0.6)
    onVideo: Color(0xFFFFFFFF),
    danger: Color(0xFFFF6B5E),
    artMaroon: Color(0xFF6E1D26),
    artIndigo: Color(0xFF23305E),
    artTeal: Color(0xFF0F5E58),
    toggleOff: Color(0xFF3F3F46),
    cardShadow: [BoxShadow(color: Color(0x80000000), blurRadius: 16, offset: Offset(0, 4))],
  );

  /// Colours for always-black surfaces (player, shorts, ads, end screens),
  /// whatever the app theme. Saffron uses the dark-theme value.
  static const video = dark;

  static KahaniColors of(BuildContext context) => Theme.of(context).extension<KahaniColors>() ?? light;

  @override
  KahaniColors copyWith({Color? bg, Color? surface, Color? ink, Color? inkMuted, Color? primary}) => KahaniColors(
    bg: bg ?? this.bg,
    surface: surface ?? this.surface,
    border: border,
    ink: ink ?? this.ink,
    inkMuted: inkMuted ?? this.inkMuted,
    primary: primary ?? this.primary,
    onPrimary: onPrimary,
    primarySoft: primarySoft,
    gold: gold,
    onGold: onGold,
    goldSoft: goldSoft,
    goldBorder: goldBorder,
    scrim: scrim,
    onVideo: onVideo,
    danger: danger,
    artMaroon: artMaroon,
    artIndigo: artIndigo,
    artTeal: artTeal,
    toggleOff: toggleOff,
    cardShadow: cardShadow,
  );

  @override
  KahaniColors lerp(ThemeExtension<KahaniColors>? other, double t) {
    if (other is! KahaniColors) return this;
    Color l(Color a, Color b) => Color.lerp(a, b, t)!;
    return KahaniColors(
      bg: l(bg, other.bg),
      surface: l(surface, other.surface),
      border: l(border, other.border),
      ink: l(ink, other.ink),
      inkMuted: l(inkMuted, other.inkMuted),
      primary: l(primary, other.primary),
      onPrimary: l(onPrimary, other.onPrimary),
      primarySoft: l(primarySoft, other.primarySoft),
      gold: l(gold, other.gold),
      onGold: l(onGold, other.onGold),
      goldSoft: l(goldSoft, other.goldSoft),
      goldBorder: l(goldBorder, other.goldBorder),
      scrim: l(scrim, other.scrim),
      onVideo: l(onVideo, other.onVideo),
      danger: l(danger, other.danger),
      artMaroon: artMaroon,
      artIndigo: artIndigo,
      artTeal: artTeal,
      toggleOff: l(toggleOff, other.toggleOff),
      cardShadow: t < 0.5 ? cardShadow : other.cardShadow,
    );
  }
}

/// Fixed accent colours from the designs that are the same in both themes
/// (black video surfaces, share targets). Not for general chrome.
class KAccent {
  KAccent._();

  /// WhatsApp-style share / status green (#25A35A).
  static const shareGreen = Color(0xFF25A35A);

  /// Light gold on black: "EPISODE n COMPLETE", AD tag, ad progress.
  static const goldOnBlack = Color(0xFFF5C451);

  /// Liked heart on video and its double-tap burst (#E2483D), Player + Shorts.
  static const heartRed = Color(0xFFE2483D);

  /// Brand saffron used on video surfaces and exported share cards.
  static const saffron = Color(0xFFD2600F);
}

/// Font families (bundled, SIL OFL). Poppins has Latin + Devanagari;
/// Noto Sans Devanagari is the fallback for any missing Hindi glyph.
class KFonts {
  KFonts._();
  static const sans = 'Poppins';
  static const fallback = <String>['Noto Sans Devanagari'];
}

/// Type scale. Colour-less: apply `.copyWith(color: c.ink)` or rely on
/// DefaultTextStyle (the theme sets ink).
class KText {
  KText._();

  static const _base = TextStyle(
    fontFamily: KFonts.sans,
    fontFamilyFallback: KFonts.fallback,
    leadingDistribution: TextLeadingDistribution.even,
  );

  /// 28/36 bold. Hero and series titles. One per screen.
  static final display = _base.copyWith(fontSize: 28, height: 36 / 28, fontWeight: FontWeight.w700);

  /// 20/28 semibold. Screen titles and row headings.
  static final title = _base.copyWith(fontSize: 20, height: 28 / 20, fontWeight: FontWeight.w600);

  /// 17/24 semibold. Section headers on Home ("From Instagram · Part 2s").
  static final heading = _base.copyWith(fontSize: 17, height: 24 / 17, fontWeight: FontWeight.w600);

  /// 15/22 regular. Descriptions.
  static final body = _base.copyWith(fontSize: 15, height: 22 / 15, fontWeight: FontWeight.w400);

  /// 15/22 semibold. Episode titles, button text.
  static final bodyStrong = _base.copyWith(fontSize: 15, height: 22 / 15, fontWeight: FontWeight.w600);

  /// 13/18 medium. Duration, views, metadata (inkMuted).
  static final caption = _base.copyWith(fontSize: 13, height: 18 / 13, fontWeight: FontWeight.w500);

  /// 11/14 semibold +0.04em. Badges and duration chips only.
  static final label = _base.copyWith(fontSize: 11, height: 14 / 11, fontWeight: FontWeight.w600, letterSpacing: 0.44);
}

/// Spacing scale.
class KSpace {
  KSpace._();
  static const double s1 = 4;
  static const double s2 = 8;
  static const double s3 = 12;
  static const double s4 = 16;
  static const double s5 = 20;
  static const double s6 = 24;
  static const double s8 = 32;

  /// Screen side margin.
  static const double gutter = 16;
}

class KRadius {
  KRadius._();

  /// Badges, duration chips.
  static const double sm = 8;

  /// Thumbnails, cards, inputs, buttons.
  static const double md = 14;

  /// Hero banner, bottom sheets.
  static const double lg = 24;

  /// Chips, avatars, round icon buttons.
  static const double full = 999;
}

class KSize {
  KSize._();
  static const double tapTarget = 44;
  static const double buttonHeight = 52;
  static const double icon = 24;
  static const double tabBar = 72;
  static const double chipHeight = 36;
  static const double searchHeight = 48;
}

extension KahaniContext on BuildContext {
  /// Colour tokens for the current theme.
  KahaniColors get colors => KahaniColors.of(this);

  /// Reduce-motion is on: use fades only.
  bool get reduceMotion => MediaQuery.maybeDisableAnimationsOf(this) ?? false;
}
