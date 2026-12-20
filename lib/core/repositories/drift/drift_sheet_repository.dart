import 'dart:async';
import 'dart:convert';

import 'package:collections/core/database/database.dart';
import 'package:collections/core/domain/exceptions.dart';
import 'package:collections/core/models/enums.dart';
import 'package:collections/core/models/sheet_models.dart';
import 'package:collections/core/repositories/drift/drift_repo_helpers.dart';
import 'package:collections/core/repositories/sheet_repository.dart';
import 'package:collections/core/sync/device_identity_provider.dart';
import 'package:collections/core/sync/sync_outbox_writer.dart';
import 'package:collections/core/sync/sync_types.dart';
import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

/// Drift-backed implementation of [SheetRepository].
class DriftSheetRepository implements SheetRepository {
  final AppDatabase _db;
  final SyncOutboxWriter _outbox;
  final DeviceIdentityProvider _deviceId;
  final Uuid _uuid;

  DriftSheetRepository(
    this._db,
    this._outbox,
    this._deviceId, {
    Uuid? uuid,
  }) : _uuid = uuid ?? const Uuid();

  @override
  Stream<SheetData> watchSheet(String spaceId) {
    return _watchTables(
      [_db.sheetColumns, _db.sheetRows, _db.sheetCells],
      () => _loadSheet(spaceId),
    );
  }

  @override
  Stream<SheetTotals> watchSheetTotals(String spaceId) {
    return _watchTables(
      [_db.sheetColumns, _db.sheetRows, _db.sheetCells],
      () => getSheetTotals(spaceId),
    );
  }

  @override
  Future<SheetTotals> getSheetTotals(String spaceId) async {
    final summedRows = await _db.customSelect(
      '''
      SELECT
        c.id AS column_id,
        COALESCE(SUM(sc.value_minor), 0) AS total_minor
      FROM sheet_columns c
      LEFT JOIN sheet_rows r
        ON r.space_id = c.space_id AND r.deleted_at IS NULL
      LEFT JOIN sheet_cells sc
        ON sc.column_id = c.id AND sc.row_id = r.id AND sc.deleted_at IS NULL
      WHERE c.space_id = ?
        AND c.deleted_at IS NULL
        AND c.is_summed = 1
        AND c.type = ?
      GROUP BY c.id
      ''',
      variables: [
        Variable.withString(spaceId),
        Variable.withString(SheetColumnType.currency.name),
      ],
    ).get();

    final summedByColumnMinor = <String, int>{};
    var grandTotalMinor = 0;
    for (final row in summedRows) {
      final columnId = row.data['column_id'] as String;
      final columnTotal = readIntAggregate(row, 'total_minor');
      summedByColumnMinor[columnId] = columnTotal;
      grandTotalMinor += columnTotal;
    }

    var onlineTotalMinor = 0;
    var offlineTotalMinor = 0;
    if (summedByColumnMinor.isNotEmpty) {
      final onlineColumn = await (_db.select(_db.sheetColumns)
            ..where(
              (c) =>
                  c.spaceId.equals(spaceId) &
                  c.key.equals('online') &
                  c.type.equals(SheetColumnType.boolean.name) &
                  c.deletedAt.isNull(),
            )
            ..limit(1))
          .getSingleOrNull();

      final partitionRow = await _db.customSelect(
        '''
        SELECT
          COALESCE(SUM(
            CASE
              WHEN online_cell.value_bool = 1
                THEN COALESCE(sc.value_minor, 0)
              ELSE 0
            END
          ), 0) AS online_total_minor,
          COALESCE(SUM(
            CASE
              WHEN online_cell.value_bool = 1
                THEN 0
              ELSE COALESCE(sc.value_minor, 0)
            END
          ), 0) AS offline_total_minor
        FROM sheet_columns c
        INNER JOIN sheet_rows r
          ON r.space_id = c.space_id AND r.deleted_at IS NULL
        LEFT JOIN sheet_cells sc
          ON sc.column_id = c.id AND sc.row_id = r.id AND sc.deleted_at IS NULL
        LEFT JOIN sheet_cells online_cell
          ON online_cell.row_id = r.id
          AND online_cell.column_id = ?
          AND online_cell.deleted_at IS NULL
        WHERE c.space_id = ?
          AND c.deleted_at IS NULL
          AND c.is_summed = 1
          AND c.type = ?
        ''',
        variables: [
          Variable.withString(onlineColumn?.id ?? ''),
          Variable.withString(spaceId),
          Variable.withString(SheetColumnType.currency.name),
        ],
      ).getSingle();

      onlineTotalMinor = readIntAggregate(partitionRow, 'online_total_minor');
      offlineTotalMinor = readIntAggregate(partitionRow, 'offline_total_minor');
    }

    final countsRow = await _db.customSelect(
      '''
      SELECT
        COUNT(*) AS total_row_count,
        COALESCE(SUM(CASE WHEN payment_status = 'paid' THEN 1 ELSE 0 END), 0) AS paid_count,
        COALESCE(SUM(CASE WHEN payment_status = 'partial' THEN 1 ELSE 0 END), 0) AS partial_count,
        COALESCE(SUM(CASE WHEN payment_status = 'unpaid' THEN 1 ELSE 0 END), 0) AS unpaid_count
      FROM sheet_rows
      WHERE space_id = ? AND deleted_at IS NULL
      ''',
      variables: [Variable.withString(spaceId)],
    ).getSingle();

    return SheetTotals(
      summedByColumnMinor: Map<String, int>.unmodifiable(summedByColumnMinor),
      grandTotalMinor: grandTotalMinor,
      onlineTotalMinor: onlineTotalMinor,
      offlineTotalMinor: offlineTotalMinor,
      paidCount: readIntAggregate(countsRow, 'paid_count'),
      partialCount: readIntAggregate(countsRow, 'partial_count'),
      unpaidCount: readIntAggregate(countsRow, 'unpaid_count'),
      totalRowCount: readIntAggregate(countsRow, 'total_row_count'),
    );
  }

