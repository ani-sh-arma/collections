import 'package:collections/core/domain/money.dart';
import 'package:collections/core/models/v2_models.dart';

/// Pure RFC-4180 CSV exporter for space sheets and activity ledgers.
class CsvExporter {
  const CsvExporter._();

  static const String _crlf = '\r\n';
  static const int _maxEpochMs = 8640000000000000;
  static const double _maxSafeIntDouble = 9007199254740991.0;

  /// Neutralizes spreadsheet formula injection in user-controlled text fields
  /// by prefixing values starting with `=`, `+`, `-`, `@`, `\t`, or `\r` with
  /// a single quote (`'`).
  static String _sanitizeCsvText(String value) {
    if (value.isEmpty) return value;
    final first = value.codeUnitAt(0);
    if (first == 0x3D || // '='
        first == 0x2B || // '+'
        first == 0x2D || // '-'
        first == 0x40 || // '@'
        first == 0x09 || // '\t'
        first == 0x0D) {
      // '\r'
      return "'$value";
    }
    return value;
  }

  /// Escapes a single CSV field according to RFC 4180.
  ///
  /// Wraps [value] in double quotes when it contains `,`, `"`, `\r`, or `\n`,
  /// doubling any internal double quotes.
  static String escapeField(String value) {
    final needsQuoting =
        value.contains(',') ||
        value.contains('"') ||
        value.contains('\r') ||
        value.contains('\n');
    if (!needsQuoting) return value;
    return '"${value.replaceAll('"', '""')}"';
  }

  /// Joins [fields] into a single RFC-4180 CSV row without trailing newline.
  static String buildRow(List<String> fields) {
    return fields.map(escapeField).join(',');
  }

  /// Exports a space's sheet data to RFC-4180 CSV.
  ///
  /// Columns are ordered by `position`, followed by `Person` and `Status`.
  /// Rows are ordered by `position`.
  static String exportSheetToCsv({
    required Space space,
    required SheetData data,
    required Map<String, Person> peopleById,
    bool trimZeroDecimals = true,
  }) {
    final columns = List<SheetColumn>.from(data.columns)
      ..sort((a, b) => a.position.compareTo(b.position));
    final rows = List<SheetRow>.from(data.rows)
      ..sort((a, b) => a.position.compareTo(b.position));

    final cellIndex = <(String, String), SheetCell>{
      for (final cell in data.cells) (cell.rowId, cell.columnId): cell,
    };

    final lines = <String>[
      buildRow([
        for (final column in columns) _sanitizeCsvText(column.label),
        'Person',
        'Status',
      ]),
    ];

    for (final row in rows) {
      final fields = <String>[];
      for (final column in columns) {
        final cell = cellIndex[(row.id, column.id)];
        fields.add(
          _formatSheetCell(
            column: column,
            row: row,
            cell: cell,
            currencyCode: space.currencyCode,
            trimZeroDecimals: trimZeroDecimals,
          ),
        );
      }

      final personName =
          row.personId != null ? (peopleById[row.personId!]?.name ?? '') : '';
      fields.add(_sanitizeCsvText(personName));
      fields.add(_formatRowStatus(row.paymentStatus));
      lines.add(buildRow(fields));
    }

    return lines.join(_crlf);
  }

  /// Exports a space's activity transactions to RFC-4180 CSV.
  ///
  /// Columns: `Date`, `Title`, `Type`, `Category`, `Amount`, `Currency`,
  /// `Payment Method`, `Split Mode`, `Paid By`, `Note`.
  static String exportActivityToCsv({
    required Space space,
    required List<TransactionWithDetails> transactions,
    required Map<String, Category> categoriesById,
    required Map<String, String> personNames,
    bool trimZeroDecimals = true,
  }) {
    final lines = <String>[
      buildRow(const [
        'Date',
        'Title',
        'Type',
        'Category',
        'Amount',
        'Currency',
        'Payment Method',
        'Split Mode',
        'Paid By',
        'Note',
      ]),
    ];

    for (final details in transactions) {
      final tx = details.transaction;
      final currencyCode =
          tx.currencyCode.isNotEmpty ? tx.currencyCode : space.currencyCode;
      final categoryName =
          tx.categoryId != null ? (categoriesById[tx.categoryId!]?.name ?? '') : '';
      final amountFormatted = Money(
        tx.amountMinor,
        currencyCode,
      ).format(trimZeroDecimals: trimZeroDecimals);
      final paidBy = _formatPaidBy(
        payments: details.payments,
        personNames: personNames,
        currencyCode: currencyCode,
        trimZeroDecimals: trimZeroDecimals,
      );

      lines.add(
        buildRow([
          _formatIsoDate(tx.occurredAtMs),
          _sanitizeCsvText(tx.title),
          tx.type.name,
          _sanitizeCsvText(categoryName),
          amountFormatted,
          currencyCode,
          tx.paymentMethod.name,
          tx.splitMode.name,
          _sanitizeCsvText(paidBy),
          _sanitizeCsvText(tx.note ?? ''),
        ]),
      );
    }

    return lines.join(_crlf);
  }

