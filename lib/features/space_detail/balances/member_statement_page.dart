import 'dart:async';
import 'dart:typed_data';

import 'package:collections/core/database/seed.dart' as seed show selfPersonId;
import 'package:collections/core/domain/domain.dart';
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/repositories/repositories.dart';
import 'package:collections/design/design.dart';
import 'package:collections/features/common/date_labels.dart';
import 'package:collections/features/common/enum_labels.dart';
import 'package:collections/features/common/self_display_name.dart';
import 'package:flutter/material.dart';

import 'member_statement.dart';
import 'member_statement_charts.dart';
import 'member_statement_share.dart';

/// Full, reconciled visual settlement statement for a single member inside a
/// [Space], with interactive member switching, expense filtering, and PNG /
/// text sharing.
class MemberStatementPage extends StatefulWidget {
  final Space space;
  final Person person;
  final Map<String, Person> peopleById;
  final List<Person> members;
  final Map<String, Category> categoriesById;
  final TransactionRepository transactionRepo;
  final SettlementRepository settlementRepo;
  final String selfPersonId;
  final bool trimZeroDecimals;

  final Future<Uint8List> Function()? renderPngOverride;
  final Future<void> Function(
    Uint8List bytes,
    String fileName,
    String caption,
    String subject,
  )? shareImageOverride;
  final Future<void> Function(String text, String subject)? shareTextOverride;
  final Future<void> Function(String text)? copyTextOverride;

  const MemberStatementPage({
    super.key,
    required this.space,
    required this.person,
    required this.peopleById,
    this.members = const [],
    this.categoriesById = const {},
    required this.transactionRepo,
    required this.settlementRepo,
    this.selfPersonId = seed.selfPersonId,
    this.trimZeroDecimals = true,
    this.renderPngOverride,
    this.shareImageOverride,
    this.shareTextOverride,
    this.copyTextOverride,
  });

  @override
  State<MemberStatementPage> createState() => _MemberStatementPageState();
}

class _MemberStatementPageState extends State<MemberStatementPage> {
  StreamSubscription<List<TransactionWithDetails>>? _txSub;
  StreamSubscription<SpaceBalanceDetails>? _balanceSub;

  List<TransactionWithDetails>? _transactions;
  SpaceBalanceDetails? _balanceDetails;
  Object? _error;

  late String _activeMemberId;
  bool _showAllTripExpenses = false;

  @override
  void initState() {
    super.initState();
    _activeMemberId = widget.person.id;
    _subscribe();
  }

  @override
  void didUpdateWidget(covariant MemberStatementPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final spaceChanged = oldWidget.space.id != widget.space.id;
    if (spaceChanged || oldWidget.person.id != widget.person.id) {
      _activeMemberId = widget.person.id;
      _showAllTripExpenses = false;
    }
    if (spaceChanged ||
        oldWidget.transactionRepo != widget.transactionRepo ||
        oldWidget.settlementRepo != widget.settlementRepo) {
      _transactions = null;
      _balanceDetails = null;
      _error = null;
      _subscribe();
    }
  }

  @override
  void dispose() {
    _txSub?.cancel();
    _balanceSub?.cancel();
    super.dispose();
  }

  void _subscribe() {
    _txSub?.cancel();
    _balanceSub?.cancel();

    _txSub =
        widget.transactionRepo.watchSpaceTransactions(widget.space.id).listen(
      (items) {
        if (!mounted) return;
        setState(() {
          _transactions = items;
          _error = null;
        });
      },
      onError: (Object error) {
        if (!mounted) return;
        setState(() => _error = error);
      },
    );

    _balanceSub =
        widget.settlementRepo.watchSpaceBalanceDetails(widget.space.id).listen(
      (details) {
        if (!mounted) return;
        setState(() {
          _balanceDetails = details;
          _error = null;
        });
      },
      onError: (Object error) {
        if (!mounted) return;
        setState(() => _error = error);
      },
    );
  }

  void _retry() {
    setState(() {
      _error = null;
      _transactions = null;
      _balanceDetails = null;
    });
    _subscribe();
  }

  Map<String, Person> _buildPeopleMap() {
    return <String, Person>{
      ...widget.peopleById,
      for (final p in widget.members) p.id: p,
      widget.person.id: widget.peopleById[widget.person.id] ?? widget.person,
    };
  }