  @override
  Future<void> createDefaultColumnsAndRows(
    String spaceId, {
    int rowCount = 5,
  }) async {
    await _db.transaction(() async {
      await assertSpaceUnlocked(_db, spaceId);
      final existingColumn = await (_db.select(_db.sheetColumns)
            ..where((c) => c.spaceId.equals(spaceId) & c.deletedAt.isNull())
            ..limit(1))
          .getSingleOrNull();
      if (existingColumn != null) return;

      final now = nowEpochMs();
      final deviceId = await _deviceId.getDeviceId();
      final sync = SyncMetadata.initial(nowMs: now, deviceId: deviceId);

      final columns = <SheetColumn>[
        SheetColumn(
          id: _uuid.v4(),
          spaceId: spaceId,
          key: 'serial',
          label: 'No.',
          type: SheetColumnType.serial,
          position: 0,
          isFixed: true,
          isSummed: false,
          sync: sync,
        ),
        SheetColumn(
          id: _uuid.v4(),
          spaceId: spaceId,
          key: 'room',
          label: 'Room',
          type: SheetColumnType.text,
          position: 1,
          isFixed: true,
          isSummed: false,
          sync: sync,
        ),
        SheetColumn(
          id: _uuid.v4(),
          spaceId: spaceId,
          key: 'amount',
          label: 'Amount',
          type: SheetColumnType.currency,
          position: 2,
          isFixed: true,
          isSummed: true,
          sync: sync,
        ),
        SheetColumn(
          id: _uuid.v4(),
          spaceId: spaceId,
          key: 'online',
          label: 'Online',
          type: SheetColumnType.boolean,
          position: 3,
          isFixed: true,
          isSummed: false,
          sync: sync,
        ),
      ];

      final rows = <SheetRow>[
        for (var i = 1; i <= rowCount; i++)
          SheetRow(
            id: _uuid.v4(),
            spaceId: spaceId,
            position: i,
            paymentStatus: RowPaymentStatus.unpaid,
            sync: sync,
          ),
      ];

      await _db.batch((batch) {
        batch.insertAll(
          _db.sheetColumns,
          [for (final column in columns) _columnToCompanion(column)],
        );
        if (rows.isNotEmpty) {
          batch.insertAll(
            _db.sheetRows,
            [for (final row in rows) _rowToCompanion(row)],
          );
        }
      });

      for (final column in columns) {
        await _outbox.enqueue(
          entityType: SyncEntityType.sheetColumn,
          entityId: column.id,
          operation: SyncOperation.upsert,
          payload: column.toJson(),
        );
      }
      for (final row in rows) {
        await _outbox.enqueue(
          entityType: SyncEntityType.sheetRow,
          entityId: row.id,
          operation: SyncOperation.upsert,
          payload: row.toJson(),
        );
      }
    });
  }

  @override
  Future<SheetColumn> addColumn(SheetColumn column) async {
    return _db.transaction(() async {
      await assertSpaceUnlocked(_db, column.spaceId);
      final now = nowEpochMs();
      final deviceId = await _deviceId.getDeviceId();
      final saved = column.copyWith(
        id: column.id.isEmpty ? _uuid.v4() : column.id,
        sync: SyncMetadata.initial(nowMs: now, deviceId: deviceId),
      );

      await _db.into(_db.sheetColumns).insert(_columnToCompanion(saved));
      await _outbox.enqueue(
        entityType: SyncEntityType.sheetColumn,
        entityId: saved.id,
        operation: SyncOperation.upsert,
        payload: saved.toJson(),
      );
      return saved;
    });
  }

  @override
  Future<SheetColumn> updateColumn(SheetColumn column) async {
    return _db.transaction(() async {
      final existingRow = await (_db.select(_db.sheetColumns)
            ..where((c) => c.id.equals(column.id) & c.deletedAt.isNull()))
          .getSingleOrNull();
      if (existingRow == null) {
        throw DomainValidationException('SheetColumn not found: ${column.id}');
      }

      await assertSpaceUnlocked(_db, existingRow.spaceId);
      final existing = _columnFromRow(existingRow);
      if (existing.isFixed && column.type != existing.type) {
        throw const DomainValidationException(
          'Cannot change the type of a fixed column.',
        );
      }

      final now = nowEpochMs();
      final deviceId = await _deviceId.getDeviceId();
      final typeChanged =
          !existing.isFixed && column.type.name != existingRow.type;
      final updated = column.copyWith(
        spaceId: existing.spaceId,
        isFixed: existing.isFixed,
        sync: existing.sync.bump(nowMs: now, deviceId: deviceId),
      );

      await (_db.update(_db.sheetColumns)
            ..where((c) => c.id.equals(updated.id)))
          .write(_columnToUpdateCompanion(updated));

      if (typeChanged) {
        final cellRows = await (_db.select(_db.sheetCells)
              ..where(
                (c) => c.columnId.equals(updated.id) & c.deletedAt.isNull(),
              ))
            .get();

        final clearedCells = <SheetCell>[
          for (final cellRow in cellRows)
            if (cellRow.valueText != null ||
                cellRow.valueNumber != null ||
                cellRow.valueMinor != null ||
                cellRow.valueBool != null)
              _cellFromRow(cellRow).copyWith(
                valueText: null,
                valueNumber: null,
                valueMinor: null,
                valueBool: null,
                sync: _cellFromRow(cellRow).sync.bump(
                      nowMs: now,
                      deviceId: deviceId,
                    ),
              ),
        ];

        if (clearedCells.isNotEmpty) {
          await _db.batch((batch) {
            for (final cell in clearedCells) {
              batch.update(
                _db.sheetCells,
                SheetCellsCompanion(
                  valueText: const Value(null),
                  valueNumber: const Value(null),
                  valueMinor: const Value(null),
                  valueBool: const Value(null),
                  version: Value(cell.sync.version),
                  syncStatus: Value(cell.sync.syncStatus.name),
                  updatedByDeviceId: Value(cell.sync.updatedByDeviceId),
                  updatedAt: Value(cell.sync.updatedAt),
                ),
                where: (t) => t.id.equals(cell.id),
              );
            }
          });

          for (final cell in clearedCells) {
            await _outbox.enqueue(
              entityType: SyncEntityType.sheetCell,
              entityId: cell.id,
              operation: SyncOperation.upsert,
              payload: cell.toJson(),
            );
          }
        }
      }

      await _outbox.enqueue(
        entityType: SyncEntityType.sheetColumn,
        entityId: updated.id,
        operation: SyncOperation.upsert,
        payload: updated.toJson(),
      );
      return updated;
    });
  }

