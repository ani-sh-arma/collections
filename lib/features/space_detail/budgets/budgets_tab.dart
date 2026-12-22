import 'dart:async';

import 'package:collections/core/domain/domain.dart';
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/repositories/repositories.dart';
import 'package:collections/core/sync/sync_types.dart';
import 'package:collections/design/design.dart';
import 'package:collections/features/common/confirm_delete_dialog.dart';
import 'package:collections/features/common/date_labels.dart';
import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

/// Displays monthly and total spending budgets with animated progress bars.
class BudgetsTab extends StatefulWidget {
  final Space space;
  final Map<String, Category> categoriesById;
  final BudgetRepository budgetRepo;
  final bool trimZeroDecimals;
  final String? initialMonthKey;
  final ValueChanged<String>? onMonthKeyChanged;

  const BudgetsTab({
    super.key,
    required this.space,
    required this.categoriesById,
    required this.budgetRepo,
    this.trimZeroDecimals = true,
    this.initialMonthKey,
    this.onMonthKeyChanged,
  });

  @override
  State<BudgetsTab> createState() => _BudgetsTabState();
}

class _BudgetsTabState extends State<BudgetsTab> {
  final Set<String> _dismissedIds = <String>{};

  late String _monthKey;
  StreamSubscription<List<BudgetWithSpent>>? _budgetSub;
  StreamSubscription<bool>? _hasMonthlySub;
  List<BudgetWithSpent> _budgets = const [];
  bool _hasMonthlyBudgets = false;
  bool _loading = true;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _monthKey = widget.initialMonthKey ?? currentMonthKey();
    _subscribeMonthlyPresence();
    _subscribe();
  }

  @override
  void didUpdateWidget(covariant BudgetsTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.space.id != widget.space.id ||
        oldWidget.budgetRepo != widget.budgetRepo) {
      _dismissedIds.clear();
      _hasMonthlyBudgets = false;
      _loading = true;
      _error = null;
      _subscribeMonthlyPresence();
      _subscribe();
    }
  }

  @override
  void dispose() {
    _budgetSub?.cancel();
    _hasMonthlySub?.cancel();
    super.dispose();
  }

  void _subscribeMonthlyPresence() {
    _hasMonthlySub?.cancel();
    _hasMonthlySub =
        widget.budgetRepo.watchHasMonthlyBudgets(widget.space.id).listen(
      (hasMonthly) {
        if (!mounted || hasMonthly == _hasMonthlyBudgets) return;
        setState(() => _hasMonthlyBudgets = hasMonthly);
      },
      onError: (_) {},
    );
  }

  void _subscribe() {
    _budgetSub?.cancel();
    _budgetSub = widget.budgetRepo
        .watchBudgets(widget.space.id, monthKey: _monthKey)
        .listen(
          (items) {
            if (!mounted) return;
            final activeIds = {for (final item in items) item.budget.id};
            setState(() {
              _budgets = items;
              _loading = false;
              _error = null;
              _dismissedIds.removeWhere((id) => !activeIds.contains(id));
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
      _loading = true;
      _error = null;
    });
    widget.onMonthKeyChanged?.call(next);
    _subscribe();
  }

  void _showSnackBar(String message, {SnackBarAction? action}) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
        action: action,
      ),
    );
  }

  bool get _isReadOnly => widget.space.isLocked || widget.space.isArchived;

  Future<void> _openForm({Budget? existing}) async {
    if (_isReadOnly) {
      _showSnackBar(
        widget.space.isArchived
            ? 'This space is archived (read-only).'
            : 'Unlock this space to edit budgets.',
      );
      return;
    }
    await showBudgetFormSheet(
      context,
      space: widget.space,
      categoriesById: widget.categoriesById,
      currentMonthKey: _monthKey,
      existing: existing,
      budgetRepo: widget.budgetRepo,
      trimZeroDecimals: widget.trimZeroDecimals,
      onDeleted: (deleted) {
        if (!mounted) return;
        setState(() => _dismissedIds.add(deleted.id));
        _showSnackBar(
          'Budget deleted',
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () {
              unawaited(_restoreBudget(deleted));
            },
          ),
        );
      },
    );
  }

  Future<void> _handleDismiss(BudgetWithSpent item) async {
    final budget = item.budget;
    AppHaptics.light();
    setState(() => _dismissedIds.add(budget.id));

    try {
      await widget.budgetRepo.softDeleteBudget(budget.id);
      if (!mounted) return;
      _showSnackBar(
        'Budget deleted',
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () {
            unawaited(_restoreBudget(budget));
          },
        ),
      );
    } on SpaceLockedException {
      if (!mounted) return;
      setState(() => _dismissedIds.remove(budget.id));
      _showSnackBar('Unlock this space to edit budgets.');
    } catch (_) {
      if (!mounted) return;
      setState(() => _dismissedIds.remove(budget.id));
      _showSnackBar('Could not delete budget.');
    }
  }

  Future<void> _restoreBudget(Budget budget) async {
    try {
      await widget.budgetRepo.saveBudget(budget);
      if (!mounted) return;
      setState(() => _dismissedIds.remove(budget.id));
    } on SpaceLockedException {
      _showSnackBar('Unlock this space to restore budgets.');
    } catch (_) {
      _showSnackBar('Could not restore budget.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final visible = _budgets
        .where((item) => !_dismissedIds.contains(item.budget.id))
        .toList(growable: false);
    final isPersonal = widget.space.kind == SpaceKind.personal;
    final showMonthSwitcher = isPersonal ||
        _hasMonthlyBudgets ||
        visible.any((item) => item.budget.period == BudgetPeriod.monthly);

    return CustomScrollView(
      slivers: [
        if (showMonthSwitcher)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.md,
              AppSpacing.lg,
              AppSpacing.sm,
            ),
            sliver: SliverToBoxAdapter(
              child: _MonthSwitcher(
                monthKey: _monthKey,
                onPrevious: () => _shiftMonth(-1),
                onNext: () => _shiftMonth(1),
              ),
            ),
          )
        else
          const SliverToBoxAdapter(child: SizedBox(height: AppSpacing.md)),
        if (_loading)
          SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: CircularProgressIndicator(
                strokeWidth: 2.5,
                color: palette.accent,
              ),
            ),
          )
        else if (_error != null)
          SliverFillRemaining(
            hasScrollBody: false,
            child: ErrorRecoveryView(
              title: 'Could not load budgets',
              message: 'Try again in a moment.',
              onRetry: () {
                setState(() {
                  _loading = true;
                  _error = null;
                });
                _subscribe();
              },
            ),
          )
        else if (visible.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: EmptyStateView(
              icon: Icons.savings_outlined,
              title: 'No budgets yet',
              message: _isReadOnly
                  ? 'This space has no budgets set.'
                  : (isPersonal
                      ? 'Set a monthly or total limit to track your spending.'
                      : 'Set an overall or per-category spending cap for this space.'),
              actionLabel: _isReadOnly ? null : 'Add budget',
              onAction: _isReadOnly ? null : () => _openForm(),
            ),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.xs,
              AppSpacing.lg,
              96,
            ),
            sliver: SliverList(
              delegate: SliverChildBuilderDelegate(
                (context, index) {
                  final item = visible[index];
                  final budget = item.budget;
                  final category = budget.categoryId == null
                      ? null
                      : widget.categoriesById[budget.categoryId];

                  final card = _BudgetCard(
                    item: item,
                    category: category,
                    currencyCode: widget.space.currencyCode,
                    trimZeroDecimals: widget.trimZeroDecimals,
                    onTap: () => _openForm(existing: budget),
                  );

                  final row = _isReadOnly
                      ? card
                      : Dismissible(
                          key: ValueKey('budget_${budget.id}'),
                          direction: DismissDirection.endToStart,
                          confirmDismiss: (_) => showConfirmDeleteDialog(
                            context,
                            title: 'Delete budget?',
                            message:
                                'Delete the ${category?.name ?? 'overall'} budget?',
                          ),
                          onDismissed: (_) => _handleDismiss(item),
                          background: Container(
                            alignment: Alignment.centerRight,
                            padding: const EdgeInsets.only(
                              right: AppSpacing.xl,
                            ),
                            decoration: BoxDecoration(
                              color: palette.outflowSubtle,
                              borderRadius: AppRadii.mdBorder,
                            ),
                            child: Icon(
                              Icons.delete_outline_rounded,
                              color: palette.outflow,
                            ),
                          ),
                          child: card,
                        );

                  return Padding(
                    padding: const EdgeInsets.only(bottom: AppSpacing.md),
                    child: row,
                  );
                },
                childCount: visible.length,
              ),
            ),
          ),
      ],
    );
  }
}

