import 'dart:async';

import 'package:collections/app/router.dart';
import 'package:collections/core/database/seed.dart' show selfPersonId;
import 'package:collections/core/di/service_locator.dart';
import 'package:collections/core/domain/domain.dart';
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/repositories/repositories.dart';
import 'package:collections/design/design.dart';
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
  StreamSubscription<List<PersonCrossSpaceBalance>>? _balancesSub;

  Person? _person;
  PersonCrossSpaceBalance? _balance;
  bool _hasPerson = false;
  bool _hasBalances = false;
  String? _error;

  String get _currencyCode =>
      widget.preferencesRepository?.getDefaultCurrencyCode() ?? 'INR';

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
      _error = null;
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
          _error = null;
        });
      },
      onError: (_) {
        if (!mounted) return;
        setState(() {
          _error = 'Could not load person details.';
          _hasPerson = true;
        });
      },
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
          _error = null;
        });
      },
      onError: (_) {
        if (!mounted) return;
        setState(() {
          _error = 'Could not load balances.';
          _hasBalances = true;
        });
      },
    );
  }

  void _cancelSubs() {
    _personSub?.cancel();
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

  @override
  Widget build(BuildContext context) {
    final person = _person;
    final palette = context.palette;
    final textTheme = Theme.of(context).textTheme;

    if ((!_hasPerson || !_hasBalances) && _error == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    if (_error != null && person == null) {
      return Scaffold(
        appBar: AppBar(),
        body: ErrorRecoveryView(
          title: 'Could not load person',
          message: _error,
          onRetry: () {
            _cancelSubs();
            setState(() {
              _hasPerson = false;
              _hasBalances = false;
              _error = null;
            });
            _subscribe();
          },
        ),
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

    final entry = (_balance ??
            PersonCrossSpaceBalance(
              person: person,
              totalNetMinor: 0,
              breakdown: const [],
            ))
        .copyWith(person: person);
    final currency = _currencyCode;
    final netStatus = entry.totalNetMinor > 0
        ? 'Owes you'
        : entry.totalNetMinor < 0
            ? 'You owe'
            : 'All settled';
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
                  TactilePressable(
                    onTap: () => _copyText(upiId, 'UPI ID copied'),
                    haptic: true,
                    child: Container(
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
                Text(
                  netStatus,
                  style: textTheme.bodyMedium?.copyWith(
                    color: palette.inkSecondary,
                  ),
                ),
                const SizedBox(height: AppSpacing.xs),
                AnimatedAmount(
                  money: Money(entry.totalNetMinor, currency),
                  showSign: true,
                  colorBySign: true,
                  style: AppTypography.amountHero(palette),
                ),
                const SizedBox(height: AppSpacing.xl),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton(
                        onPressed: () => showSettleUpSheet(
                          context,
                          person: person,
                          breakdown: entry.breakdown,
                          settlementRepo: widget.settlementRepository,
                          spaceRepo: widget.spaceRepository,
                          prefs: widget.preferencesRepository,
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
                    onPressed: () => _copyText(
                      formatPersonBalanceSummary(entry, currency),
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
          if (entry.breakdown.isEmpty)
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
                currencyCode: currency,
                onTap: () => _openSpace(spaceBalance.spaceId),
              ),
              const Divider(height: 1, indent: AppSpacing.lg),
            ],
          ],
        ],
      ),
    );
  }
}

class _SpaceBalanceRow extends StatelessWidget {
  final PersonSpaceBalance balance;
  final String currencyCode;
  final VoidCallback onTap;

  const _SpaceBalanceRow({
    required this.balance,
    required this.currencyCode,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final textTheme = Theme.of(context).textTheme;
    final directionLabel =
        balance.netMinor >= 0 ? 'Owes you' : 'You owe';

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
            AnimatedAmount(
              money: Money(balance.netMinor, currencyCode),
              showSign: true,
              colorBySign: true,
              style: AppTypography.amountBody(palette),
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
