/// Design tokens: "Jump Cut", light edition by default (dark derived).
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

/// Colour tokens ("Jump Cut", light edition). Chrome is warm paper and ink;
/// saffron [primary] only for play, progress, active tab and links; [ember]
/// is the same hue family for graphics only (progress heads, glows, the
/// "new part" dot) and never text; [gold] only for Premium. Videos, players
/// and ads are pure black ([Colors.black]) and video contexts sit on a dark
/// stage ([KStage]).
@immutable
class KahaniColors extends ThemeExtension<KahaniColors> {
  const KahaniColors({
    required this.bg,
    required this.surface,
    required this.surfaceRaised,
    required this.border,
    required this.ink,
    required this.inkMuted,
    required this.primary,
    required this.onPrimary,
    required this.primarySoft,
    required this.ember,
    required this.veil,
    required this.gold,
    required this.onGold,
    required this.goldSoft,
    required this.goldBorder,
    required this.goldText,
    required this.scrim,
    required this.onVideo,
    required this.danger,
    required this.artMaroon,
    required this.artIndigo,
    required this.artTeal,
    required this.toggleOff,
    required this.cardShadow,
  });

  /// Screen background: warm paper (light) / warm black (dark).
  final Color bg;

  /// Chips, search field, sheets, grouped settings cards.
  final Color surface;

  /// One step up from [surface]: pressed rows, the segmented thumb, inputs
  /// on a surface, option cards, still cards on paper (white in light).
  final Color surfaceRaised;

  /// Hairline dividers and outlines.
  final Color border;

  /// Primary text and icons.
  final Color ink;

  /// Secondary text: duration, views, captions (AA on bg and surface).
  final Color inkMuted;

  /// Saffron: play, progress, active tab, links. Small doses. AA for text:
  /// light #A84A0A is 5.6:1 on paper, 5.0:1 on surface, 5.8:1 under white;
  /// dark #F08A3C is 7.9:1 on the warm black.
  final Color primary;
  final Color onPrimary;

  /// Active tab pill, selected chip fill, ad option card.
  final Color primarySoft;

  /// GRAPHICS ONLY: progress heads, glows, streak flame, new-part dot.
  /// Never text.
  final Color ember;

  /// Locked-part overlay (72% black, both themes).
  final Color veil;

  /// Premium only (crown badge, Premium button fill). Never text on light
  /// backgrounds: use [goldText] there.
  final Color gold;

  /// Text/icons on gold (#1b1712).
  final Color onGold;

  /// Selected Premium plan background / border.
  final Color goldSoft;
  final Color goldBorder;

  /// Gold for TEXT (prices, the Premium kicker): #8A6100 on light (5.4:1 on
  /// paper), plain gold on dark.
  final Color goldText;

  /// Flat black overlay (dim layers). For captions over art use the
  /// [KScrim] gradients instead: they fade into the art with no hard edge.
  final Color scrim;

  /// Text and icons over video or scrim (white).
  final Color onVideo;

  /// Errors and failed payments only.
  final Color danger;

  /// Legacy art colours. Image placeholders are now one warm charcoal
  /// ([KImage]); avoid these for new UI (genre is a word, never a colour).
  final Color artMaroon;
  final Color artIndigo;
  final Color artTeal;

  /// Toggle track when off.
  final Color toggleOff;

  /// Soft paper shadow for STILL cards on light screens (Profile cards,
  /// plan cards, the resume card). Empty on dark: no shadows there. Never on
  /// list rows that animate or on moving widgets.
  final List<BoxShadow> cardShadow;

  /// True for the light palette (paper); handy for light-only touches
  /// (grain, tinted shadows).
  bool get isLight => bg.computeLuminance() > 0.5;

  /// Legacy: hashed art colour per id. [KImage] no longer uses it.
  Color artFor(String id) {
    final list = [artMaroon, artIndigo, artTeal];
    return list[id.hashCode.abs() % list.length];
  }

