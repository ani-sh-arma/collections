import 'dart:async';

import 'package:collections/core/database/seed.dart' as seed show selfPersonId;
import 'package:collections/core/domain/domain.dart';
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/repositories/repositories.dart';
import 'package:collections/core/sync/sync_types.dart';
import 'package:collections/design/design.dart';
import 'package:collections/features/common/confirm_delete_dialog.dart';
import 'package:collections/features/common/date_labels.dart';
import 'package:collections/features/common/enum_labels.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'balance_details_page.dart';
import 'balance_summary_formatter.dart';
import 'compare_expenses_page.dart';
import 'person_space_expenses_page.dart';
import 'space_settle_sheet.dart';

/// Displays pool funds, simplified debt transfers, member balances, and
/// settlement history for a [Space], with navigation to [BalanceDetailsPage].
class BalancesTab extends StatefulWidget {
  final Space space;
  final Map<String, Person> peopleById;
  final Map<String, Category> categoriesById;
  final List<Person> members;
  final SettlementRepository settlementRepo;
  final TransactionRepository transactionRepo;
  final String selfPersonId;
  final int sheetCollectedMinor;
  final bool trimZeroDecimals;
  final Future<void> Function(TransactionType type)? onAddPoolTransaction;

  const BalancesTab({
    super.key,
    required this.space,
    required this.peopleById,
    this.categoriesById = const {},
    this.members = const [],
    required this.settlementRepo,
    required this.transactionRepo,
    this.selfPersonId = seed.selfPersonId,
    this.sheetCollectedMinor = 0,
    this.trimZeroDecimals = true,
    this.onAddPoolTransaction,
  });

  @override
  State<BalancesTab> createState() => _BalancesTabState();
}

class _BalancesTabState extends State<BalancesTab> {
  StreamSubscription<List<PersonBalance>>? _balancesSub;
  StreamSubscription<List<DebtTransfer>>? _simplifiedSub;
  StreamSubscription<List<Settlement>>? _settlementsSub;
  StreamSubscription<List<TransactionWithDetails>>? _txSub;

  List<PersonBalance> _balances = const [];
  List<DebtTransfer> _simplifiedTransfers = const [];
  List<Settlement> _settlements = const [];
  List<TransactionWithDetails> _transactions = const [];
  int _poolCollectedMinor = 0;
  int _poolSpentMinor = 0;

  bool _loadedBalances = false;
  bool _loadedSimplified = false;
  bool _loadedSettlements = false;
  bool _loadedTransactions = false;
  final Map<String, Object?> _streamErrors = <String, Object?>{};

  Object? get _fatalError {
    for (final entry in _streamErrors.entries) {
      if (entry.key == 'simplified') continue;
      if (entry.value != null) return entry.value;
    }
    return null;
  }

  Object? get _simplifiedError => _streamErrors['simplified'];

  int get _effectivePoolCollectedMinor =>
      _poolCollectedMinor +
      (widget.space.enabledModules.contains(SpaceModule.sheet)
          ? widget.sheetCollectedMinor
          : 0);

  final Set<String> _confirmedTransferKeys = <String>{};
  final Map<String, Timer> _confirmTimers = <String, Timer>{};
  final Set<String> _dismissedSettlementIds = <String>{};

  bool get _loading =>
      !_loadedBalances ||
      !_loadedSimplified ||
      !_loadedSettlements ||
      !_loadedTransactions;

  @override
  void initState() {
    super.initState();
    _subscribe();
  }

