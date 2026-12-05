import 'package:material_ui/material_ui.dart';

/// Kahani design tokens: a dark "temple at dusk" palette with gold and saffron.
class K {
  K._();

  static const bg = Color(0xFF0A0706);
  static const surface = Color(0xFF17100C);
  static const surface2 = Color(0xFF22170F);
  static const line = Color(0x33E8B04B);

  static const gold = Color(0xFFE8B04B);
  static const goldLight = Color(0xFFF7D98B);
  static const saffron = Color(0xFFFF8A1F);
  static const maroon = Color(0xFF7A1E2C);
  static const cream = Color(0xFFF5E9D7);
  static const muted = Color(0xFFB7A48E);
  static const faint = Color(0xFF7D6C5B);

  static const goldGradient = LinearGradient(
    colors: [goldLight, gold, saffron],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  /// Display font for titles (elegant Devanagari serif).
  static const display = 'Tiro';

  /// UI font for everything else (clean Devanagari + Latin).
  static const ui = 'Mukta';

  static const radius = 20.0;

  static TextStyle title(double size, {Color color = cream, double height = 1.25}) =>
      TextStyle(fontFamily: display, fontSize: size, height: height, color: color);

  static TextStyle label(double size, {Color color = cream, FontWeight weight = FontWeight.w500}) =>
      TextStyle(fontFamily: ui, fontSize: size, height: 1.3, color: color, fontWeight: weight);

  static List<BoxShadow> glow(Color c, {double blur = 30, double opacity = 0.45}) => [
    BoxShadow(
      color: c.withValues(alpha: opacity),
      blurRadius: blur,
      spreadRadius: -6,
      offset: const Offset(0, 12),
    ),
  ];
}

ThemeData buildTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: K.gold,
    brightness: Brightness.dark,
    primary: K.gold,
    onPrimary: const Color(0xFF2A1A06),
    secondary: K.saffron,
    surface: K.surface,
    onSurface: K.cream,
  );
  final base = ThemeData(useMaterial3: true, brightness: Brightness.dark, colorScheme: scheme, fontFamily: K.ui);
  return base.copyWith(
    scaffoldBackgroundColor: K.bg,
    textTheme: base.textTheme.apply(bodyColor: K.cream, displayColor: K.cream, fontFamily: K.ui),
    appBarTheme: const AppBarTheme(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      foregroundColor: K.cream,
      titleTextStyle: TextStyle(fontFamily: K.display, fontSize: 22, color: K.cream),
    ),
    sliderTheme: const SliderThemeData(
      activeTrackColor: K.gold,
      inactiveTrackColor: Color(0x33F5E9D7),
      thumbColor: K.goldLight,
      overlayColor: Color(0x22E8B04B),
      trackHeight: 3,
      thumbShape: RoundSliderThumbShape(enabledThumbRadius: 7),
    ),
    snackBarTheme: const SnackBarThemeData(
      backgroundColor: K.surface2,
      contentTextStyle: TextStyle(fontFamily: K.ui, color: K.cream, fontSize: 15),
      behavior: SnackBarBehavior.floating,
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: K.surface,
      showDragHandle: true,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: K.surface2,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      textStyle: const TextStyle(fontFamily: K.ui, color: K.cream, fontSize: 16),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(color: K.gold),
  );
}

String formatDuration(Duration d) {
  final h = d.inHours;
  final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
  final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
  return h > 0 ? '$h:$m:$s' : '$m:$s';
}

/// "14 मिनट" style label.
String minutesLabel(Duration d) => '${(d.inSeconds / 60).ceil().clamp(1, 999)} मिनट';
