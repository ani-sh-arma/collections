import 'package:collections/app/router.dart';
import 'package:collections/core/di/service_locator.dart';
import 'package:collections/core/domain/domain.dart';
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/repositories/repositories.dart';
import 'package:collections/design/design.dart';
import 'package:collections/features/common/self_display_name.dart';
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

  bool _trimZeroDecimals() {
    if (preferencesRepository != null) {
      return preferencesRepository!.getTrimZeroDecimals();
    }
    if (sl.isRegistered<PreferencesRepository>()) {
      return sl<PreferencesRepository>().getTrimZeroDecimals();
    }
    return true;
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
        trimZeroDecimals: _trimZeroDecimals(),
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
    PersonCrossSpaceBalance entry,
  ) async {
    final person = entry.person;
    final cubit = context.read<PeopleCubit>();
    final messenger = ScaffoldMessenger.of(context);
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

    final hasUnsettled = !entry.isSettled;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Remove ${person.name}?'),
        content: Text(
          hasUnsettled
              ? 'This contact still has unsettled balances. Removing them hides their balance from People and Overview until restored.'
              : 'They will be hidden from your people list. Existing spaces and expenses stay intact.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: dialogContext.palette.outflow,
              foregroundColor: dialogContext.palette.onOutflow,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );

    if (confirmed != true || !context.mounted) return;
    await AppHaptics.medium();
    try {
      await cubit.softDeletePerson(person.id);
      if (!context.mounted) return;
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text('Removed ${person.name}'),
            action: SnackBarAction(
              label: 'Undo',
              onPressed: () async {
                try {
                  await cubit.restorePerson(person.id);
                } catch (_) {
                  messenger
                    ..hideCurrentSnackBar()
                    ..showSnackBar(
                      SnackBar(
                        content: Text('Could not restore ${person.name}.'),
                      ),
                    );
                }
              },
            ),
          ),
        );
    } catch (_) {
      if (!context.mounted) return;
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text('Could not remove ${person.name}.')),
        );
    }
  }

  Widget _buildContent(
    BuildContext context,
    PeopleState state, {
    required String currencyCode,
    required bool trimZeroDecimals,
  }) {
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
        _PeopleSummaryStrip(
          state: state,
          defaultCurrencyCode: currencyCode,
          trimZeroDecimals: trimZeroDecimals,
        ),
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
            defaultCurrencyCode: currencyCode,
            trimZeroDecimals: trimZeroDecimals,
            onTap: () => _openPerson(context, state.entries[i].person.id),
            onLongPress: () => _showPersonActions(context, state.entries[i]),
            onSettle: () => showSettleUpSheet(
              context,
              person: state.entries[i].person,
              breakdown: state.entries[i].breakdown,
              settlementRepo: settlementRepository,
              spaceRepo: spaceRepository,
              prefs: preferencesRepository,
              selfName: state.selfName,
            ),
          ),
          const Divider(height: 1, indent: 68),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final prefs = preferencesRepository;
    return BlocBuilder<PeopleCubit, PeopleState>(
      builder: (context, state) {
        if (prefs == null) {
          return _buildContent(
            context,
            state,
            currencyCode: state.currencyCode,
            trimZeroDecimals: state.trimZeroDecimals,
          );
        }
        return ValueListenableBuilder<UserPreferences>(
          valueListenable: prefs.preferencesListenable,
          builder: (context, userPrefs, _) {
            return _buildContent(
              context,
              state,
              currencyCode: userPrefs.defaultCurrencyCode,
              trimZeroDecimals: userPrefs.trimZeroDecimals,
            );
          },
        );
      },
    );
  }
}

enum _PersonAction { edit, remove }

class _PeopleSummaryStrip extends StatelessWidget {
  final PeopleState state;
  final String defaultCurrencyCode;
  final bool trimZeroDecimals;

