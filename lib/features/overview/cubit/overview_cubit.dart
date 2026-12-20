import 'dart:async';

import 'package:collections/core/database/seed.dart'
    show defaultPersonalSpaceId, selfPersonId;
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/repositories/repositories.dart';
import 'package:collections/features/common/date_labels.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'overview_state.dart';

/// Reactive overview aggregator combining personal monthly spend, cross-space
/// balances, pinned spaces, and recent transactions across the ledger.
class OverviewCubit extends Cubit<OverviewState> {
  final SpaceRepository _spaceRepo;
  final TransactionRepository _txRepo;
  final SettlementRepository _settlementRepo;
  final CategoryRepository _categoryRepo;
  final PersonRepository _personRepo;
  final PreferencesRepository? _preferencesRepo;
  final String _selfId;
  final String _personalSpaceId;
  final int _recentLimit;
  final DateTime Function() _now;

  StreamSubscription<List<SpaceSummary>>? _spacesSub;
  StreamSubscription<List<TransactionWithDetails>>? _personalTxSub;
  StreamSubscription<List<TransactionWithDetails>>? _recentTxSub;
  StreamSubscription<List<PersonCrossSpaceBalance>>? _balancesSub;
  StreamSubscription<List<Category>>? _categoriesSub;
  StreamSubscription<List<Person>>? _peopleSub;

  bool _loadedSpaces = false;
  bool _loadedPersonalTx = false;
  bool _loadedRecentTx = false;
  bool _loadedBalances = false;
  final Map<String, Object> _streamErrors = {};

  String? _personalSpaceCurrency;
  List<PersonCrossSpaceBalance> _latestBalances = const [];

  OverviewCubit({
    required SpaceRepository spaceRepository,
    required TransactionRepository transactionRepository,
    required SettlementRepository settlementRepository,
    required CategoryRepository categoryRepository,
    required PersonRepository personRepository,
    PreferencesRepository? preferencesRepository,
    String selfId = selfPersonId,
    String personalSpaceId = defaultPersonalSpaceId,
    int recentLimit = 20,
    DateTime Function()? now,
  })  : _spaceRepo = spaceRepository,
        _txRepo = transactionRepository,
        _settlementRepo = settlementRepository,
        _categoryRepo = categoryRepository,
        _personRepo = personRepository,
        _preferencesRepo = preferencesRepository,
        _selfId = selfId,
        _personalSpaceId = personalSpaceId,
        _recentLimit = recentLimit,
        _now = now ?? DateTime.now,
        super(
          OverviewState(
            primaryCurrencyCode:
                preferencesRepository?.getDefaultCurrencyCode() ?? 'INR',
            personalCurrencyCode:
                preferencesRepository?.getDefaultCurrencyCode() ?? 'INR',
          ),
        ) {
    _preferencesRepo?.preferencesListenable.addListener(_onPreferencesChanged);
    _subscribe();
  }

  bool get _coreLoaded =>
      _loadedSpaces && _loadedPersonalTx && _loadedRecentTx && _loadedBalances;

  bool get _hasAnyCoreData =>
      _loadedSpaces || _loadedPersonalTx || _loadedRecentTx || _loadedBalances;

  String _resolvePrimaryCurrency() {
    final prefCurrency = _preferencesRepo?.getDefaultCurrencyCode();
    if (prefCurrency != null &&
        prefCurrency.isNotEmpty &&
        (_personalSpaceCurrency == null ||
            prefCurrency != UserPreferences.defaultCurrency)) {
      return prefCurrency;
    }
    return _personalSpaceCurrency ??
        prefCurrency ??
        UserPreferences.defaultCurrency;
  }

  OverviewStatus _resolveStatus({required bool hadError}) {
    if (_coreLoaded) {
      return OverviewStatus.ready;
    }
    if (hadError && !_hasAnyCoreData) {
      return OverviewStatus.failure;
    }
    if (hadError || _hasAnyCoreData) {
      return state.status == OverviewStatus.initial && !_coreLoaded
          ? OverviewStatus.initial
          : OverviewStatus.ready;
    }
    return OverviewStatus.initial;
  }

  String? _resolveErrorMessage() {
    if (_streamErrors.isEmpty) return null;
    return 'Could not load overview.';
  }

