import 'dart:async';

import 'package:collections/app/router.dart';
import 'package:collections/core/database/seed.dart' show selfPersonId;
import 'package:collections/core/di/service_locator.dart';
import 'package:collections/core/domain/domain.dart';
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/repositories/repositories.dart';
import 'package:collections/design/design.dart';
import 'package:collections/features/common/self_display_name.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../widgets/person_sheets.dart';

/// Detail view for a single contact showing cross-space balances and quick actions.
class PersonDetailPage extends StatelessWidget {
  final String personId;
  final PersonRepository? personRepository;
  final SettlementRepository? settlementRepository;
  final SpaceRepository? spaceRepository;
  final TransactionRepository? transactionRepository;
  final PreferencesRepository? preferencesRepository;
  final ValueChanged<String>? onOpenSpace;

  const PersonDetailPage({
    super.key,
    required this.personId,
    this.personRepository,
    this.settlementRepository,
    this.spaceRepository,
    this.transactionRepository,
    this.preferencesRepository,
    this.onOpenSpace,
  });

  @override
  Widget build(BuildContext context) {
    final resolvedPersonRepo = personRepository ?? sl<PersonRepository>();
    final resolvedSettlementRepo =
        settlementRepository ?? sl<SettlementRepository>();
    final resolvedSpaceRepo = spaceRepository ??
        (sl.isRegistered<SpaceRepository>() ? sl<SpaceRepository>() : null);
    final resolvedTxRepo = transactionRepository ??
        (sl.isRegistered<TransactionRepository>()
            ? sl<TransactionRepository>()
            : null);
    final resolvedPrefs = preferencesRepository ??
        (sl.isRegistered<PreferencesRepository>()
            ? sl<PreferencesRepository>()
            : null);

    return _PersonDetailView(
      personId: personId,
      personRepository: resolvedPersonRepo,
      settlementRepository: resolvedSettlementRepo,
      spaceRepository: resolvedSpaceRepo,
      transactionRepository: resolvedTxRepo,
      preferencesRepository: resolvedPrefs,
      onOpenSpace: onOpenSpace,
    );
  }
}

class _PersonDetailView extends StatefulWidget {
  final String personId;
  final PersonRepository personRepository;
  final SettlementRepository settlementRepository;
  final SpaceRepository? spaceRepository;
  final TransactionRepository? transactionRepository;
  final PreferencesRepository? preferencesRepository;
  final ValueChanged<String>? onOpenSpace;

  const _PersonDetailView({
    required this.personId,
    required this.personRepository,
    required this.settlementRepository,
    required this.spaceRepository,
    required this.transactionRepository,
    required this.preferencesRepository,
    required this.onOpenSpace,
  });

  @override
  State<_PersonDetailView> createState() => _PersonDetailViewState();
}

class _PersonDetailViewState extends State<_PersonDetailView> {
  StreamSubscription<Person?>? _personSub;
  StreamSubscription<Person?>? _selfSub;
  StreamSubscription<List<PersonCrossSpaceBalance>>? _balancesSub;

  Person? _person;
  String _selfName = 'You';
  PersonCrossSpaceBalance? _balance;
  bool _hasPerson = false;
  bool _hasBalances = false;
  String? _personError;
  String? _balancesError;

  String get _currencyCode =>
      widget.preferencesRepository?.getDefaultCurrencyCode() ?? 'INR';

  bool get _trimZeroDecimals =>
      widget.preferencesRepository?.getTrimZeroDecimals() ?? true;

  @override
  void initState() {
    super.initState();
    _subscribe();
  }

