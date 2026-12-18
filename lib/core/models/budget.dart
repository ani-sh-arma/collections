import 'package:collections/core/sync/sync_types.dart';
import 'package:equatable/equatable.dart';

import 'enums.dart';
import 'model_helpers.dart';

class Budget extends Equatable {
  final String id;
  final String spaceId;
  final String? categoryId;
  final int limitMinor;
  final BudgetPeriod period;
  final String? monthKey;
  final SyncMetadata sync;

  const Budget({
    required this.id,
    required this.spaceId,
    this.categoryId,
    required this.limitMinor,
    this.period = BudgetPeriod.monthly,
    this.monthKey,
    required this.sync,
  });

  Budget copyWith({
    String? id,
    String? spaceId,
    Object? categoryId = modelUnset,
    int? limitMinor,
    BudgetPeriod? period,
    Object? monthKey = modelUnset,
    SyncMetadata? sync,
  }) {
    return Budget(
      id: id ?? this.id,
      spaceId: spaceId ?? this.spaceId,
      categoryId: resolveNullable<String>(categoryId, this.categoryId),
      limitMinor: limitMinor ?? this.limitMinor,
      period: period ?? this.period,
      monthKey: resolveNullable<String>(monthKey, this.monthKey),
      sync: sync ?? this.sync,
    );
  }

  Map<String, Object?> toJson() {
    return {
      'id': id,
      'spaceId': spaceId,
      'categoryId': categoryId,
      'limitMinor': limitMinor,
      'period': period.name,
      'monthKey': monthKey,
      ...sync.toJson(),
    };
  }

  factory Budget.fromJson(Map<String, Object?> json) {
    return Budget(
      id: jsonString(json, 'id'),
      spaceId: jsonString(json, 'spaceId'),
      categoryId: jsonNullableString(json, 'categoryId'),
      limitMinor: jsonInt(json, 'limitMinor'),
      period: enumFromName(
        BudgetPeriod.values,
        json['period'],
        BudgetPeriod.monthly,
      ),
      monthKey: jsonNullableString(json, 'monthKey'),
      sync: SyncMetadata.fromJson(json),
    );
  }

  @override
  List<Object?> get props => [
    id,
    spaceId,
    categoryId,
    limitMinor,
    period,
    monthKey,
    sync,
  ];
}

class BudgetWithSpent extends Equatable {
  final Budget budget;
  final int spentMinor;

  const BudgetWithSpent({required this.budget, this.spentMinor = 0});

  int get remainingMinor => budget.limitMinor - spentMinor;

  BudgetWithSpent copyWith({Budget? budget, int? spentMinor}) {
    return BudgetWithSpent(
      budget: budget ?? this.budget,
      spentMinor: spentMinor ?? this.spentMinor,
    );
  }

  @override
  List<Object?> get props => [budget, spentMinor];
}