  ({
    Map<String, int> owedByCurrency,
    Map<String, int> youOweByCurrency,
    int owedPrimary,
    int youOwePrimary,
  }) _computeBalances(
    List<PersonCrossSpaceBalance> balances,
    String primaryCurrency,
  ) {
    final owedSums = <String, int>{};
    final oweSums = <String, int>{};

    for (final balance in balances) {
      final byCurrency = balance.totalsByCurrencyMinor;
      if (byCurrency.isNotEmpty) {
        for (final entry in byCurrency.entries) {
          final code = entry.key;
          final net = entry.value;
          if (net > 0) {
            owedSums[code] = (owedSums[code] ?? 0) + net;
          } else if (net < 0) {
            oweSums[code] = (oweSums[code] ?? 0) + net.abs();
          }
        }
      } else if (balance.totalNetMinor != 0) {
        final net = balance.totalNetMinor;
        if (net > 0) {
          owedSums[primaryCurrency] = (owedSums[primaryCurrency] ?? 0) + net;
        } else {
          oweSums[primaryCurrency] =
              (oweSums[primaryCurrency] ?? 0) + net.abs();
        }
      }
    }

    final sortedOwedKeys = owedSums.keys.toList()..sort();
    final sortedOweKeys = oweSums.keys.toList()..sort();
    final owedByCurrency = {
      for (final k in sortedOwedKeys) k: owedSums[k]!,
    };
    final youOweByCurrency = {
      for (final k in sortedOweKeys) k: oweSums[k]!,
    };

    return (
      owedByCurrency: owedByCurrency,
      youOweByCurrency: youOweByCurrency,
      owedPrimary: owedByCurrency[primaryCurrency] ?? 0,
      youOwePrimary: youOweByCurrency[primaryCurrency] ?? 0,
    );
  }

  void _onPreferencesChanged() {
    if (isClosed) return;
    final primaryCurrency = _resolvePrimaryCurrency();
    final computed = _computeBalances(_latestBalances, primaryCurrency);
    emit(
      state.copyWith(
        primaryCurrencyCode: primaryCurrency,
        personalCurrencyCode: _personalSpaceCurrency ?? primaryCurrency,
        totalOwedToYouMinor: computed.owedPrimary,
        totalYouOweMinor: computed.youOwePrimary,
        owedToYouByCurrencyMinor: computed.owedByCurrency,
        youOweByCurrencyMinor: computed.youOweByCurrency,
      ),
    );
  }

