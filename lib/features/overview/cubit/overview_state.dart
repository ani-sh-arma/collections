import 'package:collections/core/models/v2_models.dart';
import 'package:equatable/equatable.dart';

enum OverviewStatus { initial, ready, failure }

class OverviewState extends Equatable {
  final OverviewStatus status;
  final int thisMonthSpendMinor;
  final String personalCurrencyCode;
  final String primaryCurrencyCode;
  final int totalOwedToYouMinor;
  final int totalYouOweMinor;
  final Map<String, int> owedToYouByCurrencyMinor;
  final Map<String, int> youOweByCurrencyMinor;
  final List<SpaceSummary> pinnedSpaces;
  final Map<String, String> spaceTitles;
  final Map<String, Category> categoriesById;
  final Map<String, String> personNames;
  final List<TransactionWithDetails> recentTransactions;
  final String? errorMessage;

  const OverviewState({
    this.status = OverviewStatus.initial,
    this.thisMonthSpendMinor = 0,
    this.personalCurrencyCode = 'INR',
    this.primaryCurrencyCode = 'INR',
    this.totalOwedToYouMinor = 0,
    this.totalYouOweMinor = 0,
    this.owedToYouByCurrencyMinor = const {},
    this.youOweByCurrencyMinor = const {},
    this.pinnedSpaces = const [],
    this.spaceTitles = const {},
    this.categoriesById = const {},
    this.personNames = const {},
    this.recentTransactions = const [],
    this.errorMessage,
  });

  bool get hasError => errorMessage != null && errorMessage!.isNotEmpty;

  bool get hasMultiCurrencyBalances {
    final codes = <String>{
      ...owedToYouByCurrencyMinor.keys,
      ...youOweByCurrencyMinor.keys,
    };
    if (codes.length > 1) return true;
    return codes.any((code) => code != primaryCurrencyCode);
  }

  OverviewState copyWith({
    OverviewStatus? status,
    int? thisMonthSpendMinor,
    String? personalCurrencyCode,
    String? primaryCurrencyCode,
    int? totalOwedToYouMinor,
    int? totalYouOweMinor,
    Map<String, int>? owedToYouByCurrencyMinor,
    Map<String, int>? youOweByCurrencyMinor,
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
      personalCurrencyCode: personalCurrencyCode ?? this.personalCurrencyCode,
      primaryCurrencyCode: primaryCurrencyCode ?? this.primaryCurrencyCode,
      totalOwedToYouMinor: totalOwedToYouMinor ?? this.totalOwedToYouMinor,
      totalYouOweMinor: totalYouOweMinor ?? this.totalYouOweMinor,
      owedToYouByCurrencyMinor:
          owedToYouByCurrencyMinor ?? this.owedToYouByCurrencyMinor,
      youOweByCurrencyMinor:
          youOweByCurrencyMinor ?? this.youOweByCurrencyMinor,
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
        personalCurrencyCode,
        primaryCurrencyCode,
        totalOwedToYouMinor,
        totalYouOweMinor,
        owedToYouByCurrencyMinor,
        youOweByCurrencyMinor,
        pinnedSpaces,
        spaceTitles,
        categoriesById,
        personNames,
        recentTransactions,
        errorMessage,
      ];
}
