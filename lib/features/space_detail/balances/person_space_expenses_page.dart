import 'dart:async';

import 'package:collections/core/database/seed.dart' as seed show selfPersonId;
import 'package:collections/core/domain/domain.dart';
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/repositories/repositories.dart';
import 'package:collections/design/design.dart';
import 'package:collections/features/common/date_labels.dart';
import 'package:collections/features/common/self_display_name.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'balance_summary_formatter.dart';
import 'member_statement_page.dart';

/// Displays all expense/IOU items in a [Space] that include a share for
/// [person], along with their total expense share and total paid amount.
class PersonSpaceExpensesPage extends StatefulWidget {
  final Space space;
  final Person person;
  final Map<String, Person> peopleById;
  final List<Person> members;
  final Map<String, Category> categoriesById;
  final TransactionRepository transactionRepo;
  final SettlementRepository? settlementRepo;
  final String selfPersonId;
  final bool trimZeroDecimals;

  const PersonSpaceExpensesPage({
    super.key,
    required this.space,
    required this.person,
    required this.peopleById,
    this.members = const [],
    this.categoriesById = const {},
    required this.transactionRepo,
    this.settlementRepo,
    this.selfPersonId = seed.selfPersonId,
    this.trimZeroDecimals = true,
  });

  @override
  State<PersonSpaceExpensesPage> createState() =>
      _PersonSpaceExpensesPageState();
}

