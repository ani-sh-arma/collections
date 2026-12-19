import 'package:collections/core/domain/money.dart';
import 'package:collections/core/models/v2_models.dart';

import 'sheet_cubit.dart' show sheetCellKey;

/// Sentence-case UI label for a [RowPaymentStatus].
String rowPaymentStatusLabel(RowPaymentStatus status) => switch (status) {
  RowPaymentStatus.paid => 'Paid',
  RowPaymentStatus.partial => 'Partial',
  RowPaymentStatus.unpaid => 'Unpaid',
};

/// Formats a collection sheet into a concise, WhatsApp-ready plain-text summary.
String formatSheetSummary({
  required Space space,
  required SheetData data,
  required SheetTotals totals,
  required Map<String, Person> peopleById,
  int poolSpentMinor = 0,
  int poolAddedMinor = 0,
  bool trimZeroDecimals = true,
}) {
  final currency = space.currencyCode;
  String fmt(int minor) =>
      Money(minor, currency).format(trimZeroDecimals: trimZeroDecimals);

  final lines = <String>[
    space.title,
    'Total collected: ${fmt(totals.grandTotalMinor)}',
  ];

  if (totals.onlineTotalMinor != 0 || totals.offlineTotalMinor != 0) {
    lines
      ..add('Online: ${fmt(totals.onlineTotalMinor)}')
      ..add('Offline: ${fmt(totals.offlineTotalMinor)}');
  }

  final targetMinor = space.targetMinor;
  final perMemberTargetMinor = space.perMemberTargetMinor;
  if (targetMinor != null && targetMinor > 0) {
    final pct = ((totals.grandTotalMinor * 100) / targetMinor).round();
    final remaining = targetMinor - totals.grandTotalMinor;
    final progressDetail = remaining > 0
        ? '${fmt(remaining)} left'
        : 'Target reached';
    lines.add('Target: ${fmt(targetMinor)} ($pct%, $progressDetail)');
  } else if (perMemberTargetMinor != null &&
      perMemberTargetMinor > 0 &&
      totals.totalRowCount > 0) {
    final effectiveTarget = perMemberTargetMinor * totals.totalRowCount;
    final pct = ((totals.grandTotalMinor * 100) / effectiveTarget).round();
    lines.add(
      'Target: ${fmt(effectiveTarget)} '
      '(${fmt(perMemberTargetMinor)} each, $pct%)',
    );
  }

  if (poolSpentMinor > 0 || poolAddedMinor > 0) {
    final totalPoolMinor = totals.grandTotalMinor + poolAddedMinor;
    final remainingMinor = totalPoolMinor - poolSpentMinor;
    lines
      ..add('')
      ..add('Pool expenses')
      ..add('Collected: ${fmt(totals.grandTotalMinor)}');
    if (poolAddedMinor > 0) {
      lines.add('Added to pool: ${fmt(poolAddedMinor)}');
    }
    lines
      ..add('Spent: ${fmt(poolSpentMinor)}')
      ..add('Remaining: ${fmt(remainingMinor)}');
  }

  lines
    ..add('')
    ..add(
      'Status: ${totals.paidCount} paid, '
      '${totals.partialCount} partial, '
      '${totals.unpaidCount} unpaid',
    );

  if (data.rows.isEmpty) {
    return lines.join('\n');
  }

  final cellsByKey = <String, SheetCell>{
    for (final cell in data.cells)
      sheetCellKey(cell.rowId, cell.columnId): cell,
  };

  final summedCurrencyColumns = [
    for (final column in data.columns)
      if (column.isSummed && column.type == SheetColumnType.currency) column,
  ];
  final labelColumns = [
    for (final column in data.columns)
      if (column.type == SheetColumnType.text ||
          column.type == SheetColumnType.select)
        column,
  ];
  SheetColumn? onlineColumn;
  for (final column in data.columns) {
    if (column.key == 'online' && column.type == SheetColumnType.boolean) {
      onlineColumn = column;
      break;
    }
  }

  lines
    ..add('')
    ..add('Rows');

  for (final row in data.rows) {
    final name = _resolveRowLabel(
      row: row,
      peopleById: peopleById,
      labelColumns: labelColumns,
      cellsByKey: cellsByKey,
    );

    var rowMinor = 0;
    for (final column in summedCurrencyColumns) {
      rowMinor += cellsByKey[sheetCellKey(row.id, column.id)]?.valueMinor ?? 0;
    }

    final statusLabel = rowPaymentStatusLabel(row.paymentStatus);
    final isOnline = onlineColumn == null
        ? null
        : cellsByKey[sheetCellKey(row.id, onlineColumn.id)]?.valueBool;
    final modeSuffix = isOnline == true ? ', online' : '';

    lines.add(
      '- ${row.position}. $name — ${fmt(rowMinor)} ($statusLabel$modeSuffix)',
    );
  }

  return lines.join('\n');
}

String _resolveRowLabel({
  required SheetRow row,
  required Map<String, Person> peopleById,
  required List<SheetColumn> labelColumns,
  required Map<String, SheetCell> cellsByKey,
}) {
  final personName = row.personId == null
      ? null
      : peopleById[row.personId]?.name.trim();
  if (personName != null && personName.isNotEmpty) {
    return personName;
  }

  for (final column in labelColumns) {
    final text = cellsByKey[sheetCellKey(row.id, column.id)]?.valueText?.trim();
    if (text != null && text.isNotEmpty) {
      return text;
    }
  }

  return 'Row ${row.position}';
}
