import 'dart:async';

import 'package:collections/core/database/seed.dart' as seed show selfPersonId;
import 'package:collections/core/domain/domain.dart';
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/repositories/repositories.dart';
import 'package:collections/design/design.dart';
import 'package:collections/features/common/confirm_delete_dialog.dart';
import 'package:collections/features/common/date_labels.dart';
import 'package:collections/features/common/enum_labels.dart';
import 'package:collections/features/common/self_display_name.dart';
import 'package:collections/features/common/transaction_tile.dart';
import 'package:collections/features/quick_add/quick_add.dart';
import 'package:flutter/material.dart';

import 'activity_filter.dart';
import 'activity_filter_sheet.dart';

/// Displays the searchable, day-grouped ledger activity for a [Space].
class ActivityTab extends StatefulWidget {
  final Space space;
  final Map<String, Category> categoriesById;
  final Map<String, String> personNames;
  final TransactionRepository transactionRepo;
  final String selfPersonId;
  final int sheetCollectedMinor;
  final bool trimZeroDecimals;
  final Future<void> Function(TransactionWithDetails? existing)? onOpenQuickAdd;

  const ActivityTab({
    super.key,
    required this.space,
    required this.categoriesById,
    required this.personNames,
    required this.transactionRepo,
    this.selfPersonId = seed.selfPersonId,
    this.sheetCollectedMinor = 0,
    this.trimZeroDecimals = true,
    this.onOpenQuickAdd,
  });

  @override
  State<ActivityTab> createState() => _ActivityTabState();
}

class _ActivityTabState extends State<ActivityTab> {
  final TextEditingController _searchController = TextEditingController();
  final Set<String> _dismissedIds = <String>{};

  StreamSubscription<List<TransactionWithDetails>>? _txSub;
  List<TransactionWithDetails> _transactions = const [];
  bool _loading = true;
  Object? _error;
  String _query = '';
  ActivityFilter _filter = const ActivityFilter();

  @override
  void initState() {
    super.initState();
    _searchController.addListener(_onSearchChanged);
    _subscribe();
  }