  List<Person> _buildParticipantList(
    Map<String, Person> resolvedPeople,
    SpaceBalanceDetails? balanceDetails,
    List<TransactionWithDetails>? transactions,
  ) {
    final seen = <String>{};
    final participants = <Person>[];

    void addPersonId(String id) {
      if (id.isEmpty || !seen.add(id)) return;
      final person = resolvedPeople[id];
      if (person != null) {
        participants.add(person);
      }
    }

    addPersonId(widget.person.id);
    for (final m in widget.members) {
      addPersonId(m.id);
    }
    if (balanceDetails != null) {
      for (final b in balanceDetails.balances) {
        addPersonId(b.personId);
      }
      for (final s in balanceDetails.settlements) {
        if (s.sync.isDeleted) continue;
        addPersonId(s.fromPersonId);
        addPersonId(s.toPersonId);
      }
    }
    if (transactions != null) {
      for (final tx in transactions) {
        if (tx.transaction.sync.isDeleted) continue;
        for (final p in tx.payments) {
          if (!p.sync.isDeleted) addPersonId(p.personId);
        }
        for (final s in tx.splits) {
          if (!s.sync.isDeleted) addPersonId(s.personId);
        }
      }
    }

    return participants;
  }

  Person _resolveActivePerson(Map<String, Person> resolvedPeople) {
    return resolvedPeople[_activeMemberId] ?? widget.person;
  }

  String _fmt(int minor) => Money(minor, widget.space.currencyCode)
      .format(trimZeroDecimals: widget.trimZeroDecimals);

  String _signedFmt(int minor) {
    if (minor > 0) return '+${_fmt(minor)}';
    if (minor < 0) return '−${_fmt(-minor)}';
    return _fmt(0);
  }