class _MonthSwitcher extends StatelessWidget {
  final String monthKey;
  final VoidCallback onPrevious;
  final VoidCallback onNext;

  const _MonthSwitcher({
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

class _BudgetCard extends StatelessWidget {
  final BudgetWithSpent item;
  final Category? category;
  final String currencyCode;
  final bool trimZeroDecimals;
  final VoidCallback onTap;

  const _BudgetCard({
    required this.item,
    required this.category,
    required this.currencyCode,
    required this.trimZeroDecimals,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final budget = item.budget;
    final spentMinor = item.spentMinor;
    final limitMinor = budget.limitMinor;
    final remainingMinor = item.remainingMinor;

    final ratio = limitMinor <= 0
        ? (spentMinor > 0 ? 1.1 : 0.0)
        : spentMinor / limitMinor;
    final progress = ratio.clamp(0.0, 1.0);
    final barColor = ratio > 1.0
        ? palette.outflow
        : ratio >= 0.8
            ? palette.planned
            : palette.inflow;

    final spentText = Money(spentMinor, currencyCode).format(
      trimZeroDecimals: trimZeroDecimals,
    );
    final limitText = Money(limitMinor, currencyCode).format(
      trimZeroDecimals: trimZeroDecimals,
    );
    final remainingText = remainingMinor >= 0
        ? '${Money(remainingMinor, currencyCode).format(trimZeroDecimals: trimZeroDecimals)} left'
        : 'Over by ${Money(-remainingMinor, currencyCode).format(trimZeroDecimals: trimZeroDecimals)}';

    final title = budget.categoryId == null
        ? 'Overall budget'
        : (category?.name ?? 'Category');

    return TactilePressable(
      onTap: onTap,
      pressedScale: 0.99,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: palette.surface,
          borderRadius: AppRadii.mdBorder,
          border: Border.all(color: palette.hairline, width: 1),
        ),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  if (budget.categoryId != null)
                    SpaceBadge(
                      iconKey: category?.iconKey ?? 'category',
                      colorKey: category?.colorKey ?? 'slate',
                      size: 40,
                      iconSize: 20,
                      borderRadius: AppRadii.md,
                    )
                  else
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: palette.accentSubtle,
                        borderRadius: AppRadii.mdBorder,
                      ),
                      alignment: Alignment.center,
                      child: Icon(
                        Icons.account_balance_wallet_rounded,
                        size: 20,
                        color: palette.accent,
                      ),
                    ),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          budget.period == BudgetPeriod.monthly
                              ? 'Monthly'
                              : 'Total',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: palette.inkSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerRight,
                      child: Text(
                        '$spentText / $limitText',
                        style: AppTypography.amountSmall(palette).copyWith(
                          color: palette.inkPrimary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.md),
              ClipRRect(
                borderRadius: AppRadii.pillBorder,
                child: TweenAnimationBuilder<double>(
                  tween: Tween<double>(begin: 0, end: progress),
                  duration: AppMotion.effective(context, AppMotion.emphasized),
                  curve: AppMotion.easeOut,
                  builder: (context, value, _) {
                    return LinearProgressIndicator(
                      value: value,
                      minHeight: 8,
                      backgroundColor: palette.surfaceRaised,
                      valueColor: AlwaysStoppedAnimation<Color>(barColor),
                    );
                  },
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      remainingText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: remainingMinor < 0
                            ? palette.outflow
                            : palette.inkSecondary,
                        fontWeight: remainingMinor < 0
                            ? FontWeight.w600
                            : FontWeight.w400,
                      ),
                    ),
                  ),
                  if (limitMinor > 0)
                    Text(
                      '${(ratio * 100).round()}%',
                      style: AppTypography.amountSmall(palette).copyWith(
                        fontSize: 12,
                        color: remainingMinor < 0
                            ? palette.outflow
                            : palette.inkMuted,
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Opens a modal bottom sheet to create or edit a [Budget].
Future<bool?> showBudgetFormSheet(
  BuildContext context, {
  required Space space,
  required Map<String, Category> categoriesById,
  required String currentMonthKey,
  Budget? existing,
  required BudgetRepository budgetRepo,
  bool trimZeroDecimals = true,
  ValueChanged<Budget>? onDeleted,
}) {
  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (sheetContext) => _BudgetFormSheet(
      space: space,
      categoriesById: categoriesById,
      currentMonthKey: currentMonthKey,
      existing: existing,
      budgetRepo: budgetRepo,
      trimZeroDecimals: trimZeroDecimals,
      onDeleted: onDeleted,
    ),
  );
}

class _BudgetFormSheet extends StatefulWidget {
  final Space space;
  final Map<String, Category> categoriesById;
  final String currentMonthKey;
  final Budget? existing;
  final BudgetRepository budgetRepo;
  final bool trimZeroDecimals;
  final ValueChanged<Budget>? onDeleted;

  const _BudgetFormSheet({
    required this.space,
    required this.categoriesById,
    required this.currentMonthKey,
    this.existing,
    required this.budgetRepo,
    this.trimZeroDecimals = true,
    this.onDeleted,
  });

  @override
  State<_BudgetFormSheet> createState() => _BudgetFormSheetState();
}

class _BudgetFormSheetState extends State<_BudgetFormSheet> {
  static const _uuid = Uuid();

  late final TextEditingController _limitController;
  late final FocusNode _limitFocusNode;
  late String? _selectedCategoryId;
  late BudgetPeriod _period;

  bool _saving = false;
  String? _error;

  bool get _isEditing => widget.existing != null;
  CurrencyInfo get _currency => CurrencyInfo.of(widget.space.currencyCode);

  List<Category> get _expenseCategories {
    final existingCatId = widget.existing?.categoryId;
    final list = widget.categoriesById.values
        .where((c) => c.kind != CategoryKind.income || c.id == existingCatId)
        .toList();
    list.sort((a, b) {
      final pos = a.position.compareTo(b.position);
      return pos != 0 ? pos : a.name.compareTo(b.name);
    });
    return list;
  }

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _selectedCategoryId = existing?.categoryId;
    _period = existing?.period ??
        (widget.space.kind == SpaceKind.personal
            ? BudgetPeriod.monthly
            : BudgetPeriod.total);
    _limitController = TextEditingController(
      text: existing == null ? '' : _formatInitialAmount(existing.limitMinor),
    );
    _limitController.addListener(_onLimitChanged);
    _limitFocusNode = FocusNode();
    if (!_isEditing) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _limitFocusNode.canRequestFocus) {
          _limitFocusNode.requestFocus();
        }
      });
    }
  }

