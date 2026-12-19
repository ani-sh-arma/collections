import 'dart:convert';

import 'package:collections/core/domain/exceptions.dart';
import 'package:collections/core/models/model_helpers.dart';
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/sync/sync_types.dart';
import 'package:equatable/equatable.dart';

/// Strategy used when importing a backup snapshot into local storage.
enum BackupImportMode { merge, replaceAll }

/// Summary counts returned after completing a backup import.
class BackupImportSummary extends Equatable {
  final int spacesCount;
  final int peopleCount;
  final int transactionsCount;
  final int settlementsCount;
  final int planItemsCount;
  final int budgetsCount;
  final int sheetRowsCount;
  final String sourceVersion;

  const BackupImportSummary({
    required this.spacesCount,
    required this.peopleCount,
    required this.transactionsCount,
    required this.settlementsCount,
    required this.planItemsCount,
    required this.budgetsCount,
    required this.sheetRowsCount,
    this.sourceVersion = '2.0.0',
  });

  @override
  List<Object?> get props => [
    spacesCount,
    peopleCount,
    transactionsCount,
    settlementsCount,
    planItemsCount,
    budgetsCount,
    sheetRowsCount,
    sourceVersion,
  ];
}

/// Result of parsing either a v2.0.0 or legacy v1.0.0 backup JSON string.
class ParsedBackup extends Equatable {
  final ExportSnapshot snapshot;
  final String sourceVersion;
  final bool wasLegacyV1;

  const ParsedBackup({
    required this.snapshot,
    required this.sourceVersion,
    required this.wasLegacyV1,
  });

  @override
  List<Object?> get props => [snapshot, sourceVersion, wasLegacyV1];
}

/// Persistence contract for exporting and importing database snapshots.
abstract interface class BackupRepository {
  /// Exports active (non-deleted) records into an [ExportSnapshot].
  ///
  /// When [spaceIds] is `null`, exports the entire active database.
  /// When [spaceIds] is non-null, exports only those spaces and all referenced
  /// people, categories, members, transactions, payments, splits, settlements,
  /// plan items, budgets, and sheet records.
  Future<ExportSnapshot> exportSnapshot({List<String>? spaceIds});

  /// Imports [snapshot] into local storage using [mode].
  Future<BackupImportSummary> importSnapshot(
    ExportSnapshot snapshot, {
    BackupImportMode mode = BackupImportMode.merge,
    String sourceVersion = '2.0.0',
  });
}

/// Legacy v1 gradient start hex -> curated tint key mapping matching
/// `DriftEventRepository` and `migration_v1_to_v2.dart`.
const Map<String, String> _legacyGradientToColorKey = {
  '#1E3A8A': 'cobalt',
  '#312E81': 'indigo',
  '#065F46': 'emerald',
  '#92400E': 'amber',
  '#9F1239': 'rose',
  '#5B21B6': 'violet',
  '#115E59': 'teal',
  '#1E293B': 'slate',
};

/// Parses a JSON backup string in either v2.0.0 (`ExportSnapshot`) or legacy
/// v1.0.0 (`events` list) format into a normalized [ParsedBackup].
///
/// Throws [DomainValidationException] if the JSON is malformed or unrecognized.
ParsedBackup parseBackupJson(String jsonString) {
  final trimmed = jsonString.trim();
  if (trimmed.isEmpty) {
    throw const DomainValidationException('Backup JSON is empty.');
  }

  final Object? decoded;
  try {
    decoded = jsonDecode(trimmed);
  } on FormatException catch (e) {
    throw DomainValidationException('Backup file is not valid JSON: ${e.message}');
  }

  if (decoded is! Map) {
    throw const DomainValidationException(
      'Backup JSON root must be a JSON object.',
    );
  }

  final root = jsonObjectMap(decoded);
  final hasEventsList = root['events'] is List;
  final rawSchemaVersion = root['schemaVersion'];
  final schemaVersion =
      rawSchemaVersion is num ? rawSchemaVersion.toInt() : null;
  final isV2 =
      schemaVersion == 2 || (root['spaces'] is List && !hasEventsList);

  if (isV2) {
    try {
      final snapshot = ExportSnapshot.fromJson(root);
      final sourceVersion =
          snapshot.version.trim().isNotEmpty ? snapshot.version : '2.0.0';
      return ParsedBackup(
        snapshot: snapshot,
        sourceVersion: sourceVersion,
        wasLegacyV1: false,
      );
    } on DomainValidationException {
      rethrow;
    } catch (e) {
      throw DomainValidationException('Invalid v2 backup format: $e');
    }
  }

  if (hasEventsList) {
    return _parseLegacyV1Backup(root);
  }

  throw const DomainValidationException(
    'Unrecognized backup format: expected a v2 snapshot ("schemaVersion": 2 '
    'or "spaces") or a legacy v1 backup ("events").',
  );
}

