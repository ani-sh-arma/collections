import 'package:collections/core/models/enums.dart';
import 'package:collections/core/models/sheet_models.dart';

/// Repository contract for spreadsheet-style collection sheets (`sheet_columns`,
/// `sheet_rows`, and `sheet_cells`).
abstract interface class SheetRepository {
  /// Streams active columns, rows, and cells for [spaceId].
  Stream<SheetData> watchSheet(String spaceId);

  /// Streams reactive integer totals and row payment counts for [spaceId].
  Stream<SheetTotals> watchSheetTotals(String spaceId);

  /// Computes current integer totals and row payment counts for [spaceId].
  Future<SheetTotals> getSheetTotals(String spaceId);

  /// Creates the default sheet columns (`serial`, `room`, `amount`, `online`)
  /// and [rowCount] empty rows (`1..rowCount`) for [spaceId].
  Future<void> createDefaultColumnsAndRows(
    String spaceId, {
    int rowCount = 5,
  });

  /// Adds a new [column] to its space's sheet.
  Future<SheetColumn> addColumn(SheetColumn column);

  /// Updates an existing [column] in its space's sheet.
  Future<SheetColumn> updateColumn(SheetColumn column);

  /// Soft-deletes [columnId] and all cells belonging to it.
  Future<void> deleteColumn(String columnId);

  /// Updates column positions in [spaceId] to match [columnIds] (`0..N-1`).
  Future<void> reorderColumns(String spaceId, List<String> columnIds);

  /// Adds a row to [spaceId], either at [atPosition] (1-based) or appended.
  Future<SheetRow> addRow(
    String spaceId, {
    int? atPosition,
    String? personId,
  });

  /// Soft-deletes [rowId], its cells, and reindexes remaining rows (`1..N`).
  Future<void> deleteRow(String rowId);

  /// Updates row positions in [spaceId] to match [rowIds] (`1..N`).
  Future<void> reorderRows(String spaceId, List<String> rowIds);

  /// Updates the payment status of [rowId].
  Future<void> setRowPaymentStatus(String rowId, RowPaymentStatus status);

  /// Recalculates payment statuses for all active rows in [spaceId] based on
  /// their summed currency columns and optional [perMemberTargetMinor].
  Future<void> recalculatePaymentStatuses(
    String spaceId, {
    int? perMemberTargetMinor,
  });

  /// Links (or unlinks when `null`) a person to [rowId].
  Future<void> linkRowPerson(String rowId, String? personId);

  /// Upserts a cell by `(rowId, columnId)`, explicitly writing nullable values
  /// so `null` clears any prior value.
  Future<SheetCell> upsertCell({
    required String rowId,
    required String columnId,
    String? valueText,
    double? valueNumber,
    int? valueMinor,
    bool? valueBool,
  });
}
