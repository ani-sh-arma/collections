import 'dart:async';

import 'package:collections/core/database/seed.dart' as seed show selfPersonId;
import 'package:collections/core/domain/domain.dart';
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/repositories/repositories.dart';
import 'package:collections/core/sync/sync_types.dart';
import 'package:collections/design/design.dart';
import 'package:collections/features/common/date_labels.dart';
import 'package:collections/features/common/enum_labels.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'balance_summary_formatter.dart';
import 'space_settle_sheet.dart';

enum _BalanceDetailsTab { direct, fullDetails }

/// Displays direct pairwise transfers with expandable calculation breakdowns
/// and a per-payment transfer trace for a [Space].
class BalanceDetailsPage extends StatefulWidget {
  final Space space;
  final Map<String, Person> peopleById;
  final SettlementRepository settlementRepo;
  final String selfPersonId;
  final bool trimZeroDecimals;

  const BalanceDetailsPage({
    super.key,
    required this.space,
    required this.peopleById,
    required this.settlementRepo,
    this.selfPersonId = seed.selfPersonId,
    this.trimZeroDecimals = true,
  });

  @override
  State<BalanceDetailsPage> createState() => _BalanceDetailsPageState();
}

class _BalanceDetailsPageState extends State<BalanceDetailsPage> {
  StreamSubscription<SpaceBalanceDetails>? _detailsSub;
  SpaceBalanceDetails? _details;
  Object? _error;

  _BalanceDetailsTab _activeTab = _BalanceDetailsTab.direct;
  final Set<String> _expandedTransferKeys = <String>{};
  String? _selectedPersonId;

  final Set<String> _confirmedTransferKeys = <String>{};
  final Map<String, Timer> _confirmTimers = <String, Timer>{};

  bool get _isReadOnly => widget.space.isLocked || widget.space.isArchived;

  @override
  void initState() {
    super.initState();
    _subscribe();
  }