ParsedBackup _parseLegacyV1Backup(Map<String, Object?> root) {
  final rawVersion = root['version'];
  final sourceVersion =
      rawVersion is String && rawVersion.trim().isNotEmpty
          ? rawVersion.trim()
          : '1.0.0';
  final exportedAtMs =
      _readEpochMs(root['exportedAt']) ??
      DateTime.now().toUtc().millisecondsSinceEpoch;
  final rawEvents = root['events'] as List;

  final spaces = <Space>[];
  final sheetColumns = <SheetColumn>[];
  final sheetRows = <SheetRow>[];
  final sheetCells = <SheetCell>[];

  for (var eventIndex = 0; eventIndex < rawEvents.length; eventIndex++) {
    final rawEntry = rawEvents[eventIndex];
    if (rawEntry is! Map) {
      throw DomainValidationException(
        'Legacy backup event entry at index $eventIndex must be an object.',
      );
    }
    final entry = jsonObjectMap(rawEntry);
    final rawEvent = entry['event'];
    if (rawEvent is! Map) {
      throw DomainValidationException(
        'Legacy backup entry at index $eventIndex is missing its "event" object.',
      );
    }
    final eventMap = jsonObjectMap(rawEvent);
    final spaceId = _readRequiredNonEmptyString(
      eventMap,
      'id',
      'Legacy event at index $eventIndex is missing a valid "id".',
    );
    final title = jsonString(eventMap, 'title', 'Untitled Collection');
    final description = jsonString(eventMap, 'description');
    final dateMs = _readEpochMs(eventMap['date']) ?? exportedAtMs;
    final createdAt = _readEpochMs(eventMap['createdAt']) ?? dateMs;
    final updatedAt = _readEpochMs(eventMap['updatedAt']) ?? createdAt;
    final isLocked = jsonBool(eventMap, 'locked');
    final colorKey = _mapLegacyColorKey(
      jsonNullableString(eventMap, 'gradientColorA'),
    );

    spaces.add(
      Space(
        id: spaceId,
        title: title,
        description: description,
        kind: SpaceKind.collection,
        currencyCode: 'INR',
        iconKey: 'table',
        colorKey: colorKey,
        dateMs: dateMs,
        enabledModules: const {SpaceModule.sheet},
        isLocked: isLocked,
        sync: SyncMetadata(
          version: 1,
          syncStatus: SyncStatus.pending,
          createdAt: createdAt,
          updatedAt: updatedAt,
        ),
      ),
    );

    // 1. Parse and filter columns, skipping legacy placeholder 'action'/'addcol'.
    final rawColumns = entry['columns'] is List ? entry['columns'] as List : const [];
    final sortableColumns = <({int position, int index, Map<String, Object?> map})>[];
    for (var colIndex = 0; colIndex < rawColumns.length; colIndex++) {
      final rawCol = rawColumns[colIndex];
      if (rawCol is! Map) continue;
      final colMap = jsonObjectMap(rawCol);
      final key = jsonString(colMap, 'key').trim();
      final rawType = jsonString(colMap, 'type').trim();
      if (key == 'action' || key == 'addcol' || rawType == 'action') {
        continue;
      }
      final colId = jsonString(colMap, 'id').trim();
      if (colId.isEmpty) continue;
      sortableColumns.add((
        position: jsonInt(colMap, 'position', colIndex),
        index: colIndex,
        map: colMap,
      ));
    }
    sortableColumns.sort((a, b) {
      final cmp = a.position.compareTo(b.position);
      return cmp != 0 ? cmp : a.index.compareTo(b.index);
    });

    final keptColumnsById = <String, SheetColumn>{};
    final amountColumnIds = <String>{};
    final currencyColumnIds = <String>{};

    for (var i = 0; i < sortableColumns.length; i++) {
      final colMap = sortableColumns[i].map;
      final colId = jsonString(colMap, 'id').trim();
      final key = jsonString(colMap, 'key').trim();
      final rawType = jsonString(colMap, 'type').trim();
      final label = jsonString(colMap, 'label', key);
      final isFixed = jsonBool(colMap, 'fixed');

      final mappedType = _mapLegacyColumnType(key: key, rawType: rawType);
      final isSummed = key == 'amount';

      final column = SheetColumn(
        id: colId,
        spaceId: spaceId,
        key: key,
        label: label,
        type: mappedType,
        position: i,
        isFixed: isFixed,
        isSummed: isSummed,
        sync: SyncMetadata(
          version: 1,
          syncStatus: SyncStatus.pending,
          createdAt: createdAt,
          updatedAt: updatedAt,
        ),
      );
      keptColumnsById[colId] = column;
      if (key == 'amount') {
        amountColumnIds.add(colId);
      }
      if (mappedType == SheetColumnType.currency) {
        currencyColumnIds.add(colId);
      }
      sheetColumns.add(column);
    }

    // 2. Parse rows and sort for contiguous 1-based positions.
    final rawRows = entry['rows'] is List ? entry['rows'] as List : const [];
    final sortableRows = <({int position, int index, Map<String, Object?> map})>[];
    for (var rowIndex = 0; rowIndex < rawRows.length; rowIndex++) {
      final rawRow = rawRows[rowIndex];
      if (rawRow is! Map) continue;
      final rowMap = jsonObjectMap(rawRow);
      final rowId = jsonString(rowMap, 'id').trim();
      if (rowId.isEmpty) continue;
      sortableRows.add((
        position: jsonInt(rowMap, 'position', rowIndex + 1),
        index: rowIndex,
        map: rowMap,
      ));
    }
    sortableRows.sort((a, b) {
      final cmp = a.position.compareTo(b.position);
      return cmp != 0 ? cmp : a.index.compareTo(b.index);
    });

    final rowTimestampsById = <String, (int, int)>{};
    final validRowIds = <String>{};
    final rowDrafts = <({String id, int position, int createdAt, int updatedAt})>[];
    for (var i = 0; i < sortableRows.length; i++) {
      final rowMap = sortableRows[i].map;
      final rowId = jsonString(rowMap, 'id').trim();
      final rowCreatedAt = _readEpochMs(rowMap['createdAt']) ?? createdAt;
      final rowUpdatedAt = _readEpochMs(rowMap['updatedAt']) ?? rowCreatedAt;
      validRowIds.add(rowId);
      rowTimestampsById[rowId] = (rowCreatedAt, rowUpdatedAt);
      rowDrafts.add((
        id: rowId,
        position: i + 1,
        createdAt: rowCreatedAt,
        updatedAt: rowUpdatedAt,
      ));
    }

    // 3. Parse cells, skipping removed columns/orphan rows and deduplicating
    //    (rowId, columnId) keeping latest entry.
    final rawCells = entry['cells'] is List ? entry['cells'] as List : const [];
    final dedupedCells = <(String, String), SheetCell>{};
    final paidRowIds = <String>{};

    for (var cellIndex = 0; cellIndex < rawCells.length; cellIndex++) {
      final rawCell = rawCells[cellIndex];
      if (rawCell is! Map) continue;
      final cellMap = jsonObjectMap(rawCell);
      final rowId = jsonString(cellMap, 'rowId').trim();
      final columnId = jsonString(cellMap, 'columnId').trim();
      if (!validRowIds.contains(rowId) || !keptColumnsById.containsKey(columnId)) {
        continue;
      }

      final cellId = jsonString(cellMap, 'id').trim();
      final resolvedCellId =
          cellId.isNotEmpty ? cellId : '${rowId}_$columnId';
      final isCurrency = currencyColumnIds.contains(columnId);
      final rawNumber = jsonNullableDouble(cellMap, 'valueNumber');
      final rawMinor = jsonNullableInt(cellMap, 'valueMinor');
      final int? valueMinor;
      final double? valueNumber;
      if (isCurrency) {
        valueMinor =
            rawNumber != null && rawNumber.isFinite
                ? (rawNumber * 100).round()
                : rawMinor;
        valueNumber = null;
      } else {
        valueMinor = null;
        valueNumber =
            rawNumber != null && rawNumber.isFinite ? rawNumber : null;
      }

      final timestamps = rowTimestampsById[rowId] ?? (createdAt, updatedAt);
      dedupedCells[(rowId, columnId)] = SheetCell(
        id: resolvedCellId,
        rowId: rowId,
        columnId: columnId,
        valueText: jsonNullableString(cellMap, 'valueText'),
        valueNumber: valueNumber,
        valueMinor: valueMinor,
        valueBool: jsonNullableBool(cellMap, 'valueBool'),
        sync: SyncMetadata(
          version: 1,
          syncStatus: SyncStatus.pending,
          createdAt: timestamps.$1,
          updatedAt: timestamps.$2,
        ),
      );
    }

    // Derive row payment status from deduplicated amount cells.
    for (final cell in dedupedCells.values) {
      if (amountColumnIds.contains(cell.columnId) && (cell.valueMinor ?? 0) > 0) {
        paidRowIds.add(cell.rowId);
      }
    }

    for (final row in rowDrafts) {
      sheetRows.add(
        SheetRow(
          id: row.id,
          spaceId: spaceId,
          position: row.position,
          paymentStatus:
              paidRowIds.contains(row.id)
                  ? RowPaymentStatus.paid
                  : RowPaymentStatus.unpaid,
          sync: SyncMetadata(
            version: 1,
            syncStatus: SyncStatus.pending,
            createdAt: row.createdAt,
            updatedAt: row.updatedAt,
          ),
        ),
      );
    }

    sheetCells.addAll(dedupedCells.values);
  }

  return ParsedBackup(
    snapshot: ExportSnapshot(
      version: sourceVersion,
      schemaVersion: 2,
      exportedAtMs: exportedAtMs,
      spaces: spaces,
      sheetColumns: sheetColumns,
      sheetRows: sheetRows,
      sheetCells: sheetCells,
    ),
    sourceVersion: sourceVersion,
    wasLegacyV1: true,
  );
}