  @override
  Future<void> deleteColumn(String columnId) async {
    await _db.transaction(() async {
      final existingRow = await (_db.select(_db.sheetColumns)
            ..where((c) => c.id.equals(columnId) & c.deletedAt.isNull()))
          .getSingleOrNull();
      if (existingRow == null) return;

      await assertSpaceUnlocked(_db, existingRow.spaceId);
      if (existingRow.isFixed) {
        throw const DomainValidationException('Cannot delete a fixed column.');
      }
      final now = nowEpochMs();
      final deviceId = await _deviceId.getDeviceId();

      final cellRows = await (_db.select(_db.sheetCells)
            ..where((c) => c.columnId.equals(columnId) & c.deletedAt.isNull()))
          .get();

      final deletedCells = <SheetCell>[
        for (final cellRow in cellRows)
          _cellFromRow(cellRow).copyWith(
            sync: _cellFromRow(cellRow).sync.markDeleted(
                  nowMs: now,
                  deviceId: deviceId,
                ),
          ),
      ];

      final deletedColumn = _columnFromRow(existingRow).copyWith(
        sync: _columnFromRow(existingRow).sync.markDeleted(
              nowMs: now,
              deviceId: deviceId,
            ),
      );

      await _db.batch((batch) {
        for (final cell in deletedCells) {
          batch.update(
            _db.sheetCells,
            _syncDeleteCompanionForCells(cell.sync),
            where: (t) => t.id.equals(cell.id),
          );
        }
        batch.update(
          _db.sheetColumns,
          SheetColumnsCompanion(
            version: Value(deletedColumn.sync.version),
            syncStatus: Value(deletedColumn.sync.syncStatus.name),
            updatedByDeviceId: Value(deletedColumn.sync.updatedByDeviceId),
            deletedAt: Value(deletedColumn.sync.deletedAt),
            updatedAt: Value(deletedColumn.sync.updatedAt),
          ),
          where: (t) => t.id.equals(deletedColumn.id),
        );
      });

      for (final cell in deletedCells) {
        await _outbox.enqueue(
          entityType: SyncEntityType.sheetCell,
          entityId: cell.id,
          operation: SyncOperation.delete,
          payload: cell.toJson(),
        );
      }
      await _outbox.enqueue(
        entityType: SyncEntityType.sheetColumn,
        entityId: deletedColumn.id,
        operation: SyncOperation.delete,
        payload: deletedColumn.toJson(),
      );
    });
  }

  @override
  Future<void> reorderColumns(String spaceId, List<String> columnIds) async {
    await _db.transaction(() async {
      await assertSpaceUnlocked(_db, spaceId);
      if (columnIds.isEmpty) return;

      final existingRows = await (_db.select(_db.sheetColumns)
            ..where((c) => c.spaceId.equals(spaceId) & c.deletedAt.isNull())
            ..orderBy([
              (c) => OrderingTerm.asc(c.position),
              (c) => OrderingTerm.asc(c.createdAt),
            ]))
          .get();
      final byId = {for (final row in existingRows) row.id: row};

      final now = nowEpochMs();
      final deviceId = await _deviceId.getDeviceId();
      final orderedRows = <SheetColumnDbRow>[];

      for (final id in columnIds) {
        final row = byId.remove(id);
        if (row != null) orderedRows.add(row);
      }
      orderedRows.addAll(byId.values);

      final updatedColumns = <SheetColumn>[];
      for (var i = 0; i < orderedRows.length; i++) {
        final row = orderedRows[i];
        if (row.position == i) continue;
        final model = _columnFromRow(row);
        updatedColumns.add(
          model.copyWith(
            position: i,
            sync: model.sync.bump(nowMs: now, deviceId: deviceId),
          ),
        );
      }

      if (updatedColumns.isEmpty) return;

      await _db.batch((batch) {
        for (final column in updatedColumns) {
          batch.update(
            _db.sheetColumns,
            SheetColumnsCompanion(
              position: Value(column.position),
              version: Value(column.sync.version),
              syncStatus: Value(column.sync.syncStatus.name),
              updatedByDeviceId: Value(column.sync.updatedByDeviceId),
              updatedAt: Value(column.sync.updatedAt),
            ),
            where: (t) =>
                t.id.equals(column.id) &
                t.spaceId.equals(spaceId) &
                t.deletedAt.isNull(),
          );
        }
      });

      for (final column in updatedColumns) {
        await _outbox.enqueue(
          entityType: SyncEntityType.sheetColumn,
          entityId: column.id,
          operation: SyncOperation.upsert,
          payload: column.toJson(),
        );
      }
    });
  }

