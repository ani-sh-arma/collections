import 'dart:async';

import 'package:collections/core/database/seed.dart' show selfPersonId;
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/repositories/repositories.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'people_state.dart';

/// Combines active non-self people and their cross-space pairwise balances.
class PeopleCubit extends Cubit<PeopleState> {
  final PersonRepository _personRepo;
  final SettlementRepository _settlementRepo;
  final String _selfId;

  StreamSubscription<List<Person>>? _peopleSub;
  StreamSubscription<List<PersonCrossSpaceBalance>>? _balancesSub;

  List<Person> _latestPeople = const [];
  List<PersonCrossSpaceBalance> _latestBalances = const [];
  bool _hasPeople = false;
  bool _hasBalances = false;

  PeopleCubit({
    required PersonRepository personRepo,
    required SettlementRepository settlementRepo,
    String currencyCode = 'INR',
    String selfId = selfPersonId,
  })  : _personRepo = personRepo,
        _settlementRepo = settlementRepo,
        _selfId = selfId,
        super(PeopleState(currencyCode: currencyCode, isLoading: true)) {
    _subscribe();
  }

  void _subscribe() {
    _peopleSub = _personRepo.watchPeople().listen(
      (people) {
        _latestPeople = [
          for (final person in people)
            if (!person.isSelf && person.id != _selfId) person,
        ];
        _hasPeople = true;
        _emitMerged();
      },
      onError: _onStreamError,
    );

    _balancesSub = _settlementRepo
        .watchCrossSpaceBalances(selfPersonId: _selfId)
        .listen(
      (balances) {
        _latestBalances = balances;
        _hasBalances = true;
        _emitMerged();
      },
      onError: _onStreamError,
    );
  }

  void retry() {
    _peopleSub?.cancel();
    _balancesSub?.cancel();
    _hasPeople = false;
    _hasBalances = false;
    emit(state.copyWith(isLoading: true, clearError: true));
    _subscribe();
  }

  void _onStreamError(Object error) {
    if (isClosed) return;
    emit(
      state.copyWith(
        isLoading: false,
        errorMessage: 'Could not load people and balances.',
      ),
    );
  }

  void _emitMerged() {
    if (isClosed || !_hasPeople || !_hasBalances) return;

    final balanceByPersonId = <String, PersonCrossSpaceBalance>{
      for (final entry in _latestBalances) entry.person.id: entry,
    };

    final merged = <PersonCrossSpaceBalance>[];
    for (final person in _latestPeople) {
      final existing = balanceByPersonId[person.id];
      if (existing != null) {
        merged.add(existing.copyWith(person: person));
      } else {
        merged.add(
          PersonCrossSpaceBalance(
            person: person,
            totalNetMinor: 0,
            breakdown: const [],
          ),
        );
      }
    }

    merged.sort((a, b) {
      final absCmp = b.totalNetMinor.abs().compareTo(a.totalNetMinor.abs());
      if (absCmp != 0) return absCmp;
      final nameCmp = a.person.name.compareTo(b.person.name);
      if (nameCmp != 0) return nameCmp;
      return a.person.id.compareTo(b.person.id);
    });

    emit(
      state.copyWith(
        entries: merged,
        isLoading: false,
        clearError: true,
      ),
    );
  }

  /// Creates or updates [person].
  Future<Person> savePerson(Person person, {required bool isNew}) {
    return isNew
        ? _personRepo.createPerson(person)
        : _personRepo.updatePerson(person);
  }

  /// Soft-deletes a non-self person by [personId].
  Future<void> softDeletePerson(String personId) {
    return _personRepo.softDeletePerson(personId);
  }

  @override
  Future<void> close() async {
    final peopleSub = _peopleSub;
    final balancesSub = _balancesSub;
    _peopleSub = null;
    _balancesSub = null;
    await Future.wait([
      if (peopleSub != null) peopleSub.cancel(),
      if (balancesSub != null) balancesSub.cancel(),
    ]);
    return super.close();
  }
}
