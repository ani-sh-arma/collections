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

  OverviewCubit({
    required SpaceRepository spaceRepository,
    required TransactionRepository transactionRepository,
    required SettlementRepository settlementRepository,
    required CategoryRepository categoryRepository,
    required PersonRepository personRepository,
    String selfId = selfPersonId,
    String personalSpaceId = defaultPersonalSpaceId,
    int recentLimit = 20,
    DateTime Function()? now,
  })  : _spaceRepo = spaceRepository,
        _txRepo = transactionRepository,
        _settlementRepo = settlementRepository,
        _categoryRepo = categoryRepository,
        _personRepo = personRepository,
        _selfId = selfId,
        _personalSpaceId = personalSpaceId,
        _recentLimit = recentLimit,
        _now = now ?? DateTime.now,
        super(const OverviewState()) {
    _subscribe();
  }

  void _subscribe() {
    _spacesSub = _spaceRepo.watchSpaceSummaries(includeArchived: false).listen(
      (summaries) {
        if (isClosed) return;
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

        var primaryCurrency = 'INR';
        for (final summary in summaries) {
          if (summary.space.isDefaultPersonal ||
              summary.space.id == _personalSpaceId) {
            primaryCurrency = summary.space.currencyCode;
            break;
          }
        }

        emit(
          state.copyWith(
            status: OverviewStatus.ready,
            pinnedSpaces: effectivePinned,
            spaceTitles: titles,
            primaryCurrencyCode: primaryCurrency,
            clearError: true,
          ),
        );
      },
      onError: _onStreamError,
    );

    _personalTxSub = _txRepo.watchSpaceTransactions(_personalSpaceId).listen(
      (transactions) {
        if (isClosed) return;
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

        emit(
          state.copyWith(
            status: OverviewStatus.ready,
            thisMonthSpendMinor: totalSpend,
            clearError: true,
          ),
        );
      },
      onError: _onStreamError,
    );

    _recentTxSub = _txRepo.watchRecentTransactions(limit: _recentLimit).listen(
      (transactions) {
        if (isClosed) return;
        emit(
          state.copyWith(
            status: OverviewStatus.ready,
            recentTransactions: transactions,
            clearError: true,
          ),
        );
      },
      onError: _onStreamError,
    );

    // Positive totalNetMinor means the person owes selfPersonId;
    // negative means selfPersonId owes them.
    _balancesSub = _settlementRepo
        .watchCrossSpaceBalances(selfPersonId: _selfId)
        .listen(
      (balances) {
        if (isClosed) return;
        var owedToYou = 0;
        var youOwe = 0;
        for (final balance in balances) {
          if (balance.totalNetMinor > 0) {
            owedToYou += balance.totalNetMinor;
          } else if (balance.totalNetMinor < 0) {
            youOwe += balance.totalNetMinor.abs();
          }
        }

        emit(
          state.copyWith(
            status: OverviewStatus.ready,
            totalOwedToYouMinor: owedToYou,
            totalYouOweMinor: youOwe,
            clearError: true,
          ),
        );
      },
      onError: _onStreamError,
    );

    _categoriesSub = _categoryRepo.watchCategories().listen(
      (categories) {
        if (isClosed) return;
        emit(
          state.copyWith(
            status: OverviewStatus.ready,
            categoriesById: {
              for (final category in categories) category.id: category,
            },
            clearError: true,
          ),
        );
      },
      onError: _onStreamError,
    );

    _peopleSub = _personRepo.watchPeople().listen(
      (people) {
        if (isClosed) return;
        emit(
          state.copyWith(
            status: OverviewStatus.ready,
            personNames: {
              for (final person in people) person.id: person.name,
            },
            clearError: true,
          ),
        );
      },
      onError: _onStreamError,
    );
  }

  /// Re-subscribes all reactive overview streams without clearing existing data.
  Future<void> retry() async {
    await _cancelSubscriptions();
    if (isClosed) return;
    emit(state.copyWith(clearError: true));
    _subscribe();
  }

  void _onStreamError(Object error) {
    if (isClosed) return;
    emit(
      state.copyWith(
        status: OverviewStatus.failure,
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
    await _cancelSubscriptions();
    return super.close();
  }
}