  @override
  Future<SheetRow> addRow(
    String spaceId, {
    int? atPosition,
    String? personId,
  }) async {
    return _db.transaction(() async {
      await assertSpaceUnlocked(_db, spaceId);
      if (personId != null) {
        final person = await (_db.select(_db.people)
              ..where((p) => p.id.equals(personId) & p.deletedAt.isNull()))
            .getSingleOrNull();
        if (person == null) {
          throw DomainValidationException('Person not found: $personId');
        }
      }

      final now = nowEpochMs();
      final deviceId = await _deviceId.getDeviceId();

      final maxRow = await _db.customSelect(
        'SELECT COALESCE(MAX(position), 0) AS max_pos '
        'FROM sheet_rows '
        'WHERE space_id = ? AND deleted_at IS NULL',
        variables: [Variable.withString(spaceId)],
      ).getSingle();
      final maxPos = readIntAggregate(maxRow, 'max_pos');

      final List<SheetRow> shiftedRows = <SheetRow>[];
      final int targetPosition;
      if (atPosition != null) {
        targetPosition = atPosition.clamp(1, maxPos + 1);
        if (targetPosition <= maxPos) {
          final existingShifted = await (_db.select(_db.sheetRows)
                ..where(
                  (t) =>
                      t.spaceId.equals(spaceId) &
                      t.deletedAt.isNull() &
                      t.position.isBiggerOrEqualValue(targetPosition),
                )
                ..orderBy([(t) => OrderingTerm.asc(t.position)]))
              .get();
          await _db.customUpdate(
            'UPDATE sheet_rows '
            'SET position = position + 1, '
            'version = version + 1, '
            'sync_status = ?, '
            'updated_by_device_id = ?, '
            'updated_at = ? '
            'WHERE space_id = ? AND deleted_at IS NULL AND position >= ?',
            variables: [
              Variable.withString(SyncStatus.pending.name),
              Variable<String>(deviceId),
              Variable.withInt(now),
              Variable.withString(spaceId),
              Variable.withInt(targetPosition),
            ],
            updates: {_db.sheetRows},
            updateKind: UpdateKind.update,
          );
          for (final existing in existingShifted) {
            final model = _rowFromRow(existing);
            shiftedRows.add(
              model.copyWith(
                position: model.position + 1,
                sync: model.sync.bump(nowMs: now, deviceId: deviceId),
              ),
            );
          }
        }
      } else {
        targetPosition = maxPos + 1;
      }

      final row = SheetRow(
        id: _uuid.v4(),
        spaceId: spaceId,
        personId: personId,
        position: targetPosition,
        paymentStatus: RowPaymentStatus.unpaid,
        sync: SyncMetadata.initial(nowMs: now, deviceId: deviceId),
      );

      await _db.into(_db.sheetRows).insert(_rowToCompanion(row));
      await _outbox.enqueue(
        entityType: SyncEntityType.sheetRow,
        entityId: row.id,
        operation: SyncOperation.upsert,
        payload: row.toJson(),
      );
      for (final shifted in shiftedRows) {
        await _outbox.enqueue(
          entityType: SyncEntityType.sheetRow,
          entityId: shifted.id,
          operation: SyncOperation.upsert,
          payload: shifted.toJson(),
        );
      }
      return row;
    });
  }

  @override
  Future<void> deleteRow(String rowId) async {
    await _db.transaction(() async {
      final existingRow = await (_db.select(_db.sheetRows)
            ..where((r) => r.id.equals(rowId) & r.deletedAt.isNull()))
          .getSingleOrNull();
      if (existingRow == null) return;

      await assertSpaceUnlocked(_db, existingRow.spaceId);
      final now = nowEpochMs();
      final deviceId = await _deviceId.getDeviceId();

      final cellRows = await (_db.select(_db.sheetCells)
            ..where((c) => c.rowId.equals(rowId) & c.deletedAt.isNull()))
          .get();

      final deletedCells = <SheetCell>[
        for (final cellRow in cellRows)
          _cellFromRow(cellRow).copyWith(
            sync: _cellFromRow(cellRow).sync.markDeleted(
                  nowMs: now,
                  deviceId: deviceId,
                ),
          ),
      ];

      final deletedRow = _rowFromRow(existingRow).copyWith(
        sync: _rowFromRow(existingRow).sync.markDeleted(
              nowMs: now,
              deviceId: deviceId,
            ),
      );

      final remainingRows = await (_db.select(_db.sheetRows)
            ..where(
              (r) =>
                  r.spaceId.equals(existingRow.spaceId) &
                  r.deletedAt.isNull() &
                  r.id.isNotIn([rowId]),
            )
            ..orderBy([
              (r) => OrderingTerm.asc(r.position),
              (r) => OrderingTerm.asc(r.createdAt),
            ]))
          .get();

      final reindexedRows = <SheetRow>[];
      for (var i = 0; i < remainingRows.length; i++) {
        final targetPosition = i + 1;
        if (remainingRows[i].position != targetPosition) {
          final model = _rowFromRow(remainingRows[i]);
          reindexedRows.add(
            model.copyWith(
              position: targetPosition,
              sync: model.sync.bump(nowMs: now, deviceId: deviceId),
            ),
          );
        }
      }

      await _db.batch((batch) {
        for (final cell in deletedCells) {
          batch.update(
            _db.sheetCells,
            _syncDeleteCompanionForCells(cell.sync),
            where: (t) => t.id.equals(cell.id),
          );
        }
        batch.update(
          _db.sheetRows,
          SheetRowsCompanion(
            version: Value(deletedRow.sync.version),
            syncStatus: Value(deletedRow.sync.syncStatus.name),
            updatedByDeviceId: Value(deletedRow.sync.updatedByDeviceId),
            deletedAt: Value(deletedRow.sync.deletedAt),
            updatedAt: Value(deletedRow.sync.updatedAt),
          ),
          where: (t) => t.id.equals(deletedRow.id),
        );
        for (final row in reindexedRows) {
          batch.update(
            _db.sheetRows,
            SheetRowsCompanion(
              position: Value(row.position),
              version: Value(row.sync.version),
              syncStatus: Value(row.sync.syncStatus.name),
              updatedByDeviceId: Value(row.sync.updatedByDeviceId),
              updatedAt: Value(row.sync.updatedAt),
            ),
            where: (t) => t.id.equals(row.id),
          );
        }
      });

      for (final cell in deletedCells) {
        await _outbox.enqueue(
          entityType: SyncEntityType.sheetCell,
          entityId: cell.id,
          operation: SyncOperation.delete,
          payload: cell.toJson(),
        );
      }
      await _outbox.enqueue(
        entityType: SyncEntityType.sheetRow,
        entityId: deletedRow.id,
        operation: SyncOperation.delete,
        payload: deletedRow.toJson(),
      );
      for (final row in reindexedRows) {
        await _outbox.enqueue(
          entityType: SyncEntityType.sheetRow,
          entityId: row.id,
          operation: SyncOperation.upsert,
          payload: row.toJson(),
        );
      }
    });
  }