  @override
  void didUpdateWidget(covariant ActivityTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.space.id != widget.space.id ||
        oldWidget.transactionRepo != widget.transactionRepo) {
      if (oldWidget.space.id != widget.space.id) {
        _searchController.clear();
        _query = '';
        _filter = const ActivityFilter();
      }
      _dismissedIds.clear();
      _loading = true;
      _error = null;
      _subscribe();
    }
  }

  @override
  void dispose() {
    _txSub?.cancel();
    _searchController.removeListener(_onSearchChanged);
    _searchController.dispose();
    super.dispose();
  }

  void _onSearchChanged() {
    final next = _searchController.text;
    if (next == _query) return;
    setState(() => _query = next);
  }

  void _subscribe() {
    _txSub?.cancel();
    _txSub = widget.transactionRepo
        .watchSpaceTransactions(widget.space.id)
        .listen(
          (items) {
            if (!mounted) return;
            final activeIds = {
              for (final item in items) item.transaction.id,
            };
            setState(() {
              _transactions = items;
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

  bool _matchesSearch(TransactionWithDetails details, String needle) {
    final tx = details.transaction;
    if (tx.title.toLowerCase().contains(needle)) return true;
    if (tx.note?.toLowerCase().contains(needle) ?? false) return true;
    if (tx.paymentMethod.label.toLowerCase().contains(needle)) return true;

    final category = widget.categoriesById[tx.categoryId];
    if (category != null && category.name.toLowerCase().contains(needle)) {
      return true;
    }

    for (final payment in details.payments) {
      final name = widget.personNames[payment.personId];
      if (name != null && name.toLowerCase().contains(needle)) return true;
    }
    for (final split in details.splits) {
      final name = widget.personNames[split.personId];
      if (name != null && name.toLowerCase().contains(needle)) return true;
    }
    return false;
  }

  List<TransactionWithDetails> _visibleTransactions({DateTime? now}) {
    final needle = _query.trim().toLowerCase();
    final refNow = now ?? DateTime.now();
    return _transactions.where((details) {
      final tx = details.transaction;
      if (_dismissedIds.contains(tx.id)) return false;
      if (_filter.isNotEmpty && !_filter.matches(details, now: refNow)) {
        return false;
      }
      if (needle.isEmpty) return true;
      return _matchesSearch(details, needle);
    }).toList(growable: false);
  }

  List<_DayGroup> _groupByDay(List<TransactionWithDetails> items) {
    final groups = <_DayGroup>[];
    String? lastLabel;
    final now = DateTime.now();

    for (final item in items) {
      final label = formatRelativeDay(item.transaction.occurredAtMs, now: now);
      if (label != lastLabel) {
        groups.add(_DayGroup(label: label, items: [item]));
        lastLabel = label;
      } else {
        groups.last.items.add(item);
      }
    }
    return groups;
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

  String get _readOnlyMessage => widget.space.isArchived
      ? 'This space is archived (read-only).'
      : 'Unlock this space to edit entries.';

  Future<void> _handleTap(TransactionWithDetails details) async {
    if (_isReadOnly) {
      _showSnackBar(_readOnlyMessage);
      return;
    }
    if (widget.onOpenQuickAdd != null) {
      await widget.onOpenQuickAdd!(details);
    } else {
      await showQuickAddExpenseSheet(context, existing: details);
    }
  }

  Future<void> _handleDismiss(TransactionWithDetails details) async {
    final txId = details.transaction.id;
    AppHaptics.light();
    setState(() => _dismissedIds.add(txId));

    try {
      await widget.transactionRepo.softDeleteTransaction(txId);
      if (!mounted) return;
      _showSnackBar(
        'Entry deleted',
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () {
            unawaited(_restoreTransaction(txId));
          },
        ),
      );
    } on SpaceLockedException {
      if (!mounted) return;
      setState(() => _dismissedIds.remove(txId));
      _showSnackBar('Unlock this space to edit entries.');
    } catch (_) {
      if (!mounted) return;
      setState(() => _dismissedIds.remove(txId));
      _showSnackBar('Could not delete entry.');
    }
  }

  Future<void> _restoreTransaction(String txId) async {
    try {
      await widget.transactionRepo.restoreTransaction(txId);
      if (!mounted) return;
      setState(() => _dismissedIds.remove(txId));
    } on SpaceLockedException {
      _showSnackBar('Unlock this space to restore entries.');
    } catch (_) {
      _showSnackBar('Could not restore entry.');
    }
  }

  Future<void> _openFilterSheet(List<TransactionWithDetails> active) async {
    FocusScope.of(context).unfocus();
    final needle = _query.trim().toLowerCase();
    final next = await showActivityFilterSheet(
      context,
      initialFilter: _filter,
      transactions: active,
      space: widget.space,
      categoriesById: widget.categoriesById,
      personNames: widget.personNames,
      trimZeroDecimals: widget.trimZeroDecimals,
      searchMatcher: needle.isEmpty
          ? null
          : (details) => _matchesSearch(details, needle),
    );
    if (!mounted || next == null) return;
    setState(() => _filter = next);
  }

  void _clearAllFiltersAndSearch() {
    AppHaptics.selection();
    _searchController.clear();
    setState(() {
      _query = '';
      _filter = const ActivityFilter();
    });
  }

  void _clearFiltersOnly() {
    AppHaptics.selection();
    setState(() => _filter = const ActivityFilter());
  }

  String _personLabel(String personId) {
    final name = widget.personNames[personId]?.trim();
    return (name != null && name.isNotEmpty) ? name : 'Member';
  }

  List<_ActiveFilterChipData> _buildActiveFilterChips(
    List<TransactionWithDetails> active,
  ) {
    final chips = <_ActiveFilterChipData>[];
    void openSheet() => _openFilterSheet(active);

    for (final type in _filter.types) {
      chips.add(
        _ActiveFilterChipData(
          label: type.filterLabel,
          onTap: openSheet,
          onRemove: () {
            AppHaptics.selection();
            final next = Set<TransactionType>.of(_filter.types)..remove(type);
            setState(() => _filter = _filter.copyWith(types: next));
          },
        ),
      );
    }

    for (final categoryId in _filter.categoryIds) {
      final label = categoryId == uncategorizedFilterKey
          ? 'Uncategorized'
          : (widget.categoriesById[categoryId]?.name ?? 'Category');
      chips.add(
        _ActiveFilterChipData(
          label: label,
          onTap: openSheet,
          onRemove: () {
            AppHaptics.selection();
            final next = Set<String>.of(_filter.categoryIds)
              ..remove(categoryId);
            setState(() => _filter = _filter.copyWith(categoryIds: next));
          },
        ),
      );
    }

    for (final personId in _filter.paidByPersonIds) {
      chips.add(
        _ActiveFilterChipData(
          label: 'Paid: ${_personLabel(personId)}',
          onTap: openSheet,
          onRemove: () {
            AppHaptics.selection();
            final next = Set<String>.of(_filter.paidByPersonIds)
              ..remove(personId);
            setState(() => _filter = _filter.copyWith(paidByPersonIds: next));
          },
        ),
      );
    }

    for (final personId in _filter.participantPersonIds) {
      chips.add(
        _ActiveFilterChipData(
          label: 'With: ${_personLabel(personId)}',
          onTap: openSheet,
          onRemove: () {
            AppHaptics.selection();
            final next = Set<String>.of(_filter.participantPersonIds)
              ..remove(personId);
            setState(
              () => _filter = _filter.copyWith(participantPersonIds: next),
            );
          },
        ),
      );
    }

    for (final method in _filter.paymentMethods) {
      chips.add(
        _ActiveFilterChipData(
          label: method.label,
          onTap: openSheet,
          onRemove: () {
            AppHaptics.selection();
            final next = Set<PaymentMethod>.of(_filter.paymentMethods)
              ..remove(method);
            setState(() => _filter = _filter.copyWith(paymentMethods: next));
          },
        ),
      );
    }

    for (final mode in _filter.splitModes) {
      chips.add(
        _ActiveFilterChipData(
          label: mode.label,
          onTap: openSheet,
          onRemove: () {
            AppHaptics.selection();
            final next = Set<SplitMode>.of(_filter.splitModes)..remove(mode);
            setState(() => _filter = _filter.copyWith(splitModes: next));
          },
        ),
      );
    }

    if (_filter.hasDateFilter) {
      final dateLabel = _filter.datePreset == ActivityDatePreset.custom
          ? formatCustomDateRange(
              _filter.customStartDate,
              _filter.customEndDate,
            )
          : _filter.datePreset.label;
      chips.add(
        _ActiveFilterChipData(
          label: dateLabel,
          onTap: openSheet,
          onRemove: () {
            AppHaptics.selection();
            setState(() => _filter = _filter.copyWith(clearDateRange: true));
          },
        ),
      );
    }

    if (_filter.hasAmountFilter) {
      chips.add(
        _ActiveFilterChipData(
          label: formatAmountFilterLabel(
            minAmountMinor: _filter.minAmountMinor,
            maxAmountMinor: _filter.maxAmountMinor,
            currencyCode: widget.space.currencyCode,
            trimZeroDecimals: widget.trimZeroDecimals,
          ),
          onTap: openSheet,
          onRemove: () {
            AppHaptics.selection();
            setState(
              () => _filter = _filter.copyWith(
                clearMinAmount: true,
                clearMaxAmount: true,
              ),
            );
          },
        ),
      );
    }

    return chips;
  }

  Future<void> _openAddExpense() async {
    if (_isReadOnly) {
      _showSnackBar(
        widget.space.isArchived
            ? 'This space is archived (read-only).'
            : 'Unlock this space to add entries.',
      );
      return;
    }
    if (widget.onOpenQuickAdd != null) {
      await widget.onOpenQuickAdd!(null);
    } else {
      await showQuickAddExpenseSheet(context, initialSpaceId: widget.space.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);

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
        title: 'Could not load activity',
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

    final active = _transactions
        .where((details) => !_dismissedIds.contains(details.transaction.id))
        .toList(growable: false);
    final visible = _visibleTransactions();
    final hasSearch = _query.trim().isNotEmpty;
    final hasFilter = _filter.isNotEmpty;
    final isFiltered = hasSearch || hasFilter;
    final showSearch = active.isNotEmpty || _query.isNotEmpty || hasFilter;
    final activeChips =
        hasFilter ? _buildActiveFilterChips(active) : const <_ActiveFilterChipData>[];

    var spentMinor = 0;
    var incomeMinor = 0;
    var poolCollectedMinor =
        widget.space.enabledModules.contains(SpaceModule.sheet)
            ? widget.sheetCollectedMinor
            : 0;
    var poolSpentMinor = 0;
    var yourShareMinor = 0;
    var youPaidMinor = 0;
    for (final details in active) {
      final tx = details.transaction;
      if (tx.type == TransactionType.poolIn) {
        poolCollectedMinor += tx.amountMinor;
      } else if (tx.type == TransactionType.poolOut) {
        poolSpentMinor += tx.amountMinor;
      }
    }
    for (final details in visible) {
      final tx = details.transaction;
      if (tx.type == TransactionType.expense ||
          tx.type == TransactionType.poolOut) {
        spentMinor += tx.amountMinor;
      } else if (tx.type == TransactionType.income) {
        incomeMinor += tx.amountMinor;
      }
      if (tx.type == TransactionType.expense ||
          tx.type == TransactionType.iou) {
        for (final split in details.splits) {
          if (split.personId == widget.selfPersonId) {
            yourShareMinor += split.shareMinor;
          }
        }
        for (final payment in details.payments) {
          if (payment.personId == widget.selfPersonId) {
            youPaidMinor += payment.amountMinor;
          }
        }
      }
    }

    final groups = _groupByDay(visible);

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
            child: _ActivitySummaryCard(
              space: widget.space,
              spentMinor: spentMinor,
              incomeMinor: incomeMinor,
              yourShareMinor: yourShareMinor,
              youPaidMinor: youPaidMinor,
              poolCollectedMinor: poolCollectedMinor,
              poolSpentMinor: poolSpentMinor,
              entryCount: visible.length,
              totalEntryCount: active.length,
              isFiltered: isFiltered,
              trimZeroDecimals: widget.trimZeroDecimals,
              selfName: widget.personNames[widget.selfPersonId],
            ),
          ),
        ),
        if (showSearch)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.xs,
              AppSpacing.lg,
              AppSpacing.sm,
            ),
            sliver: SliverToBoxAdapter(
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _searchController,
                      textInputAction: TextInputAction.search,
                      decoration: InputDecoration(
                        hintText: 'Search activity',
                        prefixIcon: const Icon(Icons.search_rounded, size: 20),
                        suffixIcon: _query.isEmpty
                            ? null
                            : IconButton(
                                tooltip: 'Clear search',
                                icon: const Icon(Icons.close_rounded, size: 18),
                                onPressed: () {
                                  _searchController.clear();
                                  FocusScope.of(context).unfocus();
                                },
                              ),
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  _FilterButton(
                    key: const Key('activity_filter_button'),
                    activeCount: _filter.activeCriteriaCount,
                    onTap: () => _openFilterSheet(active),
                  ),
                ],
              ),
            ),
          ),
        if (activeChips.isNotEmpty)
          SliverToBoxAdapter(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                0,
                AppSpacing.lg,
                AppSpacing.sm,
              ),
              child: Row(
                children: [
                  for (final chip in activeChips) ...[
                    InputChip(
                      label: Text(chip.label),
                      selected: true,
                      showCheckmark: false,
                      deleteIcon: Icon(
                        Icons.close_rounded,
                        size: 16,
                        color: palette.accent,
                      ),
                      deleteButtonTooltipMessage: 'Remove ${chip.label}',
                      onPressed: chip.onTap,
                      onDeleted: chip.onRemove,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      visualDensity: VisualDensity.compact,
                    ),
                    const SizedBox(width: AppSpacing.sm),
                  ],
                  ActionChip(
                    key: const Key('activity_filter_clear_all_chip'),
                    label: const Text('Clear all'),
                    onPressed: _clearFiltersOnly,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    visualDensity: VisualDensity.compact,
                    side: BorderSide(color: palette.hairline),
                    backgroundColor: palette.surface,
                    labelStyle: theme.textTheme.labelMedium?.copyWith(
                      color: palette.inkSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        if (active.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: EmptyStateView(
              icon: Icons.receipt_long_rounded,
              title: 'No activity yet',
              message: _isReadOnly
                  ? 'This space has no entries.'
                  : 'Add an entry to start tracking this space.',
              actionLabel: _isReadOnly ? null : 'Add expense',
              onAction: _isReadOnly ? null : _openAddExpense,
            ),
          )
        else if (visible.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: EmptyStateView(
              icon: hasFilter ? Icons.filter_list_off_rounded : Icons.search_off_rounded,
              title: 'No matching entries',
              message: hasFilter && hasSearch
                  ? 'Try adjusting your search or filters.'
                  : hasFilter
                      ? 'No entries match the active filters.'
                      : 'Try a different search term.',
              actionLabel: hasFilter && hasSearch
                  ? 'Clear all'
                  : hasFilter
                      ? 'Clear filters'
                      : 'Clear search',
              onAction: hasFilter && hasSearch
                  ? _clearAllFiltersAndSearch
                  : hasFilter
                      ? _clearFiltersOnly
                      : () => _searchController.clear(),
            ),
          )
        else
          for (final group in groups) ...[
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                AppSpacing.md,
                AppSpacing.lg,
                AppSpacing.xs,
              ),
              sliver: SliverToBoxAdapter(
                child: Text(
                  group.label,
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: palette.inkSecondary,
                  ),
                ),
              ),
            ),
            SliverList(
              delegate: SliverChildBuilderDelegate(
                (context, index) {
                  final details = group.items[index];
                  final tx = details.transaction;
                  final tile = TransactionTile(
                    details: details,
                    category: widget.categoriesById[tx.categoryId],
                    personNames: widget.personNames,
                    trimZeroDecimals: widget.trimZeroDecimals,
                    onTap: () => _handleTap(details),
                  );

                  final row = _isReadOnly
                      ? tile
                      : Dismissible(
                          key: ValueKey('activity_tx_${tx.id}'),
                          direction: DismissDirection.endToStart,
                          confirmDismiss: (_) => showConfirmDeleteDialog(
                            context,
                            title: 'Delete entry?',
                            message:
                                'Delete "${tx.title}" (${Money(tx.amountMinor, tx.currencyCode).format(trimZeroDecimals: widget.trimZeroDecimals)})? You can restore it from Trash.',
                          ),
                          onDismissed: (_) => _handleDismiss(details),
                          background: Container(
                            alignment: Alignment.centerRight,
                            padding: const EdgeInsets.only(
                              right: AppSpacing.xl,
                            ),
                            color: palette.outflowSubtle,
                            child: Icon(
                              Icons.delete_outline_rounded,
                              color: palette.outflow,
                            ),
                          ),
                          child: tile,
                        );

                  final isLastInGroup = index == group.items.length - 1;
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      row,
                      if (!isLastInGroup)
                        const Divider(
                          indent: AppSpacing.lg + 40 + AppSpacing.md,
                          endIndent: AppSpacing.lg,
                        ),
                    ],
                  );
                },
                childCount: group.items.length,
              ),
            ),
          ],
        const SliverToBoxAdapter(child: SizedBox(height: 96)),
      ],
    );
  }
}