  /// Light edition (default for new installs): warm paper and ink.
  static const light = KahaniColors(
    bg: Color(0xFFFFFBF6),
    surface: Color(0xFFF5EFE7),
    surfaceRaised: Color(0xFFFFFFFF),
    border: Color(0xFFE8DFD3),
    ink: Color(0xFF17130F),
    inkMuted: Color(0xFF6B635B),
    primary: Color(0xFFA84A0A),
    onPrimary: Color(0xFFFFFFFF),
    primarySoft: Color(0xFFFFEBDA),
    ember: Color(0xFFF07A22),
    veil: Color(0xB8000000),
    gold: Color(0xFFF5C451),
    onGold: Color(0xFF1B1712),
    goldSoft: Color(0xFFFFF6DD),
    goldBorder: Color(0xFFE0A82E),
    goldText: Color(0xFF8A6100),
    scrim: Color(0x8C000000), // rgba(0,0,0,0.55)
    onVideo: Color(0xFFFFFFFF),
    danger: Color(0xFFC62F24),
    artMaroon: Color(0xFF6E1D26),
    artIndigo: Color(0xFF23305E),
    artTeal: Color(0xFF0F5E58),
    toggleOff: Color(0xFFDDD3C6),
    cardShadow: KShadows.soft,
  );

  /// Dark: warm black chrome, the same palette as the video stages.
  static const dark = KahaniColors(
    bg: Color(0xFF0B0A09),
    surface: Color(0xFF171513),
    surfaceRaised: Color(0xFF211E1B),
    border: Color(0xFF2E2A26),
    ink: Color(0xFFF6F1EA),
    inkMuted: Color(0xFFA8A098),
    primary: Color(0xFFF08A3C),
    onPrimary: Color(0xFF1B1712),
    primarySoft: Color(0xFF3A2414),
    ember: Color(0xFFFF9A3D),
    veil: Color(0xB8000000),
    gold: Color(0xFFE8B93F),
    onGold: Color(0xFF1B1712),
    goldSoft: Color(0xFF2A2310),
    goldBorder: Color(0xFFE8B93F),
    goldText: Color(0xFFE8B93F),
    scrim: Color(0x99000000), // rgba(0,0,0,0.6)
    onVideo: Color(0xFFFFFFFF),
    danger: Color(0xFFFF6B5E),
    artMaroon: Color(0xFF6E1D26),
    artIndigo: Color(0xFF23305E),
    artTeal: Color(0xFF0F5E58),
    toggleOff: Color(0xFF3A3530),
    cardShadow: <BoxShadow>[],
  );

  /// Colours for always-black surfaces (player, shorts, ads, end screens),
  /// whatever the app theme. Saffron uses the dark-theme value.
  static const video = dark;

  static KahaniColors of(BuildContext context) => Theme.of(context).extension<KahaniColors>() ?? light;