  @override
  Future<void> reorderRows(String spaceId, List<String> rowIds) async {
    await _db.transaction(() async {
      await assertSpaceUnlocked(_db, spaceId);
      if (rowIds.isEmpty) return;

      final existingRows = await (_db.select(_db.sheetRows)
            ..where((r) => r.spaceId.equals(spaceId) & r.deletedAt.isNull())
            ..orderBy([
              (r) => OrderingTerm.asc(r.position),
              (r) => OrderingTerm.asc(r.createdAt),
            ]))
          .get();
      final byId = {for (final row in existingRows) row.id: row};

      final now = nowEpochMs();
      final deviceId = await _deviceId.getDeviceId();
      final orderedRows = <SheetRowDbRow>[];

      for (final id in rowIds) {
        final row = byId.remove(id);
        if (row != null) orderedRows.add(row);
      }
      orderedRows.addAll(byId.values);

      final updatedRows = <SheetRow>[];
      for (var i = 0; i < orderedRows.length; i++) {
        final row = orderedRows[i];
        final targetPosition = i + 1;
        if (row.position == targetPosition) continue;
        final model = _rowFromRow(row);
        updatedRows.add(
          model.copyWith(
            position: targetPosition,
            sync: model.sync.bump(nowMs: now, deviceId: deviceId),
          ),
        );
      }

      if (updatedRows.isEmpty) return;

      await _db.batch((batch) {
        for (final row in updatedRows) {
          batch.update(
            _db.sheetRows,
            SheetRowsCompanion(
              position: Value(row.position),
              version: Value(row.sync.version),
              syncStatus: Value(row.sync.syncStatus.name),
              updatedByDeviceId: Value(row.sync.updatedByDeviceId),
              updatedAt: Value(row.sync.updatedAt),
            ),
            where: (t) =>
                t.id.equals(row.id) &
                t.spaceId.equals(spaceId) &
                t.deletedAt.isNull(),
          );
        }
      });

      for (final row in updatedRows) {
        await _outbox.enqueue(
          entityType: SyncEntityType.sheetRow,
          entityId: row.id,
          operation: SyncOperation.upsert,
          payload: row.toJson(),
        );
      }
    });
  }

  @override
  Future<void> setRowPaymentStatus(String rowId, RowPaymentStatus status) async {
    await _db.transaction(() async {
      final existingRow = await (_db.select(_db.sheetRows)
            ..where((r) => r.id.equals(rowId) & r.deletedAt.isNull()))
          .getSingleOrNull();
      if (existingRow == null) {
        throw DomainValidationException('SheetRow not found: $rowId');
      }

      await assertSpaceUnlocked(_db, existingRow.spaceId);
      final now = nowEpochMs();
      final deviceId = await _deviceId.getDeviceId();
      final updated = _rowFromRow(existingRow).copyWith(
        paymentStatus: status,
        sync: _rowFromRow(existingRow).sync.bump(
              nowMs: now,
              deviceId: deviceId,
            ),
      );

      await (_db.update(_db.sheetRows)..where((r) => r.id.equals(rowId))).write(
        SheetRowsCompanion(
          paymentStatus: Value(updated.paymentStatus.name),
          version: Value(updated.sync.version),
          syncStatus: Value(updated.sync.syncStatus.name),
          updatedByDeviceId: Value(updated.sync.updatedByDeviceId),
          updatedAt: Value(updated.sync.updatedAt),
        ),
      );

      await _outbox.enqueue(
        entityType: SyncEntityType.sheetRow,
        entityId: updated.id,
        operation: SyncOperation.upsert,
        payload: updated.toJson(),
      );
    });
  }