class _PersonSpaceExpensesPageState extends State<PersonSpaceExpensesPage> {
  StreamSubscription<List<TransactionWithDetails>>? _txSub;
  List<TransactionWithDetails>? _transactions;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _subscribe();
  }

  @override
  void didUpdateWidget(covariant PersonSpaceExpensesPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.space.id != widget.space.id ||
        oldWidget.transactionRepo != widget.transactionRepo) {
      _transactions = null;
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
  }

  bool get _isSelf => widget.person.id == widget.selfPersonId;

  String get _pageTitle => _isSelf
      ? selfExpensesTitle(widget.person.name)
      : "${widget.person.name}'s expenses";

  String _personName(String personId) {
    final existing = widget.peopleById[personId];
    if (existing != null && existing.name.isNotEmpty) return existing.name;
    if (personId == widget.person.id) return widget.person.name;
    return personId == widget.selfPersonId ? 'You' : 'Member';
  }

  String _fmt(int minor) => Money(minor, widget.space.currencyCode)
      .format(trimZeroDecimals: widget.trimZeroDecimals);

  void _showSnackBar(String message) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  void _openStatement() {
    final settlementRepo = widget.settlementRepo;
    if (settlementRepo == null) return;
    unawaited(AppHaptics.selection());
    Navigator.of(context).push(
      SharedAxisRoute<void>(
        direction: SharedAxisDirection.horizontal,
        builder: (_) => MemberStatementPage(
          space: widget.space,
          person: widget.person,
          peopleById: widget.peopleById,
          members: widget.members,
          categoriesById: widget.categoriesById,
          transactionRepo: widget.transactionRepo,
          settlementRepo: settlementRepo,
          selfPersonId: widget.selfPersonId,
          trimZeroDecimals: widget.trimZeroDecimals,
        ),
      ),
    );
  }

  Future<void> _copySummary(PersonSpaceExpensesBreakdown breakdown) async {
    final summary = formatPersonSpaceExpensesSummary(
      space: widget.space,
      person: widget.person,
      items: breakdown.items,
      totalShareMinor: breakdown.totalShareMinor,
      totalPaidMinor: breakdown.totalPaidMinor,
      trimZeroDecimals: widget.trimZeroDecimals,
    );
    await Clipboard.setData(ClipboardData(text: summary));
    unawaited(AppHaptics.selection());
    _showSnackBar('Summary copied');
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final transactions = _transactions;
    final breakdown = transactions == null
        ? null
        : computePersonSpaceExpenses(
            transactions,
            personId: widget.person.id,
          );

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _pageTitle,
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
          if (widget.settlementRepo != null)
            IconButton(
              key: const Key('person_expenses_open_statement_appbar'),
              tooltip: 'Visual statement & share',
              icon: const Icon(Icons.ios_share_rounded),
              onPressed: _openStatement,
            ),
          IconButton(
            tooltip: 'Copy summary',
            icon: const Icon(Icons.copy_rounded),
            onPressed: breakdown == null
                ? null
                : () => unawaited(_copySummary(breakdown)),
          ),
        ],
      ),
      body: _error != null
          ? ErrorRecoveryView(
              title: 'Could not load expenses',
              message: 'Try again in a moment.',
              onRetry: () {
                setState(() {
                  _error = null;
                  _transactions = null;
                });
                _subscribe();
              },
            )
          : breakdown == null
              ? Center(
                  child: CircularProgressIndicator(
                    strokeWidth: 2.5,
                    color: palette.accent,
                  ),
                )
              : CustomScrollView(
                  slivers: [
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(
                        AppSpacing.lg,
                        AppSpacing.md,
                        AppSpacing.lg,
                        AppSpacing.xs,
                      ),
                      sliver: SliverToBoxAdapter(
                        child: _PersonExpensesSummaryCard(
                          person: widget.person,
                          isSelf: _isSelf,
                          currencyCode: widget.space.currencyCode,
                          expenseCount: breakdown.items.length,
                          totalShareMinor: breakdown.totalShareMinor,
                          totalPaidMinor: breakdown.totalPaidMinor,
                          trimZeroDecimals: widget.trimZeroDecimals,
                        ),
                      ),
                    ),
                    if (widget.settlementRepo != null)
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(
                          AppSpacing.lg,
                          AppSpacing.sm,
                          AppSpacing.lg,
                          AppSpacing.xs,
                        ),
                        sliver: SliverToBoxAdapter(
                          child: _StatementBannerCta(
                            personName: widget.person.name,
                            onTap: _openStatement,
                          ),
                        ),
                      ),
                    if (breakdown.items.isEmpty)
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: EmptyStateView(
                          icon: Icons.receipt_long_outlined,
                          title: 'No expenses yet',
                          message:
                              "Expenses with ${widget.person.name}'s share will appear here.",
                        ),
                      )
                    else ...[
                      SliverToBoxAdapter(
                        child: LedgerSectionHeader(
                          title: 'Expenses (${breakdown.items.length})',
                        ),
                      ),
                      SliverPadding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.lg,
                        ),
                        sliver: SliverToBoxAdapter(
                          child: ClipRRect(
                            borderRadius: AppRadii.mdBorder,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: palette.surface,
                                borderRadius: AppRadii.mdBorder,
                                border: Border.all(
                                  color: palette.hairline,
                                  width: 1,
                                ),
                              ),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  for (var i = 0;
                                      i < breakdown.items.length;
                                      i++) ...[
                                    _PersonExpenseRow(
                                      item: breakdown.items[i],
                                      category: breakdown.items[i].transaction
                                                  .categoryId ==
                                              null
                                          ? null
                                          : widget.categoriesById[breakdown
                                              .items[i].transaction.categoryId!],
                                      currencyCode: widget.space.currencyCode,
                                      trimZeroDecimals: widget.trimZeroDecimals,
                                      personId: widget.person.id,
                                      personName: _personName,
                                      formatAmount: _fmt,
                                    ),
                                    if (i < breakdown.items.length - 1)
                                      const Divider(
                                        height: 1,
                                        indent:
                                            AppSpacing.lg + 36 + AppSpacing.md,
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
                    const SliverToBoxAdapter(
                      child: SizedBox(height: AppSpacing.xxl),
                    ),
                  ],
                ),
    );
  }
}

class _StatementBannerCta extends StatelessWidget {
  final String personName;
  final VoidCallback onTap;

