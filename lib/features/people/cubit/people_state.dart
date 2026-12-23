import 'package:collections/core/models/v2_models.dart';
import 'package:equatable/equatable.dart';

/// Reactive state for the cross-space People directory and net summary.
class PeopleState extends Equatable {
  final List<PersonCrossSpaceBalance> entries;
  final String currencyCode;
  final String selfName;
  final bool trimZeroDecimals;
  final bool isLoading;
  final String? errorMessage;

  const PeopleState({
    this.entries = const [],
    this.currencyCode = 'INR',
    this.selfName = 'You',
    this.trimZeroDecimals = true,
    this.isLoading = false,
    this.errorMessage,
  });

  /// Non-zero positive totals owed to the current user, grouped by currency.
  Map<String, int> get owedToYouByCurrencyMinor {
    final sums = <String, int>{};
    for (final entry in entries) {
      for (final currencyEntry in entry.totalsByCurrencyMinor.entries) {
        if (currencyEntry.value > 0) {
          sums[currencyEntry.key] =
              (sums[currencyEntry.key] ?? 0) + currencyEntry.value;
        }
      }
    }
    final keys = sums.keys.toList()..sort();
    return {for (final k in keys) k: sums[k]!};
  }

  /// Non-zero positive magnitudes the current user owes, grouped by currency.
  Map<String, int> get youOweByCurrencyMinor {
    final sums = <String, int>{};
    for (final entry in entries) {
      for (final currencyEntry in entry.totalsByCurrencyMinor.entries) {
        if (currencyEntry.value < 0) {
          sums[currencyEntry.key] =
              (sums[currencyEntry.key] ?? 0) - currencyEntry.value;
        }
      }
    }
    final keys = sums.keys.toList()..sort();
    return {for (final k in keys) k: sums[k]!};
  }

  /// Non-zero overall net balances grouped by normalized currency code.
  Map<String, int> get netByCurrencyMinor {
    final sums = <String, int>{};
    for (final entry in entries) {
      for (final currencyEntry in entry.totalsByCurrencyMinor.entries) {
        sums[currencyEntry.key] =
            (sums[currencyEntry.key] ?? 0) + currencyEntry.value;
      }
    }
    final keys = sums.entries
        .where((e) => e.value != 0)
        .map((e) => e.key)
        .toList()
      ..sort();
    return {for (final k in keys) k: sums[k]!};
  }

  /// Total positive balance owed to the current user in [currencyCode].
  int get totalOwedToYouMinor => owedToYouByCurrencyMinor[currencyCode] ?? 0;

  /// Total positive magnitude the current user owes in [currencyCode].
  int get totalYouOweMinor => youOweByCurrencyMinor[currencyCode] ?? 0;

  /// Overall net balance in [currencyCode] (`> 0` owed to you, `< 0` you owe).
  int get netMinor => netByCurrencyMinor[currencyCode] ?? 0;

  PeopleState copyWith({
    List<PersonCrossSpaceBalance>? entries,
    String? currencyCode,
    String? selfName,
    bool? trimZeroDecimals,
    bool? isLoading,
    String? errorMessage,
    bool clearError = false,
  }) {
    return PeopleState(
      entries: entries ?? this.entries,
      currencyCode: currencyCode ?? this.currencyCode,
      selfName: selfName ?? this.selfName,
      trimZeroDecimals: trimZeroDecimals ?? this.trimZeroDecimals,
      isLoading: isLoading ?? this.isLoading,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }

  @override
  List<Object?> get props => [
        entries,
        currencyCode,
        selfName,
        trimZeroDecimals,
        isLoading,
        errorMessage,
      ];
}
