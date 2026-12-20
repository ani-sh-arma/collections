import 'package:flutter/material.dart';

/// A restrained foreground/background pair for space badges, category chips,
/// and member avatars.
@immutable
class SpaceTint {
  final String key;
  final Color foreground;
  final Color subtleFill;

  const SpaceTint({
    required this.key,
    required this.foreground,
    required this.subtleFill,
  });

  /// Canonical tint keys shown in space and category pickers.
  static const List<String> canonicalKeys = [
    'cobalt',
    'jade',
    'amber',
    'coral',
    'teal',
    'slate',
    'plum',
    'ochre',
  ];

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is SpaceTint &&
            other.key == key &&
            other.foreground == foreground &&
            other.subtleFill == subtleFill;
  }

  @override
  int get hashCode => Object.hash(key, foreground, subtleFill);
}

/// Semantic color tokens for the Tactile Pocket Ledger aesthetic.
///
/// Both [dark] ("Matte Basalt") and [light] ("Crisp Bond") are first-class
/// palettes attached to [ThemeData.extensions].
@immutable
class AppPalette extends ThemeExtension<AppPalette> {
  final Brightness brightness;
  final Color canvas;
  final Color surface;
  final Color surfaceRaised;
  final Color hairline;
  final Color inkPrimary;
  final Color inkSecondary;
  final Color inkMuted;
  final Color accent;
  final Color onAccent;
  final Color accentSubtle;
  final Color inflow;
  final Color inflowSubtle;
  final Color outflow;
  final Color onOutflow;
  final Color outflowSubtle;
  final Color planned;
  final Color plannedSubtle;

  const AppPalette({
    required this.brightness,
    required this.canvas,
    required this.surface,
    required this.surfaceRaised,
    required this.hairline,
    required this.inkPrimary,
    required this.inkSecondary,
    required this.inkMuted,
    required this.accent,
    required this.onAccent,
    required this.accentSubtle,
    required this.inflow,
    required this.inflowSubtle,
    required this.outflow,
    required this.onOutflow,
    required this.outflowSubtle,
    required this.planned,
    required this.plannedSubtle,
  });

  /// Matte Basalt dark palette.
  static const AppPalette dark = AppPalette(
    brightness: Brightness.dark,
    canvas: Color(0xFF121417),
    surface: Color(0xFF1A1D22),
    surfaceRaised: Color(0xFF23272E),
    hairline: Color(0xFF2C313A),
    inkPrimary: Color(0xFFF2F4F7),
    inkSecondary: Color(0xFF9AA2AE),
    inkMuted: Color(0xFF868F9E),
    accent: Color(0xFF5B8CFF),
    onAccent: Color(0xFFFFFFFF),
    accentSubtle: Color(0xFF1B2740),
    inflow: Color(0xFF34C78E),
    inflowSubtle: Color(0xFF152D25),
    outflow: Color(0xFFF06A6A),
    onOutflow: Color(0xFF14171C),
    outflowSubtle: Color(0xFF331B1D),
    planned: Color(0xFFE5A93B),
    plannedSubtle: Color(0xFF312615),
  );

  /// Crisp Bond light palette.
  static const AppPalette light = AppPalette(
    brightness: Brightness.light,
    canvas: Color(0xFFF7F8FA),
    surface: Color(0xFFFFFFFF),
    surfaceRaised: Color(0xFFEEF0F4),
    hairline: Color(0xFFE2E6EC),
    inkPrimary: Color(0xFF14171C),
    inkSecondary: Color(0xFF555E6B),
    inkMuted: Color(0xFF636D7C),
    accent: Color(0xFF2F6BFF),
    onAccent: Color(0xFFFFFFFF),
    accentSubtle: Color(0xFFE8F0FF),
    inflow: Color(0xFF16A36E),
    inflowSubtle: Color(0xFFE6F6EF),
    outflow: Color(0xFFDC4C4C),
    onOutflow: Color(0xFFFFFFFF),
    outflowSubtle: Color(0xFFFCEAEA),
    planned: Color(0xFFC98A1A),
    plannedSubtle: Color(0xFFFBF3E2),
  );

  static const Map<String, SpaceTint> _darkTints = {
    'cobalt': SpaceTint(
      key: 'cobalt',
      foreground: Color(0xFF5B8CFF),
      subtleFill: Color(0xFF1B2740),
    ),
    'jade': SpaceTint(
      key: 'jade',
      foreground: Color(0xFF34C78E),
      subtleFill: Color(0xFF152D25),
    ),
    'amber': SpaceTint(
      key: 'amber',
      foreground: Color(0xFFE5A93B),
      subtleFill: Color(0xFF312615),
    ),
    'coral': SpaceTint(
      key: 'coral',
      foreground: Color(0xFFF06A6A),
      subtleFill: Color(0xFF331B1D),
    ),
    'teal': SpaceTint(
      key: 'teal',
      foreground: Color(0xFF3AB8C2),
      subtleFill: Color(0xFF152A2E),
    ),
    'slate': SpaceTint(
      key: 'slate',
      foreground: Color(0xFF9AA2AE),
      subtleFill: Color(0xFF23272E),
    ),
    'plum': SpaceTint(
      key: 'plum',
      foreground: Color(0xFFB084E8),
      subtleFill: Color(0xFF271E36),
    ),
    'ochre': SpaceTint(
      key: 'ochre',
      foreground: Color(0xFFD9A15B),
      subtleFill: Color(0xFF2F2518),
    ),
  };

