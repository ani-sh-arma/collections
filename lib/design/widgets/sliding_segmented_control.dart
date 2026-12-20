import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../tokens/tokens.dart';

/// Option descriptor for [SlidingSegmentedControl].
class SegmentOption<T> {
  final T value;
  final String label;
  final IconData? icon;

  const SegmentOption({
    required this.value,
    required this.label,
    this.icon,
  });
}

/// Restrained hairline-bordered segmented control with a sliding active pill.
///
/// Pass [pageOffset] (fractional index `0..options.length - 1`) to scrub the
/// pill directly alongside a [PageView].
class SlidingSegmentedControl<T> extends StatelessWidget {
  final List<SegmentOption<T>> options;
  final T selected;
  final ValueChanged<T> onChanged;
  final double? pageOffset;
  final bool haptic;
  final EdgeInsetsGeometry padding;

  const SlidingSegmentedControl({
    super.key,
    required this.options,
    required this.selected,
    required this.onChanged,
    this.pageOffset,
    this.haptic = true,
    this.padding = const EdgeInsets.all(3),
  }) : assert(options.length > 0, 'options must not be empty');

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final textTheme = Theme.of(context).textTheme;
    final count = options.length;
    final rawSelectedIndex = options.indexWhere((o) => o.value == selected);
    final selectedIndex = rawSelectedIndex >= 0 ? rawSelectedIndex : 0;

    final maxIndex = (count - 1).toDouble();
    final effectiveOffset =
        (pageOffset ?? selectedIndex.toDouble()).clamp(0.0, maxIndex);
    final alignX = count == 1 ? 0.0 : -1.0 + (2.0 * effectiveOffset / maxIndex);

    final pill = FractionallySizedBox(
      widthFactor: 1.0 / count,
      heightFactor: 1.0,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: palette.surface,
          borderRadius: AppRadii.smBorder,
          border: Border.all(color: palette.hairline, width: 1),
        ),
      ),
    );

    final alignedPill = pageOffset != null
        ? Align(
            alignment: Alignment(alignX, 0),
            child: pill,
          )
        : AnimatedAlign(
            alignment: Alignment(alignX, 0),
            duration: AppMotion.effective(context, AppMotion.standard),
            curve: AppMotion.easeOut,
            child: pill,
          );

    return DecoratedBox(
      decoration: BoxDecoration(
        color: palette.surfaceRaised,
        borderRadius: AppRadii.mdBorder,
        border: Border.all(color: palette.hairline, width: 1),
      ),
      child: Padding(
        padding: padding,
        child: Stack(
          children: [
            Positioned.fill(child: alignedPill),
            Row(
              children: [
                for (var i = 0; i < count; i++)
                  Expanded(
                    child: _SegmentItem<T>(
                      option: options[i],
                      isSelected: i == selectedIndex,
                      labelStyle: textTheme.labelMedium ??
                          const TextStyle(fontSize: 12),
                      activeColor: palette.inkPrimary,
                      inactiveColor: palette.inkSecondary,
                      duration: AppMotion.effective(context, AppMotion.fast),
                      onTap: () {
                        if (haptic) {
                          AppHaptics.selection();
                        }
                        onChanged(options[i].value);
                      },
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _SegmentItem<T> extends StatelessWidget {
  final SegmentOption<T> option;
  final bool isSelected;
  final TextStyle labelStyle;
  final Color activeColor;
  final Color inactiveColor;
  final Duration duration;
  final VoidCallback onTap;

  const _SegmentItem({
    required this.option,
    required this.isSelected,
    required this.labelStyle,
    required this.activeColor,
    required this.inactiveColor,
    required this.duration,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final targetColor = isSelected ? activeColor : inactiveColor;
    final targetStyle = labelStyle.copyWith(
      fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
      color: targetColor,
    );

    return Semantics(
      button: true,
      selected: isSelected,
      label: option.label,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 40),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.sm,
              vertical: AppSpacing.sm,
            ),
            child: Center(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (option.icon != null) ...[
                    Icon(
                      option.icon,
                      size: 16,
                      color: targetColor,
                    ),
                    const SizedBox(width: AppSpacing.xs + 2),
                  ],
                  Flexible(
                    child: AnimatedDefaultTextStyle(
                      duration: duration,
                      curve: AppMotion.easeOut,
                      style: targetStyle,
                      child: Text(
                        option.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