  static String _formatSheetCell({
    required SheetColumn column,
    required SheetRow row,
    required SheetCell? cell,
    required String currencyCode,
    required bool trimZeroDecimals,
  }) {
    switch (column.type) {
      case SheetColumnType.serial:
        final text = cell?.valueText;
        if (text != null && text.isNotEmpty) return _sanitizeCsvText(text);
        return row.position.toString();
      case SheetColumnType.currency:
        if (cell == null) return '';
        if (cell.valueMinor != null) {
          return Money(
            cell.valueMinor!,
            currencyCode,
          ).format(trimZeroDecimals: trimZeroDecimals);
        }
        final number = cell.valueNumber;
        if (number != null && number.isFinite) {
          try {
            return Money.fromMajor(
              number,
              currencyCode,
            ).format(trimZeroDecimals: trimZeroDecimals);
          } catch (_) {
            return number.toString();
          }
        }
        return _sanitizeCsvText(cell.valueText ?? '');
      case SheetColumnType.boolean:
        if (cell?.valueBool == null) return '';
        return cell!.valueBool! ? 'Yes' : 'No';
      case SheetColumnType.number:
        if (cell == null) return '';
        final number = cell.valueNumber;
        if (number != null && number.isFinite) {
          if (trimZeroDecimals &&
              number == number.roundToDouble() &&
              number.abs() <= _maxSafeIntDouble) {
            return number.toInt().toString();
          }
          return number.toString();
        }
        return _sanitizeCsvText(cell.valueText ?? '');
      case SheetColumnType.date:
        if (cell == null) return '';
        final text = cell.valueText;
        if (text != null && text.isNotEmpty) {
          final parsed = DateTime.tryParse(text);
          if (parsed != null) {
            return _formatDateTimeIso(parsed.toUtc());
          }
          return _sanitizeCsvText(text);
        }
        final numValue = cell.valueNumber;
        final int? epochMs = cell.valueMinor ??
            ((numValue != null &&
                    numValue.isFinite &&
                    numValue.abs() <= _maxSafeIntDouble)
                ? numValue.toInt()
                : null);
        if (epochMs != null) {
          return _formatIsoDate(epochMs);
        }
        return '';
      case SheetColumnType.text:
      case SheetColumnType.select:
        return _sanitizeCsvText(cell?.valueText ?? '');
    }
  }

  static String _formatRowStatus(RowPaymentStatus status) {
    switch (status) {
      case RowPaymentStatus.unpaid:
        return 'Unpaid';
      case RowPaymentStatus.partial:
        return 'Partial';
      case RowPaymentStatus.paid:
        return 'Paid';
    }
  }

  static String _formatPaidBy({
    required List<TransactionPayment> payments,
    required Map<String, String> personNames,
    required String currencyCode,
    required bool trimZeroDecimals,
  }) {
    if (payments.isEmpty) return '';
    if (payments.length == 1) {
      final p = payments.first;
      return personNames[p.personId] ?? 'Deleted person';
    }
    return [
      for (final p in payments)
        '${personNames[p.personId] ?? 'Deleted person'} '
            '(${Money(p.amountMinor, currencyCode).format(trimZeroDecimals: trimZeroDecimals)})',
    ].join('; ');
  }

  static String _formatIsoDate(int epochMs) {
    if (epochMs < -_maxEpochMs || epochMs > _maxEpochMs) {
      return '';
    }
    final dt = DateTime.fromMillisecondsSinceEpoch(epochMs, isUtc: true);
    return _formatDateTimeIso(dt);
  }

  static String _formatDateTimeIso(DateTime dt) {
    final year = dt.year.toString().padLeft(4, '0');
    final month = dt.month.toString().padLeft(2, '0');
    final day = dt.day.toString().padLeft(2, '0');
    return '$year-$month-$day';
  }
}