  static const Map<String, SpaceTint> _lightTints = {
    'cobalt': SpaceTint(
      key: 'cobalt',
      foreground: Color(0xFF2F6BFF),
      subtleFill: Color(0xFFE8F0FF),
    ),
    'jade': SpaceTint(
      key: 'jade',
      foreground: Color(0xFF16A36E),
      subtleFill: Color(0xFFE6F6EF),
    ),
    'amber': SpaceTint(
      key: 'amber',
      foreground: Color(0xFFC98A1A),
      subtleFill: Color(0xFFFBF3E2),
    ),
    'coral': SpaceTint(
      key: 'coral',
      foreground: Color(0xFFDC4C4C),
      subtleFill: Color(0xFFFCEAEA),
    ),
    'teal': SpaceTint(
      key: 'teal',
      foreground: Color(0xFF0E7B87),
      subtleFill: Color(0xFFE5F4F6),
    ),
    'slate': SpaceTint(
      key: 'slate',
      foreground: Color(0xFF555E6B),
      subtleFill: Color(0xFFEEF0F4),
    ),
    'plum': SpaceTint(
      key: 'plum',
      foreground: Color(0xFF7B4DB8),
      subtleFill: Color(0xFFF2ECFA),
    ),
    'ochre': SpaceTint(
      key: 'ochre',
      foreground: Color(0xFF9E6818),
      subtleFill: Color(0xFFF9F1E4),
    ),
  };

  static const Map<String, String> _tintAliases = {
    'indigo': 'cobalt',
    'emerald': 'jade',
    'rose': 'coral',
    'crimson': 'coral',
    'pink': 'plum',
    'violet': 'plum',
    'cyan': 'teal',
    'gold': 'ochre',
  };

  /// Resolves a canonical or aliased tint key into a [SpaceTint] matched to
  /// this palette's brightness. Unknown or null keys fall back to `cobalt`.
  SpaceTint tintFor(String? key) {
    final normalized = key?.trim().toLowerCase();
    final canonical = switch (normalized) {
      final k? when _darkTints.containsKey(k) => k,
      final k? when _tintAliases.containsKey(k) => _tintAliases[k]!,
      _ => 'cobalt',
    };
    final table = brightness == Brightness.dark ? _darkTints : _lightTints;
    return table[canonical]!;
  }

  @override
  AppPalette copyWith({
    Brightness? brightness,
    Color? canvas,
    Color? surface,
    Color? surfaceRaised,
    Color? hairline,
    Color? inkPrimary,
    Color? inkSecondary,
    Color? inkMuted,
    Color? accent,
    Color? onAccent,
    Color? accentSubtle,
    Color? inflow,
    Color? inflowSubtle,
    Color? outflow,
    Color? onOutflow,
    Color? outflowSubtle,
    Color? planned,
    Color? plannedSubtle,
  }) {
    return AppPalette(
      brightness: brightness ?? this.brightness,
      canvas: canvas ?? this.canvas,
      surface: surface ?? this.surface,
      surfaceRaised: surfaceRaised ?? this.surfaceRaised,
      hairline: hairline ?? this.hairline,
      inkPrimary: inkPrimary ?? this.inkPrimary,
      inkSecondary: inkSecondary ?? this.inkSecondary,
      inkMuted: inkMuted ?? this.inkMuted,
      accent: accent ?? this.accent,
      onAccent: onAccent ?? this.onAccent,
      accentSubtle: accentSubtle ?? this.accentSubtle,
      inflow: inflow ?? this.inflow,
      inflowSubtle: inflowSubtle ?? this.inflowSubtle,
      outflow: outflow ?? this.outflow,
      onOutflow: onOutflow ?? this.onOutflow,
      outflowSubtle: outflowSubtle ?? this.outflowSubtle,
      planned: planned ?? this.planned,
      plannedSubtle: plannedSubtle ?? this.plannedSubtle,
    );
  }

  @override
  AppPalette lerp(ThemeExtension<AppPalette>? other, double t) {
    if (other is! AppPalette) {
      return this;
    }
    return AppPalette(
      brightness: t < 0.5 ? brightness : other.brightness,
      canvas: Color.lerp(canvas, other.canvas, t) ?? canvas,
      surface: Color.lerp(surface, other.surface, t) ?? surface,
      surfaceRaised:
          Color.lerp(surfaceRaised, other.surfaceRaised, t) ?? surfaceRaised,
      hairline: Color.lerp(hairline, other.hairline, t) ?? hairline,
      inkPrimary: Color.lerp(inkPrimary, other.inkPrimary, t) ?? inkPrimary,
      inkSecondary:
          Color.lerp(inkSecondary, other.inkSecondary, t) ?? inkSecondary,
      inkMuted: Color.lerp(inkMuted, other.inkMuted, t) ?? inkMuted,
      accent: Color.lerp(accent, other.accent, t) ?? accent,
      onAccent: Color.lerp(onAccent, other.onAccent, t) ?? onAccent,
      accentSubtle:
          Color.lerp(accentSubtle, other.accentSubtle, t) ?? accentSubtle,
      inflow: Color.lerp(inflow, other.inflow, t) ?? inflow,
      inflowSubtle:
          Color.lerp(inflowSubtle, other.inflowSubtle, t) ?? inflowSubtle,
      outflow: Color.lerp(outflow, other.outflow, t) ?? outflow,
      onOutflow: Color.lerp(onOutflow, other.onOutflow, t) ?? onOutflow,
      outflowSubtle:
          Color.lerp(outflowSubtle, other.outflowSubtle, t) ?? outflowSubtle,
      planned: Color.lerp(planned, other.planned, t) ?? planned,
      plannedSubtle:
          Color.lerp(plannedSubtle, other.plannedSubtle, t) ?? plannedSubtle,
    );
  }
}