  @override
  void didUpdateWidget(covariant BalanceDetailsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.space.id != widget.space.id ||
        oldWidget.settlementRepo != widget.settlementRepo) {
      _clearConfirmTimers();
      _confirmedTransferKeys.clear();
      _expandedTransferKeys.clear();
      _selectedPersonId = null;
      _details = null;
      _error = null;
      _subscribe();
    }
  }

  @override
  void dispose() {
    _detailsSub?.cancel();
    _clearConfirmTimers();
    super.dispose();
  }

  void _clearConfirmTimers() {
    for (final timer in _confirmTimers.values) {
      timer.cancel();
    }
    _confirmTimers.clear();
  }

  void _subscribe() {
    _detailsSub?.cancel();
    _detailsSub =
        widget.settlementRepo.watchSpaceBalanceDetails(widget.space.id).listen(
      (snapshot) {
        if (!mounted) return;
        setState(() {
          _details = snapshot;
          _error = null;
        });
      },
      onError: (Object error) {
        if (!mounted) return;
        setState(() => _error = error);
      },
    );
  }

  String _transferKey(DebtTransfer transfer) =>
      '${transfer.fromPersonId}->${transfer.toPersonId}';

  String _personName(String personId) {
    final existing = widget.peopleById[personId];
    if (existing != null && existing.name.isNotEmpty) return existing.name;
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

  Future<void> _copySummary() async {
    final details = _details;
    if (details == null) return;

    final String summary;
    if (_activeTab == _BalanceDetailsTab.direct) {
      summary = formatSpaceBalancesSummary(
        space: widget.space,
        balances: details.balances,
        transfers: [for (final b in details.directBreakdowns) b.transfer],
        peopleById: widget.peopleById,
        simplified: false,
        selfPersonId: widget.selfPersonId,
        trimZeroDecimals: widget.trimZeroDecimals,
      );
    } else {
      final filtered = _filterFullPaymentDetails(
        traces: details.transactionTraces,
        settlements: details.settlements,
        selectedPersonId: _selectedPersonId,
        selfPersonId: widget.selfPersonId,
        personName: _personName,
      );
      summary = formatFullPaymentDetailsSummary(
        space: widget.space,
        traces: filtered.traces,
        settlements: filtered.settlements,
        peopleById: widget.peopleById,
        selfPersonId: widget.selfPersonId,
        trimZeroDecimals: widget.trimZeroDecimals,
      );
    }

    await Clipboard.setData(ClipboardData(text: summary));
    unawaited(AppHaptics.selection());
    _showSnackBar('Summary copied');
  }

  void _toggleTransferExpanded(DebtTransfer transfer) {
    final key = _transferKey(transfer);
    unawaited(AppHaptics.selection());
    setState(() {
      if (!_expandedTransferKeys.remove(key)) {
        _expandedTransferKeys.add(key);
      }
    });
  }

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

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final details = _details;

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Balance details',
              style: theme.textTheme.titleMedium,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            Text(
              widget.space.title,
              style: theme.textTheme.bodySmall?.copyWith(
                color: palette.inkSecondary,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Copy summary',
            icon: const Icon(Icons.copy_rounded),
            onPressed: details == null ? null : () => unawaited(_copySummary()),
          ),
        ],
      ),
      body: _error != null
          ? ErrorRecoveryView(
              title: 'Could not load balance details',
              message: 'Try again in a moment.',
              onRetry: () {
                setState(() {
                  _error = null;
                  _details = null;
                });
                _subscribe();
              },
            )
          : details == null
              ? Center(
                  child: CircularProgressIndicator(
                    strokeWidth: 2.5,
                    color: palette.accent,
                  ),
                )
              : Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        AppSpacing.lg,
                        AppSpacing.sm,
                        AppSpacing.lg,
                        AppSpacing.md,
                      ),
                      child: SlidingSegmentedControl<_BalanceDetailsTab>(
                        selected: _activeTab,
                        onChanged: (value) {
                          if (value == _activeTab) return;
                          setState(() => _activeTab = value);
                        },
                        options: const [
                          SegmentOption(
                            value: _BalanceDetailsTab.direct,
                            label: 'Direct',
                          ),
                          SegmentOption(
                            value: _BalanceDetailsTab.fullDetails,
                            label: 'Full details',
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: AnimatedSwitcher(
                        duration:
                            AppMotion.effective(context, AppMotion.standard),
                        switchInCurve: AppMotion.easeOut,
                        switchOutCurve: AppMotion.easeOut,
                        child: _activeTab == _BalanceDetailsTab.direct
                            ? _DirectTransfersSection(
                                key: const ValueKey('tab_direct'),
                                breakdowns: details.directBreakdowns,
                                currencyCode: widget.space.currencyCode,
                                selfPersonId: widget.selfPersonId,
                                trimZeroDecimals: widget.trimZeroDecimals,
                                isReadOnly: _isReadOnly,
                                expandedKeys: _expandedTransferKeys,
                                confirmedKeys: _confirmedTransferKeys,
                                resolvePerson: _resolvePerson,
                                transferKey: _transferKey,
                                onToggleExpand: _toggleTransferExpanded,
                                onMarkSettled: (transfer) =>
                                    unawaited(_openSettleSheet(transfer)),
                              )
                            : _FullPaymentDetailsSection(
                                key: const ValueKey('tab_full_details'),
                                traces: details.transactionTraces,
                                settlements: details.settlements,
                                currencyCode: widget.space.currencyCode,
                                selfPersonId: widget.selfPersonId,
                                trimZeroDecimals: widget.trimZeroDecimals,
                                selectedPersonId: _selectedPersonId,
                                resolvePerson: _resolvePerson,
                                personName: _personName,
                                onSelectPerson: (personId) {
                                  setState(
                                    () => _selectedPersonId = personId,
                                  );
                                },
                              ),
                      ),
                    ),
                  ],
                ),
    );
  }
}

class _DirectTransfersSection extends StatelessWidget {
  final List<DirectTransferBreakdown> breakdowns;
  final String currencyCode;
  final String selfPersonId;
  final bool trimZeroDecimals;
  final bool isReadOnly;
  final Set<String> expandedKeys;
  final Set<String> confirmedKeys;
  final Person Function(String personId) resolvePerson;
  final String Function(DebtTransfer transfer) transferKey;
  final ValueChanged<DebtTransfer> onToggleExpand;
  final ValueChanged<DebtTransfer> onMarkSettled;

  const _DirectTransfersSection({
    super.key,
    required this.breakdowns,
    required this.currencyCode,
    required this.selfPersonId,
    required this.trimZeroDecimals,
    required this.isReadOnly,
    required this.expandedKeys,
    required this.confirmedKeys,
    required this.resolvePerson,
    required this.transferKey,
    required this.onToggleExpand,
    required this.onMarkSettled,
  });

