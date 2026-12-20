import 'dart:async';
import 'dart:math' as math;

import 'package:collections/core/domain/domain.dart';
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/repositories/repositories.dart';
import 'package:collections/design/design.dart';
import 'package:collections/features/common/date_labels.dart';
import 'package:flutter/material.dart';

/// Displays expense category breakdown and 6-month spending trends using pure
/// [CustomPainter] charts.
class InsightsTab extends StatefulWidget {
  final Space space;
  final Map<String, Category> categoriesById;
  final TransactionRepository transactionRepo;
  final bool trimZeroDecimals;

  const InsightsTab({
    super.key,
    required this.space,
    required this.categoriesById,
    required this.transactionRepo,
    this.trimZeroDecimals = true,
  });

  @override
  State<InsightsTab> createState() => _InsightsTabState();
}

class _InsightsTabState extends State<InsightsTab> {
  static const String _uncategorizedKey = '__uncategorized__';

  late String _monthKey;
  late String _selectedBarMonthKey;
  String? _selectedCategoryKey;

  StreamSubscription<List<TransactionWithDetails>>? _txSub;
  List<TransactionWithDetails> _transactions = const [];
  bool _loading = true;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _monthKey = currentMonthKey();
    _selectedBarMonthKey = _monthKey;
    _subscribe();
  }

  @override
  void didUpdateWidget(covariant InsightsTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.space.id != widget.space.id ||
        oldWidget.transactionRepo != widget.transactionRepo) {
      _selectedCategoryKey = null;
      _loading = true;
      _error = null;
      _subscribe();
    }
  }

  @override
  void dispose() {
    _txSub?.cancel();
    super.dispose();
  }

  void _subscribe() {
    _txSub?.cancel();
    _txSub = widget.transactionRepo
        .watchSpaceTransactions(widget.space.id)
        .listen(
          (items) {
            if (!mounted) return;
            setState(() {
              _transactions = items;
              _loading = false;
              _error = null;
            });
          },
          onError: (Object error) {
            if (!mounted) return;
            setState(() {
              _loading = false;
              _error = error;
            });
          },
        );
  }

  void _shiftMonth(int delta) {
    AppHaptics.selection();
    final next = shiftMonthKey(_monthKey, delta);
    setState(() {
      _monthKey = next;
      _selectedBarMonthKey = next;
      _selectedCategoryKey = null;
    });
  }

  void _toggleCategory(String key) {
    AppHaptics.selection();
    setState(() {
      _selectedCategoryKey = _selectedCategoryKey == key ? null : key;
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;

    if (_loading) {
      return Center(
        child: CircularProgressIndicator(
          strokeWidth: 2.5,
          color: palette.accent,
        ),
      );
    }

    if (_error != null) {
      return ErrorRecoveryView(
        title: 'Could not load insights',
        message: 'Try again in a moment.',
        onRetry: () {
          setState(() {
            _loading = true;
            _error = null;
          });
          _subscribe();
        },
      );
    }

    final monthTotals = <String, int>{};
    final categoryTotalsForMonth = <String, int>{};

    for (final details in _transactions) {
      final tx = details.transaction;
      if (tx.type != TransactionType.expense &&
          tx.type != TransactionType.poolOut) {
        continue;
      }

      final txMonthKey = monthKeyOf(
        DateTime.fromMillisecondsSinceEpoch(tx.occurredAtMs),
      );
      monthTotals[txMonthKey] = (monthTotals[txMonthKey] ?? 0) + tx.amountMinor;

      if (txMonthKey == _monthKey) {
        final key = tx.categoryId ?? _uncategorizedKey;
        categoryTotalsForMonth[key] =
            (categoryTotalsForMonth[key] ?? 0) + tx.amountMinor;
      }
    }

    final totalMonthMinor = monthTotals[_monthKey] ?? 0;

    final slices = <_CategorySlice>[];
    for (final entry in categoryTotalsForMonth.entries) {
      if (entry.value <= 0) continue;
      final category = entry.key == _uncategorizedKey
          ? null
          : widget.categoriesById[entry.key];
      final tint = palette.tintFor(category?.colorKey ?? 'slate');
      slices.add(
        _CategorySlice(
          key: entry.key,
          label: category?.name ?? 'Uncategorized',
          amountMinor: entry.value,
          color: tint.foreground,
        ),
      );
    }
    slices.sort((a, b) => b.amountMinor.compareTo(a.amountMinor));

    final selectedSlice = _selectedCategoryKey == null
        ? null
        : slices.cast<_CategorySlice?>().firstWhere(
              (s) => s?.key == _selectedCategoryKey,
              orElse: () => null,
            );

    final trendMonths = [
      for (var offset = -5; offset <= 0; offset++)
        _MonthBarDatum(
          monthKey: shiftMonthKey(_monthKey, offset),
          amountMinor: monthTotals[shiftMonthKey(_monthKey, offset)] ?? 0,
        ),
    ];

    final effectiveSelectedBarKey = trendMonths.any(
      (m) => m.monthKey == _selectedBarMonthKey,
    )
        ? _selectedBarMonthKey
        : _monthKey;

    final hasAnyTrendSpend = trendMonths.any((m) => m.amountMinor > 0);
    final hasMonthBreakdown = totalMonthMinor > 0 && slices.isNotEmpty;
    final sliceTotalMinor = slices.fold<int>(
      0,
      (sum, slice) => sum + slice.amountMinor,
    );

    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.md,
            AppSpacing.lg,
            AppSpacing.sm,
          ),
          sliver: SliverToBoxAdapter(
            child: _InsightsMonthSwitcher(
              monthKey: _monthKey,
              onPrevious: () => _shiftMonth(-1),
              onNext: () => _shiftMonth(1),
            ),
          ),
        ),
        if (!hasMonthBreakdown && !hasAnyTrendSpend)
          SliverFillRemaining(
            hasScrollBody: false,
            child: EmptyStateView(
              icon: Icons.pie_chart_outline_rounded,
              title: 'No expenses this month',
              message:
                  'Expenses recorded in ${formatMonthKey(_monthKey)} will appear here.',
            ),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.xs,
              AppSpacing.lg,
              AppSpacing.xxl,
            ),
            sliver: SliverList(
              delegate: SliverChildListDelegate([
                if (hasMonthBreakdown)
                  _CategoryBreakdownCard(
                    monthKey: _monthKey,
                    slices: slices,
                    selectedSlice: selectedSlice,
                    totalMinor: sliceTotalMinor,
                    currencyCode: widget.space.currencyCode,
                    trimZeroDecimals: widget.trimZeroDecimals,
                    onToggleSlice: _toggleCategory,
                  )
                else
                  _EmptyMonthBreakdownCard(monthKey: _monthKey),
                const SizedBox(height: AppSpacing.lg),
                _SpendingTrendCard(
                  monthKey: _monthKey,
                  data: trendMonths,
                  selectedMonthKey: effectiveSelectedBarKey,
                  currencyCode: widget.space.currencyCode,
                  trimZeroDecimals: widget.trimZeroDecimals,
                  onSelectMonth: (key) {
                    AppHaptics.selection();
                    setState(() => _selectedBarMonthKey = key);
                  },
                ),
              ]),
            ),
          ),
      ],
    );
  }
}

