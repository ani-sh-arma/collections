import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/repositories/repositories.dart';

import 'spaces_state.dart';

/// Reactive controller for the spaces list, filters, and quick actions.
class SpacesCubit extends Cubit<SpacesState> {
  final SpaceRepository _spaceRepository;
  StreamSubscription<List<SpaceSummary>>? _summariesSub;

  SpacesCubit(this._spaceRepository) : super(const SpacesState()) {
    _subscribe();
  }

  void _subscribe() {
    _summariesSub?.cancel();
    _summariesSub = _spaceRepository
        .watchSpaceSummaries(includeArchived: state.showArchived)
        .listen(
          (summaries) {
            if (isClosed) return;
            emit(
              state.copyWith(
                summaries: summaries,
                status: SpacesStatus.ready,
                errorMessage: null,
              ),
            );
          },
          onError: (Object error, StackTrace _) {
            if (isClosed) return;
            emit(
              state.copyWith(
                status: SpacesStatus.failure,
                errorMessage: 'Unable to load spaces right now.',
              ),
            );
          },
        );
  }

  /// Re-subscribes to the summaries stream after an error.
  void retry() {
    emit(state.copyWith(errorMessage: null));
    _subscribe();
  }

  void setKindFilter(SpaceKind? kind) {
    if (state.selectedKind == kind) return;
    emit(state.copyWith(selectedKind: kind));
  }

  void setSearchQuery(String query) {
    if (state.searchQuery == query) return;
    emit(state.copyWith(searchQuery: query));
  }

  void toggleShowArchived() {
    emit(state.copyWith(showArchived: !state.showArchived));
    _subscribe();
  }

  Future<void> togglePin(Space space) {
    return _spaceRepository.setPinned(space.id, !space.isPinned);
  }

  Future<void> toggleLock(Space space) {
    return _spaceRepository.setLocked(space.id, !space.isLocked);
  }

  Future<void> toggleArchive(Space space) {
    return _spaceRepository.setArchived(space.id, !space.isArchived);
  }

  Future<void> softDelete(String spaceId) {
    return _spaceRepository.softDeleteSpace(spaceId);
  }

  Future<void> restore(String spaceId) {
    return _spaceRepository.restoreSpace(spaceId);
  }

  @override
  Future<void> close() async {
    await _summariesSub?.cancel();
    return super.close();
  }
}