  @override
  Widget build(BuildContext context) {
    if (breakdowns.isEmpty) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.lg,
          AppSpacing.xs,
          AppSpacing.lg,
          AppSpacing.xxxl,
        ),
        children: const [_DirectAllSettledCard()],
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.xs,
        AppSpacing.lg,
        AppSpacing.xxxl,
      ),
      itemCount: breakdowns.length,
      separatorBuilder: (_, _) => const SizedBox(height: AppSpacing.md),
      itemBuilder: (context, index) {
        final breakdown = breakdowns[index];
        final key = transferKey(breakdown.transfer);
        return _DirectTransferBreakdownCard(
          breakdown: breakdown,
          fromPerson: resolvePerson(breakdown.transfer.fromPersonId),
          toPerson: resolvePerson(breakdown.transfer.toPersonId),
          currencyCode: currencyCode,
          selfPersonId: selfPersonId,
          trimZeroDecimals: trimZeroDecimals,
          isReadOnly: isReadOnly,
          isExpanded: expandedKeys.contains(key),
          isConfirmed: confirmedKeys.contains(key),
          onToggleExpand: () => onToggleExpand(breakdown.transfer),
          onMarkSettled: () => onMarkSettled(breakdown.transfer),
        );
      },
    );
  }
}

class _DirectAllSettledCard extends StatelessWidget {
  const _DirectAllSettledCard();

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
                    'No direct transfers pending.',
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

class _DirectTransferBreakdownCard extends StatelessWidget {
  final DirectTransferBreakdown breakdown;
  final Person fromPerson;
  final Person toPerson;
  final String currencyCode;
  final String selfPersonId;
  final bool trimZeroDecimals;
  final bool isReadOnly;
  final bool isExpanded;
  final bool isConfirmed;
  final VoidCallback onToggleExpand;
  final VoidCallback onMarkSettled;

  const _DirectTransferBreakdownCard({
    required this.breakdown,
    required this.fromPerson,
    required this.toPerson,
    required this.currencyCode,
    required this.selfPersonId,
    required this.trimZeroDecimals,
    required this.isReadOnly,
    required this.isExpanded,
    required this.isConfirmed,
    required this.onToggleExpand,
    required this.onMarkSettled,
  });

  String _fmt(int minor, {bool showSign = false}) => Money(minor, currencyCode)
      .format(trimZeroDecimals: trimZeroDecimals, showSign: showSign);

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final transfer = breakdown.transfer;
    final itemCount = breakdown.items.length;
    final itemsLabel = itemCount == 1 ? '1 item' : '$itemCount items';
    final motionDuration = AppMotion.effective(context, AppMotion.standard);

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
        children: [
            InkWell(
              key: Key(
                'direct_transfer_header_${transfer.fromPersonId}_${transfer.toPersonId}',
              ),
              onTap: onToggleExpand,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  AppSpacing.md,
                  AppSpacing.md,
                  AppSpacing.md,
                ),
                child: Row(
                  children: [
                    PersonAvatar(
                      name: fromPerson.name,
                      colorKey: fromPerson.avatarColorKey,
                      isSelf: fromPerson.id == selfPersonId,
                      size: 30,
                    ),
                    Padding(
                      padding:
                          const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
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
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '${fromPerson.name} pays ${toPerson.name}',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '$itemsLabel • ${isExpanded ? 'Hide calculation' : 'View calculation'}',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: palette.inkSecondary,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 112),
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
                    const SizedBox(width: AppSpacing.xs),
                    AnimatedRotation(
                      turns: isExpanded ? 0.5 : 0.0,
                      duration: AppMotion.effective(context, AppMotion.fast),
                      curve: AppMotion.easeOut,
                      child: Icon(
                        Icons.keyboard_arrow_down_rounded,
                        size: 20,
                        color: palette.inkSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (!isReadOnly)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  0,
                  AppSpacing.lg,
                  AppSpacing.md,
                ),
                child: Align(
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
                              child: Text(
                                'Mark settled',
                                style: theme.textTheme.labelMedium?.copyWith(
                                  color: palette.accent,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                  ),
                ),
              ),
            AnimatedCrossFade(
              firstChild: const SizedBox.shrink(),
              secondChild: _buildAccordionBody(context, palette, theme),
              crossFadeState: isExpanded
                  ? CrossFadeState.showSecond
                  : CrossFadeState.showFirst,
              duration: motionDuration,
              sizeCurve: AppMotion.easeInOut,
            ),
        ],
      ),
    );
  }

