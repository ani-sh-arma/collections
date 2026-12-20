import 'package:flutter/material.dart';

import '../tokens/tokens.dart';

/// Axis for [SharedAxisRoute] slide and fade-through transitions.
enum SharedAxisDirection { horizontal, vertical }

/// Crisp 24px slide and fade-through page route using [AppMotion] tokens.
///
/// Finishes immediately with [Duration.zero] when reduced motion is enabled.
class SharedAxisRoute<T> extends PageRouteBuilder<T> {
  final WidgetBuilder builder;
  final SharedAxisDirection direction;

  static const double _slideDistance = 24.0;

  SharedAxisRoute({
    required this.builder,
    this.direction = SharedAxisDirection.horizontal,
    super.settings,
  }) : super(
          transitionDuration: AppMotion.emphasized,
          reverseTransitionDuration: AppMotion.standard,
          pageBuilder: (context, animation, secondaryAnimation) =>
              builder(context),
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            if (AppMotion.isReduced(context)) {
              return child;
            }

            return AnimatedBuilder(
              animation: Listenable.merge([animation, secondaryAnimation]),
              child: child,
              builder: (context, child) {
                final primaryT = animation.status == AnimationStatus.reverse
                    ? AppMotion.easeOut.transform(animation.value)
                    : AppMotion.easeInOut.transform(animation.value);
                final secondaryT =
                    secondaryAnimation.status == AnimationStatus.reverse
                        ? AppMotion.easeOut.transform(secondaryAnimation.value)
                        : AppMotion.easeInOut
                            .transform(secondaryAnimation.value);

                final enterDelta = (1.0 - primaryT) * _slideDistance;
                final exitDelta = -secondaryT * _slideDistance;
                final totalDelta = enterDelta + exitDelta;
                final opacity =
                    (primaryT * (1.0 - secondaryT)).clamp(0.0, 1.0);

                final offset = direction == SharedAxisDirection.horizontal
                    ? Offset(totalDelta, 0)
                    : Offset(0, totalDelta);

                return Opacity(
                  opacity: opacity,
                  child: Transform.translate(
                    offset: offset,
                    child: child,
                  ),
                );
              },
            );
          },
        );

  @override
  Duration get transitionDuration {
    final ctx = navigator?.context;
    if (ctx != null && AppMotion.isReducedNoDepend(ctx)) {
      return Duration.zero;
    }
    return AppMotion.emphasized;
  }

  @override
  Duration get reverseTransitionDuration {
    final ctx = navigator?.context;
    if (ctx != null && AppMotion.isReducedNoDepend(ctx)) {
      return Duration.zero;
    }
    return AppMotion.standard;
  }
}