class _ActivitySummaryCard extends StatelessWidget {
  final Space space;
  final int spentMinor;
  final int incomeMinor;
  final int yourShareMinor;
  final int youPaidMinor;
  final int poolCollectedMinor;
  final int poolSpentMinor;
  final int entryCount;
  final int? totalEntryCount;
  final bool isFiltered;
  final bool trimZeroDecimals;
  final String? selfName;

  const _ActivitySummaryCard({
    required this.space,
    required this.spentMinor,
    required this.incomeMinor,
    required this.yourShareMinor,
    required this.youPaidMinor,
    required this.poolCollectedMinor,
    required this.poolSpentMinor,
    required this.entryCount,
    this.totalEntryCount,
    this.isFiltered = false,
    required this.trimZeroDecimals,
    this.selfName,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final isPersonal = space.kind == SpaceKind.personal;
    final isSplit = space.kind == SpaceKind.split;
    final hasPool = poolCollectedMinor > 0 || poolSpentMinor > 0;
    final poolRemainingMinor = poolCollectedMinor - poolSpentMinor;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: AppRadii.mdBorder,
        border: Border.all(color: palette.hairline, width: 1),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (isFiltered && totalEntryCount != null) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                AppSpacing.sm,
                AppSpacing.lg,
                AppSpacing.sm,
              ),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.sm,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: palette.accentSubtle,
                      borderRadius: AppRadii.pillBorder,
                    ),
                    child: Text(
                      'Filtered',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: palette.accent,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Text(
                    'Showing $entryCount of $totalEntryCount',
                    style: theme.textTheme.labelSmall?.tabular.copyWith(
                      color: palette.inkSecondary,
                    ),
                  ),
                ],
              ),
            ),
            Divider(height: 1, thickness: 1, color: palette.hairline),
          ],
          if (isSplit) ...[
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.lg,
                vertical: AppSpacing.md,
              ),
              child: _SummaryMetricCell(
                label: 'Total spent',
                money: Money(spentMinor, space.currencyCode),
                color: palette.inkPrimary,
                style: AppTypography.amountLarge(palette),
                trimZeroDecimals: trimZeroDecimals,
              ),
            ),
            Divider(height: 1, thickness: 1, color: palette.hairline),
            IntrinsicHeight(
              child: Row(
                children: [
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.lg,
                        vertical: AppSpacing.md,
                      ),
                      child: _SummaryMetricCell(
                        label: selfShareLabel(selfName),
                        money: Money(yourShareMinor, space.currencyCode),
                        color: palette.inkPrimary,
                        style: AppTypography.amountBody(palette),
                        trimZeroDecimals: trimZeroDecimals,
                      ),
                    ),
                  ),
                  VerticalDivider(
                    width: 1,
                    thickness: 1,
                    color: palette.hairline,
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.lg,
                        vertical: AppSpacing.md,
                      ),
                      child: _SummaryMetricCell(
                        label: selfPaidLabel(selfName),
                        money: Money(youPaidMinor, space.currencyCode),
                        color: palette.inflow,
                        style: AppTypography.amountBody(palette),
                        trimZeroDecimals: trimZeroDecimals,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ] else
            IntrinsicHeight(
              child: Row(
                children: [
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.lg,
                        vertical: AppSpacing.md,
                      ),
                      child: _SummaryMetricCell(
                        label: isPersonal ? 'Spent' : 'Total spent',
                        money: Money(spentMinor, space.currencyCode),
                        color: palette.inkPrimary,
                        style: AppTypography.amountLarge(palette),
                        trimZeroDecimals: trimZeroDecimals,
                      ),
                    ),
                  ),
                  VerticalDivider(
                    width: 1,
                    thickness: 1,
                    color: palette.hairline,
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.lg,
                        vertical: AppSpacing.md,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            isPersonal ? 'Income' : 'Entries',
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: palette.inkSecondary,
                            ),
                          ),
                          const SizedBox(height: AppSpacing.xs),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: isPersonal
                                ? AnimatedAmount(
                                    money: Money(
                                      incomeMinor,
                                      space.currencyCode,
                                    ),
                                    trimZeroDecimals: trimZeroDecimals,
                                    style: AppTypography.amountLarge(palette),
                                    color: palette.inflow,
                                  )
                                : AnimatedAmount.text(
                                    '$entryCount',
                                    style: AppTypography.amountLarge(palette),
                                    color: palette.inkPrimary,
                                  ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (hasPool) ...[
            Divider(height: 1, thickness: 1, color: palette.hairline),
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.lg,
                vertical: AppSpacing.sm + 2,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Pool remaining',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: palette.inkSecondary,
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerRight,
                      child: AnimatedAmount(
                        money: Money(poolRemainingMinor, space.currencyCode),
                        trimZeroDecimals: trimZeroDecimals,
                        style: AppTypography.amountBody(palette),
                        color: poolRemainingMinor >= 0
                            ? palette.inflow
                            : palette.outflow,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _SummaryMetricCell extends StatelessWidget {
  final String label;
  final Money money;
  final Color color;
  final TextStyle style;
  final bool trimZeroDecimals;

  const _SummaryMetricCell({
    required this.label,
    required this.money,
    required this.color,
    required this.style,
    required this.trimZeroDecimals,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: theme.textTheme.labelMedium?.copyWith(
            color: palette.inkSecondary,
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: AnimatedAmount(
            money: money,
            trimZeroDecimals: trimZeroDecimals,
            style: style,
            color: color,
          ),
        ),
      ],
    );
  }
}

class _FilterButton extends StatelessWidget {
  final int activeCount;
  final VoidCallback onTap;

  const _FilterButton({
    super.key,
    required this.activeCount,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final hasActive = activeCount > 0;
    final tooltip = hasActive
        ? 'Filters ($activeCount active)'
        : 'Filter activity';

    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        label: tooltip,
        child: TactilePressable(
          onTap: onTap,
          haptic: true,
          child: SizedBox(
            width: 48,
            height: 48,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: hasActive
                          ? palette.accentSubtle
                          : palette.surfaceRaised,
                      borderRadius: AppRadii.mdBorder,
                      border: Border.all(
                        color: hasActive
                            ? palette.accent.withValues(alpha: 0.5)
                            : palette.hairline,
                        width: 1,
                      ),
                    ),
                    child: Icon(
                      Icons.tune_rounded,
                      size: 20,
                      color: hasActive ? palette.accent : palette.inkSecondary,
                    ),
                  ),
                ),
                if (hasActive)
                  Positioned(
                    top: -4,
                    right: -4,
                    child: Container(
                      constraints: const BoxConstraints(
                        minWidth: 18,
                        minHeight: 18,
                      ),
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      decoration: BoxDecoration(
                        color: palette.accent,
                        borderRadius: AppRadii.pillBorder,
                        border: Border.all(
                          color: palette.canvas,
                          width: 1.5,
                        ),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        '$activeCount',
                        style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          height: 1.0,
                        ).tabular.copyWith(color: palette.onAccent),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ActiveFilterChipData {
  final String label;
  final VoidCallback onTap;
  final VoidCallback onRemove;

  const _ActiveFilterChipData({
    required this.label,
    required this.onTap,
    required this.onRemove,
  });
}

class _DayGroup {
  final String label;
  final List<TransactionWithDetails> items;

  _DayGroup({required this.label, required this.items});
}