  @override
  void didUpdateWidget(covariant _PersonDetailView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.personId != widget.personId ||
        oldWidget.personRepository != widget.personRepository ||
        oldWidget.settlementRepository != widget.settlementRepository) {
      _cancelSubs();
      _hasPerson = false;
      _hasBalances = false;
      _personError = null;
      _balancesError = null;
      _subscribe();
    }
  }

  void _subscribe() {
    _personSub = widget.personRepository.watchPerson(widget.personId).listen(
      (person) {
        if (!mounted) return;
        setState(() {
          _person = person;
          _hasPerson = true;
          _personError = null;
        });
      },
      onError: (_) {
        if (!mounted) return;
        setState(() {
          _personError = 'Could not load person details.';
          _hasPerson = true;
        });
      },
    );

    _selfSub = widget.personRepository.watchPerson(selfPersonId).listen(
      (selfPerson) {
        if (!mounted) return;
        final resolved = resolveSelfDisplayName(selfPerson);
        if (resolved != _selfName) {
          setState(() => _selfName = resolved);
        }
      },
      onError: (_) {},
    );

    _balancesSub = widget.settlementRepository
        .watchCrossSpaceBalances(selfPersonId: selfPersonId)
        .listen(
      (entries) {
        if (!mounted) return;
        PersonCrossSpaceBalance? match;
        for (final entry in entries) {
          if (entry.person.id == widget.personId) {
            match = entry;
            break;
          }
        }
        setState(() {
          _balance = match;
          _hasBalances = true;
          _balancesError = null;
        });
      },
      onError: (_) {
        if (!mounted) return;
        setState(() {
          _balancesError = 'Could not load balances.';
          _hasBalances = true;
        });
      },
    );
  }

  void _retryAll() {
    _cancelSubs();
    setState(() {
      _hasPerson = false;
      _hasBalances = false;
      _personError = null;
      _balancesError = null;
    });
    _subscribe();
  }

  void _retryBalances() {
    _balancesSub?.cancel();
    setState(() {
      _hasBalances = false;
      _balancesError = null;
    });
    _balancesSub = widget.settlementRepository
        .watchCrossSpaceBalances(selfPersonId: selfPersonId)
        .listen(
      (entries) {
        if (!mounted) return;
        PersonCrossSpaceBalance? match;
        for (final entry in entries) {
          if (entry.person.id == widget.personId) {
            match = entry;
            break;
          }
        }
        setState(() {
          _balance = match;
          _hasBalances = true;
          _balancesError = null;
        });
      },
      onError: (_) {
        if (!mounted) return;
        setState(() {
          _balancesError = 'Could not load balances.';
          _hasBalances = true;
        });
      },
    );
  }

  void _cancelSubs() {
    _personSub?.cancel();
    _selfSub?.cancel();
    _balancesSub?.cancel();
  }

  @override
  void dispose() {
    _cancelSubs();
    super.dispose();
  }

  void _openSpace(String spaceId) {
    if (widget.onOpenSpace != null) {
      widget.onOpenSpace!(spaceId);
      return;
    }
    Navigator.of(context).pushNamed(
      AppRoutes.spaceDetail,
      arguments: spaceId,
    );
  }

  Future<void> _copyText(String text, String toast) async {
    await Clipboard.setData(ClipboardData(text: text));
    await AppHaptics.selection();
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(toast)));
  }

  Widget _buildDetail(
    BuildContext context, {
    required String currency,
    required bool trimZeroDecimals,
  }) {
    final person = _person;
    final palette = context.palette;
    final textTheme = Theme.of(context).textTheme;

    if (!_hasPerson && _personError == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    if (_personError != null && person == null) {
      return Scaffold(
        appBar: AppBar(),
        body: ErrorRecoveryView(
          title: 'Could not load person',
          message: _personError,
          onRetry: _retryAll,
        ),
      );
    }

    if (!_hasBalances && _balancesError == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    if (person == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const EmptyStateView(
          icon: Icons.person_off_outlined,
          title: 'Person not found',
          message: 'This contact may have been removed.',
        ),
      );
    }

    final hasBalancesError = _balancesError != null;
    final entry = hasBalancesError
        ? null
        : (_balance ??
                PersonCrossSpaceBalance(
                  person: person,
                  totalNetMinor: 0,
                  breakdown: const [],
                ))
            .copyWith(person: person);

    final totals = entry?.totalsByCurrencyMinor ?? const <String, int>{};
    final isSettled = entry?.isSettled ?? false;
    final primaryCurrency = totals.containsKey(currency)
        ? currency
        : (totals.keys.isNotEmpty ? totals.keys.first : currency);
    final primaryAmount = totals[primaryCurrency] ?? 0;
    final secondaryEntries =
        totals.entries.where((e) => e.key != primaryCurrency).toList();
    final netStatus = isSettled
        ? 'All settled'
        : totals.length > 1
            ? 'Multiple currencies'
            : primaryAmount > 0
                ? owesSelfLabel(_selfName)
                : selfOweSummaryLabel(_selfName);
    final upiId = person.upiId?.trim();

    return Scaffold(
      appBar: AppBar(
        actions: [
          IconButton(
            icon: const Icon(Icons.edit_outlined),
            tooltip: 'Edit person',
            onPressed: () => showPersonFormSheet(
              context,
              existing: person,
              personRepo: widget.personRepository,
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: AppSpacing.xxxl),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.xs,
              AppSpacing.lg,
              AppSpacing.xl,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                PersonAvatar(
                  name: person.name,
                  colorKey: person.avatarColorKey,
                  size: 56,
                ),
                const SizedBox(height: AppSpacing.md),
                Text(
                  person.name,
                  textAlign: TextAlign.center,
                  style: textTheme.headlineMedium,
                ),
                if (upiId != null && upiId.isNotEmpty) ...[
                  const SizedBox(height: AppSpacing.sm),
                  Semantics(
                    button: true,
                    label: 'Copy UPI ID',
                    child: TactilePressable(
                      onTap: () => _copyText(upiId, 'UPI ID copied'),
                      haptic: true,
                      child: Container(
                        constraints: const BoxConstraints(minHeight: 36),
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.md,
                          vertical: AppSpacing.xs + 2,
                        ),
                        decoration: BoxDecoration(
                          color: palette.surfaceRaised,
                          borderRadius: AppRadii.pillBorder,
                          border: Border.all(color: palette.hairline, width: 1),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              upiId,
                              style: textTheme.labelMedium?.copyWith(
                                color: palette.inkPrimary,
                              ),
                            ),
                            const SizedBox(width: AppSpacing.xs + 2),
                            Icon(
                              Icons.copy_rounded,
                              size: 14,
                              color: palette.inkSecondary,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
                if (person.note != null && person.note!.trim().isNotEmpty) ...[
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    person.note!.trim(),
                    textAlign: TextAlign.center,
                    style: textTheme.bodySmall?.copyWith(
                      color: palette.inkSecondary,
                    ),
                  ),
                ],
                const SizedBox(height: AppSpacing.xl),
                if (hasBalancesError)
                  _BalancesErrorCard(
                    message: _balancesError!,
                    onRetry: _retryBalances,
                  )
                else ...[
                  Text(
                    netStatus,
                    style: textTheme.bodyMedium?.copyWith(
                      color: palette.inkSecondary,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 320),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: AnimatedAmount(
                        money: Money(primaryAmount, primaryCurrency),
                        showSign: true,
                        colorBySign: true,
                        trimZeroDecimals: trimZeroDecimals,
                        style: AppTypography.amountHero(palette),
                      ),
                    ),
                  ),
                  if (secondaryEntries.isNotEmpty) ...[
                    const SizedBox(height: AppSpacing.xs),
                    Wrap(
                      alignment: WrapAlignment.center,
                      spacing: AppSpacing.sm,
                      runSpacing: 2,
                      children: [
                        for (final item in secondaryEntries)
                          Text(
                            Money(item.value, item.key).format(
                              showSign: true,
                              trimZeroDecimals: trimZeroDecimals,
                            ),
                            style: AppTypography.amountSmall(palette).copyWith(
                              color: item.value > 0
                                  ? palette.inflow
                                  : item.value < 0
                                      ? palette.outflow
                                      : palette.inkSecondary,
                            ),
                          ),
                      ],
                    ),
                  ],
                ],
                const SizedBox(height: AppSpacing.xl),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton(
                        onPressed: hasBalancesError
                            ? null
                            : () => showSettleUpSheet(
                                  context,
                                  person: person,
                                  breakdown: entry!.breakdown,
                                  settlementRepo: widget.settlementRepository,
                                  spaceRepo: widget.spaceRepository,
                                  prefs: widget.preferencesRepository,
                                  selfName: _selfName,
                                ),
                        child: const Text('Settle up'),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => showQuickIouSheet(
                          context,
                          person: person,
                          transactionRepo: widget.transactionRepository,
                          spaceRepo: widget.spaceRepository,
                          prefs: widget.preferencesRepository,
                          selfName: _selfName,
                        ),
                        child: const Text('Quick IOU'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.sm),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: hasBalancesError
                        ? null
                        : () => _copyText(
                              formatPersonBalanceSummary(
                                entry!,
                                currency,
                                trimZeroDecimals: trimZeroDecimals,
                                selfName: _selfName,
                              ),
                              'Summary copied',
                            ),
                    icon: const Icon(Icons.copy_outlined, size: 18),
                    label: const Text('Copy summary'),
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          const LedgerSectionHeader(title: 'By space'),
          if (hasBalancesError)
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.lg,
                vertical: AppSpacing.lg,
              ),
              child: Text(
                'Space balances are temporarily unavailable.',
                style: textTheme.bodyMedium?.copyWith(
                  color: palette.inkSecondary,
                ),
              ),
            )
          else if (entry!.breakdown.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.lg,
                vertical: AppSpacing.xl,
              ),
              child: Text(
                'No open balances in any space yet.',
                style: textTheme.bodyMedium?.copyWith(
                  color: palette.inkSecondary,
                ),
              ),
            )
          else ...[
            const Divider(height: 1),
            for (final spaceBalance in entry.breakdown) ...[
              _SpaceBalanceRow(
                balance: spaceBalance,
                selfName: _selfName,
                trimZeroDecimals: trimZeroDecimals,
                onTap: () => _openSpace(spaceBalance.spaceId),
              ),
              const Divider(height: 1, indent: AppSpacing.lg),
            ],
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final prefs = widget.preferencesRepository;
    if (prefs == null) {
      return _buildDetail(
        context,
        currency: _currencyCode,
        trimZeroDecimals: _trimZeroDecimals,
      );
    }
    return ValueListenableBuilder<UserPreferences>(
      valueListenable: prefs.preferencesListenable,
      builder: (context, userPrefs, _) {
        return _buildDetail(
          context,
          currency: userPrefs.defaultCurrencyCode,
          trimZeroDecimals: userPrefs.trimZeroDecimals,
        );
      },
    );
  }
}

class _BalancesErrorCard extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;

  const _BalancesErrorCard({
    required this.message,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final textTheme = Theme.of(context).textTheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpacing.lg),
      decoration: BoxDecoration(
        color: palette.outflowSubtle,
        borderRadius: AppRadii.mdBorder,
        border: Border.all(
          color: palette.outflow.withValues(alpha: 0.35),
          width: 1,
        ),
      ),
      child: Column(
        children: [
          Icon(
            Icons.error_outline_rounded,
            size: 24,
            color: palette.outflow,
          ),
          const SizedBox(height: AppSpacing.xs + 2),
          Text(
            message,
            textAlign: TextAlign.center,
            style: textTheme.bodyMedium?.copyWith(
              color: palette.inkPrimary,
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          OutlinedButton(
            onPressed: onRetry,
            child: const Text('Retry'),
          ),
        ],
      ),
    );
  }
}

class _SpaceBalanceRow extends StatelessWidget {
  final PersonSpaceBalance balance;
  final String? selfName;
  final bool trimZeroDecimals;
  final VoidCallback onTap;

  const _SpaceBalanceRow({
    required this.balance,
    this.selfName,
    required this.trimZeroDecimals,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final textTheme = Theme.of(context).textTheme;
    final directionLabel = balance.netMinor >= 0
        ? owesSelfLabel(selfName)
        : selfOweSummaryLabel(selfName);

    return TactilePressable(
      onTap: onTap,
      pressedScale: 0.99,
      haptic: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.lg,
          vertical: AppSpacing.md + 2,
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    balance.spaceTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.titleSmall,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    directionLabel,
                    style: textTheme.bodySmall?.copyWith(
                      color: palette.inkSecondary,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 140),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: AnimatedAmount(
                  money: Money(balance.netMinor, balance.currencyCode),
                  showSign: true,
                  colorBySign: true,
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
