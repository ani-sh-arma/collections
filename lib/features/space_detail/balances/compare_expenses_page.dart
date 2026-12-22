import 'dart:async';

import 'package:collections/core/database/seed.dart' as seed show selfPersonId;
import 'package:collections/core/domain/domain.dart';
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/repositories/repositories.dart';
import 'package:collections/core/sync/sync_types.dart';
import 'package:collections/design/design.dart';
import 'package:collections/features/common/date_labels.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'expense_comparison.dart';
import 'person_space_expenses_page.dart';

/// Displays an interactive breakdown comparing equally shared (common) expenses
/// against individual/varying expenses across all members of a [Space].
class CompareExpensesPage extends StatefulWidget {
  final Space space;
  final Map<String, Person> peopleById;
  final Map<String, Category> categoriesById;
  final List<Person> members;
  final TransactionRepository transactionRepo;
  final String selfPersonId;
  final bool trimZeroDecimals;

  const CompareExpensesPage({
    super.key,
    required this.space,
    required this.peopleById,
    this.categoriesById = const {},
    this.members = const [],
    required this.transactionRepo,
    this.selfPersonId = seed.selfPersonId,
    this.trimZeroDecimals = true,
  });

  @override
  State<CompareExpensesPage> createState() => _CompareExpensesPageState();
}

class _CompareExpensesPageState extends State<CompareExpensesPage> {
  StreamSubscription<List<TransactionWithDetails>>? _txSub;
  List<TransactionWithDetails>? _transactions;
  Object? _error;
  bool _commonExpanded = false;
  String? _selectedPersonId;

  @override
  void initState() {
    super.initState();
    _subscribe();
  }