  Widget _buildAccordionBody(
    BuildContext context,
    AppPalette palette,
    ThemeData theme,
  ) {
    final transfer = breakdown.transfer;
    final fromName = fromPerson.name;
    final toName = toPerson.name;

    return Container(
      decoration: BoxDecoration(
        color: palette.surfaceRaised,
        border: Border(
          top: BorderSide(color: palette.hairline, width: 1),
        ),
      ),
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'How this was calculated',
            style: theme.textTheme.labelLarge?.copyWith(
              color: palette.inkSecondary,
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          for (var i = 0; i < breakdown.items.length; i++) ...[
            _ContributionItemRow(
              item: breakdown.items[i],
              fromName: fromName,
              toName: toName,
              currencyCode: currencyCode,
              trimZeroDecimals: trimZeroDecimals,
            ),
            if (i < breakdown.items.length - 1)
              const SizedBox(height: AppSpacing.md),
          ],
          const SizedBox(height: AppSpacing.md),
          Divider(height: 1, color: palette.hairline),
          const SizedBox(height: AppSpacing.md),
          if (breakdown.grossOwedMinor > 0)
            _SummaryLine(
              label: '$fromName owed $toName',
              value: _fmt(breakdown.grossOwedMinor),
            ),
          if (breakdown.grossOffsetMinor > 0)
            _SummaryLine(
              label: 'Less $toName owed $fromName',
              value: '-${_fmt(breakdown.grossOffsetMinor)}',
              valueColor: palette.inflow,
            ),
          if (breakdown.settlementsPaidByFromMinor > 0)
            _SummaryLine(
              label: 'Less settled by $fromName',
              value: '-${_fmt(breakdown.settlementsPaidByFromMinor)}',
              valueColor: palette.inflow,
            ),
          if (breakdown.settlementsPaidByToMinor > 0)
            _SummaryLine(
              label: 'Plus settled by $toName',
              value: '+${_fmt(breakdown.settlementsPaidByToMinor)}',
              valueColor: palette.outflow,
            ),
          const SizedBox(height: AppSpacing.sm),
          Divider(height: 1, color: palette.hairline),
          const SizedBox(height: AppSpacing.sm),
          _SummaryLine(
            label: 'Net $fromName pays $toName',
            value: _fmt(transfer.amountMinor),
            isTotal: true,
          ),
        ],
      ),
    );
  }
}

class _ContributionItemRow extends StatelessWidget {
  final DirectContributionItem item;
  final String fromName;
  final String toName;
  final String currencyCode;
  final bool trimZeroDecimals;

  const _ContributionItemRow({
    required this.item,
    required this.fromName,
    required this.toName,
    required this.currencyCode,
    required this.trimZeroDecimals,
  });

  String _fmt(int minor, {bool showSign = false}) => Money(minor, currencyCode)
      .format(trimZeroDecimals: trimZeroDecimals, showSign: showSign);

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final note = item.note?.trim() ?? '';

    final IconData icon;
    final Color badgeColor;
    final Color badgeBg;
    final String explanation;

    switch (item.kind) {
      case DirectContributionKind.expenseOwed:
        icon = Icons.receipt_long_rounded;
        badgeColor = palette.outflow;
        badgeBg = palette.outflowSubtle;
        explanation = item.sourceTotalMinor != null
            ? '$fromName\'s share to $toName (of ${_fmt(item.sourceTotalMinor!)} total)'
            : '$fromName\'s share to $toName';
      case DirectContributionKind.expenseOffset:
        icon = Icons.swap_horiz_rounded;
        badgeColor = palette.inflow;
        badgeBg = palette.inflowSubtle;
        explanation =
            '$toName\'s share offsets balance (of ${_fmt(item.sourceTotalMinor ?? 0)} total)';
      case DirectContributionKind.settlementPaid:
        icon = Icons.check_circle_outline_rounded;
        badgeColor = palette.inflow;
        badgeBg = palette.inflowSubtle;
        explanation = note.isEmpty
            ? '$fromName paid $toName'
            : '$fromName paid $toName, $note';
      case DirectContributionKind.settlementReceived:
        icon = Icons.check_circle_outline_rounded;
        badgeColor = palette.outflow;
        badgeBg = palette.outflowSubtle;
        explanation = note.isEmpty
            ? '$toName paid $fromName'
            : '$toName paid $fromName, $note';
    }