  @override
  KahaniColors copyWith({
    Color? bg,
    Color? surface,
    Color? surfaceRaised,
    Color? border,
    Color? ink,
    Color? inkMuted,
    Color? primary,
    Color? primarySoft,
    Color? ember,
    Color? veil,
  }) => KahaniColors(
    bg: bg ?? this.bg,
    surface: surface ?? this.surface,
    surfaceRaised: surfaceRaised ?? this.surfaceRaised,
    border: border ?? this.border,
    ink: ink ?? this.ink,
    inkMuted: inkMuted ?? this.inkMuted,
    primary: primary ?? this.primary,
    onPrimary: onPrimary,
    primarySoft: primarySoft ?? this.primarySoft,
    ember: ember ?? this.ember,
    veil: veil ?? this.veil,
    gold: gold,
    onGold: onGold,
    goldSoft: goldSoft,
    goldBorder: goldBorder,
    goldText: goldText,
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
      surfaceRaised: l(surfaceRaised, other.surfaceRaised),
      border: l(border, other.border),
      ink: l(ink, other.ink),
      inkMuted: l(inkMuted, other.inkMuted),
      primary: l(primary, other.primary),
      onPrimary: l(onPrimary, other.onPrimary),
      primarySoft: l(primarySoft, other.primarySoft),
      ember: l(ember, other.ember),
      veil: l(veil, other.veil),
      gold: l(gold, other.gold),
      onGold: l(onGold, other.onGold),
      goldSoft: l(goldSoft, other.goldSoft),
      goldBorder: l(goldBorder, other.goldBorder),
      goldText: l(goldText, other.goldText),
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

  /// WhatsApp-style share / status green. #1A7F45 = 5.0:1 under white text
  /// (the old #25A35A was 3.25:1 and failed AA).
  static const shareGreen = Color(0xFF1A7F45);

  /// Light gold on black: "EPISODE n COMPLETE", AD tag, ad progress.
  static const goldOnBlack = Color(0xFFF5C451);

  /// Liked heart on video and its double-tap burst (#E2483D), Player + Shorts.
  static const heartRed = Color(0xFFE2483D);

  /// Brand saffron used on video surfaces and exported share cards.
  /// Graphics only (logo, progress); for white text on saffron use
  /// [ctaOnVideo], for saffron text use [saffronText].
  static const saffron = Color(0xFFD2600F);

  /// Saffron fill for CTAs with white labels on black video surfaces
  /// ("Watch full story", NextUp "Play now"). 5.06:1 under white text.
  static const ctaOnVideo = Color(0xFFB4520C);

  /// Saffron for text/badges on light surfaces when not using
  /// `context.colors.primary` (5.6:1 on paper, 5.0:1 on surface).
  static const saffronText = Color(0xFFA84A0A);

  /// Gold for text on light backgrounds (5.4:1 on paper, 5.1:1 on goldSoft).
  /// Never put #F5C451 text on paper.
  static const goldText = Color(0xFF8A6100);

  /// Ember over video (progress heads, the current spine node).
  static const emberOnVideo = Color(0xFFFF9A3D);

  /// Player/Shorts rail button disc (35% black, no blur, no border).
  static const railDisc = Color(0x59000000);

  /// The warm black of every dark stage (Player, NextUp, Unlock sheet …).
  static const stageBlack = Color(0xFF0B0A09);

  /// Text/icons on the saffron→marigold play gradient ([KGradients.play]):
  /// dark ink, 6.4:1 on its darkest stop.
  static const onPlay = Color(0xFF1B1712);
}

/// Gradients of the light edition. Each one is a single cheap draw.
class KGradients {
  KGradients._();

  /// THE play gradient (saffron → marigold, 115°). One gradient play button
  /// per screen, in the lower half; label/icon [KAccent.onPlay].
  static const play = LinearGradient(
    begin: Alignment(-0.9, -0.42),
    end: Alignment(0.9, 0.42),
    colors: [Color(0xFFEC7F30), Color(0xFFF29A3A), Color(0xFFF6B347)],
    stops: [0, 0.55, 1],
  );

  /// Premium CTA (gold → light gold). Label [KahaniColors.onGold].
  static const gold = LinearGradient(
    begin: Alignment(-0.9, -0.42),
    end: Alignment(0.9, 0.42),
    colors: [Color(0xFFF2BE45), Color(0xFFF7D272)],
  );
}

/// Static shadows (light theme only; dark uses surfaces + hairlines). Never
/// on list rows that animate or on moving widgets.
class KShadows {
  KShadows._();

  /// `0 1px 2px ink@4%, 0 10px 28px -12px ink@16%`: search field, streak
  /// pill, unselected plan cards, settings cards.
  static const soft = <BoxShadow>[
    BoxShadow(color: Color(0x0A17130F), blurRadius: 2, offset: Offset(0, 1)),
    BoxShadow(color: Color(0x2917130F), blurRadius: 28, spreadRadius: -12, offset: Offset(0, 10)),
  ];

  /// Under the gradient play button: a warm saffron glow.
  static const play = <BoxShadow>[
    BoxShadow(color: Color(0xE6E26E1E), blurRadius: 18, spreadRadius: -10, offset: Offset(0, 10)),
  ];

