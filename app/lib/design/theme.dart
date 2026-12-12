import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'motion.dart';
import 'tokens.dart';

/// Light (default: warm paper) and dark (warm black) themes built from the
/// tokens. Use the cached instances: building a ThemeData is not free.
class KahaniTheme {
  KahaniTheme._();

  static ThemeData light() => _build(KahaniColors.light, Brightness.light);
  static ThemeData dark() => _build(KahaniColors.dark, Brightness.dark);

  /// Built once. [KStage] and main.dart use these.
  static final ThemeData lightCached = light();
  static final ThemeData darkCached = dark();

  static ThemeData _build(KahaniColors c, Brightness b) {
    final scheme = ColorScheme(
      brightness: b,
      primary: c.primary,
      onPrimary: c.onPrimary,
      secondary: c.ink,
      onSecondary: c.bg,
      error: c.danger,
      onError: Colors.white,
      surface: c.bg,
      onSurface: c.ink,
      surfaceContainerHighest: c.surface,
      surfaceContainerHigh: c.surface,
      surfaceContainer: c.surface,
      surfaceContainerLow: c.surface,
      surfaceContainerLowest: c.bg,
      onSurfaceVariant: c.inkMuted,
      outline: c.border,
      outlineVariant: c.border,
      tertiary: c.gold,
      onTertiary: c.onGold,
    );

    final text = TextTheme(
      displaySmall: KText.display,
      headlineSmall: KText.title,
      titleLarge: KText.title,
      titleMedium: KText.heading,
      titleSmall: KText.bodyStrong,
      bodyLarge: KText.body,
      bodyMedium: KText.body,
      bodySmall: KText.caption,
      labelLarge: KText.bodyStrong,
      labelMedium: KText.caption,
      labelSmall: KText.label,
    ).apply(bodyColor: c.ink, displayColor: c.ink, fontFamily: KFonts.sans);

    final overlay = b == Brightness.light ? SystemUiOverlayStyle.dark : SystemUiOverlayStyle.light;

    return ThemeData(
      useMaterial3: true,
      brightness: b,
      colorScheme: scheme,
      fontFamily: KFonts.sans,
      fontFamilyFallback: KFonts.fallback,
      textTheme: text,
      scaffoldBackgroundColor: c.bg,
      canvasColor: c.bg,
      dividerColor: c.border,
      splashFactory: NoSplash.splashFactory,
      highlightColor: Colors.transparent,
      extensions: [c],
      appBarTheme: AppBarTheme(
        backgroundColor: c.bg,
        foregroundColor: c.ink,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: KText.title.copyWith(color: c.ink),
        systemOverlayStyle: overlay.copyWith(statusBarColor: Colors.transparent),
      ),
      iconTheme: IconThemeData(color: c.ink, size: KSize.icon),
      dividerTheme: DividerThemeData(color: c.border, thickness: 1, space: 1),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: c.surface,
        modalBackgroundColor: c.surface,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(KRadius.sheet))),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(color: c.primary, linearTrackColor: c.border),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: c.ink,
        contentTextStyle: KText.bodyStrong.copyWith(color: c.bg),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(KRadius.lg)),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: c.surface,
        hintStyle: KText.body.copyWith(color: c.inkMuted),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(KRadius.md), borderSide: BorderSide.none),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(KRadius.md), borderSide: BorderSide.none),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(KRadius.md),
          borderSide: BorderSide(color: c.primary, width: 1.5),
        ),
      ),
      textSelectionTheme: TextSelectionThemeData(cursorColor: c.primary, selectionHandleColor: c.primary),
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: KPageTransitionsBuilder(),
          // iOS keeps the native edge swipe-back gesture.
          TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
        },
      ),
    );
  }
}