  @override
  void didUpdateWidget(covariant CompareExpensesPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.space.id != widget.space.id ||
        oldWidget.transactionRepo != widget.transactionRepo) {
      _transactions = null;
      _error = null;
      if (oldWidget.space.id != widget.space.id) {
        _commonExpanded = false;
        _selectedPersonId = null;
      }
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

  String _personName(String personId) {
    final existing = widget.peopleById[personId];
    if (existing != null && existing.name.isNotEmpty) return existing.name;
    for (final member in widget.members) {
      if (member.id == personId && member.name.isNotEmpty) return member.name;
    }
    return personId == widget.selfPersonId ? 'You' : 'Member';
  }

  Person _resolvePerson(String personId) {
    final existing = widget.peopleById[personId];
    if (existing != null) return existing;
    for (final member in widget.members) {
      if (member.id == personId) return member;
    }
    return Person(
      id: personId,
      name: _personName(personId),
      isSelf: personId == widget.selfPersonId,
      sync: SyncMetadata.initial(nowMs: 0),
    );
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

  Map<String, Person> get _effectivePeopleById => {
        for (final member in widget.members) member.id: member,
        ...widget.peopleById,
      };

  Future<void> _copySummary(ExpenseComparisonResult comparison) async {
    final summary = formatExpenseComparisonSummary(
      space: widget.space,
      comparison: comparison,
      peopleById: _effectivePeopleById,
      selfPersonId: widget.selfPersonId,
      trimZeroDecimals: widget.trimZeroDecimals,
    );
    await Clipboard.setData(ClipboardData(text: summary));
    unawaited(AppHaptics.selection());
    _showSnackBar('Summary copied');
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

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final transactions = _transactions;
    final comparison = transactions == null
        ? null
        : computeExpenseComparison(
            transactions,
            peopleById: _effectivePeopleById,
            spaceMembers: widget.members,
            selfPersonId: widget.selfPersonId,
          );

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Compare expenses',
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
            onPressed: comparison == null
                ? null
                : () => unawaited(_copySummary(comparison)),
          ),
        ],
      ),
      body: _buildBody(context, comparison),
    );
  }

  Widget _buildBody(BuildContext context, ExpenseComparisonResult? comparison) {
    final palette = context.palette;

    if (_error != null) {
      return ErrorRecoveryView(
        title: 'Could not load comparison',
        message: 'Try again in a moment.',
        onRetry: () {
          setState(() {
            _error = null;
            _transactions = null;
          });
          _subscribe();
        },
      );
    }

    if (comparison == null) {
      return Center(
        child: CircularProgressIndicator(
          strokeWidth: 2.5,
          color: palette.accent,
        ),
      );
    }

    if (comparison.commonExpenses.isEmpty &&
        comparison.varyingExpenses.isEmpty) {
      return const EmptyStateView(
        icon: Icons.compare_arrows_rounded,
        title: 'No expenses to compare',
        message:
            "Add split expenses to compare how each person's total breaks down.",
      );
    }

    final activeFilter = _selectedPersonId != null &&
            comparison.participantIds.contains(_selectedPersonId)
        ? _selectedPersonId
        : null;
    final visibleVarying = activeFilter == null
        ? comparison.varyingExpenses
        : comparison.varyingExpenses
            .where((item) => item.includedPersonIds.contains(activeFilter))
            .toList(growable: false);

    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.md,
            AppSpacing.lg,
            AppSpacing.xs,
          ),
          sliver: SliverToBoxAdapter(
            child: _CommonExpensesHeroCard(
              comparison: comparison,
              currencyCode: widget.space.currencyCode,
              trimZeroDecimals: widget.trimZeroDecimals,
              expanded: _commonExpanded,
              formatAmount: _fmt,
              onToggleExpanded: () {
                unawaited(AppHaptics.selection());
                setState(() => _commonExpanded = !_commonExpanded);
              },
            ),
          ),
        ),
        const SliverToBoxAdapter(
          child: LedgerSectionHeader(title: 'Per-person breakdown'),
        ),
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
          sliver: SliverToBoxAdapter(
            child: _PerPersonBreakdownCard(
              comparison: comparison,
              currencyCode: widget.space.currencyCode,
              selfPersonId: widget.selfPersonId,
              trimZeroDecimals: widget.trimZeroDecimals,
              resolvePerson: _resolvePerson,
              formatAmount: _fmt,
              onTapPerson: _openPersonExpenses,
            ),
          ),
        ),
        SliverToBoxAdapter(
          child: LedgerSectionHeader(
            title:
                'What caused the difference (${comparison.varyingExpenses.length})',
          ),
        ),
        if (comparison.varyingExpenses.isEmpty)
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
            sliver: SliverToBoxAdapter(
              child: _AllEqualCard(
                participantCount: comparison.participantIds.length,
                hasRoundingDifference: comparison.hasDifference,
                maxSpreadMinor:
                    comparison.maxPersonTotalMinor - comparison.minPersonTotalMinor,
                formatAmount: _fmt,
              ),
            ),
          )
        else ...[
          if (comparison.participantIds.length > 1)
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
                        setState(() => _selectedPersonId = null);
                      },
                    ),
                    for (final personId in comparison.participantIds) ...[
                      const SizedBox(width: AppSpacing.sm),
                      ChoiceChip(
                        label: Text(_personName(personId)),
                        selected: activeFilter == personId,
                        onSelected: (selected) {
                          unawaited(AppHaptics.selection());
                          setState(
                            () => _selectedPersonId = selected ? personId : null,
                          );
                        },
                      ),
                    ],
                  ],
                ),
              ),
            ),
          if (visibleVarying.isEmpty && activeFilter != null)
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
              sliver: SliverToBoxAdapter(
                child: _NoExtraExpensesCard(
                  personName: _personName(activeFilter),
                ),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
              sliver: SliverList.separated(
                itemCount: visibleVarying.length,
                separatorBuilder: (_, _) =>
                    const SizedBox(height: AppSpacing.md),
                itemBuilder: (context, index) {
                  final item = visibleVarying[index];
                  final categoryId = item.transaction.categoryId;
                  return _VaryingExpenseCard(
                    item: item,
                    participantCount: comparison.participantIds.length,
                    category: categoryId == null
                        ? null
                        : widget.categoriesById[categoryId],
                    currencyCode: widget.space.currencyCode,
                    selfPersonId: widget.selfPersonId,
                    trimZeroDecimals: widget.trimZeroDecimals,
                    activeFilterPersonId: activeFilter,
                    resolvePerson: _resolvePerson,
                    personName: _personName,
                    formatAmount: _fmt,
                  );
                },
              ),
            ),
        ],
        const SliverToBoxAdapter(child: SizedBox(height: AppSpacing.xxl)),
      ],
    );
  }
}

class _CommonExpensesHeroCard extends StatelessWidget {
  final ExpenseComparisonResult comparison;
  final String currencyCode;
  final bool trimZeroDecimals;
  final bool expanded;
  final String Function(int minor) formatAmount;
  final VoidCallback onToggleExpanded;