  @override
  Future<void> recalculatePaymentStatuses(
    String spaceId, {
    int? perMemberTargetMinor,
  }) async {
    await _db.transaction(() async {
      await assertSpaceUnlocked(_db, spaceId);

      final rowRows = await (_db.select(_db.sheetRows)
            ..where((r) => r.spaceId.equals(spaceId) & r.deletedAt.isNull()))
          .get();
      if (rowRows.isEmpty) return;

      final summedColumnRows = await (_db.select(_db.sheetColumns)
            ..where(
              (c) =>
                  c.spaceId.equals(spaceId) &
                  c.deletedAt.isNull() &
                  c.type.equals(SheetColumnType.currency.name) &
                  c.isSummed.equals(true),
            ))
          .get();
      final summedColumnIds = {for (final col in summedColumnRows) col.id};

      final totalsByRowId = <String, int>{};
      if (summedColumnIds.isNotEmpty) {
        final cellRows = await (_db.select(_db.sheetCells).join([
          innerJoin(
            _db.sheetRows,
            _db.sheetRows.id.equalsExp(_db.sheetCells.rowId),
          ),
          innerJoin(
            _db.sheetColumns,
            _db.sheetColumns.id.equalsExp(_db.sheetCells.columnId),
          ),
        ])
              ..where(
                _db.sheetRows.spaceId.equals(spaceId) &
                    _db.sheetRows.deletedAt.isNull() &
                    _db.sheetColumns.deletedAt.isNull() &
                    _db.sheetColumns.type.equals(SheetColumnType.currency.name) &
                    _db.sheetColumns.isSummed.equals(true) &
                    _db.sheetCells.deletedAt.isNull(),
              ))
            .get();

        for (final joined in cellRows) {
          final cell = joined.readTable(_db.sheetCells);
          totalsByRowId[cell.rowId] =
              (totalsByRowId[cell.rowId] ?? 0) + (cell.valueMinor ?? 0);
        }
      }

      final now = nowEpochMs();
      final deviceId = await _deviceId.getDeviceId();
      final updatedRows = <SheetRow>[];

      for (final rowRow in rowRows) {
        final rowTotalMinor = totalsByRowId[rowRow.id] ?? 0;
        final RowPaymentStatus nextStatus;
        if (perMemberTargetMinor != null && perMemberTargetMinor > 0) {
          if (rowTotalMinor <= 0) {
            nextStatus = RowPaymentStatus.unpaid;
          } else if (rowTotalMinor >= perMemberTargetMinor) {
            nextStatus = RowPaymentStatus.paid;
          } else {
            nextStatus = RowPaymentStatus.partial;
          }
        } else {
          nextStatus = rowTotalMinor > 0
              ? RowPaymentStatus.paid
              : RowPaymentStatus.unpaid;
        }

        final existing = _rowFromRow(rowRow);
        if (existing.paymentStatus != nextStatus) {
          updatedRows.add(
            existing.copyWith(
              paymentStatus: nextStatus,
              sync: existing.sync.bump(nowMs: now, deviceId: deviceId),
            ),
          );
        }
      }

      if (updatedRows.isEmpty) return;

      await _db.batch((batch) {
        for (final row in updatedRows) {
          batch.update(
            _db.sheetRows,
            SheetRowsCompanion(
              paymentStatus: Value(row.paymentStatus.name),
              version: Value(row.sync.version),
              syncStatus: Value(row.sync.syncStatus.name),
              updatedByDeviceId: Value(row.sync.updatedByDeviceId),
              updatedAt: Value(row.sync.updatedAt),
            ),
            where: (t) => t.id.equals(row.id),
          );
        }
      });

      for (final row in updatedRows) {
        await _outbox.enqueue(
          entityType: SyncEntityType.sheetRow,
          entityId: row.id,
          operation: SyncOperation.upsert,
          payload: row.toJson(),
        );
      }
    });
  }

  @override
  Future<void> linkRowPerson(String rowId, String? personId) async {
    await _db.transaction(() async {
      final existingRow = await (_db.select(_db.sheetRows)
            ..where((r) => r.id.equals(rowId) & r.deletedAt.isNull()))
          .getSingleOrNull();
      if (existingRow == null) {
        throw DomainValidationException('SheetRow not found: $rowId');
      }

      await assertSpaceUnlocked(_db, existingRow.spaceId);
      if (personId != null) {
        final person = await (_db.select(_db.people)
              ..where((p) => p.id.equals(personId) & p.deletedAt.isNull()))
            .getSingleOrNull();
        if (person == null) {
          throw DomainValidationException('Person not found: $personId');
        }
      }

      final now = nowEpochMs();
      final deviceId = await _deviceId.getDeviceId();
      final existing = _rowFromRow(existingRow);
      final updated = existing.copyWith(
        personId: personId,
        sync: existing.sync.bump(nowMs: now, deviceId: deviceId),
      );

      await (_db.update(_db.sheetRows)..where((r) => r.id.equals(rowId))).write(
        SheetRowsCompanion(
          personId: Value(updated.personId),
          version: Value(updated.sync.version),
          syncStatus: Value(updated.sync.syncStatus.name),
          updatedByDeviceId: Value(updated.sync.updatedByDeviceId),
          updatedAt: Value(updated.sync.updatedAt),
        ),
      );

      await _outbox.enqueue(
        entityType: SyncEntityType.sheetRow,
        entityId: updated.id,
        operation: SyncOperation.upsert,
        payload: updated.toJson(),
      );
    });
  }

