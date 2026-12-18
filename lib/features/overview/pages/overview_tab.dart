import 'package:collections/app/router.dart';
import 'package:collections/core/database/seed.dart'
    show defaultPersonalSpaceId;
import 'package:collections/core/di/service_locator.dart';
import 'package:collections/core/domain/money.dart';
import 'package:collections/core/repositories/repositories.dart';
import 'package:collections/design/design.dart';
import 'package:collections/features/common/space_summary_tile.dart';
import 'package:collections/features/common/transaction_tile.dart';
import 'package:collections/features/quick_add/quick_add.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../cubit/overview_cubit.dart';
import '../cubit/overview_state.dart';

/// Home overview tab displaying monthly personal spend, cross-space balance
/// totals, pinned spaces, and recent ledger activity.
class OverviewTab extends StatelessWidget {
  final SpaceRepository? spaceRepository;
  final TransactionRepository? transactionRepository;
  final SettlementRepository? settlementRepository;
  final CategoryRepository? categoryRepository;
  final PersonRepository? personRepository;
  final VoidCallback? onSeeAllSpaces;
  final VoidCallback? onOpenPeople;
  final ValueChanged<String>? onOpenSpace;
  final bool trimZeroDecimals;

  const OverviewTab({
    super.key,
    this.spaceRepository,
    this.transactionRepository,
    this.settlementRepository,
    this.categoryRepository,
    this.personRepository,
    this.onSeeAllSpaces,
    this.onOpenPeople,
    this.onOpenSpace,
    this.trimZeroDecimals = true,
  });

  @override
  Widget build(BuildContext context) {
    return BlocProvider<OverviewCubit>(
      create: (_) => OverviewCubit(
        spaceRepository: spaceRepository ?? sl<SpaceRepository>(),
        transactionRepository:
            transactionRepository ?? sl<TransactionRepository>(),
        settlementRepository: settlementRepository ?? sl<SettlementRepository>(),
        categoryRepository: categoryRepository ?? sl<CategoryRepository>(),
        personRepository: personRepository ?? sl<PersonRepository>(),
      ),
      child: _OverviewTabBody(
        onSeeAllSpaces: onSeeAllSpaces,
        onOpenPeople: onOpenPeople,
        onOpenSpace: onOpenSpace,
        trimZeroDecimals: trimZeroDecimals,
      ),
    );
  }
}

class _OverviewTabBody extends StatelessWidget {
  final VoidCallback? onSeeAllSpaces;
  final VoidCallback? onOpenPeople;
  final ValueChanged<String>? onOpenSpace;
  final bool trimZeroDecimals;

  const _OverviewTabBody({
    this.onSeeAllSpaces,
    this.onOpenPeople,
    this.onOpenSpace,
    required this.trimZeroDecimals,
  });