  const _CommonExpensesHeroCard({
    required this.comparison,
    required this.currencyCode,
    required this.trimZeroDecimals,
    required this.expanded,
    required this.formatAmount,
    required this.onToggleExpanded,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final commonCount = comparison.commonExpenses.length;
    final participantCount = comparison.participantIds.length;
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
          Padding(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Equally shared by everyone',
                        style: theme.textTheme.titleSmall,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.sm + 2,
                        vertical: AppSpacing.xs,
                      ),
                      decoration: BoxDecoration(
                        color: palette.accentSubtle,
                        borderRadius: AppRadii.pillBorder,
                      ),
                      child: Text(
                        participantCount == 1
                            ? '1 member'
                            : 'All $participantCount members',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: palette.accent,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.md),
                if (commonCount > 0)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: Wrap(
                          crossAxisAlignment: WrapCrossAlignment.end,
                          spacing: AppSpacing.xs + 2,
                          runSpacing: 2,
                          children: [
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: comparison.hasCommonRoundingDifference
                                  ? Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          '~',
                                          style:
                                              AppTypography.amountLarge(palette)
                                                  .copyWith(
                                            color: palette.accent,
                                          ),
                                        ),
                                        AnimatedAmount(
                                          money: Money(
                                            comparison.commonPerPersonMinor,
                                            currencyCode,
                                          ),
                                          trimZeroDecimals: trimZeroDecimals,
                                          style:
                                              AppTypography.amountLarge(palette),
                                          color: palette.accent,
                                        ),
                                      ],
                                    )
                                  : AnimatedAmount(
                                      money: Money(
                                        comparison.commonPerPersonMinor,
                                        currencyCode,
                                      ),
                                      trimZeroDecimals: trimZeroDecimals,
                                      style: AppTypography.amountLarge(palette),
                                      color: palette.accent,
                                    ),
                            ),
                            Padding(
                              padding: const EdgeInsets.only(bottom: 3),
                              child: Text(
                                '/ person',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: palette.inkSecondary,
                                ),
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
                          Text(
                            'Total ${formatAmount(comparison.commonTotalMinor)}',
                            style: theme.textTheme.bodySmall
                                ?.copyWith(
                                  color: palette.inkPrimary,
                                  fontWeight: FontWeight.w600,
                                )
                                .tabular,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '$commonCount ${commonCount == 1 ? 'expense' : 'expenses'}',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: palette.inkSecondary,
                            ),
                          ),
                        ],
                      ),
                    ],
                  )
                else
                  Text(
                    'No expenses were split equally among all $participantCount members.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: palette.inkSecondary,
                    ),
                  ),
              ],
            ),
          ),
          if (commonCount > 0) ...[
            const Divider(height: 1),
            InkWell(
              key: const Key('compare_common_expand_button'),
              onTap: onToggleExpanded,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.lg,
                  vertical: AppSpacing.md,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${expanded ? 'Hide' : 'View'} $commonCount shared ${commonCount == 1 ? 'expense' : 'expenses'}',
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: palette.accent,
                        ),
                      ),
                    ),
                    AnimatedRotation(
                      turns: expanded ? 0.5 : 0.0,
                      duration: motionDuration,
                      curve: AppMotion.easeOut,
                      child: Icon(
                        Icons.keyboard_arrow_down_rounded,
                        color: palette.accent,
                        size: 20,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            AnimatedCrossFade(
              firstChild: const SizedBox(width: double.infinity),
              secondChild: ColoredBox(
                color: palette.surfaceRaised,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Divider(height: 1),
                    for (var i = 0; i < commonCount; i++) ...[
                      _CommonExpenseRow(
                        item: comparison.commonExpenses[i],
                        participantCount: participantCount,
                        formatAmount: formatAmount,
                      ),
                      if (i < commonCount - 1)
                        const Divider(
                          height: 1,
                          indent: AppSpacing.lg,
                          endIndent: AppSpacing.lg,
                        ),
                    ],
                  ],
                ),
              ),
              crossFadeState: expanded
                  ? CrossFadeState.showSecond
                  : CrossFadeState.showFirst,
              duration: motionDuration,
              sizeCurve: AppMotion.easeOut,
            ),
          ],
        ],
      ),
    );
  }
}

class _CommonExpenseRow extends StatelessWidget {
  final CommonExpenseItem item;
  final int participantCount;
  final String Function(int minor) formatAmount;