  bool _sameTransfers(
    List<MemberStatementTransfer> a,
    List<MemberStatementTransfer> b,
  ) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  Future<void> _openShareSheet(
    MemberStatement statement,
    Map<String, Person> peopleById,
  ) {
    unawaited(AppHaptics.selection());
    return showShareMemberStatementSheet(
      context,
      statement: statement,
      peopleById: peopleById,
      trimZeroDecimals: widget.trimZeroDecimals,
      renderPngOverride: widget.renderPngOverride,
      shareImageOverride: widget.shareImageOverride,
      shareTextOverride: widget.shareTextOverride,
      copyTextOverride: widget.copyTextOverride,
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final resolvedPeople = _buildPeopleMap();
    final activePerson = _resolveActivePerson(resolvedPeople);
    final transactions = _transactions;
    final balanceDetails = _balanceDetails;
    final participants = _buildParticipantList(
      resolvedPeople,
      balanceDetails,
      transactions,
    );

    final statement = (transactions != null && balanceDetails != null)
        ? computeMemberStatement(
            space: widget.space,
            member: activePerson,
            transactions: transactions,
            balanceDetails: balanceDetails,
            peopleById: resolvedPeople,
            spaceMembers: participants,
            categoriesById: widget.categoriesById,
            selfPersonId: widget.selfPersonId,
          )
        : null;

    final displayedLines = statement == null
        ? const <MemberStatementExpenseLine>[]
        : (_showAllTripExpenses
            ? statement.allExpenseLines
            : statement.includedExpenseLines);

    final showSimplificationCard = statement != null &&
        statement.directTransfers.isNotEmpty &&
        !_sameTransfers(statement.directTransfers, statement.finalTransfers);

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              isDefaultSelfName(activePerson.name)
                  ? 'Your statement'
                  : "${activePerson.name}'s statement",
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
            key: const Key('statement_appbar_share_button'),
            tooltip: 'Share statement',
            icon: const Icon(Icons.ios_share_rounded),
            onPressed: statement == null
                ? null
                : () => unawaited(_openShareSheet(statement, resolvedPeople)),
          ),
        ],
      ),
      body: _error != null
          ? ErrorRecoveryView(
              title: 'Could not load statement',
              message: 'Try again in a moment.',
              onRetry: _retry,
            )
          : statement == null
              ? Center(
                  child: CircularProgressIndicator(
                    strokeWidth: 2.5,
                    color: palette.accent,
                  ),
                )
              : CustomScrollView(
                  slivers: [
                    if (participants.length > 1)
                      SliverPadding(
                        padding: const EdgeInsets.only(
                          top: AppSpacing.md,
                          bottom: AppSpacing.xs,
                        ),
                        sliver: SliverToBoxAdapter(
                          child: _MemberSwitcherStrip(
                            participants: participants,
                            activeMemberId: activePerson.id,
                            selfPersonId: widget.selfPersonId,
                            onSelect: (personId) {
                              if (personId == _activeMemberId) return;
                              unawaited(AppHaptics.selection());
                              setState(() {
                                _activeMemberId = personId;
                                _showAllTripExpenses = false;
                              });
                            },
                          ),
                        ),
                      ),
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(
                        AppSpacing.lg,
                        AppSpacing.md,
                        AppSpacing.lg,
                        0,
                      ),
                      sliver: SliverToBoxAdapter(
                        child: MemberSettlementHeroCard(
                          statement: statement,
                          trimZeroDecimals: widget.trimZeroDecimals,
                        ),
                      ),
                    ),
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(
                        AppSpacing.lg,
                        AppSpacing.md,
                        AppSpacing.lg,
                        AppSpacing.sm,
                      ),
                      sliver: SliverToBoxAdapter(
                        child: SizedBox(
                          width: double.infinity,
                          child: FilledButton.icon(
                            key: const Key('statement_primary_share_button'),
                            onPressed: () => unawaited(
                              _openShareSheet(statement, resolvedPeople),
                            ),
                            icon: const Icon(Icons.share_rounded, size: 18),
                            label: Text(
                              isDefaultSelfName(activePerson.name)
                                  ? 'Share your statement'
                                  : "Share ${activePerson.name}'s statement",
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (statement.tripExpenseCount == 0 &&
                        statement.memberSettlements.isEmpty)
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: EmptyStateView(
                          icon: Icons.receipt_long_outlined,
                          title: 'No trip expenses yet',
                          message: isDefaultSelfName(activePerson.name)
                              ? 'Add expenses to see your reconciled statement.'
                              : "Add expenses to see ${activePerson.name}'s reconciled statement.",
                        ),
                      )
                    else ...[
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(
                          AppSpacing.lg,
                          AppSpacing.sm,
                          AppSpacing.lg,
                          0,
                        ),
                        sliver: SliverToBoxAdapter(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              BalanceWaterfallCard(
                                statement: statement,
                                trimZeroDecimals: widget.trimZeroDecimals,
                              ),
                              const SizedBox(height: AppSpacing.md),
                              TripPaidVsShareCard(
                                statement: statement,
                                trimZeroDecimals: widget.trimZeroDecimals,
                              ),
                              const SizedBox(height: AppSpacing.md),
                              MemberShareCompositionCard(
                                statement: statement,
                                trimZeroDecimals: widget.trimZeroDecimals,
                              ),
                              if (showSimplificationCard) ...[
                                const SizedBox(height: AppSpacing.md),
                                _SimplificationExplainerCard(
                                  statement: statement,
                                  formatAmount: _fmt,
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                      if (statement.tripExpenseCount > 0) ...[
                        const SliverToBoxAdapter(
                          child: Padding(
                            padding: EdgeInsets.only(top: AppSpacing.sm),
                            child: LedgerSectionHeader(
                              title: 'Expense breakdown',
                            ),
                          ),
                        ),
                        if (statement.excludedExpenseCount > 0)
                          SliverPadding(
                            padding: const EdgeInsets.fromLTRB(
                              AppSpacing.lg,
                              0,
                              AppSpacing.lg,
                              AppSpacing.md,
                            ),
                            sliver: SliverToBoxAdapter(
                              child: SlidingSegmentedControl<bool>(
                                selected: _showAllTripExpenses,
                                onChanged: (showAll) {
                                  setState(
                                    () => _showAllTripExpenses = showAll,
                                  );
                                },
                                options: [
                                  SegmentOption(
                                    value: false,
                                    label:
                                        'Relevant (${statement.includedExpenseCount})',
                                  ),
                                  SegmentOption(
                                    value: true,
                                    label:
                                        'All trip (${statement.tripExpenseCount})',
                                  ),
                                ],
                              ),
                            ),
                          ),
                        SliverPadding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.lg,
                          ),
                          sliver: SliverToBoxAdapter(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: palette.surface,
                                borderRadius: AppRadii.lgBorder,
                                border: Border.all(
                                  color: palette.hairline,
                                  width: 1,
                                ),
                              ),
                              child: ClipRRect(
                                borderRadius: const BorderRadius.all(
                                  Radius.circular(AppRadii.lg - 1),
                                ),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    if (displayedLines.isEmpty)
                                      Padding(
                                        padding: const EdgeInsets.all(
                                          AppSpacing.lg,
                                        ),
                                        child: Text(
                                          'No expenses involving ${activePerson.name}. Switch to "All trip" to view other expenses.',
                                          style: theme.textTheme.bodySmall
                                              ?.copyWith(
                                            color: palette.inkSecondary,
                                          ),
                                        ),
                                      )
                                    else
                                      for (var i = 0;
                                          i < displayedLines.length;
                                          i++) ...[
                                        MemberExpenseLedgerItem(
                                          line: displayedLines[i],
                                          currencyCode:
                                              widget.space.currencyCode,
                                          peopleById: resolvedPeople,
                                          statement: statement,
                                          trimZeroDecimals:
                                              widget.trimZeroDecimals,
                                        ),
                                        if (i < displayedLines.length - 1)
                                          Divider(
                                            height: 1,
                                            indent: AppSpacing.lg,
                                            endIndent: AppSpacing.lg,
                                            color: palette.hairline,
                                          ),
                                      ],
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: AppSpacing.lg,
                                        vertical: AppSpacing.md,
                                      ),
                                      decoration: BoxDecoration(
                                        color: palette.surfaceRaised,
                                        border: Border(
                                          top: BorderSide(
                                            color: palette.hairline,
                                            width: 1,
                                          ),
                                        ),
                                      ),
                                      child: Row(
                                        children: [
                                          Icon(
                                            Icons.functions_rounded,
                                            size: 16,
                                            color: palette.inkMuted,
                                          ),
                                          const SizedBox(width: AppSpacing.sm),
                                          Expanded(
                                            child: Text(
                                              'Paid ${_fmt(statement.memberPaidMinor)} − Share ${_fmt(statement.memberShareMinor)} = ${_signedFmt(statement.memberPaidMinor - statement.memberShareMinor)}',
                                              style: theme.textTheme.labelMedium
                                                  ?.tabular
                                                  .copyWith(
                                                color: palette.inkPrimary,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                      if (statement.memberSettlements.isNotEmpty) ...[
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsets.only(top: AppSpacing.sm),
                            child: LedgerSectionHeader(
                              title:
                                  'Recorded settlements (${statement.memberSettlements.length})',
                            ),
                          ),
                        ),
                        SliverPadding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.lg,
                          ),
                          sliver: SliverToBoxAdapter(
                            child: _RecordedSettlementsCard(
                              settlements: statement.memberSettlements,
                              activePerson: activePerson,
                              peopleById: resolvedPeople,
                              selfPersonId: widget.selfPersonId,
                              formatAmount: _fmt,
                            ),
                          ),
                        ),
                      ],
                    ],
                    const SliverToBoxAdapter(
                      child: SizedBox(height: AppSpacing.xxl),
                    ),
                  ],
                ),
    );
  }
}

class _MemberSwitcherStrip extends StatelessWidget {
  final List<Person> participants;
  final String activeMemberId;
  final String selfPersonId;
  final ValueChanged<String> onSelect;

  const _MemberSwitcherStrip({
    required this.participants,
    required this.activeMemberId,
    required this.selfPersonId,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
      child: Row(
        children: [
          for (var i = 0; i < participants.length; i++) ...[
            Builder(
              builder: (context) {
                final person = participants[i];
                final isSelected = person.id == activeMemberId;
                return Material(
                  color: isSelected ? palette.accentSubtle : palette.surface,
                  shape: RoundedRectangleBorder(
                    borderRadius: AppRadii.pillBorder,
                    side: BorderSide(
                      color: isSelected ? palette.accent : palette.hairline,
                      width: isSelected ? 1.2 : 1,
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    key: Key('statement_member_chip_${person.id}'),
                    onTap: () => onSelect(person.id),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(
                        AppSpacing.xs + 2,
                        AppSpacing.xs + 1,
                        AppSpacing.md,
                        AppSpacing.xs + 1,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          PersonAvatar(
                            name: person.name,
                            colorKey: person.avatarColorKey,
                            isSelf: person.id == selfPersonId,
                            size: 22,
                          ),
                          const SizedBox(width: AppSpacing.xs + 2),
                          Text(
                            person.name,
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: isSelected
                                  ? palette.accent
                                  : palette.inkPrimary,
                              fontWeight: isSelected
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
            if (i < participants.length - 1)
              const SizedBox(width: AppSpacing.sm),
          ],
        ],
      ),
    );
  }
}

class _SimplificationExplainerCard extends StatelessWidget {
  final MemberStatement statement;
  final String Function(int minor) formatAmount;

  const _SimplificationExplainerCard({
    required this.statement,
    required this.formatAmount,
  });

  String _describeTransfer(MemberStatementTransfer transfer) {
    final name = statement.member.name;
    return transfer.isOutgoing
        ? '$name pays ${transfer.counterpartyName}'
        : '${transfer.counterpartyName} pays $name';
  }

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
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: palette.accentSubtle,
                    borderRadius: AppRadii.smBorder,
                  ),
                  alignment: Alignment.center,
                  child: Icon(
                    Icons.compare_arrows_rounded,
                    size: 16,
                    color: palette.accent,
                  ),
                ),
                const SizedBox(width: AppSpacing.sm + 2),
                Expanded(
                  child: Text(
                    'Why one simplified payment?',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(
              'Instead of separate pairwise transfers across the group, overlapping balances are offset so everyone settles in fewer payments.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: palette.inkSecondary,
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            Text(
              'Direct pairwise balances',
              style: theme.textTheme.labelSmall?.copyWith(
                color: palette.inkMuted,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: AppSpacing.xs),
            for (final transfer in statement.directTransfers)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        _describeTransfer(transfer),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: palette.inkSecondary,
                        ),
                      ),
                    ),
                    Text(
                      formatAmount(transfer.amountMinor),
                      style: theme.textTheme.bodySmall?.tabular.copyWith(
                        color: palette.inkSecondary,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
            const Padding(
              padding: EdgeInsets.symmetric(vertical: AppSpacing.sm),
              child: Divider(height: 1),
            ),
            Text(
              'Consolidated final transfer${statement.finalTransfers.length == 1 ? '' : 's'}',
              style: theme.textTheme.labelSmall?.copyWith(
                color: palette.accent,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: AppSpacing.xs),
            if (statement.finalTransfers.isEmpty)
              Text(
                'All balanced out — nothing to pay or receive.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: palette.inflow,
                  fontWeight: FontWeight.w600,
                ),
              )
            else
              for (final transfer in statement.finalTransfers)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          _describeTransfer(transfer),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: palette.inkPrimary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      Text(
                        formatAmount(transfer.amountMinor),
                        style: theme.textTheme.bodySmall?.tabular.copyWith(
                          color: transfer.isOutgoing
                              ? palette.outflow
                              : palette.inflow,
                          fontWeight: FontWeight.w700,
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

class _RecordedSettlementsCard extends StatelessWidget {
  final List<Settlement> settlements;
  final Person activePerson;
  final Map<String, Person> peopleById;
  final String selfPersonId;
  final String Function(int minor) formatAmount;

  const _RecordedSettlementsCard({
    required this.settlements,
    required this.activePerson,
    required this.peopleById,
    required this.selfPersonId,
    required this.formatAmount,
  });

  String _nameOf(String id) {
    final name = peopleById[id]?.name;
    if (name != null && name.isNotEmpty) return name;
    return id == selfPersonId ? 'You' : 'Member';
  }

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
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < settlements.length; i++) ...[
            Builder(
              builder: (context) {
                final s = settlements[i];
                final isOutgoing = s.fromPersonId == activePerson.id;
                final otherName = _nameOf(
                  isOutgoing ? s.toPersonId : s.fromPersonId,
                );
                final direction = isOutgoing
                    ? '${activePerson.name} paid $otherName'
                    : '$otherName paid ${activePerson.name}';
                final note = s.note?.trim() ?? '';
                final metaParts = <String>[
                  formatShortDate(s.settledAtMs),
                  s.paymentMethod.label,
                  if (note.isNotEmpty) note,
                ];
                final accent = isOutgoing ? palette.inflow : palette.outflow;

                return Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.lg,
                    vertical: AppSpacing.md,
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: isOutgoing
                              ? palette.inflowSubtle
                              : palette.outflowSubtle,
                          borderRadius: AppRadii.smBorder,
                        ),
                        alignment: Alignment.center,
                        child: Icon(
                          isOutgoing
                              ? Icons.north_east_rounded
                              : Icons.south_west_rounded,
                          size: 16,
                          color: accent,
                        ),
                      ),
                      const SizedBox(width: AppSpacing.md),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              direction,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              metaParts.join(' · '),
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
                        formatAmount(s.amountMinor),
                        style: AppTypography.amountSmall(palette).copyWith(
                          color: accent,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
            if (i < settlements.length - 1)
              Divider(
                height: 1,
                indent: AppSpacing.lg + 34 + AppSpacing.md,
                endIndent: AppSpacing.lg,
                color: palette.hairline,
              ),
          ],
        ],
      ),
    );
  }
}