  void _openSpace(BuildContext context, String spaceId) {
    if (onOpenSpace != null) {
      onOpenSpace!(spaceId);
      return;
    }
    Navigator.of(context).pushNamed(
      AppRoutes.spaceDetail,
      arguments: spaceId,
    );
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<OverviewCubit, OverviewState>(
      builder: (context, state) {
        if (state.status == OverviewStatus.initial) {
          return const Center(child: CircularProgressIndicator());
        }

        if (state.status == OverviewStatus.failure &&
            state.pinnedSpaces.isEmpty &&
            state.recentTransactions.isEmpty) {
          return ErrorRecoveryView(
            title: 'Could not load overview',
            message: state.errorMessage,
            onRetry: () => context.read<OverviewCubit>().retry(),
          );
        }

        final palette = context.palette;

        return CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: _NetPositionStrip(
                thisMonthSpendMinor: state.thisMonthSpendMinor,
                totalOwedToYouMinor: state.totalOwedToYouMinor,
                totalYouOweMinor: state.totalYouOweMinor,
                currencyCode: state.primaryCurrencyCode,
                trimZeroDecimals: trimZeroDecimals,
                onOpenPersonalSpace: () =>
                    _openSpace(context, defaultPersonalSpaceId),
                onOpenPeople: onOpenPeople,
              ),
            ),
            if (state.pinnedSpaces.isNotEmpty) ...[
              SliverToBoxAdapter(
                child: LedgerSectionHeader(
                  title: 'Pinned spaces',
                  actionLabel: 'See all',
                  onAction: onSeeAllSpaces,
                ),
              ),
              SliverToBoxAdapter(
                child: Divider(height: 1, color: palette.hairline),
              ),
              SliverList(
                delegate: SliverChildBuilderDelegate(
                  (context, index) {
                    final summary = state.pinnedSpaces[index];
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SpaceSummaryTile(
                          summary: summary,
                          trimZeroDecimals: trimZeroDecimals,
                          onTap: () => _openSpace(context, summary.space.id),
                        ),
                        Divider(
                          height: 1,
                          indent: AppSpacing.lg,
                          color: palette.hairline,
                        ),
                      ],
                    );
                  },
                  childCount: state.pinnedSpaces.length,
                ),
              ),
            ] else
              SliverToBoxAdapter(
                child: LedgerSectionHeader(
                  title: 'Pinned spaces',
                  actionLabel: 'See all',
                  onAction: onSeeAllSpaces,
                ),
              ),
            const SliverToBoxAdapter(
              child: LedgerSectionHeader(title: 'Recent'),
            ),
            if (state.recentTransactions.isEmpty)
              SliverToBoxAdapter(
                child: EmptyStateView(
                  icon: Icons.receipt_long_rounded,
                  title: 'No activity yet',
                  message:
                      'Record an expense, income, or group split to start tracking.',
                  actionLabel: 'Add expense',
                  onAction: () => showQuickAddExpenseSheet(context),
                ),
              )
            else ...[
              SliverToBoxAdapter(
                child: Divider(height: 1, color: palette.hairline),
              ),
              SliverList(
                delegate: SliverChildBuilderDelegate(
                  (context, index) {
                    final details = state.recentTransactions[index];
                    final tx = details.transaction;
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        TransactionTile(
                          details: details,
                          spaceTitle: state.spaceTitles[tx.spaceId],
                          category: tx.categoryId != null
                              ? state.categoriesById[tx.categoryId!]
                              : null,
                          personNames: state.personNames,
                          trimZeroDecimals: trimZeroDecimals,
                          onTap: () => showQuickAddExpenseSheet(
                            context,
                            existing: details,
                          ),
                        ),
                        Divider(
                          height: 1,
                          indent: AppSpacing.lg,
                          color: palette.hairline,
                        ),
                      ],
                    );
                  },
                  childCount: state.recentTransactions.length,
                ),
              ),
            ],
            const SliverToBoxAdapter(
              child: SizedBox(height: AppSpacing.xxxl * 2.5),
            ),
          ],
        );
      },
    );
  }
}

class _NetPositionStrip extends StatelessWidget {
  final int thisMonthSpendMinor;
  final int totalOwedToYouMinor;
  final int totalYouOweMinor;
  final String currencyCode;
  final bool trimZeroDecimals;
  final VoidCallback onOpenPersonalSpace;
  final VoidCallback? onOpenPeople;

  const _NetPositionStrip({
    required this.thisMonthSpendMinor,
    required this.totalOwedToYouMinor,
    required this.totalYouOweMinor,
    required this.currencyCode,
    required this.trimZeroDecimals,
    required this.onOpenPersonalSpace,
    this.onOpenPeople,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final textTheme = Theme.of(context).textTheme;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        TactilePressable(
          onTap: onOpenPersonalSpace,
          pressedScale: 0.99,
          haptic: true,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.lg,
              AppSpacing.lg,
              AppSpacing.md,
            ),
            child: Row(
              children: [
                Text(
                  'This month',
                  style: textTheme.bodyMedium?.copyWith(
                    color: palette.inkSecondary,
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerRight,
                      child: AnimatedAmount(
                        money: Money(thisMonthSpendMinor, currencyCode),
                        trimZeroDecimals: trimZeroDecimals,
                        style: AppTypography.amountHero(palette),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        TactilePressable(
          onTap: onOpenPeople,
          pressedScale: 0.99,
          haptic: onOpenPeople != null,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.xs,
              AppSpacing.lg,
              AppSpacing.lg,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        "You're owed",
                        style: textTheme.bodySmall?.copyWith(
                          color: palette.inkSecondary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      AnimatedAmount(
                        money: Money(totalOwedToYouMinor, currencyCode),
                        trimZeroDecimals: trimZeroDecimals,
                        style: AppTypography.amountBody(palette),
                        color: palette.inflow,
                      ),
                    ],
                  ),
                ),
                Container(
                  width: 1,
                  height: 32,
                  color: palette.hairline,
                  margin: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'You owe',
                        style: textTheme.bodySmall?.copyWith(
                          color: palette.inkSecondary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      AnimatedAmount(
                        money: Money(totalYouOweMinor, currencyCode),
                        trimZeroDecimals: trimZeroDecimals,
                        style: AppTypography.amountBody(palette),
                        color: palette.outflow,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        Divider(height: 1, color: palette.hairline),
      ],
    );
  }
}