SheetColumnType _mapLegacyColumnType({
  required String key,
  required String rawType,
}) {
  if (key == 'serial' || rawType == 'serial') {
    return SheetColumnType.serial;
  }
  if (key == 'amount') {
    return SheetColumnType.currency;
  }
  if (key == 'online') {
    return SheetColumnType.boolean;
  }
  switch (rawType) {
    case 'number':
      return SheetColumnType.number;
    case 'boolean':
      return SheetColumnType.boolean;
    case 'currency':
      return SheetColumnType.currency;
    default:
      return SheetColumnType.text;
  }
}

String _mapLegacyColorKey(String? gradientColorA) {
  if (gradientColorA == null || gradientColorA.trim().isEmpty) {
    return 'cobalt';
  }
  return _legacyGradientToColorKey[gradientColorA.trim().toUpperCase()] ??
      'cobalt';
}

String _readRequiredNonEmptyString(
  Map<String, Object?> json,
  String key,
  String errorMessage,
) {
  final value = json[key];
  if (value is! String || value.trim().isEmpty) {
    throw DomainValidationException(errorMessage);
  }
  return value.trim();
}

int? _readEpochMs(Object? raw) {
  if (raw is int) return raw;
  if (raw is num) return raw.toInt();
  if (raw is String) {
    final parsedInt = int.tryParse(raw.trim());
    if (parsedInt != null) return parsedInt;
    return DateTime.tryParse(raw.trim())?.millisecondsSinceEpoch;
  }
  return null;
}