  @override
  void dispose() {
    _limitFocusNode.dispose();
    _limitController.removeListener(_onLimitChanged);
    _limitController.dispose();
    super.dispose();
  }

  String _formatInitialAmount(int limitMinor) {
    final digits = _currency.decimalDigits;
    if (digits == 0) return '$limitMinor';
    var divisor = 1;
    for (var i = 0; i < digits; i++) {
      divisor *= 10;
    }
    if (limitMinor % divisor == 0) {
      return '${limitMinor ~/ divisor}';
    }
    return (limitMinor / divisor).toStringAsFixed(digits);
  }

  void _onLimitChanged() {
    setState(() {
      if (_error != null) _error = null;
    });
  }

  int? get _parsedLimitMinor => ExpressionParser.evaluateToMinor(
        _limitController.text,
        decimalDigits: _currency.decimalDigits,
      );

  Future<void> _save() async {
    final limitMinor = _parsedLimitMinor;
    if (limitMinor == null || limitMinor <= 0) {
      setState(() => _error = 'Enter a valid limit greater than zero.');
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });

    final now = DateTime.now().millisecondsSinceEpoch;
    final existing = widget.existing;
    final budget = Budget(
      id: existing?.id ?? _uuid.v4(),
      spaceId: widget.space.id,
      categoryId: _selectedCategoryId,
      limitMinor: limitMinor,
      period: _period,
      monthKey: _period == BudgetPeriod.monthly ? existing?.monthKey : null,
      sync: existing?.sync ?? SyncMetadata.initial(nowMs: now),
    );

