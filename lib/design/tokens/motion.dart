import 'package:flutter/widgets.dart';

/// Shared durations, curves, and spring physics for Tactile Pocket Ledger.
class AppMotion {
  const AppMotion._();

  static const Duration fast = Duration(milliseconds: 120);
  static const Duration standard = Duration(milliseconds: 220);
  static const Duration emphasized = Duration(milliseconds: 360);

  static const Curve easeOut = Curves.easeOutCubic;
  static const Curve easeInOut = Curves.easeInOutCubicEmphasized;

  static const SpringDescription spring = SpringDescription(
    mass: 1.0,
    stiffness: 420.0,
    damping: 32.0,
  );

  /// Returns [Duration.zero] when the user prefers reduced motion.
  static Duration effective(BuildContext context, Duration duration) =>
      MediaQuery.disableAnimationsOf(context) ? Duration.zero : duration;

  /// Whether animations are disabled at the platform or accessibility level.
  static bool isReduced(BuildContext context) =>
      MediaQuery.disableAnimationsOf(context);

  /// Reads whether animations are disabled without registering a dependency
  /// on [MediaQuery] (safe outside `build()`, e.g., route duration getters).
  static bool isReducedNoDepend(BuildContext context) {
    if (!context.mounted) return false;
    return context
            .getInheritedWidgetOfExactType<MediaQuery>()
            ?.data
            .disableAnimations ??
        false;
  }
}