  const _StatementBannerCta({
    required this.personName,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);

    return Material(
      color: palette.accentSubtle,
      shape: RoundedRectangleBorder(
        borderRadius: AppRadii.mdBorder,
        side: BorderSide(
          color: palette.accent.withValues(alpha: 0.3),
          width: 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: const Key('person_expenses_open_statement_cta'),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md + 2,
            vertical: AppSpacing.md,
          ),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: palette.accent,
                  borderRadius: AppRadii.smBorder,
                ),
                alignment: Alignment.center,
                child: Icon(
                  Icons.auto_graph_rounded,
                  size: 18,
                  color: palette.onAccent,
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Full visual statement & share',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: palette.inkPrimary,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      isDefaultSelfName(personName)
                          ? 'Charts, balance math & shareable report'
                          : 'Charts, balance math & shareable report for $personName',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: palette.inkSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.xs),
              Icon(
                Icons.chevron_right_rounded,
                size: 20,
                color: palette.accent,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PersonExpensesSummaryCard extends StatelessWidget {
  final Person person;
  final bool isSelf;
  final String currencyCode;
  final int expenseCount;
  final int totalShareMinor;
  final int totalPaidMinor;
  final bool trimZeroDecimals;

  const _PersonExpensesSummaryCard({
    required this.person,
    required this.isSelf,
    required this.currencyCode,
    required this.expenseCount,
    required this.totalShareMinor,
    required this.totalPaidMinor,
    required this.trimZeroDecimals,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final countLabel =
        expenseCount == 1 ? '1 expense' : '$expenseCount expenses';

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
          Padding(
            padding: const EdgeInsets.all(AppSpacing.lg),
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
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        countLabel,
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
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.lg,
              vertical: AppSpacing.md,
            ),
            child: IntrinsicHeight(
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'Total expense',
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: palette.inkSecondary,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.xs),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: AnimatedAmount(
                            money: Money(totalShareMinor, currencyCode),
                            trimZeroDecimals: trimZeroDecimals,
                            style: AppTypography.amountLarge(palette),
                            color: palette.inkPrimary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const VerticalDivider(
                    width: AppSpacing.xl,
                    thickness: 1,
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'Total paid',
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: palette.inkSecondary,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.xs),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: AnimatedAmount(
                            money: Money(totalPaidMinor, currencyCode),
                            trimZeroDecimals: trimZeroDecimals,
                            style: AppTypography.amountBody(palette),
                            color: palette.inflow,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PersonExpenseRow extends StatelessWidget {
  final PersonSpaceExpenseItem item;
  final Category? category;
  final String currencyCode;
  final bool trimZeroDecimals;
  final String personId;
  final String Function(String personId) personName;
  final String Function(int minor) formatAmount;

  const _PersonExpenseRow({
    required this.item,
    required this.category,
    required this.currencyCode,
    required this.trimZeroDecimals,
    required this.personId,
    required this.personName,
    required this.formatAmount,
  });

  String _paidByLabel() {
    final entries = item.paidMinorByPerson.entries
        .where((e) => e.value > 0)
        .toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    if (entries.isEmpty) {
      return 'Paid by —';
    }
    if (entries.length == 1) {
      final payerId = entries.first.key;
      final label = personName(payerId);
      return 'Paid by $label';
    }
    final payerNames = entries.map((e) => personName(e.key)).join(', ');
    if (item.paidMinor > 0) {
      return 'Paid by $payerNames • Paid ${formatAmount(item.paidMinor)}';
    }
    return 'Paid by $payerNames';
  }

  String _shareSubtitle() {
    final total = item.transaction.amountMinor;
    if (total <= 0) return 'Share';
    if (item.shareMinor == total) return 'Full share';
    final percent = ((item.shareMinor * 100) / total).round();
    return 'Share ($percent%)';
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final tx = item.transaction;
    final cat = category;

    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.md,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          if (cat != null)
            SpaceBadge(
              iconKey: cat.iconKey,
              colorKey: cat.colorKey,
              size: 36,
              iconSize: 18,
              borderRadius: AppRadii.sm,
            )
          else
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: palette.surfaceRaised,
                borderRadius: AppRadii.smBorder,
              ),
              alignment: Alignment.center,
              child: Icon(
                Icons.receipt_long_rounded,
                size: 18,
                color: palette.inkSecondary,
              ),
            ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  tx.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '${formatShortDate(tx.occurredAtMs)} • Total ${formatAmount(tx.amountMinor)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: palette.inkSecondary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  _paidByLabel(),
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
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            mainAxisSize: MainAxisSize.min,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 120),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: AnimatedAmount(
                    money: Money(item.shareMinor, currencyCode),
                    trimZeroDecimals: trimZeroDecimals,
                    style: AppTypography.amountBody(palette),
                  ),
                ),
              ),
              const SizedBox(height: 2),
              Text(
                _shareSubtitle(),
                style: theme.textTheme.labelSmall?.copyWith(
                  color: palette.inkMuted,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