  const _CommonExpenseRow({
    required this.item,
    required this.participantCount,
    required this.formatAmount,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final divisor = participantCount > 0 ? participantCount : 1;
    final perPersonMinor = (item.totalMinor / divisor).round();

    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.md,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  item.transaction.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  formatShortDate(item.transaction.occurredAtMs),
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
              Text(
                formatAmount(item.totalMinor),
                style: AppTypography.amountSmall(palette).copyWith(
                  color: palette.inkPrimary,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                '${item.isPerPersonExact ? '' : '~'}${formatAmount(perPersonMinor)} each',
                style: theme.textTheme.labelSmall
                    ?.copyWith(color: palette.inkMuted)
                    .tabular,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _PerPersonBreakdownCard extends StatelessWidget {
  final ExpenseComparisonResult comparison;
  final String currencyCode;
  final String selfPersonId;
  final bool trimZeroDecimals;
  final Person Function(String personId) resolvePerson;
  final String Function(int minor) formatAmount;
  final void Function(String personId) onTapPerson;

  const _PerPersonBreakdownCard({
    required this.comparison,
    required this.currencyCode,
    required this.selfPersonId,
    required this.trimZeroDecimals,
    required this.resolvePerson,
    required this.formatAmount,
    required this.onTapPerson,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final persons = comparison.personComparisons;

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
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.lg,
              vertical: AppSpacing.md,
            ),
            child: Wrap(
              spacing: AppSpacing.lg,
              runSpacing: AppSpacing.xs,
              children: [
                _LegendDot(
                  color: palette.accent,
                  label: 'Common (equal)',
                ),
                _LegendDot(
                  color: palette.planned,
                  label: 'Individual / varying',
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          for (var i = 0; i < persons.length; i++) ...[
            _PerPersonRow(
              comparison: persons[i],
              person: resolvePerson(persons[i].personId),
              currencyCode: currencyCode,
              isSelf: persons[i].personId == selfPersonId,
              trimZeroDecimals: trimZeroDecimals,
              hasDifference: comparison.hasDifference,
              maxPersonTotalMinor: comparison.maxPersonTotalMinor,
              formatAmount: formatAmount,
              onTap: () => onTapPerson(persons[i].personId),
            ),
            if (i < persons.length - 1)
              const Divider(
                height: 1,
                indent: AppSpacing.lg,
                endIndent: AppSpacing.lg,
              ),
          ],
        ],
      ),
    );
  }
}

class _LegendDot extends StatelessWidget {
  final Color color;
  final String label;

  const _LegendDot({
    required this.color,
    required this.label,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
          ),
        ),
        const SizedBox(width: AppSpacing.xs + 2),
        Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(
            color: palette.inkSecondary,
          ),
        ),
      ],
    );
  }
}

class _PerPersonRow extends StatelessWidget {
  final PersonExpenseComparison comparison;
  final Person person;
  final String currencyCode;
  final bool isSelf;
  final bool trimZeroDecimals;
  final bool hasDifference;
  final int maxPersonTotalMinor;
  final String Function(int minor) formatAmount;
  final VoidCallback onTap;