    final isIncrease = item.signedDeltaMinor >= 0;
    final deltaColor = isIncrease ? palette.outflow : palette.inflow;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 28,
          height: 28,
          margin: const EdgeInsets.only(top: 1),
          decoration: BoxDecoration(
            color: badgeBg,
            shape: BoxShape.circle,
          ),
          alignment: Alignment.center,
          child: Icon(icon, size: 15, color: badgeColor),
        ),
        const SizedBox(width: AppSpacing.sm + 2),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Text(
                      item.title,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w500,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.xs + 2),
                  Text(
                    formatShortDate(item.timestampMs),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: palette.inkMuted,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                explanation,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: palette.inkSecondary,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
        const SizedBox(width: AppSpacing.sm),
        Text(
          _fmt(item.signedDeltaMinor, showSign: true),
          style: AppTypography.amountSmall(palette).copyWith(
            color: deltaColor,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}

class _SummaryLine extends StatelessWidget {
  final String label;
  final String value;
  final Color? valueColor;
  final bool isTotal;

  const _SummaryLine({
    required this.label,
    required this.value,
    this.valueColor,
    this.isTotal = false,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);

    return Padding(
      padding: EdgeInsets.symmetric(vertical: isTotal ? 0 : 2),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: (isTotal
                      ? theme.textTheme.bodyMedium
                      : theme.textTheme.bodySmall)
                  ?.copyWith(
                color: isTotal ? palette.inkPrimary : palette.inkSecondary,
                fontWeight: isTotal ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          Text(
            value,
            style: (isTotal
                    ? AppTypography.amountBody(palette)
                    : AppTypography.amountSmall(palette))
                .copyWith(
              color: valueColor ??
                  (isTotal ? palette.inkPrimary : palette.inkSecondary),
              fontWeight: isTotal ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}

({
  List<String> participants,
  String? activeFilter,
  List<TransactionTransferTrace> traces,
  List<Settlement> settlements,
}) _filterFullPaymentDetails({
  required List<TransactionTransferTrace> traces,
  required List<Settlement> settlements,
  required String? selectedPersonId,
  required String selfPersonId,
  required String Function(String personId) personName,
}) {
  final ids = <String>{};
  for (final trace in traces) {
    ids.addAll(trace.paidMinor.keys);
    ids.addAll(trace.owedMinor.keys);
    for (final ob in trace.obligations) {
      ids
        ..add(ob.fromPersonId)
        ..add(ob.toPersonId);
    }
  }
  for (final s in settlements) {
    ids
      ..add(s.fromPersonId)
      ..add(s.toPersonId);
  }

  final participants = ids.toList()
    ..sort((a, b) {
      if (a == selfPersonId && b != selfPersonId) return -1;
      if (b == selfPersonId && a != selfPersonId) return 1;
      final nameCmp = personName(a)
          .toLowerCase()
          .compareTo(personName(b).toLowerCase());
      return nameCmp != 0 ? nameCmp : a.compareTo(b);
    });

  final activeFilter =
      selectedPersonId != null && participants.contains(selectedPersonId)
          ? selectedPersonId
          : null;

  final filteredTraces = activeFilter == null
      ? traces
      : traces.where((trace) {
          return trace.paidMinor.containsKey(activeFilter) ||
              trace.owedMinor.containsKey(activeFilter) ||
              trace.obligations.any(
                (ob) =>
                    ob.fromPersonId == activeFilter ||
                    ob.toPersonId == activeFilter,
              );
        }).toList(growable: false);

  final filteredSettlements = activeFilter == null
      ? settlements
      : settlements.where((s) {
          return s.fromPersonId == activeFilter ||
              s.toPersonId == activeFilter;
        }).toList(growable: false);

  return (
    participants: participants,
    activeFilter: activeFilter,
    traces: filteredTraces,
    settlements: filteredSettlements,
  );
}

class _FullPaymentDetailsSection extends StatelessWidget {
  final List<TransactionTransferTrace> traces;
  final List<Settlement> settlements;
  final String currencyCode;
  final String selfPersonId;
  final bool trimZeroDecimals;
  final String? selectedPersonId;
  final Person Function(String personId) resolvePerson;
  final String Function(String personId) personName;
  final ValueChanged<String?> onSelectPerson;

  const _FullPaymentDetailsSection({
    super.key,
    required this.traces,
    required this.settlements,
    required this.currencyCode,
    required this.selfPersonId,
    required this.trimZeroDecimals,
    required this.selectedPersonId,
    required this.resolvePerson,
    required this.personName,
    required this.onSelectPerson,
  });

  @override
  Widget build(BuildContext context) {
    final filtered = _filterFullPaymentDetails(
      traces: traces,
      settlements: settlements,
      selectedPersonId: selectedPersonId,
      selfPersonId: selfPersonId,
      personName: personName,
    );
    final participants = filtered.participants;
    final activeFilter = filtered.activeFilter;
    final filteredTraces = filtered.traces;
    final filteredSettlements = filtered.settlements;

    final isEmpty = filteredTraces.isEmpty && filteredSettlements.isEmpty;

    return CustomScrollView(
      slivers: [
        if (participants.length > 1)
          SliverToBoxAdapter(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                0,
                AppSpacing.lg,
                AppSpacing.md,
              ),
              child: Row(
                children: [
                  ChoiceChip(
                    label: const Text('All'),
                    selected: activeFilter == null,
                    onSelected: (_) {
                      unawaited(AppHaptics.selection());
                      onSelectPerson(null);
                    },
                  ),
                  for (final id in participants) ...[
                    const SizedBox(width: AppSpacing.sm),
                    ChoiceChip(
                      label: Text(personName(id)),
                      selected: activeFilter == id,
                      onSelected: (_) {
                        unawaited(AppHaptics.selection());
                        onSelectPerson(activeFilter == id ? null : id);
                      },
                    ),
                  ],
                ],
              ),
            ),
          ),
        if (isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: EmptyStateView(
              icon: Icons.receipt_long_outlined,
              title: 'No payment details yet',
              message: activeFilter == null
                  ? 'Add a split expense to trace individual payments.'
                  : 'No expenses or settlements involve ${personName(activeFilter)}.',
            ),
          )
        else ...[
          if (filteredTraces.isNotEmpty)
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
              sliver: SliverList.separated(
                itemCount: filteredTraces.length,
                separatorBuilder: (_, _) =>
                    const SizedBox(height: AppSpacing.md),
                itemBuilder: (context, index) => _TransactionTraceCard(
                  trace: filteredTraces[index],
                  currencyCode: currencyCode,
                  selfPersonId: selfPersonId,
                  trimZeroDecimals: trimZeroDecimals,
                  resolvePerson: resolvePerson,
                  personName: personName,
                ),
              ),
            ),
          if (filteredSettlements.isNotEmpty) ...[
            const SliverToBoxAdapter(
              child: LedgerSectionHeader(title: 'Recorded settlements'),
            ),
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
              sliver: SliverToBoxAdapter(
                child: ClipRRect(
                  borderRadius: AppRadii.mdBorder,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: context.palette.surface,
                      borderRadius: AppRadii.mdBorder,
                      border: Border.all(
                        color: context.palette.hairline,
                        width: 1,
                      ),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (var i = 0; i < filteredSettlements.length; i++) ...[
                          _RecordedSettlementRow(
                            settlement: filteredSettlements[i],
                            fromName: personName(
                              filteredSettlements[i].fromPersonId,
                            ),
                            toName: personName(
                              filteredSettlements[i].toPersonId,
                            ),
                            currencyCode: currencyCode,
                            trimZeroDecimals: trimZeroDecimals,
                          ),
                          if (i < filteredSettlements.length - 1)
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
              ),
            ),
          ],
        ],
        const SliverToBoxAdapter(child: SizedBox(height: AppSpacing.xxxl)),
      ],
    );
  }
}

class _TransactionTraceCard extends StatelessWidget {
  final TransactionTransferTrace trace;
  final String currencyCode;
  final String selfPersonId;
  final bool trimZeroDecimals;
  final Person Function(String personId) resolvePerson;
  final String Function(String personId) personName;

  const _TransactionTraceCard({
    required this.trace,
    required this.currencyCode,
    required this.selfPersonId,
    required this.trimZeroDecimals,
    required this.resolvePerson,
    required this.personName,
  });

  String _fmt(int minor) =>
      Money(minor, currencyCode).format(trimZeroDecimals: trimZeroDecimals);

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);

    final payerEntries = trace.paidMinor.entries
        .where((e) => e.value > 0)
        .toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    final paidByText = payerEntries.length == 1
        ? 'Paid by ${personName(payerEntries.first.key)}'
        : payerEntries.isEmpty
            ? 'Paid by —'
            : 'Paid by ${payerEntries.map((e) => '${personName(e.key)} (${_fmt(e.value)})').join(', ')}';

    final ownShareParts = <String>[];
    for (final entry in payerEntries) {
      final owed = trace.owedMinor[entry.key] ?? 0;
      if (owed <= 0) continue;
      final obFromPayer = trace.obligations
          .where((ob) => ob.fromPersonId == entry.key)
          .fold<int>(0, (acc, ob) => acc + ob.amountMinor);
      final retained = owed - obFromPayer;
      if (retained > 0) {
        ownShareParts.add('${personName(entry.key)} ${_fmt(retained)}');
      }
    }

    return DecoratedBox(
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: AppRadii.mdBorder,
        border: Border.all(color: palette.hairline, width: 1),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        trace.title,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        formatShortDate(trace.occurredAtMs),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: palette.inkSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                Text(
                  _fmt(trace.totalAmountMinor),
                  style: AppTypography.amountBody(palette),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.xs + 2),
            Text(
              paidByText,
              style: theme.textTheme.bodySmall?.copyWith(
                color: palette.inkSecondary,
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            Divider(height: 1, color: palette.hairline),
            const SizedBox(height: AppSpacing.md),
            if (trace.obligations.isEmpty)
              Text(
                'No transfer needed (self-paid)',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: palette.inkMuted,
                ),
              )
            else
              for (var i = 0; i < trace.obligations.length; i++) ...[
                _ObligationRow(
                  obligation: trace.obligations[i],
                  fromPerson: resolvePerson(trace.obligations[i].fromPersonId),
                  toPerson: resolvePerson(trace.obligations[i].toPersonId),
                  currencyCode: currencyCode,
                  selfPersonId: selfPersonId,
                  trimZeroDecimals: trimZeroDecimals,
                ),
                if (i < trace.obligations.length - 1)
                  const SizedBox(height: AppSpacing.sm),
              ],
            if (ownShareParts.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.sm + 2),
              Text(
                'Own share: ${ownShareParts.join(', ')}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: palette.inkMuted,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ObligationRow extends StatelessWidget {
  final PaymentObligation obligation;
  final Person fromPerson;
  final Person toPerson;
  final String currencyCode;
  final String selfPersonId;
  final bool trimZeroDecimals;

  const _ObligationRow({
    required this.obligation,
    required this.fromPerson,
    required this.toPerson,
    required this.currencyCode,
    required this.selfPersonId,
    required this.trimZeroDecimals,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);

    return Row(
      children: [
        PersonAvatar(
          name: fromPerson.name,
          colorKey: fromPerson.avatarColorKey,
          isSelf: fromPerson.id == selfPersonId,
          size: 24,
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
          child: Icon(
            Icons.arrow_forward_rounded,
            size: 13,
            color: palette.inkMuted,
          ),
        ),
        PersonAvatar(
          name: toPerson.name,
          colorKey: toPerson.avatarColorKey,
          isSelf: toPerson.id == selfPersonId,
          size: 24,
        ),
        const SizedBox(width: AppSpacing.sm + 2),
        Expanded(
          child: Text(
            '${fromPerson.name} pays ${toPerson.name}',
            style: theme.textTheme.bodyMedium,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        const SizedBox(width: AppSpacing.sm),
        Text(
          Money(obligation.amountMinor, currencyCode)
              .format(trimZeroDecimals: trimZeroDecimals),
          style: AppTypography.amountSmall(palette).copyWith(
            color: palette.inkPrimary,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}

class _RecordedSettlementRow extends StatelessWidget {
  final Settlement settlement;
  final String fromName;
  final String toName;
  final String currencyCode;
  final bool trimZeroDecimals;

  const _RecordedSettlementRow({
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
          Text(
            Money(settlement.amountMinor, currencyCode)
                .format(trimZeroDecimals: trimZeroDecimals),
            style: AppTypography.amountBody(palette),
          ),
        ],
      ),
    );
  }
}
