import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../tokens/tokens.dart';

/// Quick access to the active [AppPalette] from any [BuildContext].
extension AppThemeContextX on BuildContext {
  AppPalette get palette =>
      Theme.of(this).extension<AppPalette>() ??
      (Theme.of(this).brightness == Brightness.dark
          ? AppPalette.dark
          : AppPalette.light);
}

/// Material 3 light and dark themes built from Tactile Pocket Ledger tokens.
class AppTheme {
  const AppTheme._();

  /// Crisp Bond light theme.
  static ThemeData get light => _build(AppPalette.light);

  /// Matte Basalt dark theme.
  static ThemeData get dark => _build(AppPalette.dark);

  /// Edge-to-edge transparent system chrome matching [brightness].
  static SystemUiOverlayStyle overlayStyleFor(Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    final iconBrightness = isDark ? Brightness.light : Brightness.dark;
    return SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: iconBrightness,
      statusBarBrightness: brightness,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarDividerColor: Colors.transparent,
      systemNavigationBarIconBrightness: iconBrightness,
      systemNavigationBarContrastEnforced: false,
    );
  }

  static ThemeData _build(AppPalette palette) {
    final isDark = palette.brightness == Brightness.dark;
    final textTheme = AppTypography.textTheme(palette);
    final overlayStyle = overlayStyleFor(palette.brightness);

    final colorScheme = ColorScheme(
      brightness: palette.brightness,
      primary: palette.accent,
      onPrimary: palette.onAccent,
      primaryContainer: palette.accentSubtle,
      onPrimaryContainer: palette.accent,
      secondary: palette.inflow,
      onSecondary: isDark ? const Color(0xFF062116) : Colors.white,
      secondaryContainer: palette.inflowSubtle,
      onSecondaryContainer: palette.inflow,
      tertiary: palette.planned,
      onTertiary: isDark ? const Color(0xFF2B1C04) : Colors.white,
      tertiaryContainer: palette.plannedSubtle,
      onTertiaryContainer: palette.planned,
      error: palette.outflow,
      onError: Colors.white,
      errorContainer: palette.outflowSubtle,
      onErrorContainer: palette.outflow,
      surface: palette.surface,
      onSurface: palette.inkPrimary,
      onSurfaceVariant: palette.inkSecondary,
      surfaceContainerLowest: palette.canvas,
      surfaceContainerLow: palette.surface,
      surfaceContainer: palette.surface,
      surfaceContainerHigh: palette.surfaceRaised,
      surfaceContainerHighest: palette.surfaceRaised,
      outline: palette.hairline,
      outlineVariant: palette.hairline,
      shadow: Colors.black,
      scrim: Colors.black,
      inverseSurface:
          isDark ? AppPalette.light.surface : AppPalette.dark.surfaceRaised,
      onInverseSurface:
          isDark ? AppPalette.light.inkPrimary : AppPalette.dark.inkPrimary,
      inversePrimary: isDark ? AppPalette.light.accent : AppPalette.dark.accent,
    );

    final snackBarBackground =
        isDark ? palette.surfaceRaised : palette.inkPrimary;
    final snackBarForeground =
        isDark ? palette.inkPrimary : palette.surface;

    return ThemeData(
      useMaterial3: true,
      brightness: palette.brightness,
      fontFamily: appFontFamily,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: palette.canvas,
      canvasColor: palette.canvas,
      dividerColor: palette.hairline,
      textTheme: textTheme,
      extensions: [palette],
      appBarTheme: AppBarTheme(
        backgroundColor: palette.canvas,
        foregroundColor: palette.inkPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        centerTitle: false,
        systemOverlayStyle: overlayStyle,
        titleTextStyle: textTheme.titleLarge,
        iconTheme: IconThemeData(color: palette.inkPrimary, size: 22),
        actionsIconTheme: IconThemeData(color: palette.inkSecondary, size: 22),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: palette.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        height: 68,
        indicatorColor: palette.accentSubtle,
        indicatorShape: const RoundedRectangleBorder(
          borderRadius: AppRadii.pillBorder,
        ),
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(
            color: selected ? palette.accent : palette.inkSecondary,
            size: 22,
          );
        }),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return (textTheme.labelMedium ?? const TextStyle()).copyWith(
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: selected ? palette.inkPrimary : palette.inkSecondary,
          );
        }),
      ),
      cardTheme: CardThemeData(
        color: palette.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadii.lgBorder,
          side: BorderSide(color: palette.hairline, width: 1),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: palette.surfaceRaised,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.lg,
          vertical: AppSpacing.md + 2,
        ),
        hintStyle: textTheme.bodyMedium?.copyWith(color: palette.inkMuted),
        labelStyle: textTheme.bodyMedium?.copyWith(color: palette.inkSecondary),
        floatingLabelStyle:
            textTheme.labelMedium?.copyWith(color: palette.accent),
        errorStyle: textTheme.bodySmall?.copyWith(color: palette.outflow),
        prefixIconColor: palette.inkSecondary,
        suffixIconColor: palette.inkSecondary,
        border: OutlineInputBorder(
          borderRadius: AppRadii.mdBorder,
          borderSide: BorderSide(color: palette.hairline, width: 1),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: AppRadii.mdBorder,
          borderSide: BorderSide(color: palette.hairline, width: 1),
        ),
        disabledBorder: OutlineInputBorder(
          borderRadius: AppRadii.mdBorder,
          borderSide: BorderSide(
            color: palette.hairline.withValues(alpha: 0.6),
            width: 1,
          ),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: AppRadii.mdBorder,
          borderSide: BorderSide(color: palette.accent, width: 1.5),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: AppRadii.mdBorder,
          borderSide: BorderSide(color: palette.outflow, width: 1),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: AppRadii.mdBorder,
          borderSide: BorderSide(color: palette.outflow, width: 1.5),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: palette.surface,
        modalBackgroundColor: palette.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        modalElevation: 0,
        showDragHandle: true,
        dragHandleColor: palette.hairline,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(AppRadii.xl),
          ),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: palette.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadii.xlBorder,
          side: BorderSide(color: palette.hairline, width: 1),
        ),
        titleTextStyle: textTheme.titleLarge,
        contentTextStyle:
            textTheme.bodyMedium?.copyWith(color: palette.inkSecondary),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        elevation: 0,
        backgroundColor: snackBarBackground,
        contentTextStyle:
            textTheme.bodyMedium?.copyWith(color: snackBarForeground),
        actionTextColor: palette.accent,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadii.mdBorder,
          side: isDark
              ? BorderSide(color: palette.hairline, width: 1)
              : BorderSide.none,
        ),
      ),
      dividerTheme: DividerThemeData(
        color: palette.hairline,
        thickness: 1,
        space: 1,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: palette.accent,
          foregroundColor: palette.onAccent,
          disabledBackgroundColor: palette.surfaceRaised,
          disabledForegroundColor: palette.inkMuted,
          elevation: 0,
          minimumSize: const Size(0, 48),
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.xl,
            vertical: AppSpacing.md,
          ),
          shape: const RoundedRectangleBorder(borderRadius: AppRadii.mdBorder),
          textStyle: textTheme.labelLarge,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: palette.inkPrimary,
          disabledForegroundColor: palette.inkMuted,
          elevation: 0,
          minimumSize: const Size(0, 48),
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.xl,
            vertical: AppSpacing.md,
          ),
          side: BorderSide(color: palette.hairline, width: 1),
          shape: const RoundedRectangleBorder(borderRadius: AppRadii.mdBorder),
          textStyle: textTheme.labelLarge,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: palette.accent,
          disabledForegroundColor: palette.inkMuted,
          minimumSize: const Size(0, 44),
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.sm,
          ),
          shape: const RoundedRectangleBorder(borderRadius: AppRadii.smBorder),
          textStyle: textTheme.labelLarge,
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: palette.surfaceRaised,
        selectedColor: palette.accentSubtle,
        disabledColor: palette.surfaceRaised.withValues(alpha: 0.5),
        checkmarkColor: palette.accent,
        deleteIconColor: palette.inkSecondary,
        labelStyle: textTheme.labelMedium,
        secondaryLabelStyle:
            textTheme.labelMedium?.copyWith(color: palette.accent),
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.sm,
          vertical: AppSpacing.xs,
        ),
        side: WidgetStateBorderSide.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return BorderSide(
            color: selected
                ? palette.accent.withValues(alpha: 0.4)
                : palette.hairline,
            width: 1,
          );
        }),
        shape: const RoundedRectangleBorder(borderRadius: AppRadii.smBorder),
        elevation: 0,
        pressElevation: 0,
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: palette.accent,
        foregroundColor: palette.onAccent,
        elevation: 1,
        focusElevation: 1,
        hoverElevation: 1,
        highlightElevation: 2,
        shape: const RoundedRectangleBorder(borderRadius: AppRadii.lgBorder),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) {
            return palette.inkMuted;
          }
          if (states.contains(WidgetState.selected)) {
            return palette.onAccent;
          }
          return palette.inkSecondary;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return palette.accent;
          }
          return palette.surfaceRaised;
        }),
        trackOutlineColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return Colors.transparent;
          }
          return palette.hairline;
        }),
      ),
      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return palette.accent;
          }
          return Colors.transparent;
        }),
        checkColor: WidgetStatePropertyAll(palette.onAccent),
        side: BorderSide(color: palette.hairline, width: 1.5),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(5)),
        ),
      ),
    );
  }
}
