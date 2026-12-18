import 'dart:async';

import 'package:collections/core/domain/domain.dart';
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/repositories/repositories.dart';
import 'package:collections/design/design.dart';
import 'package:collections/features/common/date_labels.dart';
import 'package:collections/features/common/enum_labels.dart';
import 'package:collections/features/common/transaction_tile.dart';
import 'package:collections/features/quick_add/quick_add.dart';
import 'package:flutter/material.dart';

/// Displays the searchable, day-grouped ledger activity for a [Space].
class ActivityTab extends StatefulWidget {
  final Space space;
  final Map<String, Category> categoriesById;
  final Map<String, String> personNames;
  final TransactionRepository transactionRepo;
  final bool trimZeroDecimals;

  const ActivityTab({
    super.key,
    required this.space,
    required this.categoriesById,
    required this.personNames,
    required this.transactionRepo,
    this.trimZeroDecimals = true,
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

  List<TransactionWithDetails> _visibleTransactions() {
    final needle = _query.trim().toLowerCase();
    return _transactions.where((details) {
      final tx = details.transaction;
      if (_dismissedIds.contains(tx.id)) return false;
      if (needle.isEmpty) return true;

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

  Future<void> _handleTap(TransactionWithDetails details) async {
    if (widget.space.isLocked) {
      _showSnackBar('Unlock this space to edit entries.');
      return;
    }
    await showQuickAddExpenseSheet(context, existing: details);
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

  Future<void> _openAddExpense() async {
    if (widget.space.isLocked) {
      _showSnackBar('Unlock this space to add entries.');
      return;
    }
    await showQuickAddExpenseSheet(context, initialSpaceId: widget.space.id);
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

    final visible = _visibleTransactions();
    final showSearch = _transactions.isNotEmpty || _query.isNotEmpty;

    var spentMinor = 0;
    var incomeMinor = 0;
    for (final details in visible) {
      final tx = details.transaction;
      if (tx.type == TransactionType.expense ||
          tx.type == TransactionType.poolOut) {
        spentMinor += tx.amountMinor;
      } else if (tx.type == TransactionType.income) {
        incomeMinor += tx.amountMinor;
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
              entryCount: visible.length,
              trimZeroDecimals: widget.trimZeroDecimals,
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
          ),
        if (_transactions.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: EmptyStateView(
              icon: Icons.receipt_long_rounded,
              title: 'No activity yet',
              message: widget.space.isLocked
                  ? 'This space has no entries.'
                  : 'Add an entry to start tracking this space.',
              actionLabel: widget.space.isLocked ? null : 'Add expense',
              onAction: widget.space.isLocked ? null : _openAddExpense,
            ),
          )
        else if (visible.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: EmptyStateView(
              icon: Icons.search_off_rounded,
              title: 'No matching entries',
              message: 'Try a different search term.',
              actionLabel: 'Clear search',
              onAction: () => _searchController.clear(),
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

                  final row = widget.space.isLocked
                      ? tile
                      : Dismissible(
                          key: ValueKey('activity_tx_${tx.id}'),
                          direction: DismissDirection.endToStart,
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
  final int entryCount;
  final bool trimZeroDecimals;

  const _ActivitySummaryCard({
    required this.space,
    required this.spentMinor,
    required this.incomeMinor,
    required this.entryCount,
    required this.trimZeroDecimals,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final isPersonal = space.kind == SpaceKind.personal;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: AppRadii.mdBorder,
        border: Border.all(color: palette.hairline, width: 1),
      ),
      child: IntrinsicHeight(
        child: Row(
          children: [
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
                      isPersonal ? 'Spent' : 'Total spent',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: palette.inkSecondary,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: AnimatedAmount(
                        money: Money(spentMinor, space.currencyCode),
                        trimZeroDecimals: trimZeroDecimals,
                        style: AppTypography.amountLarge(palette),
                        color: palette.inkPrimary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            VerticalDivider(width: 1, thickness: 1, color: palette.hairline),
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
                              money: Money(incomeMinor, space.currencyCode),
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
    );
  }
}

class _DayGroup {
  final String label;
  final List<TransactionWithDetails> items;

  _DayGroup({required this.label, required this.items});
}