class _InsightsMonthSwitcher extends StatelessWidget {
  final String monthKey;
  final VoidCallback onPrevious;
  final VoidCallback onNext;

  const _InsightsMonthSwitcher({
    required this.monthKey,
    required this.onPrevious,
    required this.onNext,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);

    return DecoratedBox(
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: AppRadii.mdBorder,
        border: Border.all(color: palette.hairline, width: 1),
      ),
      child: Row(
        children: [
          IconButton(
            tooltip: 'Previous month',
            onPressed: onPrevious,
            icon: const Icon(Icons.chevron_left_rounded),
            color: palette.inkSecondary,
          ),
          Expanded(
            child: Text(
              formatMonthKey(monthKey),
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium,
            ),
          ),
          IconButton(
            tooltip: 'Next month',
            onPressed: onNext,
            icon: const Icon(Icons.chevron_right_rounded),
            color: palette.inkSecondary,
          ),
        ],
      ),
    );
  }
}

class _EmptyMonthBreakdownCard extends StatelessWidget {
  final String monthKey;

  const _EmptyMonthBreakdownCard({required this.monthKey});

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);

    return DecoratedBox(
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: AppRadii.lgBorder,
        border: Border.all(color: palette.hairline, width: 1),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: palette.surfaceRaised,
                borderRadius: AppRadii.mdBorder,
              ),
              alignment: Alignment.center,
              child: Icon(
                Icons.pie_chart_outline_rounded,
                size: 20,
                color: palette.inkMuted,
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'No expenses this month',
                    style: theme.textTheme.titleSmall,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Expenses recorded in ${formatMonthKey(monthKey)} will appear here.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: palette.inkSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CategoryBreakdownCard extends StatelessWidget {
  final String monthKey;
  final List<_CategorySlice> slices;
  final _CategorySlice? selectedSlice;
  final int totalMinor;
  final String currencyCode;
  final bool trimZeroDecimals;
  final ValueChanged<String> onToggleSlice;

  static const double _donutSize = 208;
  static const double _baseStrokeWidth = 22;
  static const double _selectedStrokeWidth = 28;

  const _CategoryBreakdownCard({
    required this.monthKey,
    required this.slices,
    required this.selectedSlice,
    required this.totalMinor,
    required this.currencyCode,
    required this.trimZeroDecimals,
    required this.onToggleSlice,
  });

  void _handleDonutTap(TapDownDetails details) {
    const center = Offset(_donutSize / 2, _donutSize / 2);
    final delta = details.localPosition - center;
    final distance = delta.distance;
    const outerRadius = _donutSize / 2;
    const innerRadius = outerRadius - _selectedStrokeWidth - 14;
    if (distance < innerRadius || distance > outerRadius) {
      return;
    }

    var angle = math.atan2(delta.dy, delta.dx) + (math.pi / 2);
    if (angle < 0) angle += math.pi * 2;
    final fraction = angle / (math.pi * 2);

    var cursor = 0.0;
    for (final slice in slices) {
      final share = slice.amountMinor / totalMinor;
      if (fraction >= cursor && fraction <= cursor + share) {
        onToggleSlice(slice.key);
        return;
      }
      cursor += share;
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final activeAmount = selectedSlice?.amountMinor ?? totalMinor;
    final activeLabel = selectedSlice?.label ?? 'Total spent';
    final activePercent = selectedSlice == null
        ? null
        : _formatPercent(selectedSlice!.amountMinor, totalMinor);

    return DecoratedBox(
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: AppRadii.lgBorder,
        border: Border.all(color: palette.hairline, width: 1),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Category breakdown',
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: AppSpacing.lg),
            Center(
              child: Semantics(
                label:
                    'Category breakdown chart for ${formatMonthKey(monthKey)}, $activeLabel: ${Money(activeAmount, currencyCode).format(trimZeroDecimals: trimZeroDecimals)}',
                child: GestureDetector(
                  onTapDown: _handleDonutTap,
                  child: SizedBox(
                  width: _donutSize,
                  height: _donutSize,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      TweenAnimationBuilder<double>(
                        key: ValueKey('donut_$monthKey'),
                        tween: Tween<double>(begin: 0, end: 1),
                        duration: AppMotion.effective(
                          context,
                          AppMotion.emphasized,
                        ),
                        curve: AppMotion.easeOut,
                        builder: (context, progress, _) {
                          return CustomPaint(
                            size: const Size(_donutSize, _donutSize),
                            painter: _DonutChartPainter(
                              slices: slices,
                              totalMinor: totalMinor,
                              selectedKey: selectedSlice?.key,
                              sweepProgress: progress,
                              trackColor: palette.surfaceRaised,
                              baseStrokeWidth: _baseStrokeWidth,
                              selectedStrokeWidth: _selectedStrokeWidth,
                            ),
                          );
                        },
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 38),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              activeLabel,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: palette.inkSecondary,
                              ),
                            ),
                            const SizedBox(height: 2),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: AnimatedAmount(
                                money: Money(activeAmount, currencyCode),
                                trimZeroDecimals: trimZeroDecimals,
                                style: AppTypography.amountLarge(palette),
                                color: palette.inkPrimary,
                              ),
                            ),
                            if (activePercent != null) ...[
                              const SizedBox(height: 2),
                              Text(
                                activePercent,
                                style: AppTypography.amountSmall(palette)
                                    .copyWith(color: palette.inkMuted),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            ),
            const SizedBox(height: AppSpacing.lg),
            for (var i = 0; i < slices.length; i++) ...[
              _LegendRow(
                slice: slices[i],
                percentLabel: _formatPercent(slices[i].amountMinor, totalMinor),
                amountLabel: Money(slices[i].amountMinor, currencyCode).format(
                  trimZeroDecimals: trimZeroDecimals,
                ),
                isSelected: slices[i].key == selectedSlice?.key,
                hasSelection: selectedSlice != null,
                onTap: () => onToggleSlice(slices[i].key),
              ),
              if (i < slices.length - 1) const SizedBox(height: AppSpacing.xs),
            ],
          ],
        ),
      ),
    );
  }
}

