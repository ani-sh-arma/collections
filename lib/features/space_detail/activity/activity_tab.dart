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
    final showSearch = active.isNotEmpty || _query.isNotEmpty;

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

class _DayGroup {
  final String label;
  final List<TransactionWithDetails> items;

  _DayGroup({required this.label, required this.items});
}
