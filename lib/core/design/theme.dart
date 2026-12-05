import 'package:flutter/material.dart';

import 'tokens.dart';

/// Mochy's typography: Inter, weight 600 everywhere, letter spacing -0.05em (Type.kt).
TextStyle octoText(double size, double lineHeight, {FontWeight weight = FontWeight.w600, Color? color}) =>
    TextStyle(
      fontFamily: 'Inter',
      fontSize: size,
      height: lineHeight / size,
      fontWeight: weight,
      letterSpacing: -0.05 * size,
      color: color,
    );

ThemeData octoTheme({bool pureBlack = false}) {
  const scheme = ColorScheme.dark(
    primary: OctoColors.primary,
    onPrimary: Colors.black,
    primaryContainer: OctoColors.primaryContainer,
    onPrimaryContainer: Colors.white,
    secondary: OctoColors.secondary,
    onSecondary: Colors.black,
    secondaryContainer: OctoColors.secondaryContainer,
    onSecondaryContainer: Colors.white,
    surface: OctoColors.background,
    onSurface: Colors.white,
    surfaceContainerHighest: OctoColors.surfaceVariant,
    onSurfaceVariant: OctoColors.onSurfaceVariant,
    surfaceTint: Colors.black,
    error: OctoColors.error,
  );

  final text = TextTheme(
    displayLarge: octoText(57, 64),
    displayMedium: octoText(45, 52),
    displaySmall: octoText(36, 44),
    headlineLarge: octoText(32, 40),
    headlineMedium: octoText(28, 36),
    headlineSmall: octoText(24, 32),
    titleLarge: octoText(22, 28),
    titleMedium: octoText(16, 24),
    titleSmall: octoText(14, 20),
    bodyLarge: octoText(16, 24),
    bodyMedium: octoText(14, 20),
    bodySmall: octoText(12, 16),
    labelLarge: octoText(14, 20),
    labelMedium: octoText(12, 16),
    labelSmall: octoText(11, 16),
  ).apply(bodyColor: Colors.white, displayColor: Colors.white);

  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: scheme,
    scaffoldBackgroundColor: OctoColors.background,
    canvasColor: OctoColors.background,
    fontFamily: 'Inter',
    textTheme: text,
    splashFactory: NoSplash.splashFactory,
    highlightColor: Colors.transparent,
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {TargetPlatform.android: FadeForwardsPageTransitionsBuilder()},
    ),
  );
}
