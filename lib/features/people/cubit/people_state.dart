import 'package:collections/core/models/v2_models.dart';
import 'package:equatable/equatable.dart';

/// Reactive state for the cross-space People directory and net summary.
class PeopleState extends Equatable {
  final List<PersonCrossSpaceBalance> entries;
  final String currencyCode;
  final bool isLoading;
  final String? errorMessage;

  const PeopleState({
    this.entries = const [],
    this.currencyCode = 'INR',
    this.isLoading = false,
    this.errorMessage,
  });

  /// Total positive balance owed to the current user across all people.
  int get totalOwedToYouMinor => entries.fold<int>(
        0,
        (sum, entry) => entry.totalNetMinor > 0 ? sum + entry.totalNetMinor : sum,
      );

  /// Total positive magnitude the current user owes across all people.
  int get totalYouOweMinor => entries.fold<int>(
        0,
        (sum, entry) => entry.totalNetMinor < 0 ? sum - entry.totalNetMinor : sum,
      );

  /// Overall net balance (`> 0` means owed to you, `< 0` means you owe).
  int get netMinor => entries.fold<int>(
        0,
        (sum, entry) => sum + entry.totalNetMinor,
      );

  PeopleState copyWith({
    List<PersonCrossSpaceBalance>? entries,
    String? currencyCode,
    bool? isLoading,
    String? errorMessage,
    bool clearError = false,
  }) {
    return PeopleState(
      entries: entries ?? this.entries,
      currencyCode: currencyCode ?? this.currencyCode,
      isLoading: isLoading ?? this.isLoading,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }

  @override
  List<Object?> get props => [entries, currencyCode, isLoading, errorMessage];
}
