import 'package:flutter/material.dart';

/// Port of `src/assets/MaterialTheme.js` from AniFlix, tuned for Windows 11 Desktop.
class AppMaterialTheme {
  static const Color darkText = Color(0xFFDADADA);
  static const Color lightText = Color(0xFF0F0F0F);

  static const ColorScheme lightColorScheme = ColorScheme(
    brightness: Brightness.light,
    primary: Color.fromRGBO(120, 69, 172, 1),
    onPrimary: Color.fromRGBO(255, 255, 255, 1),
    primaryContainer: Color.fromRGBO(240, 219, 255, 1),
    onPrimaryContainer: Color.fromRGBO(44, 0, 81, 1),
    secondary: Color.fromRGBO(102, 90, 111, 1),
    onSecondary: Color.fromRGBO(255, 255, 255, 1),
    secondaryContainer: Color.fromRGBO(237, 221, 246, 1),
    onSecondaryContainer: Color.fromRGBO(33, 24, 42, 1),
    tertiary: Color.fromRGBO(0, 107, 94, 1),
    onTertiary: Color.fromRGBO(255, 255, 255, 1),
    tertiaryContainer: Color.fromRGBO(118, 248, 226, 1),
    onTertiaryContainer: Color.fromRGBO(0, 32, 27, 1),
    error: Color.fromRGBO(186, 26, 26, 1),
    onError: Color.fromRGBO(255, 255, 255, 1),
    errorContainer: Color.fromRGBO(255, 218, 214, 1),
    onErrorContainer: Color.fromRGBO(65, 0, 2, 1),
    surface: Color.fromRGBO(255, 251, 255, 1),
    onSurface: Color.fromRGBO(29, 27, 30, 1),
    surfaceContainerHighest: Color.fromRGBO(233, 223, 235, 1),
    onSurfaceVariant: Color.fromRGBO(74, 69, 78, 1),
    outline: Color.fromRGBO(124, 117, 126, 1),
    outlineVariant: Color.fromRGBO(204, 196, 206, 1),
    shadow: Color.fromRGBO(0, 0, 0, 1),
    scrim: Color.fromRGBO(0, 0, 0, 1),
    inverseSurface: Color.fromRGBO(50, 47, 51, 1),
    onInverseSurface: Color.fromRGBO(245, 239, 244, 1),
    inversePrimary: Color.fromRGBO(220, 184, 255, 1),
  );

  static const ColorScheme darkColorScheme = ColorScheme(
    brightness: Brightness.dark,
    primary: Color.fromRGBO(220, 184, 255, 1),
    onPrimary: Color.fromRGBO(71, 12, 122, 1),
    primaryContainer: Color.fromRGBO(95, 43, 146, 1),
    onPrimaryContainer: Color.fromRGBO(240, 219, 255, 1),
    secondary: Color.fromRGBO(208, 193, 218, 1),
    onSecondary: Color.fromRGBO(54, 44, 63, 1),
    secondaryContainer: Color.fromRGBO(77, 67, 87, 1),
    onSecondaryContainer: Color.fromRGBO(237, 221, 246, 1),
    tertiary: Color.fromRGBO(85, 219, 198, 1),
    onTertiary: Color.fromRGBO(0, 55, 48, 1),
    tertiaryContainer: Color.fromRGBO(0, 80, 71, 1),
    onTertiaryContainer: Color.fromRGBO(118, 248, 226, 1),
    error: Color.fromRGBO(255, 180, 171, 1),
    onError: Color.fromRGBO(105, 0, 5, 1),
    errorContainer: Color.fromRGBO(147, 0, 10, 1),
    onErrorContainer: Color.fromRGBO(255, 180, 171, 1),
    surface: Color.fromRGBO(26, 25, 29, 1),
    onSurface: Color.fromRGBO(235, 230, 238, 1),
    surfaceContainerHighest: Color.fromRGBO(58, 54, 64, 1),
    onSurfaceVariant: Color.fromRGBO(204, 196, 206, 1),
    outline: Color.fromRGBO(150, 142, 152, 1),
    outlineVariant: Color.fromRGBO(68, 63, 74, 1),
    shadow: Color.fromRGBO(0, 0, 0, 1),
    scrim: Color.fromRGBO(0, 0, 0, 1),
    inverseSurface: Color.fromRGBO(231, 225, 229, 1),
    onInverseSurface: Color.fromRGBO(50, 47, 51, 1),
    inversePrimary: Color.fromRGBO(120, 69, 172, 1),
  );

  static ThemeData _buildDesktopTheme(ColorScheme scheme, Color scaffoldBg, Color cardBg) {
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: scaffoldBg,
      visualDensity: VisualDensity.standard,
      appBarTheme: AppBarTheme(
        backgroundColor: scaffoldBg,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 1,
        centerTitle: false,
        titleTextStyle: TextStyle(
          fontSize: 18,
          fontWeight: FontWeight.w700,
          color: scheme.onSurface,
        ),
      ),
      cardTheme: CardThemeData(
        color: cardBg,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
            color: scheme.outlineVariant.withValues(alpha: 0.45),
            width: 1,
          ),
        ),
      ),
      scrollbarTheme: ScrollbarThemeData(
        thumbVisibility: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.hovered) || states.contains(WidgetState.dragged),
        ),
        thickness: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.hovered) ? 8.0 : 5.0,
        ),
        radius: const Radius.circular(6),
      ),
      tooltipTheme: TooltipThemeData(
        waitDuration: const Duration(milliseconds: 450),
        decoration: BoxDecoration(
          color: scheme.inverseSurface.withValues(alpha: 0.94),
          borderRadius: BorderRadius.circular(6),
        ),
        textStyle: TextStyle(
          color: scheme.onInverseSurface,
          fontSize: 12,
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: cardBg,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    );
  }

  static ThemeData lightTheme() {
    return _buildDesktopTheme(
      lightColorScheme,
      const Color(0xFFF3F4F8),
      Colors.white,
    );
  }

  static ThemeData darkTheme() {
    return _buildDesktopTheme(
      darkColorScheme,
      const Color(0xFF111114),
      const Color(0xFF1B1B20),
    );
  }
}
