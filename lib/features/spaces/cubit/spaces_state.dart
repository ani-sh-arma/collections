import 'package:collections/core/models/v2_models.dart';
import 'package:equatable/equatable.dart';

/// Loading status for the spaces list.
enum SpacesStatus { initial, ready, failure }

const Object _unset = Object();

/// Immutable UI state for [SpacesTab].
class SpacesState extends Equatable {
  final List<SpaceSummary> summaries;
  final SpaceKind? selectedKind;
  final String searchQuery;
  final bool showArchived;
  final SpacesStatus status;
  final String? errorMessage;

  const SpacesState({
    this.summaries = const [],
    this.selectedKind,
    this.searchQuery = '',
    this.showArchived = false,
    this.status = SpacesStatus.initial,
    this.errorMessage,
  });

  /// Returns [summaries] filtered by [selectedKind] and case-insensitive
  /// substring match on `title` or `description`.
  List<SpaceSummary> get filteredSummaries {
    final query = searchQuery.trim().toLowerCase();
    return summaries.where((summary) {
      final space = summary.space;
      if (selectedKind != null && space.kind != selectedKind) {
        return false;
      }
      if (query.isNotEmpty) {
        final matchesTitle = space.title.toLowerCase().contains(query);
        final matchesDesc = space.description.toLowerCase().contains(query);
        if (!matchesTitle && !matchesDesc) {
          return false;
        }
      }
      return true;
    }).toList();
  }

  SpacesState copyWith({
    List<SpaceSummary>? summaries,
    Object? selectedKind = _unset,
    String? searchQuery,
    bool? showArchived,
    SpacesStatus? status,
    Object? errorMessage = _unset,
  }) {
    return SpacesState(
      summaries: summaries ?? this.summaries,
      selectedKind: identical(selectedKind, _unset)
          ? this.selectedKind
          : selectedKind as SpaceKind?,
      searchQuery: searchQuery ?? this.searchQuery,
      showArchived: showArchived ?? this.showArchived,
      status: status ?? this.status,
      errorMessage: identical(errorMessage, _unset)
          ? this.errorMessage
          : errorMessage as String?,
    );
  }

  @override
  List<Object?> get props => [
        summaries,
        selectedKind,
        searchQuery,
        showArchived,
        status,
        errorMessage,
      ];
}