  const _PeopleSummaryStrip({
    required this.state,
    required this.defaultCurrencyCode,
    required this.trimZeroDecimals,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final textTheme = Theme.of(context).textTheme;

    final owedByCurrency = state.owedToYouByCurrencyMinor;
    final oweByCurrency = state.youOweByCurrencyMinor;
    final netByCurrency = state.netByCurrencyMinor;

    final activeCurrencies = <String>{
      ...owedByCurrency.keys,
      ...oweByCurrency.keys,
      ...netByCurrency.keys,
    }.toList()
      ..sort();

    final primaryCurrency = activeCurrencies.contains(defaultCurrencyCode)
        ? defaultCurrencyCode
        : (activeCurrencies.isNotEmpty
            ? activeCurrencies.first
            : defaultCurrencyCode);
    final secondaryCurrencies =
        activeCurrencies.where((c) => c != primaryCurrency).toList();

    final primaryNet = netByCurrency[primaryCurrency] ?? 0;
    final primaryOwed = owedByCurrency[primaryCurrency] ?? 0;
    final primaryOwe = oweByCurrency[primaryCurrency] ?? 0;

    final owedText = Money(primaryOwed, primaryCurrency)
        .format(trimZeroDecimals: trimZeroDecimals);
    final oweText = Money(primaryOwe, primaryCurrency)
        .format(trimZeroDecimals: trimZeroDecimals);
    final extraOwed = owedByCurrency.entries
        .where((e) => e.key != primaryCurrency && e.value != 0)
        .map(
          (e) =>
              '+ ${Money(e.value, e.key).format(trimZeroDecimals: trimZeroDecimals)}',
        )
        .join(' · ');
    final extraOwe = oweByCurrency.entries
        .where((e) => e.key != primaryCurrency && e.value != 0)
        .map(
          (e) =>
              '+ ${Money(e.value, e.key).format(trimZeroDecimals: trimZeroDecimals)}',
        )
        .join(' · ');
    final owedDisplay =
        extraOwed.isEmpty ? owedText : '$owedText $extraOwed';
    final oweDisplay = extraOwe.isEmpty ? oweText : '$oweText $extraOwe';
    final hasAnyOwed = owedByCurrency.values.any((v) => v > 0);
    final hasAnyOwe = oweByCurrency.values.any((v) => v > 0);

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
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: AnimatedAmount(
                money: Money(primaryNet, primaryCurrency),
                showSign: true,
                colorBySign: true,
                trimZeroDecimals: trimZeroDecimals,
                style: AppTypography.amountHero(palette),
              ),
            ),
          ),
          if (secondaryCurrencies.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.xs),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: 2,
              children: [
                for (final code in secondaryCurrencies)
                  Text(
                    Money(netByCurrency[code] ?? 0, code).format(
                      showSign: true,
                      trimZeroDecimals: trimZeroDecimals,
                    ),
                    style: AppTypography.amountSmall(palette).copyWith(
                      color: (netByCurrency[code] ?? 0) > 0
                          ? palette.inflow
                          : (netByCurrency[code] ?? 0) < 0
                              ? palette.outflow
                              : palette.inkSecondary,
                    ),
                  ),
              ],
            ),
          ],
          const SizedBox(height: AppSpacing.md),
          Wrap(
            spacing: AppSpacing.xl,
            runSpacing: AppSpacing.xs,
            children: [
              Text(
                '${selfOwedSummaryLabel(state.selfName)} $owedDisplay',
                style: AppTypography.amountSmall(palette).copyWith(
                  color: hasAnyOwed
                      ? palette.inflow
                      : palette.inkSecondary,
                ),
              ),
              Text(
                '${selfOweSummaryLabel(state.selfName)} $oweDisplay',
                style: AppTypography.amountSmall(palette).copyWith(
                  color: hasAnyOwe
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
  final String defaultCurrencyCode;
  final bool trimZeroDecimals;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback onSettle;

  const _PersonRow({
    required this.entry,
    required this.defaultCurrencyCode,
    required this.trimZeroDecimals,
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
    final totals = entry.totalsByCurrencyMinor;
    final isSettled = entry.isSettled;
    final primaryCurrency = totals.containsKey(defaultCurrencyCode)
        ? defaultCurrencyCode
        : (totals.keys.isNotEmpty ? totals.keys.first : defaultCurrencyCode);
    final primaryAmount = totals[primaryCurrency] ?? 0;
    final secondaryEntries = totals.entries
        .where((e) => e.key != primaryCurrency)
        .toList();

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
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 148),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerRight,
                      child: AnimatedAmount(
                        money: Money(primaryAmount, primaryCurrency),
                        showSign: true,
                        colorBySign: true,
                        trimZeroDecimals: trimZeroDecimals,
                        style: AppTypography.amountBody(palette),
                      ),
                    ),
                  ),
                  if (secondaryEntries.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 148),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerRight,
                        child: Text(
                          secondaryEntries
                              .map(
                                (e) => Money(e.value, e.key).format(
                                  showSign: true,
                                  trimZeroDecimals: trimZeroDecimals,
                                ),
                              )
                              .join(' · '),
                          style: AppTypography.amountSmall(palette).copyWith(
                            color: palette.inkSecondary,
                          ),
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 2),
                  TextButton(
                    onPressed: onSettle,
                    style: TextButton.styleFrom(
                      minimumSize: const Size(0, 36),
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.sm,
                        vertical: AppSpacing.xs,
                      ),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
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