  @override
  Future<SheetCell> upsertCell({
    required String rowId,
    required String columnId,
    String? valueText,
    double? valueNumber,
    int? valueMinor,
    bool? valueBool,
  }) async {
    return _db.transaction(() async {
      final row = await (_db.select(_db.sheetRows)
            ..where((r) => r.id.equals(rowId) & r.deletedAt.isNull()))
          .getSingleOrNull();
      if (row == null) {
        throw DomainValidationException('SheetRow not found: $rowId');
      }

      await assertSpaceUnlocked(_db, row.spaceId);

      final column = await (_db.select(_db.sheetColumns)
            ..where(
              (c) =>
                  c.id.equals(columnId) &
                  c.spaceId.equals(row.spaceId) &
                  c.deletedAt.isNull(),
            ))
          .getSingleOrNull();
      if (column == null) {
        throw DomainValidationException(
          'SheetColumn not found in space ${row.spaceId}: $columnId',
        );
      }

      final now = nowEpochMs();
      final deviceId = await _deviceId.getDeviceId();

      // Query without deletedAt filter because (row_id, column_id) has a
      // table-level UNIQUE constraint; restore tombstoned rows if needed.
      final existingCellRow = await (_db.select(_db.sheetCells)
            ..where(
              (c) => c.rowId.equals(rowId) & c.columnId.equals(columnId),
            ))
          .getSingleOrNull();

      final SheetCell saved;
      if (existingCellRow != null) {
        final existing = _cellFromRow(existingCellRow);
        final nextSync = existing.sync.isDeleted
            ? existing.sync.restore(nowMs: now, deviceId: deviceId)
            : existing.sync.bump(nowMs: now, deviceId: deviceId);
        saved = existing.copyWith(
          valueText: valueText,
          valueNumber: valueNumber,
          valueMinor: valueMinor,
          valueBool: valueBool,
          sync: nextSync,
        );

        await (_db.update(_db.sheetCells)
              ..where((c) => c.id.equals(saved.id)))
            .write(
          SheetCellsCompanion(
            valueText: Value(valueText),
            valueNumber: Value(valueNumber),
            valueMinor: Value(valueMinor),
            valueBool: Value(valueBool),
            version: Value(saved.sync.version),
            syncStatus: Value(saved.sync.syncStatus.name),
            updatedByDeviceId: Value(saved.sync.updatedByDeviceId),
            deletedAt: const Value(null),
            updatedAt: Value(saved.sync.updatedAt),
          ),
        );
      } else {
        saved = SheetCell(
          id: _uuid.v4(),
          rowId: rowId,
          columnId: columnId,
          valueText: valueText,
          valueNumber: valueNumber,
          valueMinor: valueMinor,
          valueBool: valueBool,
          sync: SyncMetadata.initial(nowMs: now, deviceId: deviceId),
        );

        await _db.into(_db.sheetCells).insert(
          SheetCellsCompanion.insert(
            id: saved.id,
            rowId: saved.rowId,
            columnId: saved.columnId,
            valueText: Value(saved.valueText),
            valueNumber: Value(saved.valueNumber),
            valueMinor: Value(saved.valueMinor),
            valueBool: Value(saved.valueBool),
            version: Value(saved.sync.version),
            syncStatus: Value(saved.sync.syncStatus.name),
            updatedByDeviceId: Value(saved.sync.updatedByDeviceId),
            createdAt: saved.sync.createdAt,
            updatedAt: saved.sync.updatedAt,
          ),
        );
      }

      await _outbox.enqueue(
        entityType: SyncEntityType.sheetCell,
        entityId: saved.id,
        operation: SyncOperation.upsert,
        payload: saved.toJson(),
      );
      return saved;
    });
  }

  Future<SheetData> _loadSheet(String spaceId) async {
    final columnRows = await (_db.select(_db.sheetColumns)
          ..where((c) => c.spaceId.equals(spaceId) & c.deletedAt.isNull())
          ..orderBy([
            (c) => OrderingTerm.asc(c.position),
            (c) => OrderingTerm.asc(c.createdAt),
          ]))
        .get();

    final rowRows = await (_db.select(_db.sheetRows)
          ..where((r) => r.spaceId.equals(spaceId) & r.deletedAt.isNull())
          ..orderBy([
            (r) => OrderingTerm.asc(r.position),
            (r) => OrderingTerm.asc(r.createdAt),
          ]))
        .get();

    final cellQuery = _db.select(_db.sheetCells).join([
      innerJoin(
        _db.sheetRows,
        _db.sheetRows.id.equalsExp(_db.sheetCells.rowId),
      ),
      innerJoin(
        _db.sheetColumns,
        _db.sheetColumns.id.equalsExp(_db.sheetCells.columnId),
      ),
    ])
      ..where(
        _db.sheetRows.spaceId.equals(spaceId) &
            _db.sheetRows.deletedAt.isNull() &
            _db.sheetColumns.deletedAt.isNull() &
            _db.sheetCells.deletedAt.isNull(),
      );

    final cellResults = await cellQuery.get();

    return SheetData(
      columns: [for (final row in columnRows) _columnFromRow(row)],
      rows: [for (final row in rowRows) _rowFromRow(row)],
      cells: [
        for (final joined in cellResults)
          _cellFromRow(joined.readTable(_db.sheetCells)),
      ],
    );
  }

  Stream<T> _watchTables<T>(
    List<TableInfo> tables,
    Future<T> Function() loader,
  ) {
    late StreamController<T> controller;
    StreamSubscription<Set<TableUpdate>>? sub;
    var loading = false;
    var dirty = false;
    var cancelled = false;

    Future<void> triggerLoad() async {
      if (cancelled) return;
      if (loading) {
        dirty = true;
        return;
      }
      loading = true;
      try {
        do {
          dirty = false;
          try {
            final value = await loader();
            if (cancelled || controller.isClosed) return;
            controller.add(value);
          } catch (e, st) {
            if (!cancelled && !controller.isClosed) {
              controller.addError(e, st);
            }
          }
        } while (dirty && !cancelled && !controller.isClosed);
      } finally {
        loading = false;
      }
    }

    controller = StreamController<T>(
      onListen: () {
        sub = _db
            .tableUpdates(TableUpdateQuery.onAllTables(tables))
            .listen((_) => triggerLoad());
        triggerLoad();
      },
      onCancel: () async {
        cancelled = true;
        await sub?.cancel();
      },
    );

    return controller.stream;
  }