  /// Under a gold Premium CTA / pill.
  static const gold = <BoxShadow>[
    BoxShadow(color: Color(0xB3C89614), blurRadius: 18, spreadRadius: -10, offset: Offset(0, 8)),
  ];

  /// Art-tinted card shadow (`0 22px 34px -20px <tint>`). [tint] usually
  /// comes from [KArtTint] (the poster's own colour); the default is a warm
  /// neutral so a card never waits for its tint. [depth] scales it (0.6 for
  /// small thumbs, 1.2 for the hero).
  static List<BoxShadow> art([Color tint = const Color(0x5917130F), double depth = 1]) => [
    BoxShadow(color: tint, blurRadius: 34 * depth, spreadRadius: -20 * depth, offset: Offset(0, 22 * depth)),
  ];
}

/// Caption scrims: soft gradients that fade the art into the caption, so
/// there is never a hard horizontal edge across a poster. One cheap draw,
/// no blur: safe inside scrolling lists.
///
/// ```dart
/// Positioned(left: 0, right: 0, bottom: 0,
///   child: DecoratedBox(
///     decoration: const BoxDecoration(gradient: KScrim.bottom),
///     child: Padding(padding: EdgeInsets.fromLTRB(10, 40, 10, 10), child: caption),
///   ))
/// ```
/// Keep about 40 px of fade above the text so it sits on the 55-75% part.
class KScrim {
  KScrim._();

  /// Transparent → 55% → 75% black, top to bottom (bottom captions).
  static const bottom = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [Color(0x00000000), Color(0x8C000000), Color(0xBF000000)],
    stops: [0, 0.45, 1],
  );

  /// 45% black → transparent, top to bottom (top headers over art/video).
  static const top = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [Color(0x73000000), Color(0x00000000)],
  );

  /// Stronger bottom scrim for long text blocks (hero, series header).
  static const bottomStrong = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [Color(0x00000000), Color(0x99000000), Color(0xD1000000)],
    stops: [0, 0.4, 1],
  );

  /// Poster melting into the page ([bg] = `c.bg`, paper or warm black):
  /// Series header, FromInsta, Login fan, Premium collage. Put it over the
  /// bottom ~45-70% of the art.
  static LinearGradient fadeTo(Color bg) => LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [bg.withAlpha(0), bg.withAlpha(0x8C), bg.withAlpha(0xE6), bg],
    stops: const [0, 0.34, 0.6, 0.8],
  );

  /// End of a part: the frozen last frame dimmed 30 % under NextUp's
  /// compact card.
  static const endFrame = Color(0x4D000000);

  /// 55% black over [PosterBlur] (NextUp background).
  static const nextUpTint = Color(0x8C000000);
}

/// Font families (bundled, SIL OFL). Poppins has Latin + Devanagari;
/// Noto Sans Devanagari is the fallback for any missing Hindi glyph. Rozha
/// One (display; Latin + Devanagari subset) is for big titles, section
/// headings and part numerals only.
class KFonts {
  KFonts._();
  static const sans = 'Poppins';
  static const fallback = <String>['Noto Sans Devanagari'];

  /// Display face. A/B switch to Poppins: `display = sans` and
  /// `displayWeight = FontWeight.w700` (one line each).
  static const display = 'RozhaOne';

  /// Rozha One ships one weight: never use w600/w700 on it (faux bold).
  static const displayWeight = FontWeight.w400;
}

/// Type scale. Colour-less: apply `.copyWith(color: c.ink)` or rely on
/// DefaultTextStyle (the theme sets ink).
///
/// Display styles ([numeral], [numeralCard], [marquee], [cliff], [section])
/// use Rozha One: only at ≥ 26 sp, never in list rows, chips, buttons or over
/// playing video, maxLines ≤ 2 (cliff 4), text scale clamped to 1.15. Use
/// [KDisplayText], which also gives Devanagari taller lines.
class KText {
  KText._();