    try {
      await widget.budgetRepo.saveBudget(budget);
      unawaited(AppHaptics.medium());
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on SpaceLockedException {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'Unlock this space to edit budgets.';
      });
    } on DomainValidationException catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'Could not save budget.';
      });
    }
  }

  Future<void> _delete() async {
    final existing = widget.existing;
    if (existing == null) return;

    final palette = context.palette;
    final categoryName = existing.categoryId == null
        ? 'Overall budget'
        : (widget.categoriesById[existing.categoryId]?.name ?? 'this budget');

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete budget?'),
        content: Text(
          'Remove the budget for "$categoryName"? You can undo this right after deleting.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: palette.outflow,
              foregroundColor: palette.onOutflow,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      await widget.budgetRepo.softDeleteBudget(existing.id);
      unawaited(AppHaptics.light());
      if (!mounted) return;
      Navigator.of(context).pop(true);
      widget.onDeleted?.call(existing);
    } on SpaceLockedException {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'Unlock this space to edit budgets.';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'Could not delete budget.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final rawText = _limitController.text;
    final showPreview = ExpressionParser.isExpression(rawText);
    final previewMinor = showPreview ? _parsedLimitMinor : null;
    final categories = _expenseCategories;

    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          AppSpacing.lg,
          AppSpacing.xs,
          AppSpacing.lg,
          AppSpacing.lg + bottomInset,
        ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    _isEditing ? 'Edit budget' : 'Add budget',
                    style: theme.textTheme.titleLarge,
                  ),
                ),
                if (_isEditing &&
                    !widget.space.isLocked &&
                    !widget.space.isArchived)
                  IconButton(
                    tooltip: 'Delete budget',
                    onPressed: _saving ? null : _delete,
                    icon: Icon(
                      Icons.delete_outline_rounded,
                      color: palette.outflow,
                    ),
                  ),
                IconButton(
                  tooltip: 'Close',
                  onPressed:
                      _saving ? null : () => Navigator.of(context).pop(false),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            Text(
              'Period',
              style: theme.textTheme.labelLarge?.copyWith(
                color: palette.inkSecondary,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            SlidingSegmentedControl<BudgetPeriod>(
              options: const [
                SegmentOption(value: BudgetPeriod.monthly, label: 'Monthly'),
                SegmentOption(value: BudgetPeriod.total, label: 'Total'),
              ],
              selected: _period,
              onChanged: (next) => setState(() => _period = next),
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              _period == BudgetPeriod.monthly
                  ? 'Repeats every month, including ${formatMonthKey(widget.currentMonthKey)}.'
                  : 'Tracks total spending across all dates in this space.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: palette.inkMuted,
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            Text(
              'Limit amount',
              style: theme.textTheme.labelLarge?.copyWith(
                color: palette.inkSecondary,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            TextField(
              controller: _limitController,
              focusNode: _limitFocusNode,
              keyboardType: TextInputType.text,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) {
                if (!_saving) _save();
              },
              style: AppTypography.amountLarge(palette),
              decoration: InputDecoration(
                prefixText: '${_currency.symbol} ',
                prefixStyle: AppTypography.amountLarge(palette).copyWith(
                  color: palette.inkSecondary,
                ),
                hintText: '5000 or 3000 + 2000',
              ),
            ),
            if (showPreview) ...[
              const SizedBox(height: AppSpacing.xs),
              Text(
                previewMinor != null && previewMinor > 0
                    ? '= ${Money(previewMinor, widget.space.currencyCode).format(trimZeroDecimals: widget.trimZeroDecimals)}'
                    : 'Incomplete expression',
                style: AppTypography.amountSmall(palette).copyWith(
                  color: previewMinor != null && previewMinor > 0
                      ? palette.accent
                      : palette.inkMuted,
                ),
              ),
            ],
            const SizedBox(height: AppSpacing.lg),
            Text(
              'Category',
              style: theme.textTheme.labelLarge?.copyWith(
                color: palette.inkSecondary,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: [
                ChoiceChip(
                  label: const Text('Overall'),
                  avatar: Icon(
                    Icons.account_balance_wallet_rounded,
                    size: 16,
                    color: _selectedCategoryId == null
                        ? palette.accent
                        : palette.inkSecondary,
                  ),
                  selected: _selectedCategoryId == null,
                  onSelected: (_) => setState(() => _selectedCategoryId = null),
                ),
                for (final category in categories)
                  ChoiceChip(
                    label: Text(category.name),
                    avatar: Icon(
                      AppIcons.forKey(category.iconKey),
                      size: 16,
                      color: _selectedCategoryId == category.id
                          ? palette.accent
                          : palette.tintFor(category.colorKey).foreground,
                    ),
                    selected: _selectedCategoryId == category.id,
                    onSelected: (_) =>
                        setState(() => _selectedCategoryId = category.id),
                  ),
              ],
            ),
            if (_error != null) ...[
              const SizedBox(height: AppSpacing.md),
              Text(
                _error!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: palette.outflow,
                ),
              ),
            ],
            const SizedBox(height: AppSpacing.xl),
            FilledButton(
              onPressed: _saving ? null : _save,
              child: Text(_saving ? 'Saving...' : 'Save budget'),
            ),
          ],
        ),
      ),
    ),
    );
  }
}