  SheetColumn _columnFromRow(SheetColumnDbRow row) {
    return SheetColumn(
      id: row.id,
      spaceId: row.spaceId,
      key: row.key,
      label: row.label,
      type: enumFromName(
        SheetColumnType.values,
        row.type,
        SheetColumnType.text,
      ),
      options: _decodeOptions(row.optionsJson),
      position: row.position,
      isFixed: row.isFixed,
      isSummed: row.isSummed,
      sync: syncFromColumns(
        version: row.version,
        syncStatus: row.syncStatus,
        lastSyncedAt: row.lastSyncedAt,
        updatedByDeviceId: row.updatedByDeviceId,
        remoteId: row.remoteId,
        deletedAt: row.deletedAt,
        createdAt: row.createdAt,
        updatedAt: row.updatedAt,
      ),
    );
  }

  SheetColumnsCompanion _columnToCompanion(SheetColumn column) {
    return SheetColumnsCompanion.insert(
      id: column.id,
      spaceId: column.spaceId,
      key: column.key,
      label: column.label,
      type: column.type.name,
      optionsJson: Value(_encodeOptions(column.options)),
      position: column.position,
      isFixed: Value(column.isFixed),
      isSummed: Value(column.isSummed),
      version: Value(column.sync.version),
      syncStatus: Value(column.sync.syncStatus.name),
      lastSyncedAt: Value(column.sync.lastSyncedAt),
      updatedByDeviceId: Value(column.sync.updatedByDeviceId),
      remoteId: Value(column.sync.remoteId),
      deletedAt: Value(column.sync.deletedAt),
      createdAt: column.sync.createdAt,
      updatedAt: column.sync.updatedAt,
    );
  }

  SheetColumnsCompanion _columnToUpdateCompanion(SheetColumn column) {
    return SheetColumnsCompanion(
      key: Value(column.key),
      label: Value(column.label),
      type: Value(column.type.name),
      optionsJson: Value(_encodeOptions(column.options)),
      position: Value(column.position),
      isFixed: Value(column.isFixed),
      isSummed: Value(column.isSummed),
      version: Value(column.sync.version),
      syncStatus: Value(column.sync.syncStatus.name),
      updatedByDeviceId: Value(column.sync.updatedByDeviceId),
      updatedAt: Value(column.sync.updatedAt),
    );
  }

  SheetRow _rowFromRow(SheetRowDbRow row) {
    return SheetRow(
      id: row.id,
      spaceId: row.spaceId,
      personId: row.personId,
      position: row.position,
      paymentStatus: enumFromName(
        RowPaymentStatus.values,
        row.paymentStatus,
        RowPaymentStatus.unpaid,
      ),
      sync: syncFromColumns(
        version: row.version,
        syncStatus: row.syncStatus,
        lastSyncedAt: row.lastSyncedAt,
        updatedByDeviceId: row.updatedByDeviceId,
        remoteId: row.remoteId,
        deletedAt: row.deletedAt,
        createdAt: row.createdAt,
        updatedAt: row.updatedAt,
      ),
    );
  }

  SheetRowsCompanion _rowToCompanion(SheetRow row) {
    return SheetRowsCompanion.insert(
      id: row.id,
      spaceId: row.spaceId,
      personId: Value(row.personId),
      position: row.position,
      paymentStatus: Value(row.paymentStatus.name),
      version: Value(row.sync.version),
      syncStatus: Value(row.sync.syncStatus.name),
      lastSyncedAt: Value(row.sync.lastSyncedAt),
      updatedByDeviceId: Value(row.sync.updatedByDeviceId),
      remoteId: Value(row.sync.remoteId),
      deletedAt: Value(row.sync.deletedAt),
      createdAt: row.sync.createdAt,
      updatedAt: row.sync.updatedAt,
    );
  }

  SheetCell _cellFromRow(SheetCellDbRow row) {
    return SheetCell(
      id: row.id,
      rowId: row.rowId,
      columnId: row.columnId,
      valueText: row.valueText,
      valueNumber: row.valueNumber,
      valueMinor: row.valueMinor,
      valueBool: row.valueBool,
      sync: syncFromColumns(
        version: row.version,
        syncStatus: row.syncStatus,
        lastSyncedAt: row.lastSyncedAt,
        updatedByDeviceId: row.updatedByDeviceId,
        remoteId: row.remoteId,
        deletedAt: row.deletedAt,
        createdAt: row.createdAt,
        updatedAt: row.updatedAt,
      ),
    );
  }

  SheetCellsCompanion _syncDeleteCompanionForCells(SyncMetadata sync) {
    return SheetCellsCompanion(
      version: Value(sync.version),
      syncStatus: Value(sync.syncStatus.name),
      updatedByDeviceId: Value(sync.updatedByDeviceId),
      deletedAt: Value(sync.deletedAt),
      updatedAt: Value(sync.updatedAt),
    );
  }

  String? _encodeOptions(List<String> options) {
    return options.isEmpty ? null : jsonEncode(options);
  }

  List<String> _decodeOptions(String? raw) {
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Iterable) {
        return [
          for (final item in decoded)
            if (item is String) item,
        ];
      }
    } catch (_) {}
    return const [];
  }
}
