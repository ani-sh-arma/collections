import 'package:collections/app/router.dart';
import 'package:collections/core/di/service_locator.dart';
import 'package:collections/core/domain/domain.dart';
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/repositories/repositories.dart';
import 'package:collections/design/design.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../cubit/people_cubit.dart';
import '../cubit/people_state.dart';
import '../widgets/person_sheets.dart';

/// Cross-space directory of contacts with pairwise net balances and quick settle.
class PeopleTab extends StatelessWidget {
  final PersonRepository? personRepository;
  final SettlementRepository? settlementRepository;
  final SpaceRepository? spaceRepository;
  final TransactionRepository? transactionRepository;
  final PreferencesRepository? preferencesRepository;
  final ValueChanged<String>? onOpenPerson;

  const PeopleTab({
    super.key,
    this.personRepository,
    this.settlementRepository,
    this.spaceRepository,
    this.transactionRepository,
    this.preferencesRepository,
    this.onOpenPerson,
  });

  String _currencyCode() {
    if (preferencesRepository != null) {
      return preferencesRepository!.getDefaultCurrencyCode();
    }
    if (sl.isRegistered<PreferencesRepository>()) {
      return sl<PreferencesRepository>().getDefaultCurrencyCode();
    }
    return 'INR';
  }

  @override
  Widget build(BuildContext context) {
    final resolvedPersonRepo = personRepository ?? sl<PersonRepository>();
    final resolvedSettlementRepo =
        settlementRepository ?? sl<SettlementRepository>();
    final resolvedSpaceRepo = spaceRepository ??
        (sl.isRegistered<SpaceRepository>() ? sl<SpaceRepository>() : null);
    final resolvedPrefs = preferencesRepository ??
        (sl.isRegistered<PreferencesRepository>()
            ? sl<PreferencesRepository>()
            : null);

    return BlocProvider<PeopleCubit>(
      create: (_) => PeopleCubit(
        personRepo: resolvedPersonRepo,
        settlementRepo: resolvedSettlementRepo,
        currencyCode: _currencyCode(),
      ),
      child: _PeopleTabBody(
        personRepository: resolvedPersonRepo,
        settlementRepository: resolvedSettlementRepo,
        spaceRepository: resolvedSpaceRepo,
        preferencesRepository: resolvedPrefs,
        onOpenPerson: onOpenPerson,
      ),
    );
  }
}

class _PeopleTabBody extends StatelessWidget {
  final PersonRepository personRepository;
  final SettlementRepository settlementRepository;
  final SpaceRepository? spaceRepository;
  final PreferencesRepository? preferencesRepository;
  final ValueChanged<String>? onOpenPerson;

  const _PeopleTabBody({
    required this.personRepository,
    required this.settlementRepository,
    required this.spaceRepository,
    required this.preferencesRepository,
    required this.onOpenPerson,
  });

  void _openPerson(BuildContext context, String personId) {
    if (onOpenPerson != null) {
      onOpenPerson!(personId);
      return;
    }
    Navigator.of(context).pushNamed(
      AppRoutes.personDetail,
      arguments: personId,
    );
  }

  Future<void> _showPersonActions(
    BuildContext context,
    Person person,
  ) async {
    final cubit = context.read<PeopleCubit>();
    final action = await showModalBottomSheet<_PersonAction>(
      context: context,
      useSafeArea: true,
      builder: (sheetContext) {
        final palette = sheetContext.palette;
        final textTheme = Theme.of(sheetContext).textTheme;
        return Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg,
            0,
            AppSpacing.lg,
            AppSpacing.xxl,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.sm,
                  vertical: AppSpacing.sm,
                ),
                child: Text(person.name, style: textTheme.titleMedium),
              ),
              const Divider(),
              ListTile(
                leading: const Icon(Icons.edit_outlined),
                title: const Text('Edit'),
                shape: const RoundedRectangleBorder(
                  borderRadius: AppRadii.mdBorder,
                ),
                onTap: () => Navigator.of(sheetContext).pop(_PersonAction.edit),
              ),
              ListTile(
                leading: Icon(
                  Icons.person_remove_outlined,
                  color: palette.outflow,
                ),
                title: Text(
                  'Remove',
                  style: textTheme.bodyLarge?.copyWith(color: palette.outflow),
                ),
                shape: const RoundedRectangleBorder(
                  borderRadius: AppRadii.mdBorder,
                ),
                onTap: () =>
                    Navigator.of(sheetContext).pop(_PersonAction.remove),
              ),
            ],
          ),
        );
      },
    );

    if (!context.mounted || action == null) return;
    if (action == _PersonAction.edit) {
      await showPersonFormSheet(
        context,
        existing: person,
        personRepo: personRepository,
      );
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Remove ${person.name}?'),
        content: const Text(
          'They will be hidden from your people list. Existing spaces and expenses stay intact.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: dialogContext.palette.outflow,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );

    if (confirmed != true || !context.mounted) return;
    await AppHaptics.medium();
    await cubit.softDeletePerson(person.id);
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<PeopleCubit, PeopleState>(
      builder: (context, state) {
        if (state.isLoading && state.entries.isEmpty) {
          return const Center(child: CircularProgressIndicator());
        }

        if (state.errorMessage != null && state.entries.isEmpty) {
          return ErrorRecoveryView(
            title: 'Could not load people',
            message: state.errorMessage,
            onRetry: () => context.read<PeopleCubit>().retry(),
          );
        }

        if (state.entries.isEmpty) {
          return EmptyStateView(
            icon: Icons.people_outline_rounded,
            title: 'No people yet',
            message:
                'Add friends, flatmates, or teammates to track IOUs and settle up across spaces.',
            actionLabel: 'Add person',
            onAction: () => showPersonFormSheet(
              context,
              personRepo: personRepository,
            ),
          );
        }

        return ListView(
          padding: const EdgeInsets.only(bottom: 96),
          children: [
            _PeopleSummaryStrip(state: state),
            LedgerSectionHeader(
              title: 'Contacts',
              actionLabel: 'Add person',
              onAction: () => showPersonFormSheet(
                context,
                personRepo: personRepository,
              ),
            ),
            const Divider(height: 1),
            for (var i = 0; i < state.entries.length; i++) ...[
              _PersonRow(
                entry: state.entries[i],
                currencyCode: state.currencyCode,
                onTap: () => _openPerson(context, state.entries[i].person.id),
                onLongPress: () =>
                    _showPersonActions(context, state.entries[i].person),
                onSettle: () => showSettleUpSheet(
                  context,
                  person: state.entries[i].person,
                  breakdown: state.entries[i].breakdown,
                  settlementRepo: settlementRepository,
                  spaceRepo: spaceRepository,
                  prefs: preferencesRepository,
                ),
              ),
              const Divider(height: 1, indent: 68),
            ],
          ],
        );
      },
    );
  }
}