  @override
  void didUpdateWidget(covariant BalancesTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.space.id != widget.space.id ||
        oldWidget.settlementRepo != widget.settlementRepo ||
        oldWidget.transactionRepo != widget.transactionRepo) {
      _clearConfirmTimers();
      _confirmedTransferKeys.clear();
      _dismissedSettlementIds.clear();
      _loadedBalances = false;
      _loadedSimplified = false;
      _loadedSettlements = false;
      _loadedTransactions = false;
      _streamErrors.clear();
      _subscribe();
    }
  }

  @override
  void dispose() {
    _cancelSubscriptions();
    _clearConfirmTimers();
    super.dispose();
  }

  void _cancelSubscriptions() {
    _balancesSub?.cancel();
    _simplifiedSub?.cancel();
    _settlementsSub?.cancel();
    _txSub?.cancel();
  }

  void _clearConfirmTimers() {
    for (final timer in _confirmTimers.values) {
      timer.cancel();
    }
    _confirmTimers.clear();
  }

  void _subscribe() {
    _cancelSubscriptions();
    final spaceId = widget.space.id;

    _balancesSub = widget.settlementRepo.watchSpaceBalances(spaceId).listen(
      (items) {
        if (!mounted) return;
        setState(() {
          _balances = items;
          _loadedBalances = true;
          _streamErrors.remove('balances');
        });
      },
      onError: (Object error) => _handleStreamError('balances', error),
    );

    _simplifiedSub =
        widget.settlementRepo.watchSimplifiedTransfers(spaceId).listen(
      (items) {
        if (!mounted) return;
        setState(() {
          _simplifiedTransfers = items;
          _loadedSimplified = true;
          _streamErrors.remove('simplified');
        });
      },
      onError: (Object error) => _handleStreamError('simplified', error),
    );

    _settlementsSub =
        widget.settlementRepo.watchSpaceSettlements(spaceId).listen(
      (items) {
        if (!mounted) return;
        final activeIds = {for (final s in items) s.id};
        setState(() {
          _settlements = items;
          _loadedSettlements = true;
          _streamErrors.remove('settlements');
          _dismissedSettlementIds.removeWhere((id) => !activeIds.contains(id));
        });
      },
      onError: (Object error) => _handleStreamError('settlements', error),
    );

    _txSub = widget.transactionRepo.watchSpaceTransactions(spaceId).listen(
      (items) {
        if (!mounted) return;
        var collected = 0;
        var spent = 0;
        for (final details in items) {
          final tx = details.transaction;
          if (tx.type == TransactionType.poolIn) {
            collected += tx.amountMinor;
          } else if (tx.type == TransactionType.poolOut) {
            spent += tx.amountMinor;
          }
        }
        setState(() {
          _transactions = items;
          _poolCollectedMinor = collected;
          _poolSpentMinor = spent;
          _loadedTransactions = true;
          _streamErrors.remove('transactions');
        });
      },
      onError: (Object error) => _handleStreamError('transactions', error),
    );
  }

  void _handleStreamError(String streamKey, Object error) {
    if (!mounted) return;
    setState(() {
      _streamErrors[streamKey] = error;
      if (streamKey == 'simplified') {
        _loadedSimplified = true;
      }
    });
  }

  String _transferKey(DebtTransfer transfer) =>
      '${transfer.fromPersonId}->${transfer.toPersonId}';

  String _personName(String personId) {
    final existing = widget.peopleById[personId];
    if (existing != null) return existing.name;
    return personId == widget.selfPersonId ? 'You' : 'Member';
  }

  Person _resolvePerson(String personId) {
    return widget.peopleById[personId] ??
        Person(
          id: personId,
          name: _personName(personId),
          isSelf: personId == widget.selfPersonId,
          sync: SyncMetadata.initial(nowMs: 0),
        );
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

  Future<void> _copySummary(List<DebtTransfer> activeTransfers) async {
    final summary = formatSpaceBalancesSummary(
      space: widget.space,
      balances: _balances,
      transfers: activeTransfers,
      peopleById: widget.peopleById,
      simplified: true,
      selfPersonId: widget.selfPersonId,
      poolCollectedMinor: _effectivePoolCollectedMinor,
      poolSpentMinor: _poolSpentMinor,
      trimZeroDecimals: widget.trimZeroDecimals,
    );
    await Clipboard.setData(ClipboardData(text: summary));
    unawaited(AppHaptics.selection());
    _showSnackBar('Summary copied');
  }

  void _openFullDetails() {
    Navigator.of(context).push(
      SharedAxisRoute<void>(
        direction: SharedAxisDirection.horizontal,
        builder: (_) => BalanceDetailsPage(
          space: widget.space,
          peopleById: widget.peopleById,
          settlementRepo: widget.settlementRepo,
          selfPersonId: widget.selfPersonId,
          trimZeroDecimals: widget.trimZeroDecimals,
        ),
      ),
    );
  }

  void _openPersonExpenses(String personId) {
    unawaited(AppHaptics.selection());
    Navigator.of(context).push(
      SharedAxisRoute<void>(
        direction: SharedAxisDirection.horizontal,
        builder: (_) => PersonSpaceExpensesPage(
          space: widget.space,
          person: _resolvePerson(personId),
          peopleById: widget.peopleById,
          categoriesById: widget.categoriesById,
          transactionRepo: widget.transactionRepo,
          selfPersonId: widget.selfPersonId,
          trimZeroDecimals: widget.trimZeroDecimals,
        ),
      ),
    );
  }

  void _openCompareExpenses() {
    unawaited(AppHaptics.selection());
    Navigator.of(context).push(
      SharedAxisRoute<void>(
        direction: SharedAxisDirection.horizontal,
        builder: (_) => CompareExpensesPage(
          space: widget.space,
          peopleById: widget.peopleById,
          categoriesById: widget.categoriesById,
          members: widget.members,
          transactionRepo: widget.transactionRepo,
          selfPersonId: widget.selfPersonId,
          trimZeroDecimals: widget.trimZeroDecimals,
        ),
      ),
    );
  }

  bool get _isReadOnly => widget.space.isLocked || widget.space.isArchived;

  Future<void> _openSettleSheet(DebtTransfer transfer) async {
    if (_isReadOnly) {
      _showSnackBar(
        widget.space.isArchived
            ? 'This space is archived (read-only).'
            : 'Unlock this space to record settlements.',
      );
      return;
    }

    final saved = await showSpaceSettleSheet(
      context,
      space: widget.space,
      fromPerson: _resolvePerson(transfer.fromPersonId),
      toPerson: _resolvePerson(transfer.toPersonId),
      suggestedAmountMinor: transfer.amountMinor,
      settlementRepo: widget.settlementRepo,
      trimZeroDecimals: widget.trimZeroDecimals,
    );

    if (saved == null || !mounted) return;

    unawaited(AppHaptics.medium());
    if (saved.amountMinor >= transfer.amountMinor) {
      final key = _transferKey(transfer);
      final confirmDuration =
          AppMotion.effective(context, const Duration(milliseconds: 350));
      if (confirmDuration > Duration.zero) {
        _confirmTimers[key]?.cancel();
        setState(() => _confirmedTransferKeys.add(key));
        _confirmTimers[key] = Timer(confirmDuration, () {
          _confirmTimers.remove(key);
          if (!mounted) return;
          setState(() => _confirmedTransferKeys.remove(key));
        });
      }
    }

    _showSnackBar(
      'Settlement recorded',
      action: SnackBarAction(
        label: 'Undo',
        onPressed: () {
          unawaited(_undoRecordedSettlement(saved.id));
        },
      ),
    );
  }

  Future<void> _undoRecordedSettlement(String settlementId) async {
    try {
      await widget.settlementRepo.softDeleteSettlement(settlementId);
    } on SpaceLockedException {
      _showSnackBar('Unlock this space to undo settlements.');
    } catch (_) {
      _showSnackBar('Could not undo settlement.');
    }
  }

  Future<void> _handleDismissSettlement(Settlement settlement) async {
    final id = settlement.id;
    unawaited(AppHaptics.light());
    setState(() => _dismissedSettlementIds.add(id));

    try {
      await widget.settlementRepo.softDeleteSettlement(id);
      if (!mounted) return;
      _showSnackBar(
        'Settlement deleted',
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () {
            unawaited(_restoreSettlement(id));
          },
        ),
      );
    } on SpaceLockedException {
      if (!mounted) return;
      setState(() => _dismissedSettlementIds.remove(id));
      _showSnackBar('Unlock this space to edit settlements.');
    } catch (_) {
      if (!mounted) return;
      setState(() => _dismissedSettlementIds.remove(id));
      _showSnackBar('Could not delete settlement.');
    }
  }

  Future<void> _restoreSettlement(String settlementId) async {
    try {
      await widget.settlementRepo.restoreSettlement(settlementId);
      if (!mounted) return;
      setState(() => _dismissedSettlementIds.remove(settlementId));
    } on SpaceLockedException {
      _showSnackBar('Unlock this space to restore settlements.');
    } catch (_) {
      _showSnackBar('Could not restore settlement.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);

    if (_fatalError != null) {
      return ErrorRecoveryView(
        title: 'Could not load balances',
        message: 'Try again in a moment.',
        onRetry: () {
          setState(() {
            _loadedBalances = false;
            _loadedSimplified = false;
            _loadedSettlements = false;
            _loadedTransactions = false;
            _streamErrors.clear();
          });
          _subscribe();
        },
      );
    }

    if (_loading) {
      return Center(
        child: CircularProgressIndicator(
          strokeWidth: 2.5,
          color: palette.accent,
        ),
      );
    }

    final effectivePoolCollectedMinor = _effectivePoolCollectedMinor;
    final hasPool = effectivePoolCollectedMinor > 0 || _poolSpentMinor > 0;
    final showSimplifiedError = _simplifiedError != null;
    final activeTransfers = showSimplifiedError
        ? const <DebtTransfer>[]
        : _simplifiedTransfers;
    final visibleSettlements = _settlements
        .where((s) => !_dismissedSettlementIds.contains(s.id))
        .toList(growable: false);
    final memberExpenses = computeMemberSpaceExpenses(
      _transactions,
      peopleById: widget.peopleById,
      selfPersonId: widget.selfPersonId,
    );
    final isCompletelyEmpty = !hasPool &&
        !showSimplifiedError &&
        activeTransfers.isEmpty &&
        _balances.isEmpty &&
        memberExpenses.isEmpty &&
        visibleSettlements.isEmpty;

    return CustomScrollView(
      slivers: [
        if (hasPool)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.md,
              AppSpacing.lg,
              AppSpacing.xs,
            ),
            sliver: SliverToBoxAdapter(
              child: _PoolFundCard(
                currencyCode: widget.space.currencyCode,
                collectedMinor: effectivePoolCollectedMinor,
                spentMinor: _poolSpentMinor,
                trimZeroDecimals: widget.trimZeroDecimals,
                showActions: !_isReadOnly &&
                    widget.onAddPoolTransaction != null,
                onAddToPool: widget.onAddPoolTransaction == null
                    ? null
                    : () => unawaited(
                          widget.onAddPoolTransaction!(TransactionType.poolIn),
                        ),
                onSpendFromPool: widget.onAddPoolTransaction == null
                    ? null
                    : () => unawaited(
                          widget.onAddPoolTransaction!(TransactionType.poolOut),
                        ),
              ),
            ),
          ),
        if (isCompletelyEmpty)
          const SliverFillRemaining(
            hasScrollBody: false,
            child: EmptyStateView(
              icon: Icons.account_balance_wallet_outlined,
              title: 'No balances yet',
              message: 'Add a split expense to see who owes whom.',
            ),
          )
        else ...[
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.lg,
              AppSpacing.sm,
              AppSpacing.sm,
            ),
            sliver: SliverToBoxAdapter(
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Transfers',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall,
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () => unawaited(_copySummary(activeTransfers)),
                    icon: const Icon(Icons.copy_rounded, size: 16),
                    label: const Text('Copy summary'),
                  ),
                ],
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.xs,
              AppSpacing.lg,
              0,
            ),
            sliver: SliverToBoxAdapter(
              child: AnimatedSwitcher(
                duration: AppMotion.effective(context, AppMotion.standard),
                switchInCurve: AppMotion.easeOut,
                switchOutCurve: AppMotion.easeOut,
                child: showSimplifiedError
                    ? _SimplifiedErrorCard(
                        key: const ValueKey('simplified_error'),
                        onViewFullDetails: _openFullDetails,
                      )
                    : activeTransfers.isEmpty
                        ? _AllSettledCard(key: const ValueKey('all_settled'))
                        : _SurfaceCard(
                            key: const ValueKey('transfers_s'),
                            children: [
                              for (var i = 0; i < activeTransfers.length; i++) ...[
                                _TransferRow(
                                  transfer: activeTransfers[i],
                                  fromPerson: _resolvePerson(
                                    activeTransfers[i].fromPersonId,
                                  ),
                                  toPerson: _resolvePerson(
                                    activeTransfers[i].toPersonId,
                                  ),
                                  currencyCode: widget.space.currencyCode,
                                  selfPersonId: widget.selfPersonId,
                                  trimZeroDecimals: widget.trimZeroDecimals,
                                  isLocked: _isReadOnly,
                                  isConfirmed: _confirmedTransferKeys.contains(
                                    _transferKey(activeTransfers[i]),
                                  ),
                                  onMarkSettled: () => unawaited(
                                    _openSettleSheet(activeTransfers[i]),
                                  ),
                                ),
                                if (i < activeTransfers.length - 1)
                                  const Divider(
                                    height: 1,
                                    indent: AppSpacing.lg,
                                    endIndent: AppSpacing.lg,
                                  ),
                              ],
                            ],
                          ),
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.sm,
              AppSpacing.lg,
              0,
            ),
            sliver: SliverToBoxAdapter(
              child: OutlinedButton.icon(
                key: const Key('balances_full_details_button'),
                onPressed: _openFullDetails,
                icon: const Icon(Icons.receipt_long_outlined, size: 18),
                label: const Text('Full details'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(44),
                ),
              ),
            ),
          ),
          if (_balances.isNotEmpty) ...[
            const SliverToBoxAdapter(
              child: LedgerSectionHeader(title: 'Member balances'),
            ),
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
              sliver: SliverToBoxAdapter(
                child: _SurfaceCard(
                  children: [
                    for (var i = 0; i < _balances.length; i++) ...[
                      _MemberBalanceRow(
                        balance: _balances[i],
                        person: _resolvePerson(_balances[i].personId),
                        currencyCode: widget.space.currencyCode,
                        isSelf: _balances[i].personId == widget.selfPersonId,
                        trimZeroDecimals: widget.trimZeroDecimals,
                      ),
                      if (i < _balances.length - 1)
                        const Divider(
                          height: 1,
                          indent: AppSpacing.lg + 40 + AppSpacing.md,
                          endIndent: AppSpacing.lg,
                        ),
                    ],
                  ],
                ),
              ),
            ),
          ],
          if (memberExpenses.isNotEmpty) ...[
            const SliverToBoxAdapter(
              child: LedgerSectionHeader(title: 'Member expenses'),
            ),
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
              sliver: SliverToBoxAdapter(
                child: _SurfaceCard(
                  children: [
                    for (var i = 0; i < memberExpenses.length; i++) ...[
                      _MemberExpenseRow(
                        summary: memberExpenses[i],
                        person: _resolvePerson(memberExpenses[i].personId),
                        currencyCode: widget.space.currencyCode,
                        isSelf:
                            memberExpenses[i].personId == widget.selfPersonId,
                        trimZeroDecimals: widget.trimZeroDecimals,
                        onTap: () =>
                            _openPersonExpenses(memberExpenses[i].personId),
                      ),
                      if (i < memberExpenses.length - 1)
                        const Divider(
                          height: 1,
                          indent: AppSpacing.lg + 40 + AppSpacing.md,
                          endIndent: AppSpacing.lg,
                        ),
                    ],
                  ],
                ),
              ),
            ),
            if (memberExpenses.length >= 2 ||
                (widget.members.length >= 2 && memberExpenses.isNotEmpty))
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  AppSpacing.sm,
                  AppSpacing.lg,
                  0,
                ),
                sliver: SliverToBoxAdapter(
                  child: OutlinedButton.icon(
                    key: const Key('balances_compare_expenses_button'),
                    onPressed: _openCompareExpenses,
                    icon: const Icon(Icons.compare_arrows_rounded, size: 18),
                    label: const Text('Compare expenses'),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(44),
                    ),
                  ),
                ),
              ),
          ],
          if (visibleSettlements.isNotEmpty) ...[
            const SliverToBoxAdapter(
              child: LedgerSectionHeader(title: 'Settlement history'),
            ),
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
              sliver: SliverToBoxAdapter(
                child: _SurfaceCard(
                  children: [
                    for (var i = 0; i < visibleSettlements.length; i++) ...[
                      _buildSettlementRow(visibleSettlements[i], palette),
                      if (i < visibleSettlements.length - 1)
                        const Divider(
                          height: 1,
                          indent: AppSpacing.lg + 36 + AppSpacing.md,
                          endIndent: AppSpacing.lg,
                        ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ],
        const SliverToBoxAdapter(child: SizedBox(height: 96)),
      ],
    );
  }

  Widget _buildSettlementRow(Settlement settlement, AppPalette palette) {
    final row = _SettlementHistoryRow(
      settlement: settlement,
      fromName: _personName(settlement.fromPersonId),
      toName: _personName(settlement.toPersonId),
      currencyCode: widget.space.currencyCode,
      trimZeroDecimals: widget.trimZeroDecimals,
    );

    if (_isReadOnly) {
      return row;
    }

    return Dismissible(
      key: ValueKey('settlement_${settlement.id}'),
      direction: DismissDirection.endToStart,
      confirmDismiss: (_) => showConfirmDeleteDialog(
        context,
        title: 'Delete settlement?',
        message:
            'Remove settlement where ${_personName(settlement.fromPersonId)} paid ${_personName(settlement.toPersonId)} ${Money(settlement.amountMinor, widget.space.currencyCode).format(trimZeroDecimals: widget.trimZeroDecimals)}?',
      ),
      onDismissed: (_) => unawaited(_handleDismissSettlement(settlement)),
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: AppSpacing.xl),
        color: palette.outflowSubtle,
        child: Icon(
          Icons.delete_outline_rounded,
          color: palette.outflow,
        ),
      ),
      child: row,
    );
  }
}