  // letterSpacing 0: otherwise Material's typography adds 0.25-0.5 to
  // every style that does not set its own (the designs use none).
  static const _base = TextStyle(
    fontFamily: KFonts.sans,
    fontFamilyFallback: KFonts.fallback,
    letterSpacing: 0,
    leadingDistribution: TextLeadingDistribution.even,
  );

  static const _display = TextStyle(
    fontFamily: KFonts.display,
    fontFamilyFallback: KFonts.fallback,
    fontWeight: KFonts.displayWeight,
    leadingDistribution: TextLeadingDistribution.even,
  );

  /// 28/36 bold. Screen titles (My List, Profile). One per screen.
  static final display = _base.copyWith(fontSize: 28, height: 36 / 28, fontWeight: FontWeight.w700);

  /// 20/28 semibold. Titles over video (Poppins, never Rozha), sheet titles.
  static final title = _base.copyWith(fontSize: 20, height: 28 / 20, fontWeight: FontWeight.w600);

  /// 17/24 semibold. Small headers, card titles.
  static final heading = _base.copyWith(fontSize: 17, height: 24 / 17, fontWeight: FontWeight.w600);

  /// 15/22 regular. Descriptions.
  static final body = _base.copyWith(fontSize: 15, height: 22 / 15, fontWeight: FontWeight.w400);

  /// 15/22 semibold. Episode titles, button text.
  static final bodyStrong = _base.copyWith(fontSize: 15, height: 22 / 15, fontWeight: FontWeight.w600);

  /// 13/18 medium. Duration, views, metadata (inkMuted).
  static final caption = _base.copyWith(fontSize: 13, height: 18 / 13, fontWeight: FontWeight.w500);

  /// 11/14 semibold +0.04em. Tiny labels on video only (paper screens use
  /// [badge] / [caption]: text ≥ 13 px there).
  static final label = _base.copyWith(fontSize: 11, height: 14 / 11, fontWeight: FontWeight.w600, letterSpacing: 0.44);

  // ---------------------------------------------------------------- Jump Cut

  /// Rozha 64/60, ls -1. Giant "2" (FromInsta), streak count, Seal Break "3".
  static final numeral = _display.copyWith(fontSize: 64, height: 60 / 64, letterSpacing: -1);

  /// Rozha 44/42, ls -0.5. "2" on Part-2 cards, PART numerals in NextUp.
  static final numeralCard = _display.copyWith(fontSize: 44, height: 42 / 44, letterSpacing: -0.5);

  /// Rozha 30/36, ls -0.2, maxLines 2. Hero / FromInsta / Series / Premium
  /// headline, Interests/Login titles.
  static final marquee = _display.copyWith(fontSize: 30, height: 36 / 30, letterSpacing: -0.2);

  /// Rozha 26/32, maxLines 4. NextUp cliffhanger, Unlock title.
  static final cliff = _display.copyWith(fontSize: 26, height: 32 / 26);

  /// Rozha 26/32, ls -0.2. Section headings on paper ("Continue watching",
  /// "Part 2s from Instagram"). Pair with [captionSoft] or a "See all" link
  /// ([SectionHeader] does both).
  static final section = _display.copyWith(fontSize: 26, height: 32 / 26, letterSpacing: -0.2);

  /// Poppins 17/20 bold, tabular. Numbers inside countdown rings.
  static final countdown = _base.copyWith(
    fontSize: 17,
    height: 20 / 17,
    fontWeight: FontWeight.w700,
    fontFeatures: const [FontFeature.tabularFigures()],
  );

  /// Poppins 13/18 semibold, tracked 1.6. Eyebrows: pass UPPERCASE text
  /// ("THE LAST LOCAL ✦ EP 3", "PART"). Never a sentence.
  static final kicker = _base.copyWith(fontSize: 13, height: 18 / 13, fontWeight: FontWeight.w600, letterSpacing: 1.6);