  const _PerPersonRow({
    required this.comparison,
    required this.person,
    required this.currencyCode,
    required this.isSelf,
    required this.trimZeroDecimals,
    required this.hasDifference,
    required this.maxPersonTotalMinor,
    required this.formatAmount,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final motionDuration = AppMotion.effective(context, AppMotion.standard);
    final baseFormulaStyle = theme.textTheme.bodySmall
        ?.copyWith(color: palette.inkSecondary)
        .tabular;

    return InkWell(
      key: Key('compare_person_row_${comparison.personId}'),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.lg,
          vertical: AppSpacing.md,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                PersonAvatar(
                  name: person.name,
                  colorKey: person.avatarColorKey,
                  isSelf: isSelf,
                  size: 34,
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: AppSpacing.xs + 2,
                    runSpacing: AppSpacing.xs,
                    children: [
                      Text(
                        person.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (isSelf)
                        _CompactBadge(
                          label: 'You',
                          backgroundColor: palette.accentSubtle,
                          textColor: palette.accent,
                          borderRadius: AppRadii.smBorder,
                        ),
                      if (hasDifference)
                        comparison.deltaFromMinMinor > 0
                            ? _CompactBadge(
                                label:
                                    '+${formatAmount(comparison.deltaFromMinMinor)}',
                                backgroundColor: palette.plannedSubtle,
                                textColor: palette.planned,
                                tabular: true,
                              )
                            : _CompactBadge(
                                label: 'Lowest',
                                backgroundColor: palette.inflowSubtle,
                                textColor: palette.inflow,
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
                      money: Money(comparison.totalMinor, currencyCode),
                      trimZeroDecimals: trimZeroDecimals,
                      style: AppTypography.amountBody(palette),
                    ),
                  ),
                ),
                const SizedBox(width: 2),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 16,
                  color: palette.inkMuted,
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            ClipRRect(
              borderRadius: AppRadii.pillBorder,
              child: Container(
                height: 8,
                color: palette.surfaceRaised,
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final maxWidth = constraints.maxWidth;
                    final commonWidth = maxPersonTotalMinor > 0
                        ? (maxWidth *
                                (comparison.commonMinor / maxPersonTotalMinor))
                            .clamp(0.0, maxWidth)
                        : 0.0;
                    final remaining =
                        (maxWidth - commonWidth).clamp(0.0, maxWidth);
                    final individualWidth = maxPersonTotalMinor > 0
                        ? (maxWidth *
                                (comparison.individualMinor /
                                    maxPersonTotalMinor))
                            .clamp(0.0, remaining)
                        : 0.0;
                    return Row(
                      children: [
                        AnimatedContainer(
                          duration: motionDuration,
                          curve: AppMotion.easeOut,
                          width: commonWidth,
                          height: 8,
                          color: palette.accent,
                        ),
                        AnimatedContainer(
                          duration: motionDuration,
                          curve: AppMotion.easeOut,
                          width: individualWidth,
                          height: 8,
                          color: palette.planned,
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.xs + 2),
            Text.rich(
              TextSpan(
                style: baseFormulaStyle,
                children: [
                  TextSpan(
                    text: 'Common ${formatAmount(comparison.commonMinor)}',
                  ),
                  TextSpan(
                    text: '  +  ',
                    style: TextStyle(color: palette.inkMuted),
                  ),
                  TextSpan(
                    text:
                        'Individual ${formatAmount(comparison.individualMinor)}',
                    style: comparison.individualMinor > 0
                        ? TextStyle(
                            color: palette.planned,
                            fontWeight: FontWeight.w600,
                          )
                        : null,
                  ),
                  TextSpan(
                    text: '  =  ',
                    style: TextStyle(color: palette.inkMuted),
                  ),
                  TextSpan(
                    text: formatAmount(comparison.totalMinor),
                    style: TextStyle(
                      color: palette.inkPrimary,
                      fontWeight: FontWeight.w600,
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

class _CompactBadge extends StatelessWidget {
  final String label;
  final Color backgroundColor;
  final Color textColor;
  final BorderRadius borderRadius;
  final bool tabular;

  const _CompactBadge({
    required this.label,
    required this.backgroundColor,
    required this.textColor,
    this.borderRadius = AppRadii.pillBorder,
    this.tabular = false,
  });

  @override
  Widget build(BuildContext context) {
    final baseStyle = Theme.of(context).textTheme.labelSmall?.copyWith(
          color: textColor,
          fontWeight: FontWeight.w600,
        );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: borderRadius,
      ),
      child: Text(
        label,
        style: tabular ? baseStyle?.tabular : baseStyle,
      ),
    );
  }
}

class _AllEqualCard extends StatelessWidget {
  final int participantCount;
  final bool hasRoundingDifference;
  final int maxSpreadMinor;
  final String Function(int minor) formatAmount;

  const _AllEqualCard({
    required this.participantCount,
    required this.hasRoundingDifference,
    required this.maxSpreadMinor,
    required this.formatAmount,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final title = hasRoundingDifference
        ? 'Equally split (rounding difference)'
        : 'Everyone spent equally';
    final subtitle = hasRoundingDifference
        ? 'All expenses were split equally among all $participantCount participants; the ${formatAmount(maxSpreadMinor)} difference is from rounding remainders.'
        : 'All expenses in this space were split equally among all $participantCount participants.';

    return Material(
      color: palette.surface,
      shape: RoundedRectangleBorder(
        borderRadius: AppRadii.mdBorder,
        side: BorderSide(color: palette.hairline, width: 1),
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
                Icons.check_circle_outline_rounded,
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
                  Text(
                    title,
                    style: theme.textTheme.titleSmall,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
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

class _NoExtraExpensesCard extends StatelessWidget {
  final String personName;

  const _NoExtraExpensesCard({required this.personName});

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);

    return Material(
      color: palette.surface,
      shape: RoundedRectangleBorder(
        borderRadius: AppRadii.mdBorder,
        side: BorderSide(color: palette.hairline, width: 1),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '$personName has no extra expenses',
              style: theme.textTheme.titleSmall,
            ),
            const SizedBox(height: 2),
            Text(
              'Only included in equally shared expenses.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: palette.inkSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _VaryingExpenseCard extends StatelessWidget {
  final VaryingExpenseItem item;
  final int participantCount;
  final Category? category;
  final String currencyCode;
  final String selfPersonId;
  final bool trimZeroDecimals;
  final String? activeFilterPersonId;
  final Person Function(String personId) resolvePerson;
  final String Function(String personId) personName;
  final String Function(int minor) formatAmount;

  const _VaryingExpenseCard({
    required this.item,
    required this.participantCount,
    required this.category,
    required this.currencyCode,
    required this.selfPersonId,
    required this.trimZeroDecimals,
    required this.activeFilterPersonId,
    required this.resolvePerson,
    required this.personName,
    required this.formatAmount,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final tx = item.transaction;
    final cat = category;

    final String splitLabel;
    final Color splitBg;
    final Color splitFg;
    if (item.isSubsetEqual) {
      splitLabel =
          '${item.includedPersonIds.length} of $participantCount • Equal';
      splitBg = palette.accentSubtle;
      splitFg = palette.accent;
    } else if (item.excludedPersonIds.isNotEmpty) {
      splitLabel =
          '${item.includedPersonIds.length} of $participantCount • Custom';
      splitBg = palette.plannedSubtle;
      splitFg = palette.planned;
    } else {
      splitLabel = 'Unequal split';
      splitBg = palette.plannedSubtle;
      splitFg = palette.planned;
    }

    final excludedNames = item.excludedPersonIds.map(personName).toList();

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
          Padding(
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
                      const SizedBox(height: AppSpacing.xs),
                      Wrap(
                        spacing: AppSpacing.sm,
                        runSpacing: AppSpacing.xs,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            formatShortDate(tx.occurredAtMs),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: palette.inkSecondary,
                            ),
                          ),
                          _CompactBadge(
                            label: splitLabel,
                            backgroundColor: splitBg,
                            textColor: splitFg,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 112),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerRight,
                    child: AnimatedAmount(
                      money: Money(item.totalMinor, currencyCode),
                      trimZeroDecimals: trimZeroDecimals,
                      style: AppTypography.amountBody(palette),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Wrap(
                  spacing: AppSpacing.sm,
                  runSpacing: AppSpacing.xs + 2,
                  children: [
                    for (final personId in item.includedPersonIds)
                      _SharePill(
                        person: resolvePerson(personId),
                        isSelf: personId == selfPersonId,
                        isHighlighted: personId == activeFilterPersonId,
                        amountText: formatAmount(
                          item.sharesByPerson[personId] ?? 0,
                        ),
                      ),
                  ],
                ),
                if (excludedNames.isNotEmpty) ...[
                  const SizedBox(height: AppSpacing.sm),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 1),
                        child: Icon(
                          Icons.person_off_outlined,
                          size: 14,
                          color: palette.inkMuted,
                        ),
                      ),
                      const SizedBox(width: AppSpacing.xs + 2),
                      Expanded(
                        child: Text(
                          'Not included: ${excludedNames.join(', ')}',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: palette.inkMuted,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SharePill extends StatelessWidget {
  final Person person;
  final bool isSelf;
  final bool isHighlighted;
  final String amountText;

  const _SharePill({
    required this.person,
    required this.isSelf,
    required this.isHighlighted,
    required this.amountText,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final fg = isHighlighted ? palette.accent : palette.inkPrimary;

    return Container(
      padding: const EdgeInsets.fromLTRB(4, 3, 10, 3),
      decoration: BoxDecoration(
        color: isHighlighted ? palette.accentSubtle : palette.surfaceRaised,
        borderRadius: AppRadii.pillBorder,
        border: Border.all(
          color: isHighlighted
              ? palette.accent.withValues(alpha: 0.45)
              : palette.hairline,
          width: 1,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          PersonAvatar(
            name: person.name,
            colorKey: person.avatarColorKey,
            isSelf: isSelf,
            size: 20,
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              person.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                color: fg,
                fontWeight: isHighlighted ? FontWeight.w600 : FontWeight.w500,
              ),
            ),
          ),
          const SizedBox(width: 6),
          Text(
            amountText,
            style: theme.textTheme.labelSmall
                ?.copyWith(
                  color: fg,
                  fontWeight: FontWeight.w700,
                )
                .tabular,
          ),
        ],
      ),
    );
  }
}
