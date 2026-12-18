import 'package:flutter/material.dart';

import 'colors.dart';

/// Primary typeface bundled in `assets/fonts/IBMPlexSans-*.ttf`.
const String appFontFamily = 'IBMPlexSans';

/// Convenience helpers for ledger text styles.
extension AppTextStyleX on TextStyle {
  /// Applies lining tabular numerals so monetary columns align vertically.
  TextStyle get tabular =>
      copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
}

/// Type scale for the Tactile Pocket Ledger design system.
///
/// Designed for sentence-case UI copy with tight tracking on display and
/// headline tiers and comfortable line heights for dense ledger screens.
class AppTypography {
  const AppTypography._();

  static TextTheme textTheme(AppPalette palette) {
    final primary = palette.inkPrimary;
    final secondary = palette.inkSecondary;

    return TextTheme(
      displayLarge: TextStyle(
        fontFamily: appFontFamily,
        fontSize: 40,
        fontWeight: FontWeight.w700,
        height: 1.12,
        letterSpacing: -1.0,
        color: primary,
      ),
      displayMedium: TextStyle(
        fontFamily: appFontFamily,
        fontSize: 34,
        fontWeight: FontWeight.w700,
        height: 1.15,
        letterSpacing: -0.9,
        color: primary,
      ),
      displaySmall: TextStyle(
        fontFamily: appFontFamily,
        fontSize: 28,
        fontWeight: FontWeight.w700,
        height: 1.18,
        letterSpacing: -0.7,
        color: primary,
      ),
      headlineLarge: TextStyle(
        fontFamily: appFontFamily,
        fontSize: 26,
        fontWeight: FontWeight.w600,
        height: 1.22,
        letterSpacing: -0.6,
        color: primary,
      ),
      headlineMedium: TextStyle(
        fontFamily: appFontFamily,
        fontSize: 22,
        fontWeight: FontWeight.w600,
        height: 1.25,
        letterSpacing: -0.5,
        color: primary,
      ),
      headlineSmall: TextStyle(
        fontFamily: appFontFamily,
        fontSize: 19,
        fontWeight: FontWeight.w600,
        height: 1.28,
        letterSpacing: -0.4,
        color: primary,
      ),
      titleLarge: TextStyle(
        fontFamily: appFontFamily,
        fontSize: 18,
        fontWeight: FontWeight.w600,
        height: 1.32,
        letterSpacing: -0.25,
        color: primary,
      ),
      titleMedium: TextStyle(
        fontFamily: appFontFamily,
        fontSize: 16,
        fontWeight: FontWeight.w600,
        height: 1.35,
        letterSpacing: -0.1,
        color: primary,
      ),
      titleSmall: TextStyle(
        fontFamily: appFontFamily,
        fontSize: 14,
        fontWeight: FontWeight.w600,
        height: 1.35,
        letterSpacing: 0.0,
        color: primary,
      ),
      bodyLarge: TextStyle(
        fontFamily: appFontFamily,
        fontSize: 16,
        fontWeight: FontWeight.w400,
        height: 1.45,
        letterSpacing: 0.0,
        color: primary,
      ),
      bodyMedium: TextStyle(
        fontFamily: appFontFamily,
        fontSize: 14,
        fontWeight: FontWeight.w400,
        height: 1.45,
        letterSpacing: 0.0,
        color: primary,
      ),
      bodySmall: TextStyle(
        fontFamily: appFontFamily,
        fontSize: 12,
        fontWeight: FontWeight.w400,
        height: 1.4,
        letterSpacing: 0.1,
        color: secondary,
      ),
      labelLarge: TextStyle(
        fontFamily: appFontFamily,
        fontSize: 14,
        fontWeight: FontWeight.w600,
        height: 1.3,
        letterSpacing: 0.0,
        color: primary,
      ),
      labelMedium: TextStyle(
        fontFamily: appFontFamily,
        fontSize: 12,
        fontWeight: FontWeight.w500,
        height: 1.3,
        letterSpacing: 0.05,
        color: secondary,
      ),
      labelSmall: TextStyle(
        fontFamily: appFontFamily,
        fontSize: 11,
        fontWeight: FontWeight.w500,
        height: 1.3,
        letterSpacing: 0.1,
        color: secondary,
      ),
    );
  }

  /// Primary balance or hero total (32px, bold, tight tracking, tabular).
  static TextStyle amountHero(AppPalette palette) => TextStyle(
        fontFamily: appFontFamily,
        fontSize: 32,
        fontWeight: FontWeight.w700,
        height: 1.15,
        letterSpacing: -0.8,
        color: palette.inkPrimary,
      ).tabular;

  /// Summary card or section total (22px, semibold, tight tracking, tabular).
  static TextStyle amountLarge(AppPalette palette) => TextStyle(
        fontFamily: appFontFamily,
        fontSize: 22,
        fontWeight: FontWeight.w600,
        height: 1.2,
        letterSpacing: -0.4,
        color: palette.inkPrimary,
      ).tabular;

  /// Transaction row and inline ledger figure (15px, semibold, tabular).
  static TextStyle amountBody(AppPalette palette) => TextStyle(
        fontFamily: appFontFamily,
        fontSize: 15,
        fontWeight: FontWeight.w600,
        height: 1.3,
        letterSpacing: -0.1,
        color: palette.inkPrimary,
      ).tabular;

  /// Compact metadata, deltas, and table footers (13px, medium, tabular).
  static TextStyle amountSmall(AppPalette palette) => TextStyle(
        fontFamily: appFontFamily,
        fontSize: 13,
        fontWeight: FontWeight.w500,
        height: 1.3,
        letterSpacing: 0.0,
        color: palette.inkSecondary,
      ).tabular;
}
