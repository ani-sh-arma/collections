import 'package:equatable/equatable.dart';

import 'budget.dart';
import 'category.dart';
import 'model_helpers.dart';
import 'person.dart';
import 'plan_item.dart';
import 'settlement.dart';
import 'sheet_models.dart';
import 'space.dart';
import 'transaction.dart';

class ExportSnapshot extends Equatable {
  final String version;
  final int schemaVersion;
  final int exportedAtMs;
  final String? deviceId;
  final List<Space> spaces;
  final List<Person> people;
  final List<SpaceMember> spaceMembers;
  final List<Category> categories;
  final List<LedgerTransaction> transactions;
  final List<TransactionPayment> payments;
  final List<TransactionSplit> splits;
  final List<Settlement> settlements;
  final List<PlanItem> planItems;
  final List<Budget> budgets;
  final List<SheetColumn> sheetColumns;
  final List<SheetRow> sheetRows;
  final List<SheetCell> sheetCells;

  const ExportSnapshot({
    this.version = '2.0.0',
    this.schemaVersion = 2,
    required this.exportedAtMs,
    this.deviceId,
    this.spaces = const [],
    this.people = const [],
    this.spaceMembers = const [],
    this.categories = const [],
    this.transactions = const [],
    this.payments = const [],
    this.splits = const [],
    this.settlements = const [],
    this.planItems = const [],
    this.budgets = const [],
    this.sheetColumns = const [],
    this.sheetRows = const [],
    this.sheetCells = const [],
  });

  ExportSnapshot copyWith({
    String? version,
    int? schemaVersion,
    int? exportedAtMs,
    Object? deviceId = modelUnset,
    List<Space>? spaces,
    List<Person>? people,
    List<SpaceMember>? spaceMembers,
    List<Category>? categories,
    List<LedgerTransaction>? transactions,
    List<TransactionPayment>? payments,
    List<TransactionSplit>? splits,
    List<Settlement>? settlements,
    List<PlanItem>? planItems,
    List<Budget>? budgets,
    List<SheetColumn>? sheetColumns,
    List<SheetRow>? sheetRows,
    List<SheetCell>? sheetCells,
  }) {
    return ExportSnapshot(
      version: version ?? this.version,
      schemaVersion: schemaVersion ?? this.schemaVersion,
      exportedAtMs: exportedAtMs ?? this.exportedAtMs,
      deviceId: resolveNullable<String>(deviceId, this.deviceId),
      spaces: spaces ?? this.spaces,
      people: people ?? this.people,
      spaceMembers: spaceMembers ?? this.spaceMembers,
      categories: categories ?? this.categories,
      transactions: transactions ?? this.transactions,
      payments: payments ?? this.payments,
      splits: splits ?? this.splits,
      settlements: settlements ?? this.settlements,
      planItems: planItems ?? this.planItems,
      budgets: budgets ?? this.budgets,
      sheetColumns: sheetColumns ?? this.sheetColumns,
      sheetRows: sheetRows ?? this.sheetRows,
      sheetCells: sheetCells ?? this.sheetCells,
    );
  }

  Map<String, Object?> toJson() {
    return {
      'version': version,
      'schemaVersion': schemaVersion,
      'exportedAtMs': exportedAtMs,
      'deviceId': deviceId,
      'spaces': [for (final item in spaces) item.toJson()],
      'people': [for (final item in people) item.toJson()],
      'spaceMembers': [for (final item in spaceMembers) item.toJson()],
      'categories': [for (final item in categories) item.toJson()],
      'transactions': [for (final item in transactions) item.toJson()],
      'payments': [for (final item in payments) item.toJson()],
      'splits': [for (final item in splits) item.toJson()],
      'settlements': [for (final item in settlements) item.toJson()],
      'planItems': [for (final item in planItems) item.toJson()],
      'budgets': [for (final item in budgets) item.toJson()],
      'sheetColumns': [for (final item in sheetColumns) item.toJson()],
      'sheetRows': [for (final item in sheetRows) item.toJson()],
      'sheetCells': [for (final item in sheetCells) item.toJson()],
    };
  }

  factory ExportSnapshot.fromJson(Map<String, Object?> json) {
    return ExportSnapshot(
      version: jsonString(json, 'version', '2.0.0'),
      schemaVersion: jsonInt(json, 'schemaVersion', 2),
      exportedAtMs: jsonInt(json, 'exportedAtMs'),
      deviceId: jsonNullableString(json, 'deviceId'),
      spaces: jsonObjectList(json, 'spaces', Space.fromJson),
      people: jsonObjectList(json, 'people', Person.fromJson),
      spaceMembers: jsonObjectList(json, 'spaceMembers', SpaceMember.fromJson),
      categories: jsonObjectList(json, 'categories', Category.fromJson),
      transactions: jsonObjectList(
        json,
        'transactions',
        LedgerTransaction.fromJson,
      ),
      payments: jsonObjectList(json, 'payments', TransactionPayment.fromJson),
      splits: jsonObjectList(json, 'splits', TransactionSplit.fromJson),
      settlements: jsonObjectList(json, 'settlements', Settlement.fromJson),
      planItems: jsonObjectList(json, 'planItems', PlanItem.fromJson),
      budgets: jsonObjectList(json, 'budgets', Budget.fromJson),
      sheetColumns: jsonObjectList(json, 'sheetColumns', SheetColumn.fromJson),
      sheetRows: jsonObjectList(json, 'sheetRows', SheetRow.fromJson),
      sheetCells: jsonObjectList(json, 'sheetCells', SheetCell.fromJson),
    );
  }

  @override
  List<Object?> get props => [
    version,
    schemaVersion,
    exportedAtMs,
    deviceId,
    spaces,
    people,
    spaceMembers,
    categories,
    transactions,
    payments,
    splits,
    settlements,
    planItems,
    budgets,
    sheetColumns,
    sheetRows,
    sheetCells,
  ];
}
