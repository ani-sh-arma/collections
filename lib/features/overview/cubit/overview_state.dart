import 'package:collections/core/models/v2_models.dart';
import 'package:equatable/equatable.dart';

enum OverviewStatus { initial, ready, failure }

class OverviewState extends Equatable {
  final OverviewStatus status;
  final int thisMonthSpendMinor;
  final String primaryCurrencyCode;
  final int totalOwedToYouMinor;
  final int totalYouOweMinor;
  final List<SpaceSummary> pinnedSpaces;
  final Map<String, String> spaceTitles;
  final Map<String, Category> categoriesById;
  final Map<String, String> personNames;
  final List<TransactionWithDetails> recentTransactions;
  final String? errorMessage;

  const OverviewState({
    this.status = OverviewStatus.initial,
    this.thisMonthSpendMinor = 0,
    this.primaryCurrencyCode = 'INR',
    this.totalOwedToYouMinor = 0,
    this.totalYouOweMinor = 0,
    this.pinnedSpaces = const [],
    this.spaceTitles = const {},
    this.categoriesById = const {},
    this.personNames = const {},
    this.recentTransactions = const [],
    this.errorMessage,
  });

  OverviewState copyWith({
    OverviewStatus? status,
    int? thisMonthSpendMinor,
    String? primaryCurrencyCode,
    int? totalOwedToYouMinor,
    int? totalYouOweMinor,
    List<SpaceSummary>? pinnedSpaces,
    Map<String, String>? spaceTitles,
    Map<String, Category>? categoriesById,
    Map<String, String>? personNames,
    List<TransactionWithDetails>? recentTransactions,
    String? errorMessage,
    bool clearError = false,
  }) {
    return OverviewState(
      status: status ?? this.status,
      thisMonthSpendMinor: thisMonthSpendMinor ?? this.thisMonthSpendMinor,
      primaryCurrencyCode: primaryCurrencyCode ?? this.primaryCurrencyCode,
      totalOwedToYouMinor: totalOwedToYouMinor ?? this.totalOwedToYouMinor,
      totalYouOweMinor: totalYouOweMinor ?? this.totalYouOweMinor,
      pinnedSpaces: pinnedSpaces ?? this.pinnedSpaces,
      spaceTitles: spaceTitles ?? this.spaceTitles,
      categoriesById: categoriesById ?? this.categoriesById,
      personNames: personNames ?? this.personNames,
      recentTransactions: recentTransactions ?? this.recentTransactions,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }

  @override
  List<Object?> get props => [
        status,
        thisMonthSpendMinor,
        primaryCurrencyCode,
        totalOwedToYouMinor,
        totalYouOweMinor,
        pinnedSpaces,
        spaceTitles,
        categoriesById,
        personNames,
        recentTransactions,
        errorMessage,
      ];
}