enum _PersonAction { edit, remove }

class _PeopleSummaryStrip extends StatelessWidget {
  final PeopleState state;

  const _PeopleSummaryStrip({required this.state});

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final textTheme = Theme.of(context).textTheme;
    final currency = state.currencyCode;
    final owedText = Money(state.totalOwedToYouMinor, currency).format();
    final oweText = Money(state.totalYouOweMinor, currency).format();

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.md,
        AppSpacing.lg,
        AppSpacing.xl,
      ),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: palette.hairline, width: 1),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Net across all spaces',
            style: textTheme.bodyMedium?.copyWith(color: palette.inkSecondary),
          ),
          const SizedBox(height: AppSpacing.xs),
          AnimatedAmount(
            money: Money(state.netMinor, currency),
            showSign: true,
            colorBySign: true,
            style: AppTypography.amountHero(palette),
          ),
          const SizedBox(height: AppSpacing.md),
          Wrap(
            spacing: AppSpacing.xl,
            runSpacing: AppSpacing.xs,
            children: [
              Text(
                "You're owed $owedText",
                style: AppTypography.amountSmall(palette).copyWith(
                  color: state.totalOwedToYouMinor > 0
                      ? palette.inflow
                      : palette.inkSecondary,
                ),
              ),
              Text(
                'You owe $oweText',
                style: AppTypography.amountSmall(palette).copyWith(
                  color: state.totalYouOweMinor > 0
                      ? palette.outflow
                      : palette.inkSecondary,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _PersonRow extends StatelessWidget {
  final PersonCrossSpaceBalance entry;
  final String currencyCode;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback onSettle;

  const _PersonRow({
    required this.entry,
    required this.currencyCode,
    required this.onTap,
    required this.onLongPress,
    required this.onSettle,
  });

  String _subtitle() {
    final count = entry.breakdown.length;
    if (count == 0) return 'Settled';
    if (count == 1) return entry.breakdown.first.spaceTitle;
    return '$count spaces';
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final textTheme = Theme.of(context).textTheme;
    final isSettled = entry.totalNetMinor == 0;

    return TactilePressable(
      onTap: onTap,
      onLongPress: onLongPress,
      pressedScale: 0.99,
      haptic: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.lg,
          vertical: AppSpacing.md,
        ),
        child: Row(
          children: [
            PersonAvatar(
              name: entry.person.name,
              colorKey: entry.person.avatarColorKey,
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entry.person.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.titleSmall,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    _subtitle(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodySmall?.copyWith(
                      color: palette.inkSecondary,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            if (isSettled)
              Text(
                'Settled',
                style: textTheme.bodySmall?.copyWith(color: palette.inkMuted),
              )
            else ...[
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                mainAxisSize: MainAxisSize.min,
                children: [
                  AnimatedAmount(
                    money: Money(entry.totalNetMinor, currencyCode),
                    showSign: true,
                    colorBySign: true,
                    style: AppTypography.amountBody(palette),
                  ),
                  TextButton(
                    onPressed: onSettle,
                    style: TextButton.styleFrom(
                      minimumSize: const Size(0, 28),
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.xs + 2,
                        vertical: 2,
                      ),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      visualDensity: VisualDensity.compact,
                    ),
                    child: const Text('Settle'),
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
