import 'package:collections/core/sync/sync_types.dart';
import 'package:equatable/equatable.dart';

import 'enums.dart';
import 'model_helpers.dart';

class SheetColumn extends Equatable {
  final String id;
  final String spaceId;
  final String key;
  final String label;
  final SheetColumnType type;
  final List<String> options;
  final int position;
  final bool isFixed;
  final bool isSummed;
  final SyncMetadata sync;

  const SheetColumn({
    required this.id,
    required this.spaceId,
    required this.key,
    required this.label,
    required this.type,
    this.options = const [],
    required this.position,
    this.isFixed = false,
    this.isSummed = false,
    required this.sync,
  });

  SheetColumn copyWith({
    String? id,
    String? spaceId,
    String? key,
    String? label,
    SheetColumnType? type,
    List<String>? options,
    int? position,
    bool? isFixed,
    bool? isSummed,
    SyncMetadata? sync,
  }) {
    return SheetColumn(
      id: id ?? this.id,
      spaceId: spaceId ?? this.spaceId,
      key: key ?? this.key,
      label: label ?? this.label,
      type: type ?? this.type,
      options: options ?? this.options,
      position: position ?? this.position,
      isFixed: isFixed ?? this.isFixed,
      isSummed: isSummed ?? this.isSummed,
      sync: sync ?? this.sync,
    );
  }

  Map<String, Object?> toJson() {
    return {
      'id': id,
      'spaceId': spaceId,
      'key': key,
      'label': label,
      'type': type.name,
      'options': options,
      'position': position,
      'isFixed': isFixed,
      'isSummed': isSummed,
      ...sync.toJson(),
    };
  }

  factory SheetColumn.fromJson(Map<String, Object?> json) {
    return SheetColumn(
      id: jsonString(json, 'id'),
      spaceId: jsonString(json, 'spaceId'),
      key: jsonString(json, 'key'),
      label: jsonString(json, 'label'),
      type: enumFromName(
        SheetColumnType.values,
        json['type'],
        SheetColumnType.text,
      ),
      options: jsonStringList(json, 'options'),
      position: jsonInt(json, 'position'),
      isFixed: jsonBool(json, 'isFixed'),
      isSummed: jsonBool(json, 'isSummed'),
      sync: SyncMetadata.fromJson(json),
    );
  }

  @override
  List<Object?> get props => [
    id,
    spaceId,
    key,
    label,
    type,
    options,
    position,
    isFixed,
    isSummed,
    sync,
  ];
}

class SheetRow extends Equatable {
  final String id;
  final String spaceId;
  final String? personId;
  final int position;
  final RowPaymentStatus paymentStatus;
  final SyncMetadata sync;

  const SheetRow({
    required this.id,
    required this.spaceId,
    this.personId,
    required this.position,
    this.paymentStatus = RowPaymentStatus.unpaid,
    required this.sync,
  });

  SheetRow copyWith({
    String? id,
    String? spaceId,
    Object? personId = modelUnset,
    int? position,
    RowPaymentStatus? paymentStatus,
    SyncMetadata? sync,
  }) {
    return SheetRow(
      id: id ?? this.id,
      spaceId: spaceId ?? this.spaceId,
      personId: resolveNullable<String>(personId, this.personId),
      position: position ?? this.position,
      paymentStatus: paymentStatus ?? this.paymentStatus,
      sync: sync ?? this.sync,
    );
  }

  Map<String, Object?> toJson() {
    return {
      'id': id,
      'spaceId': spaceId,
      'personId': personId,
      'position': position,
      'paymentStatus': paymentStatus.name,
      ...sync.toJson(),
    };
  }

  factory SheetRow.fromJson(Map<String, Object?> json) {
    return SheetRow(
      id: jsonString(json, 'id'),
      spaceId: jsonString(json, 'spaceId'),
      personId: jsonNullableString(json, 'personId'),
      position: jsonInt(json, 'position'),
      paymentStatus: enumFromName(
        RowPaymentStatus.values,
        json['paymentStatus'],
        RowPaymentStatus.unpaid,
      ),
      sync: SyncMetadata.fromJson(json),
    );
  }

  @override
  List<Object?> get props => [
    id,
    spaceId,
    personId,
    position,
    paymentStatus,
    sync,
  ];
}

class SheetCell extends Equatable {
  final String id;
  final String rowId;
  final String columnId;
  final String? valueText;
  final double? valueNumber;
  final int? valueMinor;
  final bool? valueBool;
  final SyncMetadata sync;

  const SheetCell({
    required this.id,
    required this.rowId,
    required this.columnId,
    this.valueText,
    this.valueNumber,
    this.valueMinor,
    this.valueBool,
    required this.sync,
  });

