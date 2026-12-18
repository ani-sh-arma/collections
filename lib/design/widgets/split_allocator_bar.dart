import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/domain/money.dart';
import '../theme/app_theme.dart';
import '../tokens/tokens.dart';

/// Progress bar showing how much of a target amount has been allocated.
///
/// Shifts cleanly between `accent` (under), `inflow` (exact), and `outflow`
/// (over), with a damped 4px horizontal shake and light haptic when crossing
/// into an over-allocated state.
class SplitAllocatorBar extends StatefulWidget {
  final int allocatedMinor;
  final int targetMinor;
  final List<Color>? segmentColors;
  final List<int>? segmentValues;
  final double height;
  final bool showLabel;
  final String? statusLabel;
  final String currencyCode;

  const SplitAllocatorBar({
    super.key,
    required this.allocatedMinor,
    required this.targetMinor,
    this.segmentColors,
    this.segmentValues,
    this.height = 6,
    this.showLabel = true,
    this.statusLabel,
    this.currencyCode = 'INR',
  });

  @override
  State<SplitAllocatorBar> createState() => _SplitAllocatorBarState();
}

class _SplitAllocatorBarState extends State<SplitAllocatorBar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _shakeController;

  @override
  void initState() {
    super.initState();
    _shakeController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
    );
  }

  @override
  void didUpdateWidget(covariant SplitAllocatorBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    final wasOver = oldWidget.allocatedMinor > oldWidget.targetMinor;
    final isNowOver = widget.allocatedMinor > widget.targetMinor;
    if (!wasOver && isNowOver) {
      AppHaptics.light();
      if (!AppMotion.isReduced(context)) {
        _shakeController.forward(from: 0.0);
      }
    }
  }

  @override
  void dispose() {
    _shakeController.dispose();
    super.dispose();
  }

  double get _fillRatio {
    if (widget.targetMinor <= 0) {
      return widget.allocatedMinor > 0 ? 1.0 : 0.0;
    }
    return (widget.allocatedMinor / widget.targetMinor).clamp(0.0, 1.0);
  }

  bool get _isOver => widget.allocatedMinor > widget.targetMinor;
  bool get _isExact =>
      widget.allocatedMinor == widget.targetMinor && widget.targetMinor > 0;

  String _defaultStatusText() {
    if (_isOver) {
      final delta = widget.allocatedMinor - widget.targetMinor;
      return 'Over by ${Money(delta, widget.currencyCode).format()}';
    }
    if (_isExact) {
      return '100% allocated';
    }
    if (widget.targetMinor <= 0) {
      return '0% allocated';
    }
    final pct = ((widget.allocatedMinor / widget.targetMinor) * 100)
        .round()
        .clamp(0, 99);
    return '$pct% allocated';
  }

  Widget _buildMultiSegmentFill(
    double animatedRatio,
    Color fallbackColor,
    List<int> values,
    List<Color>? colors,
  ) {
    final positive = [for (final v in values) v > 0 ? v : 0];
    final sum = positive.fold<int>(0, (acc, v) => acc + v);
    if (sum <= 0 || animatedRatio <= 0) {
      return const SizedBox.shrink();
    }

    return FractionallySizedBox(
      alignment: Alignment.centerLeft,
      widthFactor: animatedRatio,
      heightFactor: 1.0,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < positive.length; i++)
            if (positive[i] > 0)
              Expanded(
                flex: positive[i],
                child: ColoredBox(
                  color: (colors != null && colors.isNotEmpty)
                      ? colors[i % colors.length]
                      : fallbackColor,
                ),
              ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final statusColor = _isOver
        ? palette.outflow
        : _isExact
            ? palette.inflow
            : palette.accent;
    final labelColor = _isOver
        ? palette.outflow
        : _isExact
            ? palette.inflow
            : palette.inkSecondary;

    final ratio = _fillRatio;
    final fillDuration = AppMotion.effective(context, AppMotion.standard);
    final colorDuration = AppMotion.effective(context, AppMotion.fast);
    final segmentValues = widget.segmentValues;
    final hasSegments = segmentValues != null &&
        segmentValues.any((value) => value > 0);

    final track = Container(
      height: widget.height,
      width: double.infinity,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: palette.surfaceRaised,
        borderRadius: AppRadii.pillBorder,
      ),
      child: hasSegments
          ? TweenAnimationBuilder<double>(
              tween: Tween<double>(begin: ratio, end: ratio),
              duration: fillDuration,
              curve: AppMotion.easeOut,
              builder: (context, animatedRatio, _) {
                return _buildMultiSegmentFill(
                  animatedRatio,
                  statusColor,
                  segmentValues,
                  widget.segmentColors,
                );
              },
            )
          : AnimatedFractionallySizedBox(
              alignment: Alignment.centerLeft,
              widthFactor: ratio,
              heightFactor: 1.0,
              duration: fillDuration,
              curve: AppMotion.easeOut,
              child: AnimatedContainer(
                duration: colorDuration,
                curve: AppMotion.easeOut,
                color: statusColor,
              ),
            ),
    );

    final shakenBar = AnimatedBuilder(
      animation: _shakeController,
      child: track,
      builder: (context, child) {
        final t = _shakeController.value;
        final dx = t == 0.0 ? 0.0 : math.sin(t * math.pi * 4) * (1.0 - t) * 4.0;
        return Transform.translate(
          offset: Offset(dx, 0),
          child: child,
        );
      },
    );

    if (!widget.showLabel) {
      return shakenBar;
    }

    final text = widget.statusLabel ?? _defaultStatusText();
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        shakenBar,
        const SizedBox(height: AppSpacing.xs + 2),
        Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppTypography.amountSmall(palette).copyWith(color: labelColor),
        ),
      ],
    );
  }
}