class _SurfaceCard extends StatelessWidget {
  final List<Widget> children;

  const _SurfaceCard({super.key, required this.children});

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Material(
      color: palette.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: AppRadii.mdBorder,
        side: BorderSide(color: palette.hairline, width: 1),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }
}

class _PoolFundCard extends StatelessWidget {
  final String currencyCode;
  final int collectedMinor;
  final int spentMinor;
  final bool trimZeroDecimals;
  final bool showActions;
  final VoidCallback? onAddToPool;
  final VoidCallback? onSpendFromPool;

  const _PoolFundCard({
    required this.currencyCode,
    required this.collectedMinor,
    required this.spentMinor,
    required this.trimZeroDecimals,
    required this.showActions,
    this.onAddToPool,
    this.onSpendFromPool,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final remainingMinor = collectedMinor - spentMinor;

    return DecoratedBox(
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
            Text('Pool fund', style: theme.textTheme.titleSmall),
            const SizedBox(height: AppSpacing.md),
            Row(
              children: [
                Expanded(
                  child: _PoolMetric(
                    label: 'Collected',
                    money: Money(collectedMinor, currencyCode),
                    color: palette.inflow,
                    trimZeroDecimals: trimZeroDecimals,
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: _PoolMetric(
                    label: 'Spent from pool',
                    money: Money(spentMinor, currencyCode),
                    color: palette.inkPrimary,
                    trimZeroDecimals: trimZeroDecimals,
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: _PoolMetric(
                    label: 'Remaining',
                    money: Money(remainingMinor, currencyCode),
                    color: remainingMinor >= 0
                        ? palette.inflow
                        : palette.outflow,
                    trimZeroDecimals: trimZeroDecimals,
                  ),
                ),
              ],
            ),
            if (showActions) ...[
              const SizedBox(height: AppSpacing.md),
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.sm,
                children: [
                  OutlinedButton.icon(
                    onPressed: onAddToPool,
                    icon: const Icon(Icons.add_rounded, size: 16),
                    label: const Text('Add to pool'),
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: onSpendFromPool,
                    icon: const Icon(Icons.remove_rounded, size: 16),
                    label: const Text('Spend from pool'),
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _PoolMetric extends StatelessWidget {
  final String label;
  final Money money;
  final Color color;
  final bool trimZeroDecimals;

  const _PoolMetric({
    required this.label,
    required this.money,
    required this.color,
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
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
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
            style: AppTypography.amountBody(palette),
            color: color,
          ),
        ),
      ],
    );
  }
}

class _SimplifiedErrorCard extends StatelessWidget {
  final VoidCallback onViewFullDetails;

  const _SimplifiedErrorCard({super.key, required this.onViewFullDetails});

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);

    return DecoratedBox(
      decoration: BoxDecoration(
        color: palette.outflowSubtle,
        borderRadius: AppRadii.mdBorder,
        border: Border.all(
          color: palette.outflow.withValues(alpha: 0.35),
          width: 1,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Icon(
                  Icons.warning_amber_rounded,
                  size: 18,
                  color: palette.outflow,
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(
                    'Could not simplify transfers',
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: palette.inkPrimary,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              'The ledger appears unbalanced. Open Full details to inspect direct transfers and individual payments.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: palette.inkSecondary,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            OutlinedButton(
              onPressed: onViewFullDetails,
              style: OutlinedButton.styleFrom(
                visualDensity: VisualDensity.compact,
              ),
              child: const Text('View full details'),
            ),
          ],
        ),
      ),
    );
  }
}

class _AllSettledCard extends StatelessWidget {
  const _AllSettledCard({super.key});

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
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: palette.inflowSubtle,
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: Icon(
                Icons.check_rounded,
                size: 20,
                color: palette.inflow,
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('All settled', style: theme.textTheme.titleSmall),
                  const SizedBox(height: 2),
                  Text(
                    'No pending transfers right now.',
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

class _TransferRow extends StatelessWidget {
  final DebtTransfer transfer;
  final Person fromPerson;
  final Person toPerson;
  final String currencyCode;
  final String selfPersonId;
  final bool trimZeroDecimals;
  final bool isLocked;
  final bool isConfirmed;
  final VoidCallback onMarkSettled;

  const _TransferRow({
    required this.transfer,
    required this.fromPerson,
    required this.toPerson,
    required this.currencyCode,
    required this.selfPersonId,
    required this.trimZeroDecimals,
    required this.isLocked,
    required this.isConfirmed,
    required this.onMarkSettled,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);

    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.md,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              PersonAvatar(
                name: fromPerson.name,
                colorKey: fromPerson.avatarColorKey,
                isSelf: fromPerson.id == selfPersonId,
                size: 30,
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
                child: Icon(
                  Icons.arrow_forward_rounded,
                  size: 14,
                  color: palette.inkMuted,
                ),
              ),
              PersonAvatar(
                name: toPerson.name,
                colorKey: toPerson.avatarColorKey,
                isSelf: toPerson.id == selfPersonId,
                size: 30,
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Text(
                  '${fromPerson.name} pays ${toPerson.name}',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w500,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 120),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: AnimatedAmount(
                    money: Money(transfer.amountMinor, currencyCode),
                    trimZeroDecimals: trimZeroDecimals,
                    style: AppTypography.amountBody(palette),
                  ),
                ),
              ),
            ],
          ),
          if (!isLocked) ...[
            const SizedBox(height: AppSpacing.sm),
            Align(
              alignment: Alignment.centerRight,
              child: AnimatedSwitcher(
                duration: AppMotion.effective(context, AppMotion.fast),
                switchInCurve: AppMotion.easeOut,
                switchOutCurve: AppMotion.easeOut,
                child: isConfirmed
                    ? Container(
                        key: const ValueKey('confirmed'),
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.md,
                          vertical: AppSpacing.xs + 2,
                        ),
                        decoration: BoxDecoration(
                          color: palette.inflowSubtle,
                          borderRadius: AppRadii.pillBorder,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.check_circle_rounded,
                              size: 16,
                              color: palette.inflow,
                            ),
                            const SizedBox(width: AppSpacing.xs),
                            Text(
                              'Settled',
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: palette.inflow,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      )
                    : TactilePressable(
                        key: const ValueKey('mark_settled'),
                        onTap: onMarkSettled,
                        borderRadius: AppRadii.pillBorder,
                        child: Container(
                          constraints: const BoxConstraints(minHeight: 36),
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.md,
                            vertical: AppSpacing.sm,
                          ),
                          decoration: BoxDecoration(
                            color: palette.accentSubtle,
                            borderRadius: AppRadii.pillBorder,
                            border: Border.all(
                              color: palette.accent.withValues(alpha: 0.35),
                              width: 1,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                'Mark settled',
                                style: theme.textTheme.labelMedium?.copyWith(
                                  color: palette.accent,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _MemberBalanceRow extends StatelessWidget {
  final PersonBalance balance;
  final Person person;
  final String currencyCode;
  final bool isSelf;
  final bool trimZeroDecimals;

  const _MemberBalanceRow({
    required this.balance,
    required this.person,
    required this.currencyCode,
    required this.isSelf,
    required this.trimZeroDecimals,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final net = balance.netMinor;
    final statusLabel = net > 0
        ? 'Gets back'
        : net < 0
            ? 'Owes'
            : 'Settled';
    final amountColor = net > 0
        ? palette.inflow
        : net < 0
            ? palette.outflow
            : palette.inkSecondary;

    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.md,
      ),
      child: Row(
        children: [
          PersonAvatar(
            name: person.name,
            colorKey: person.avatarColorKey,
            isSelf: isSelf,
            size: 40,
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        person.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (isSelf) ...[
                      const SizedBox(width: AppSpacing.xs + 2),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: palette.accentSubtle,
                          borderRadius: AppRadii.smBorder,
                        ),
                        child: Text(
                          'You',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: palette.accent,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  statusLabel,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: palette.inkSecondary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.md),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 128),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: AnimatedAmount(
                money: Money(net, currencyCode),
                showSign: true,
                trimZeroDecimals: trimZeroDecimals,
                style: AppTypography.amountBody(palette),
                color: amountColor,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MemberExpenseRow extends StatelessWidget {
  final MemberSpaceExpenseSummary summary;
  final Person person;
  final String currencyCode;
  final bool isSelf;
  final bool trimZeroDecimals;
  final VoidCallback onTap;

  const _MemberExpenseRow({
    required this.summary,
    required this.person,
    required this.currencyCode,
    required this.isSelf,
    required this.trimZeroDecimals,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final countLabel = summary.expenseCount == 1
        ? '1 expense'
        : '${summary.expenseCount} expenses';
    final paidFormatted =
        Money(summary.totalPaidMinor, currencyCode).format(
          trimZeroDecimals: trimZeroDecimals,
        );
    final subtitle = summary.totalPaidMinor > 0
        ? '$countLabel • Paid $paidFormatted'
        : countLabel;

    return InkWell(
      key: Key('member_expense_tile_${summary.personId}'),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.lg,
          vertical: AppSpacing.md,
        ),
        child: Row(
          children: [
            PersonAvatar(
              name: person.name,
              colorKey: person.avatarColorKey,
              isSelf: isSelf,
              size: 40,
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          person.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      if (isSelf) ...[
                        const SizedBox(width: AppSpacing.xs + 2),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            color: palette.accentSubtle,
                            borderRadius: AppRadii.smBorder,
                          ),
                          child: Text(
                            'You',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: palette.accent,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: palette.inkSecondary,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 120),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: AnimatedAmount(
                  money: Money(summary.totalShareMinor, currencyCode),
                  trimZeroDecimals: trimZeroDecimals,
                  style: AppTypography.amountBody(palette),
                ),
              ),
            ),
            const SizedBox(width: AppSpacing.xs),
            Icon(
              Icons.chevron_right_rounded,
              size: 18,
              color: palette.inkMuted,
            ),
          ],
        ),
      ),
    );
  }
}

class _SettlementHistoryRow extends StatelessWidget {
  final Settlement settlement;
  final String fromName;
  final String toName;
  final String currencyCode;
  final bool trimZeroDecimals;

  const _SettlementHistoryRow({
    required this.settlement,
    required this.fromName,
    required this.toName,
    required this.currencyCode,
    required this.trimZeroDecimals,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final dateLabel = formatRelativeDay(settlement.settledAtMs);
    final note = settlement.note?.trim() ?? '';
    final metadata = note.isEmpty
        ? '$dateLabel, ${settlement.paymentMethod.label}'
        : '$dateLabel, ${settlement.paymentMethod.label}, $note';

    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.md,
      ),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: palette.inflowSubtle,
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: Icon(
              Icons.check_rounded,
              size: 18,
              color: palette.inflow,
            ),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '$fromName paid $toName',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  metadata,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: palette.inkSecondary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.md),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 124),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: AnimatedAmount(
                money: Money(settlement.amountMinor, currencyCode),
                trimZeroDecimals: trimZeroDecimals,
                style: AppTypography.amountBody(palette),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
