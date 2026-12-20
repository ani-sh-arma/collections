import 'dart:math' as math;

import 'package:collections/core/domain/money.dart';
import 'package:collections/core/models/enums.dart';
import 'package:collections/core/models/sheet_models.dart';
import 'package:collections/core/models/space.dart';
import 'package:collections/design/design.dart';
import 'package:flutter/material.dart';

/// Tactile ledger summary card displaying live collection totals, payment
/// progress, target progress, online/offline split, and pool balance.
class SheetSummaryCard extends StatelessWidget {
  final Space space;
  final SheetTotals totals;
  final int poolSpentMinor;
  final int poolAddedMinor;
  final bool trimZeroDecimals;
  final VoidCallback? onCopySummary;
  final VoidCallback? onAddPoolExpense;

  const SheetSummaryCard({
    super.key,
    required this.space,
    required this.totals,
    this.poolSpentMinor = 0,
    this.poolAddedMinor = 0,
    this.trimZeroDecimals = true,
    this.onCopySummary,
    this.onAddPoolExpense,
  });

  int? get _effectiveTargetMinor {
    final direct = space.targetMinor;
    if (direct != null && direct > 0) return direct;
    final perMember = space.perMemberTargetMinor;
    if (perMember != null && perMember > 0 && totals.totalRowCount > 0) {
      return perMember * totals.totalRowCount;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final currency = space.currencyCode;

    final showSplit =
        totals.onlineTotalMinor != 0 || totals.offlineTotalMinor != 0;
    final showProgress = totals.totalRowCount > 0;
    final effectiveTarget = _effectiveTargetMinor;
    final showPool = poolSpentMinor > 0 ||
        poolAddedMinor > 0 ||
        space.enabledModules.contains(SpaceModule.activity);
    final poolRemainingMinor =
        (totals.grandTotalMinor + poolAddedMinor) - poolSpentMinor;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: AppRadii.mdBorder,
        border: Border.all(color: palette.hairline),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Collected',
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: palette.inkSecondary,
                        ),
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: AnimatedAmount(
                          money: Money(totals.grandTotalMinor, currency),
                          trimZeroDecimals: trimZeroDecimals,
                          style: AppTypography.amountLarge(palette),
                        ),
                      ),
                    ],
                  ),
                ),
                if (onCopySummary != null)
                  IconButton(
                    key: const ValueKey('sheet_summary_copy_button'),
                    tooltip: 'Copy summary',
                    onPressed: onCopySummary,
                    visualDensity: VisualDensity.compact,
                    icon: Icon(
                      Icons.copy_rounded,
                      size: 18,
                      color: palette.inkSecondary,
                    ),
                  ),
              ],
            ),
            if (showSplit) ...[
              const SizedBox(height: AppSpacing.md),
              Row(
                children: [
                  Expanded(
                    child: _MetricBlock(
                      label: 'Online',
                      money: Money(totals.onlineTotalMinor, currency),
                      trimZeroDecimals: trimZeroDecimals,
                      valueColor: palette.inflow,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: _MetricBlock(
                      label: 'Cash / offline',
                      money: Money(totals.offlineTotalMinor, currency),
                      trimZeroDecimals: trimZeroDecimals,
                      valueColor: palette.inkPrimary,
                    ),
                  ),
                ],
              ),
            ],
            if (showProgress) ...[
              const SizedBox(height: AppSpacing.md),
              _PaymentProgressSection(
                paidCount: totals.paidCount,
                partialCount: totals.partialCount,
                totalRowCount: totals.totalRowCount,
              ),
            ],
            if (effectiveTarget != null) ...[
              const SizedBox(height: AppSpacing.md),
              _TargetProgressLine(
                collectedMinor: totals.grandTotalMinor,
                targetMinor: effectiveTarget,
                currencyCode: currency,
                trimZeroDecimals: trimZeroDecimals,
              ),
            ],
            if (showPool) ...[
              const SizedBox(height: AppSpacing.md),
              Divider(height: 1, color: palette.hairline),
              const SizedBox(height: AppSpacing.md),
              _PoolBalanceStrip(
                poolRemainingMinor: poolRemainingMinor,
                poolSpentMinor: poolSpentMinor,
                poolAddedMinor: poolAddedMinor,
                currencyCode: currency,
                trimZeroDecimals: trimZeroDecimals,
                canLogExpense: !space.isLocked && onAddPoolExpense != null,
                onAddPoolExpense: onAddPoolExpense,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _MetricBlock extends StatelessWidget {
  final String label;
  final Money money;
  final bool trimZeroDecimals;
  final Color valueColor;

  const _MetricBlock({
    required this.label,
    required this.money,
    required this.trimZeroDecimals,
    required this.valueColor,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);

    return DecoratedBox(
      decoration: BoxDecoration(
        color: palette.surfaceRaised,
        borderRadius: AppRadii.smBorder,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.sm,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: theme.textTheme.labelSmall?.copyWith(
                color: palette.inkSecondary,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 2),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: AnimatedAmount(
                money: money,
                trimZeroDecimals: trimZeroDecimals,
                style: AppTypography.amountBody(palette).copyWith(
                  color: valueColor,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PaymentProgressSection extends StatelessWidget {
  final int paidCount;
  final int partialCount;
  final int totalRowCount;

  const _PaymentProgressSection({
    required this.paidCount,
    required this.partialCount,
    required this.totalRowCount,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final fraction = totalRowCount == 0
        ? 0.0
        : (paidCount / totalRowCount).clamp(0.0, 1.0);
    final percent = (fraction * 100).round();
    final countsText = partialCount > 0
        ? '$paidCount/$totalRowCount paid, $partialCount partial'
        : '$paidCount/$totalRowCount paid';
    final duration = AppMotion.effective(context, AppMotion.standard);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                countsText,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: palette.inkSecondary,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Text(
                '$percent%',
                style: AppTypography.amountSmall(palette).copyWith(
                  color: paidCount == totalRowCount
                      ? palette.inflow
                      : palette.inkSecondary,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.xs + 2),
        ClipRRect(
          borderRadius: AppRadii.pillBorder,
          child: SizedBox(
            height: 6,
            child: ColoredBox(
              color: palette.surfaceRaised,
              child: Align(
                alignment: Alignment.centerLeft,
                child: TweenAnimationBuilder<double>(
                  tween: Tween<double>(begin: 0, end: fraction),
                  duration: duration,
                  curve: AppMotion.easeOut,
                  builder: (context, value, _) => FractionallySizedBox(
                    widthFactor: value,
                    heightFactor: 1.0,
                    child: ColoredBox(color: palette.inflow),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _TargetProgressLine extends StatelessWidget {
  final int collectedMinor;
  final int targetMinor;
  final String currencyCode;
  final bool trimZeroDecimals;

  const _TargetProgressLine({
    required this.collectedMinor,
    required this.targetMinor,
    required this.currencyCode,
    required this.trimZeroDecimals,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final remainingMinor = targetMinor - collectedMinor;
    final targetFormatted = Money(targetMinor, currencyCode).format(
      trimZeroDecimals: trimZeroDecimals,
    );
    final percent = targetMinor <= 0
        ? 0
        : math.max(0, ((collectedMinor / targetMinor) * 100).round());
    final reached = remainingMinor <= 0;
    final statusText = reached
        ? 'Target reached'
        : '${Money(remainingMinor, currencyCode).format(trimZeroDecimals: trimZeroDecimals)} left';

    return Row(
      children: [
        Expanded(
          child: Text(
            'Target $targetFormatted ($percent%)',
            style: theme.textTheme.bodySmall?.copyWith(
              color: palette.inkSecondary,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        const SizedBox(width: AppSpacing.sm),
        Flexible(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerRight,
            child: Text(
              statusText,
              textAlign: TextAlign.end,
              style: AppTypography.amountSmall(palette).copyWith(
                color: reached ? palette.inflow : palette.inkPrimary,
                fontWeight: FontWeight.w600,
              ),
              maxLines: 1,
            ),
          ),
        ),
      ],
    );
  }
}

class _PoolBalanceStrip extends StatelessWidget {
  final int poolRemainingMinor;
  final int poolSpentMinor;
  final int poolAddedMinor;
  final String currencyCode;
  final bool trimZeroDecimals;
  final bool canLogExpense;
  final VoidCallback? onAddPoolExpense;

  const _PoolBalanceStrip({
    required this.poolRemainingMinor,
    required this.poolSpentMinor,
    required this.poolAddedMinor,
    required this.currencyCode,
    required this.trimZeroDecimals,
    required this.canLogExpense,
    required this.onAddPoolExpense,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final remainingColor =
        poolRemainingMinor >= 0 ? palette.inflow : palette.outflow;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Wrap(
            spacing: AppSpacing.lg,
            runSpacing: AppSpacing.sm,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Pool remaining',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: palette.inkSecondary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: AnimatedAmount(
                      money: Money(poolRemainingMinor, currencyCode),
                      trimZeroDecimals: trimZeroDecimals,
                      style: AppTypography.amountBody(palette).copyWith(
                        color: remainingColor,
                      ),
                    ),
                  ),
                ],
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Spent',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: palette.inkSecondary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: AnimatedAmount(
                      money: Money(poolSpentMinor, currencyCode),
                      trimZeroDecimals: trimZeroDecimals,
                      style: AppTypography.amountSmall(palette).copyWith(
                        color: palette.inkPrimary,
                      ),
                    ),
                  ),
                ],
              ),
              if (poolAddedMinor > 0)
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Added',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: palette.inkSecondary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: AnimatedAmount(
                        money: Money(poolAddedMinor, currencyCode),
                        trimZeroDecimals: trimZeroDecimals,
                        style: AppTypography.amountSmall(palette).copyWith(
                          color: palette.inkSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ),
        if (canLogExpense) ...[
          const SizedBox(width: AppSpacing.sm),
          OutlinedButton.icon(
            key: const ValueKey('sheet_summary_log_expense_button'),
            onPressed: onAddPoolExpense,
            style: OutlinedButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.md,
                vertical: AppSpacing.sm,
              ),
            ),
            icon: const Icon(Icons.add_rounded, size: 16),
            label: const Text('Log expense'),
          ),
        ],
      ],
    );
  }
}