  /// Poppins 12/16 semibold, tracked 1.2: the compact kicker over video.
  static final kickerSmall = _base.copyWith(
    fontSize: 12,
    height: 16 / 12,
    fontWeight: FontWeight.w600,
    letterSpacing: 1.2,
  );

  /// Poppins 12/16 semibold. Player/Shorts rail counts and labels.
  static final rail = _base.copyWith(fontSize: 12, height: 16 / 12, fontWeight: FontWeight.w600);

  /// Poppins 16/22 semibold. 56 dp CTAs.
  static final button = _base.copyWith(fontSize: 16, height: 22 / 16, fontWeight: FontWeight.w600);

  /// Poppins 13/18 semibold +0.6. Badges and duration chips.
  static final badge = _base.copyWith(fontSize: 13, height: 18 / 13, fontWeight: FontWeight.w600, letterSpacing: 0.6);

  /// Poppins italic 14/20 (inkMuted): the soft aside next to a section title
  /// ("where you paused"), notes under CTAs. Poppins italic is not bundled,
  /// so the engine slants the regular face.
  static final captionSoft = _base.copyWith(
    fontSize: 14,
    height: 20 / 14,
    fontWeight: FontWeight.w400,
    fontStyle: FontStyle.italic,
  );

  /// Poppins 13/18 semibold. Tab bar labels.
  static final tab = _base.copyWith(fontSize: 13, height: 18 / 13, fontWeight: FontWeight.w600);

  /// Devanagari needs taller lines than Latin (matras above, conjuncts
  /// below). Returns [style] with at least [minHeight] line height when
  /// [text] contains Devanagari, else [style] unchanged.
  static TextStyle forText(TextStyle style, String text, {double minHeight = 1.5}) {
    if (!hasDevanagari(text)) return style;
    final h = style.height ?? 1.2;
    return h >= minHeight ? style : style.copyWith(height: minHeight);
  }

  /// True when [text] has any Devanagari (U+0900–U+097F).
  static bool hasDevanagari(String text) {
    for (final u in text.codeUnits) {
      if (u >= 0x0900 && u <= 0x097F) return true;
    }
    return false;
  }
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
  static const double s10 = 40;
  static const double s12 = 48;

  /// Screen side margin.
  static const double gutter = 16;
}

class KRadius {
  KRadius._();

  /// Badges, duration chips.
  static const double xs = 6;

  /// Small thumbs (80 dp or less), icon tiles.
  static const double sm = 10;

  /// Thumbnails, buttons, inputs.
  static const double md = 14;

  /// Poster cards.
  static const double poster = 16;

  /// Cards and panels; light-edition poster cards (Part 2s, shelves).
  static const double lg = 20;

  /// Resume card, search field on paper, settings groups.
  static const double xl = 24;

  /// Bottom sheets (top corners); Today's Pick hero.
  static const double sheet = 28;

  /// Chips, avatars, round icon buttons, pill buttons.
  static const double full = 999;
}

class KSize {
  KSize._();

  /// Minimum hit area (Android 48 dp). Visuals may be smaller inside it.
  static const double tapTarget = 48;
  static const double buttonHeight = 52;

  /// Big CTAs (Play, Continue, Premium).
  static const double ctaHeight = 56;
  static const double icon = 24;

  /// Tab bar content height (grows with large text) + bottom safe area.
  static const double tabBar = 64;
  static const double chipHeight = 36;
  static const double searchHeight = 48;
  static const double railButton = 48;
  static const double rowThumbW = 64;
  static const double rowThumbH = 96;
}

extension KahaniContext on BuildContext {
  /// Colour tokens for the current theme.
  KahaniColors get colors => KahaniColors.of(this);

  /// Reduce-motion is on: use fades only. Android "Remove animations"
  /// (MediaQuery.disableAnimations) or iOS "Reduce Motion".
  bool get reduceMotion =>
      (MediaQuery.maybeDisableAnimationsOf(this) ?? false) ||
      WidgetsBinding.instance.platformDispatcher.accessibilityFeatures.reduceMotion;
}