class _LegendRow extends StatelessWidget {
  final _CategorySlice slice;
  final String percentLabel;
  final String amountLabel;
  final bool isSelected;
  final bool hasSelection;
  final VoidCallback onTap;

  const _LegendRow({
    required this.slice,
    required this.percentLabel,
    required this.amountLabel,
    required this.isSelected,
    required this.hasSelection,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final dimmed = hasSelection && !isSelected;

    return InkWell(
      onTap: onTap,
      borderRadius: AppRadii.smBorder,
      child: AnimatedContainer(
        duration: AppMotion.effective(context, AppMotion.fast),
        curve: AppMotion.easeOut,
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.sm,
          vertical: AppSpacing.sm,
        ),
        decoration: BoxDecoration(
          color: isSelected ? palette.surfaceRaised : Colors.transparent,
          borderRadius: AppRadii.smBorder,
        ),
        child: Opacity(
          opacity: dimmed ? 0.55 : 1.0,
          child: Row(
            children: [
              Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(
                  color: slice.color,
                  borderRadius: const BorderRadius.all(Radius.circular(3)),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  slice.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: isSelected ? FontWeight.w600 : FontWeight.w400,
                    color: palette.inkPrimary,
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              SizedBox(
                width: 40,
                child: Text(
                  percentLabel,
                  textAlign: TextAlign.right,
                  style: AppTypography.amountSmall(palette).copyWith(
                    color: palette.inkSecondary,
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Text(
                amountLabel,
                textAlign: TextAlign.right,
                style: AppTypography.amountSmall(palette).copyWith(
                  color: palette.inkPrimary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SpendingTrendCard extends StatelessWidget {
  final String monthKey;
  final List<_MonthBarDatum> data;
  final String selectedMonthKey;
  final String currencyCode;
  final bool trimZeroDecimals;
  final ValueChanged<String> onSelectMonth;

  const _SpendingTrendCard({
    required this.monthKey,
    required this.data,
    required this.selectedMonthKey,
    required this.currencyCode,
    required this.trimZeroDecimals,
    required this.onSelectMonth,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final selectedDatum = data.firstWhere(
      (d) => d.monthKey == selectedMonthKey,
      orElse: () => data.last,
    );
    final maxMinor = data.fold<int>(
      0,
      (maxVal, item) => item.amountMinor > maxVal ? item.amountMinor : maxVal,
    );

    final readout =
        '${formatMonthKey(selectedDatum.monthKey)}: ${Money(selectedDatum.amountMinor, currencyCode).format(trimZeroDecimals: trimZeroDecimals)}';

    return DecoratedBox(
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: AppRadii.lgBorder,
        border: Border.all(color: palette.hairline, width: 1),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Expanded(
                  child: Text(
                    'Six-month trend',
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Flexible(
                  child: Text(
                    readout,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTypography.amountSmall(palette).copyWith(
                      color: palette.accent,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.lg),
            LayoutBuilder(
              builder: (context, constraints) {
                final chartWidth = constraints.maxWidth;
                return Semantics(
                  label: 'Six-month spending trend bar chart. Selected $readout',
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapDown: (details) {
                      if (chartWidth <= 0 || data.isEmpty) return;
                      final index =
                          ((details.localPosition.dx / chartWidth) *
                                  data.length)
                              .floor()
                              .clamp(0, data.length - 1);
                      onSelectMonth(data[index].monthKey);
                    },
                    child: TweenAnimationBuilder<double>(
                      key: ValueKey('bars_$monthKey'),
                      tween: Tween<double>(begin: 0, end: 1),
                      duration: AppMotion.effective(
                        context,
                        AppMotion.emphasized,
                      ),
                      curve: AppMotion.easeOut,
                      builder: (context, progress, _) {
                        return CustomPaint(
                          size: Size(chartWidth, 148),
                          painter: _TrendBarChartPainter(
                            data: data,
                            maxMinor: maxMinor,
                            selectedMonthKey: selectedDatum.monthKey,
                            heightProgress: progress,
                            activeColor: palette.accent,
                            inactiveColor:
                                palette.accent.withValues(alpha: 0.28),
                            emptyColor: palette.hairline,
                            gridColor: palette.hairline,
                          ),
                        );
                      },
                    ),
                  ),
                );
              },
            ),
            const SizedBox(height: AppSpacing.sm),
            Row(
              children: [
                for (final datum in data)
                  Expanded(
                    child: InkWell(
                      onTap: () => onSelectMonth(datum.monthKey),
                      borderRadius: AppRadii.smBorder,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        child: Text(
                          formatShortMonth(datum.monthKey),
                          textAlign: TextAlign.center,
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: datum.monthKey == selectedDatum.monthKey
                                ? palette.inkPrimary
                                : palette.inkSecondary,
                            fontWeight: datum.monthKey == selectedDatum.monthKey
                                ? FontWeight.w600
                                : FontWeight.w400,
                          ),
                        ),
                      ),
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

class _DonutChartPainter extends CustomPainter {
  final List<_CategorySlice> slices;
  final int totalMinor;
  final String? selectedKey;
  final double sweepProgress;
  final Color trackColor;
  final double baseStrokeWidth;
  final double selectedStrokeWidth;

  const _DonutChartPainter({
    required this.slices,
    required this.totalMinor,
    required this.selectedKey,
    required this.sweepProgress,
    required this.trackColor,
    required this.baseStrokeWidth,
    required this.selectedStrokeWidth,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final baseRadius = (math.min(size.width, size.height) - selectedStrokeWidth) / 2;
    final rect = Rect.fromCircle(center: center, radius: baseRadius);

    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = baseStrokeWidth;
    canvas.drawCircle(center, baseRadius, trackPaint);

    if (totalMinor <= 0 || slices.isEmpty || sweepProgress <= 0) {
      return;
    }

    const startOffset = -math.pi / 2;
    const totalFullSweep = math.pi * 2;
    final maxSweep = totalFullSweep * sweepProgress.clamp(0.0, 1.0);

    var cursor = 0.0;
    for (final slice in slices) {
      if (cursor >= maxSweep) break;
      final fullSliceSweep = (slice.amountMinor / totalMinor) * totalFullSweep;
      final remaining = maxSweep - cursor;
      final visibleSweep = math.min(fullSliceSweep, remaining);
      final gap = slices.length > 1 ? math.min(0.03, visibleSweep * 0.4) : 0.0;
      final drawSweep = math.max(0.0, visibleSweep - gap);

      if (drawSweep > 0.005) {
        final isSelected = slice.key == selectedKey;
        final color = selectedKey != null && !isSelected
            ? slice.color.withValues(alpha: 0.35)
            : slice.color;
        final strokeWidth = isSelected ? selectedStrokeWidth : baseStrokeWidth;

        final paint = Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = strokeWidth
          ..strokeCap = StrokeCap.butt;

        canvas.drawArc(
          rect,
          startOffset + cursor + (gap / 2),
          drawSweep,
          false,
          paint,
        );
      }

      cursor += fullSliceSweep;
    }
  }

  @override
  bool shouldRepaint(covariant _DonutChartPainter oldDelegate) {
    return oldDelegate.slices != slices ||
        oldDelegate.totalMinor != totalMinor ||
        oldDelegate.selectedKey != selectedKey ||
        oldDelegate.sweepProgress != sweepProgress ||
        oldDelegate.trackColor != trackColor;
  }
}

class _TrendBarChartPainter extends CustomPainter {
  final List<_MonthBarDatum> data;
  final int maxMinor;
  final String selectedMonthKey;
  final double heightProgress;
  final Color activeColor;
  final Color inactiveColor;
  final Color emptyColor;
  final Color gridColor;

  const _TrendBarChartPainter({
    required this.data,
    required this.maxMinor,
    required this.selectedMonthKey,
    required this.heightProgress,
    required this.activeColor,
    required this.inactiveColor,
    required this.emptyColor,
    required this.gridColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (data.isEmpty) return;

    const topPadding = 8.0;
    final baselineY = size.height - 2;
    final usableHeight = math.max(0.0, baselineY - topPadding);

    final gridPaint = Paint()
      ..color = gridColor
      ..strokeWidth = 1;

    // Hairline baseline and subtle midpoint reference.
    canvas.drawLine(
      Offset(0, baselineY),
      Offset(size.width, baselineY),
      gridPaint,
    );
    canvas.drawLine(
      Offset(0, topPadding + usableHeight * 0.5),
      Offset(size.width, topPadding + usableHeight * 0.5),
      gridPaint..color = gridColor.withValues(alpha: 0.55),
    );

    final slotWidth = size.width / data.length;
    final barWidth = math.min(34.0, slotWidth * 0.56);
    final progress = heightProgress.clamp(0.0, 1.0);

    for (var i = 0; i < data.length; i++) {
      final datum = data[i];
      final isSelected = datum.monthKey == selectedMonthKey;
      final centerX = slotWidth * i + slotWidth / 2;
      final left = centerX - barWidth / 2;
      final right = centerX + barWidth / 2;

      final normalized =
          maxMinor <= 0 ? 0.0 : (datum.amountMinor / maxMinor).clamp(0.0, 1.0);
      final targetHeight = datum.amountMinor <= 0
          ? 2.0
          : math.max(4.0, usableHeight * normalized * progress);

      final barPaint = Paint()
        ..color = datum.amountMinor <= 0
            ? emptyColor
            : (isSelected ? activeColor : inactiveColor)
        ..style = PaintingStyle.fill;

      final rrect = RRect.fromLTRBAndCorners(
        left,
        baselineY - targetHeight,
        right,
        baselineY,
        topLeft: const Radius.circular(6),
        topRight: const Radius.circular(6),
      );
      canvas.drawRRect(rrect, barPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _TrendBarChartPainter oldDelegate) {
    return oldDelegate.data != data ||
        oldDelegate.maxMinor != maxMinor ||
        oldDelegate.selectedMonthKey != selectedMonthKey ||
        oldDelegate.heightProgress != heightProgress ||
        oldDelegate.activeColor != activeColor ||
        oldDelegate.inactiveColor != inactiveColor ||
        oldDelegate.emptyColor != emptyColor ||
        oldDelegate.gridColor != gridColor;
  }
}

class _CategorySlice {
  final String key;
  final String label;
  final int amountMinor;
  final Color color;

  const _CategorySlice({
    required this.key,
    required this.label,
    required this.amountMinor,
    required this.color,
  });
}

class _MonthBarDatum {
  final String monthKey;
  final int amountMinor;

  const _MonthBarDatum({
    required this.monthKey,
    required this.amountMinor,
  });
}

String _formatPercent(int value, int total) {
  if (total <= 0 || value <= 0) return '0%';
  final pct = (value / total) * 100;
  if (pct < 1) return '<1%';
  return '${pct.round()}%';
}