  void _subscribe() {
    _spacesSub = _spaceRepo.watchSpaceSummaries(includeArchived: false).listen(
      (summaries) {
        if (isClosed) return;
        _loadedSpaces = true;
        _streamErrors.remove('spaces');

        final nonArchived = [
          for (final summary in summaries)
            if (!summary.space.isArchived) summary,
        ];
        final pinned = [
          for (final summary in nonArchived)
            if (summary.space.isPinned) summary,
        ];
        final effectivePinned =
            pinned.isNotEmpty ? pinned : nonArchived.take(4).toList();

        final titles = <String, String>{
          for (final summary in summaries) summary.space.id: summary.space.title,
        };

        String? foundPersonalCurrency;
        for (final summary in summaries) {
          if (summary.space.isDefaultPersonal ||
              summary.space.id == _personalSpaceId) {
            foundPersonalCurrency = summary.space.currencyCode;
            break;
          }
        }
        _personalSpaceCurrency = foundPersonalCurrency;
        final primaryCurrency = _resolvePrimaryCurrency();
        final computed = _computeBalances(_latestBalances, primaryCurrency);
        final error = _resolveErrorMessage();

        emit(
          state.copyWith(
            status: _resolveStatus(hadError: error != null),
            pinnedSpaces: effectivePinned,
            spaceTitles: titles,
            primaryCurrencyCode: primaryCurrency,
            personalCurrencyCode: _personalSpaceCurrency ?? primaryCurrency,
            totalOwedToYouMinor: computed.owedPrimary,
            totalYouOweMinor: computed.youOwePrimary,
            owedToYouByCurrencyMinor: computed.owedByCurrency,
            youOweByCurrencyMinor: computed.youOweByCurrency,
            errorMessage: error,
            clearError: error == null,
          ),
        );
      },
      onError: (Object error) => _onStreamError('spaces', error),
    );

    _personalTxSub = _txRepo.watchSpaceTransactions(_personalSpaceId).listen(
      (transactions) {
        if (isClosed) return;
        _loadedPersonalTx = true;
        _streamErrors.remove('personalTx');

        final monthKey = currentMonthKey(now: _now());
        var totalSpend = 0;
        for (final details in transactions) {
          final tx = details.transaction;
          if (tx.type != TransactionType.expense) continue;
          final txMonthKey =
              monthKeyOf(DateTime.fromMillisecondsSinceEpoch(tx.occurredAtMs));
          if (txMonthKey == monthKey) {
            totalSpend += tx.amountMinor;
          }
        }

        final error = _resolveErrorMessage();
        emit(
          state.copyWith(
            status: _resolveStatus(hadError: error != null),
            thisMonthSpendMinor: totalSpend,
            errorMessage: error,
            clearError: error == null,
          ),
        );
      },
      onError: (Object error) => _onStreamError('personalTx', error),
    );

    _recentTxSub = _txRepo.watchRecentTransactions(limit: _recentLimit).listen(
      (transactions) {
        if (isClosed) return;
        _loadedRecentTx = true;
        _streamErrors.remove('recentTx');

        final error = _resolveErrorMessage();
        emit(
          state.copyWith(
            status: _resolveStatus(hadError: error != null),
            recentTransactions: transactions,
            errorMessage: error,
            clearError: error == null,
          ),
        );
      },
      onError: (Object error) => _onStreamError('recentTx', error),
    );

    // Positive netMinor means the person owes selfPersonId;
    // negative means selfPersonId owes them.
    _balancesSub = _settlementRepo
        .watchCrossSpaceBalances(selfPersonId: _selfId)
        .listen(
      (balances) {
        if (isClosed) return;
        _loadedBalances = true;
        _streamErrors.remove('balances');
        _latestBalances = balances;

        final primaryCurrency = _resolvePrimaryCurrency();
        final computed = _computeBalances(balances, primaryCurrency);
        final error = _resolveErrorMessage();

        emit(
          state.copyWith(
            status: _resolveStatus(hadError: error != null),
            primaryCurrencyCode: primaryCurrency,
            personalCurrencyCode: _personalSpaceCurrency ?? primaryCurrency,
            totalOwedToYouMinor: computed.owedPrimary,
            totalYouOweMinor: computed.youOwePrimary,
            owedToYouByCurrencyMinor: computed.owedByCurrency,
            youOweByCurrencyMinor: computed.youOweByCurrency,
            errorMessage: error,
            clearError: error == null,
          ),
        );
      },
      onError: (Object error) => _onStreamError('balances', error),
    );

    _categoriesSub = _categoryRepo.watchCategories().listen(
      (categories) {
        if (isClosed) return;
        _streamErrors.remove('categories');

        final error = _resolveErrorMessage();
        emit(
          state.copyWith(
            status: _resolveStatus(hadError: error != null),
            categoriesById: {
              for (final category in categories) category.id: category,
            },
            errorMessage: error,
            clearError: error == null,
          ),
        );
      },
      onError: (Object error) => _onStreamError('categories', error),
    );

    _peopleSub = _personRepo.watchPeople().listen(
      (people) {
        if (isClosed) return;
        _streamErrors.remove('people');

        final error = _resolveErrorMessage();
        emit(
          state.copyWith(
            status: _resolveStatus(hadError: error != null),
            personNames: {
              for (final person in people) person.id: person.name,
            },
            errorMessage: error,
            clearError: error == null,
          ),
        );
      },
      onError: (Object error) => _onStreamError('people', error),
    );
  }

  /// Re-subscribes all reactive overview streams without clearing existing data.
  Future<void> retry() async {
    await _cancelSubscriptions();
    if (isClosed) return;
    _streamErrors.clear();
    emit(state.copyWith(clearError: true));
    _subscribe();
  }

  void _onStreamError(String streamKey, Object error) {
    if (isClosed) return;
    _streamErrors[streamKey] = error;
    final nextStatus = _hasAnyCoreData
        ? OverviewStatus.ready
        : OverviewStatus.failure;
    emit(
      state.copyWith(
        status: nextStatus,
        errorMessage: 'Could not load overview.',
      ),
    );
  }

  Future<void> _cancelSubscriptions() async {
    final futures = <Future<void>>[
      if (_spacesSub != null) _spacesSub!.cancel(),
      if (_personalTxSub != null) _personalTxSub!.cancel(),
      if (_recentTxSub != null) _recentTxSub!.cancel(),
      if (_balancesSub != null) _balancesSub!.cancel(),
      if (_categoriesSub != null) _categoriesSub!.cancel(),
      if (_peopleSub != null) _peopleSub!.cancel(),
    ];
    _spacesSub = null;
    _personalTxSub = null;
    _recentTxSub = null;
    _balancesSub = null;
    _categoriesSub = null;
    _peopleSub = null;
    await Future.wait(futures);
  }

  @override
  Future<void> close() async {
    _preferencesRepo?.preferencesListenable
        .removeListener(_onPreferencesChanged);
    await _cancelSubscriptions();
    return super.close();
  }
}