  SheetCell copyWith({
    String? id,
    String? rowId,
    String? columnId,
    Object? valueText = modelUnset,
    Object? valueNumber = modelUnset,
    Object? valueMinor = modelUnset,
    Object? valueBool = modelUnset,
    SyncMetadata? sync,
  }) {
    return SheetCell(
      id: id ?? this.id,
      rowId: rowId ?? this.rowId,
      columnId: columnId ?? this.columnId,
      valueText: resolveNullable<String>(valueText, this.valueText),
      valueNumber: identical(valueNumber, modelUnset)
          ? this.valueNumber
          : (valueNumber as num?)?.toDouble(),
      valueMinor: resolveNullable<int>(valueMinor, this.valueMinor),
      valueBool: resolveNullable<bool>(valueBool, this.valueBool),
      sync: sync ?? this.sync,
    );
  }

  Map<String, Object?> toJson() {
    return {
      'id': id,
      'rowId': rowId,
      'columnId': columnId,
      'valueText': valueText,
      'valueNumber': valueNumber,
      'valueMinor': valueMinor,
      'valueBool': valueBool,
      ...sync.toJson(),
    };
  }

  factory SheetCell.fromJson(Map<String, Object?> json) {
    return SheetCell(
      id: jsonString(json, 'id'),
      rowId: jsonString(json, 'rowId'),
      columnId: jsonString(json, 'columnId'),
      valueText: jsonNullableString(json, 'valueText'),
      valueNumber: jsonNullableDouble(json, 'valueNumber'),
      valueMinor: jsonNullableInt(json, 'valueMinor'),
      valueBool: jsonNullableBool(json, 'valueBool'),
      sync: SyncMetadata.fromJson(json),
    );
  }

  @override
  List<Object?> get props => [
    id,
    rowId,
    columnId,
    valueText,
    valueNumber,
    valueMinor,
    valueBool,
    sync,
  ];
}

class SheetData extends Equatable {
  final List<SheetColumn> columns;
  final List<SheetRow> rows;
  final List<SheetCell> cells;

  const SheetData({
    this.columns = const [],
    this.rows = const [],
    this.cells = const [],
  });

  SheetCell? cellAt(String rowId, String columnId) {
    for (final cell in cells) {
      if (cell.rowId == rowId && cell.columnId == columnId) {
        return cell;
      }
    }
    return null;
  }

  SheetData copyWith({
    List<SheetColumn>? columns,
    List<SheetRow>? rows,
    List<SheetCell>? cells,
  }) {
    return SheetData(
      columns: columns ?? this.columns,
      rows: rows ?? this.rows,
      cells: cells ?? this.cells,
    );
  }

  @override
  List<Object?> get props => [columns, rows, cells];
}

class SheetTotals extends Equatable {
  final Map<String, int> summedByColumnMinor;
  final int grandTotalMinor;
  final int onlineTotalMinor;
  final int offlineTotalMinor;
  final int paidCount;
  final int partialCount;
  final int unpaidCount;
  final int totalRowCount;

  const SheetTotals({
    this.summedByColumnMinor = const {},
    this.grandTotalMinor = 0,
    this.onlineTotalMinor = 0,
    this.offlineTotalMinor = 0,
    this.paidCount = 0,
    this.partialCount = 0,
    this.unpaidCount = 0,
    this.totalRowCount = 0,
  });

  static const empty = SheetTotals();

  SheetTotals copyWith({
    Map<String, int>? summedByColumnMinor,
    int? grandTotalMinor,
    int? onlineTotalMinor,
    int? offlineTotalMinor,
    int? paidCount,
    int? partialCount,
    int? unpaidCount,
    int? totalRowCount,
  }) {
    return SheetTotals(
      summedByColumnMinor: summedByColumnMinor ?? this.summedByColumnMinor,
      grandTotalMinor: grandTotalMinor ?? this.grandTotalMinor,
      onlineTotalMinor: onlineTotalMinor ?? this.onlineTotalMinor,
      offlineTotalMinor: offlineTotalMinor ?? this.offlineTotalMinor,
      paidCount: paidCount ?? this.paidCount,
      partialCount: partialCount ?? this.partialCount,
      unpaidCount: unpaidCount ?? this.unpaidCount,
      totalRowCount: totalRowCount ?? this.totalRowCount,
    );
  }

  @override
  List<Object?> get props => [
    summedByColumnMinor,
    grandTotalMinor,
    onlineTotalMinor,
    offlineTotalMinor,
    paidCount,
    partialCount,
    unpaidCount,
    totalRowCount,
  ];
}
