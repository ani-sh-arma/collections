import 'package:collections/core/database/database.dart';
import 'package:collections/core/database/drift_device_identity_provider.dart';
import 'package:collections/core/domain/exceptions.dart';
import 'package:collections/core/models/enums.dart';
import 'package:collections/core/models/models.dart';
import 'package:collections/core/models/sheet_models.dart';
import 'package:collections/core/models/space.dart';
import 'package:collections/core/repositories/drift/drift_repo_helpers.dart';
import 'package:collections/core/repositories/drift/drift_sheet_repository.dart';
import 'package:collections/core/repositories/event_repository.dart';
import 'package:collections/core/sync/device_identity_provider.dart';
import 'package:collections/core/sync/sync_outbox_writer.dart';
import 'package:collections/core/sync/sync_types.dart';
import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

/// Temporary compatibility adapter implementing the legacy [EventRepository]
/// contract over the v2 `spaces` and `sheet_*` tables.
class DriftEventRepository implements EventRepository {
  static const Map<String, (String, String)> _colorKeyGradients = {
    'cobalt': ('#1E3A8A', '#0F172A'),
    'indigo': ('#312E81', '#1E1B4B'),
    'emerald': ('#065F46', '#064E3B'),
    'amber': ('#92400E', '#451A03'),
    'rose': ('#9F1239', '#4C0519'),
    'violet': ('#5B21B6', '#2E1065'),
    'teal': ('#115E59', '#042F2E'),
    'slate': ('#1E293B', '#0F172A'),
  };

  static const (String, String) _defaultGradient = ('#1E293B', '#0F172A');

  final AppDatabase _db;
  final SyncOutboxWriter _outbox;
  final DeviceIdentityProvider _deviceId;
  final DriftSheetRepository _sheetRepo;
  final Uuid _uuid;

  factory DriftEventRepository(
    AppDatabase db, {
    SyncOutboxWriter outbox = const NoOpSyncOutboxWriter(),
    DeviceIdentityProvider? deviceId,
    Uuid? uuid,
  }) {
    final resolvedDeviceId = deviceId ?? DriftDeviceIdentityProvider(db);
    final resolvedUuid = uuid ?? const Uuid();
    return DriftEventRepository._(
      db,
      outbox,
      resolvedDeviceId,
      resolvedUuid,
      DriftSheetRepository(db, outbox, resolvedDeviceId, uuid: resolvedUuid),
    );
  }

  DriftEventRepository._(
    this._db,
    this._outbox,
    this._deviceId,
    this._uuid,
    this._sheetRepo,
  );

  // Event operations
  @override
  Future<List<Event>> getAllEvents() async {
    final rows = await (_db.select(_db.spaces)
          ..where(
            (s) =>
                s.kind.equals(SpaceKind.collection.name) &
                s.deletedAt.isNull(),
          )
          ..orderBy([(s) => OrderingTerm.desc(s.createdAt)]))
        .get();
    return [for (final row in rows) _eventFromSpace(row)];
  }

  @override
  Future<Event?> getEventById(String id) async {
    final row = await (_db.select(_db.spaces)
          ..where(
            (s) =>
                s.id.equals(id) &
                s.kind.equals(SpaceKind.collection.name) &
                s.deletedAt.isNull(),
          ))
        .getSingleOrNull();
    return row == null ? null : _eventFromSpace(row);
  }

  @override
  Future<String> createEvent(Event event) async {
    await _db.transaction(() async {
      await _insertCollectionSpaceWithOwner(event);
    });
    return event.id;
  }

  @override
  Future<void> updateEvent(Event event) async {
    await _db.transaction(() async {
      final existingRow = await (_db.select(_db.spaces)
            ..where(
              (s) =>
                  s.id.equals(event.id) &
                  s.kind.equals(SpaceKind.collection.name) &
                  s.deletedAt.isNull(),
            ))
          .getSingleOrNull();
      if (existingRow == null) {
        throw DomainValidationException('Space not found: ${event.id}');
      }

      final onlyLockChanged =
          event.title == existingRow.title &&
          event.description == existingRow.description &&
          event.date.millisecondsSinceEpoch == existingRow.date &&
          event.locked != existingRow.isLocked;

      if (existingRow.isLocked && !onlyLockChanged) {
        throw SpaceLockedException(event.id);
      }

      final now = nowEpochMs();
      final deviceId = await _deviceId.getDeviceId();
      final existingSpace = _spaceFromRow(existingRow);
      final updatedSpace = existingSpace.copyWith(
        title: event.title,
        description: event.description,
        dateMs: event.date.millisecondsSinceEpoch,
        isLocked: event.locked,
        sync: existingSpace.sync.bump(nowMs: now, deviceId: deviceId),
      );

      await (_db.update(_db.spaces)..where((s) => s.id.equals(event.id))).write(
        SpacesCompanion(
          title: Value(updatedSpace.title),
          description: Value(updatedSpace.description),
          date: Value(updatedSpace.dateMs),
          isLocked: Value(updatedSpace.isLocked),
          version: Value(updatedSpace.sync.version),
          syncStatus: Value(updatedSpace.sync.syncStatus.name),
          updatedByDeviceId: Value(updatedSpace.sync.updatedByDeviceId),
          updatedAt: Value(updatedSpace.sync.updatedAt),
        ),
      );

      await _outbox.enqueue(
        entityType: SyncEntityType.space,
        entityId: updatedSpace.id,
        operation: SyncOperation.upsert,
        payload: updatedSpace.toJson(),
      );
    });
  }

  @override
  Future<void> deleteEvent(String id) async {
    await _db.transaction(() async {
      final existingRow = await (_db.select(_db.spaces)
            ..where(
              (s) =>
                  s.id.equals(id) &
                  s.kind.equals(SpaceKind.collection.name) &
                  s.deletedAt.isNull(),
            ))
          .getSingleOrNull();
      if (existingRow == null) return;

      final now = nowEpochMs();
      final deviceId = await _deviceId.getDeviceId();
      await _softDeleteCollectionSpaces([existingRow], now, deviceId);
    });
  }

  // Column operations
  @override
  Future<List<EventColumn>> getEventColumns(String eventId) async {
    final rows = await (_db.select(_db.sheetColumns)
          ..where((c) => c.spaceId.equals(eventId) & c.deletedAt.isNull())
          ..orderBy([
            (c) => OrderingTerm.asc(c.position),
            (c) => OrderingTerm.asc(c.createdAt),
          ]))
        .get();

    final mapped = [for (final row in rows) _eventColumnFromSheet(row)];
    mapped.add(
      EventColumn.addColumn(
        eventId: eventId,
        position: mapped.length,
      ).copyWith(id: '${eventId}_addcol'),
    );
    return mapped;
  }

  @override
  Future<String> createColumn(EventColumn column) async {
    if (_isSyntheticAddColumn(column)) {
      return column.id;
    }

    final now = nowEpochMs();
    final sheetColumn = SheetColumn(
      id: column.id,
      spaceId: column.eventId,
      key: column.key,
      label: column.label,
      type: _sheetTypeFromLegacy(column.type, column.key),
      position: column.position,
      isFixed: column.fixed,
      isSummed: column.key == 'amount',
      sync: SyncMetadata.initial(nowMs: now),
    );
    final saved = await _sheetRepo.addColumn(sheetColumn);
    return saved.id;
  }

  @override
  Future<void> updateColumn(EventColumn column) async {
    if (_isSyntheticAddColumn(column)) {
      return;
    }

    final existing = await (_db.select(_db.sheetColumns)
          ..where((c) => c.id.equals(column.id) & c.deletedAt.isNull()))
        .getSingleOrNull();
    if (existing == null) {
      throw DomainValidationException('SheetColumn not found: ${column.id}');
    }

    final sheetColumn = SheetColumn(
      id: column.id,
      spaceId: existing.spaceId,
      key: column.key,
      label: column.label,
      type: _sheetTypeFromLegacy(column.type, column.key),
      position: column.position,
      isFixed: column.fixed,
      isSummed: existing.isSummed || column.key == 'amount',
      sync: syncFromColumns(
        version: existing.version,
        syncStatus: existing.syncStatus,
        lastSyncedAt: existing.lastSyncedAt,
        updatedByDeviceId: existing.updatedByDeviceId,
        remoteId: existing.remoteId,
        deletedAt: existing.deletedAt,
        createdAt: existing.createdAt,
        updatedAt: existing.updatedAt,
      ),
    );
    await _sheetRepo.updateColumn(sheetColumn);
  }

  @override
  Future<void> deleteColumn(String columnId) async {
    if (_isSyntheticAddColumnId(columnId)) {
      return;
    }
    final existing = await (_db.select(_db.sheetColumns)
          ..where((c) => c.id.equals(columnId) & c.deletedAt.isNull()))
        .getSingleOrNull();
    if (existing == null || existing.key == 'addcol') {
      return;
    }
    await _sheetRepo.deleteColumn(columnId);
  }

  @override
  Future<void> reorderColumns(String eventId, List<String> columnIds) async {
    final filtered = [
      for (final id in columnIds)
        if (!_isSyntheticAddColumnId(id, eventId: eventId)) id,
    ];
    if (filtered.isEmpty) return;
    await _sheetRepo.reorderColumns(eventId, filtered);
  }

  // Row operations
  @override
  Future<List<EventRow>> getEventRows(String eventId) async {
    final rows = await (_db.select(_db.sheetRows)
          ..where((r) => r.spaceId.equals(eventId) & r.deletedAt.isNull())
          ..orderBy([
            (r) => OrderingTerm.asc(r.position),
            (r) => OrderingTerm.asc(r.createdAt),
          ]))
        .get();
    return [for (final row in rows) _eventRowFromSheet(row)];
  }

  @override
  Future<String> createRow(EventRow row) async {
    await _db.transaction(() async {
      await assertSpaceUnlocked(_db, row.eventId);
      final deviceId = await _deviceId.getDeviceId();
      final sheetRow = SheetRow(
        id: row.id,
        spaceId: row.eventId,
        position: row.position,
        paymentStatus: RowPaymentStatus.unpaid,
        sync: SyncMetadata(
          version: 1,
          syncStatus: SyncStatus.pending,
          updatedByDeviceId: deviceId,
          createdAt: row.createdAt.millisecondsSinceEpoch,
          updatedAt: row.updatedAt.millisecondsSinceEpoch,
        ),
      );

      await _db.into(_db.sheetRows).insert(_sheetRowToCompanion(sheetRow));
      await _outbox.enqueue(
        entityType: SyncEntityType.sheetRow,
        entityId: sheetRow.id,
        operation: SyncOperation.upsert,
        payload: sheetRow.toJson(),
      );
    });
    return row.id;
  }

  @override
  Future<void> updateRow(EventRow row) async {
    await _db.transaction(() async {
      final existing = await (_db.select(_db.sheetRows)
            ..where((r) => r.id.equals(row.id) & r.deletedAt.isNull()))
          .getSingleOrNull();
      if (existing == null) {
        throw DomainValidationException('SheetRow not found: ${row.id}');
      }
      await assertSpaceUnlocked(_db, existing.spaceId);

      final now = nowEpochMs();
      final deviceId = await _deviceId.getDeviceId();
      final current = _sheetRowFromDbRow(existing);
      final updated = current.copyWith(
        position: row.position,
        sync: current.sync.bump(nowMs: now, deviceId: deviceId),
      );

      await (_db.update(_db.sheetRows)..where((r) => r.id.equals(row.id))).write(
        SheetRowsCompanion(
          position: Value(updated.position),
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
  Future<void> deleteRow(String rowId) async {
    await _sheetRepo.deleteRow(rowId);
  }

  @override
  Future<void> insertRowAtPosition(EventRow row, int position) async {
    await _db.transaction(() async {
      await assertSpaceUnlocked(_db, row.eventId);
      final targetPosition = position < 1 ? 1 : position;
      final now = nowEpochMs();
      final deviceId = await _deviceId.getDeviceId();

      final existingShifted = await (_db.select(_db.sheetRows)
            ..where(
              (t) =>
                  t.spaceId.equals(row.eventId) &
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
          Variable.withString(row.eventId),
          Variable.withInt(targetPosition),
        ],
        updates: {_db.sheetRows},
        updateKind: UpdateKind.update,
      );

      for (final existing in existingShifted) {
        final model = _sheetRowFromDbRow(existing);
        final updated = model.copyWith(
          position: model.position + 1,
          sync: model.sync.bump(nowMs: now, deviceId: deviceId),
        );
        await _outbox.enqueue(
          entityType: SyncEntityType.sheetRow,
          entityId: updated.id,
          operation: SyncOperation.upsert,
          payload: updated.toJson(),
        );
      }

      final sheetRow = SheetRow(
        id: row.id,
        spaceId: row.eventId,
        position: targetPosition,
        paymentStatus: RowPaymentStatus.unpaid,
        sync: SyncMetadata(
          version: 1,
          syncStatus: SyncStatus.pending,
          updatedByDeviceId: deviceId,
          createdAt: row.createdAt.millisecondsSinceEpoch,
          updatedAt: row.updatedAt.millisecondsSinceEpoch,
        ),
      );

      await _db.into(_db.sheetRows).insert(_sheetRowToCompanion(sheetRow));
      await _outbox.enqueue(
        entityType: SyncEntityType.sheetRow,
        entityId: sheetRow.id,
        operation: SyncOperation.upsert,
        payload: sheetRow.toJson(),
      );
    });
  }

  @override
  Future<void> reorderRows(String eventId, List<String> rowIds) async {
    await _sheetRepo.reorderRows(eventId, rowIds);
  }

  // Cell operations
  @override
  Future<List<Cell>> getEventCells(String eventId) async {
    final query = _db.select(_db.sheetCells).join([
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
        _db.sheetRows.spaceId.equals(eventId) &
            _db.sheetRows.deletedAt.isNull() &
            _db.sheetColumns.deletedAt.isNull() &
            _db.sheetCells.deletedAt.isNull(),
      );

    final results = await query.get();
    return [
      for (final row in results)
        _legacyCellFromSheet(
          row.readTable(_db.sheetCells),
          row.readTable(_db.sheetColumns),
        ),
    ];
  }

  @override
  Future<List<Cell>> getRowCells(String rowId) async {
    final query = _db.select(_db.sheetCells).join([
      innerJoin(
        _db.sheetColumns,
        _db.sheetColumns.id.equalsExp(_db.sheetCells.columnId),
      ),
    ])
      ..where(
        _db.sheetCells.rowId.equals(rowId) &
            _db.sheetColumns.deletedAt.isNull() &
            _db.sheetCells.deletedAt.isNull(),
      );

    final results = await query.get();
    return [
      for (final row in results)
        _legacyCellFromSheet(
          row.readTable(_db.sheetCells),
          row.readTable(_db.sheetColumns),
        ),
    ];
  }

  @override
  Future<Cell?> getCell(String rowId, String columnId) async {
    final query = _db.select(_db.sheetCells).join([
      innerJoin(
        _db.sheetColumns,
        _db.sheetColumns.id.equalsExp(_db.sheetCells.columnId),
      ),
    ])
      ..where(
        _db.sheetCells.rowId.equals(rowId) &
            _db.sheetCells.columnId.equals(columnId) &
            _db.sheetColumns.deletedAt.isNull() &
            _db.sheetCells.deletedAt.isNull(),
      );

    final result = await query.getSingleOrNull();
    if (result == null) return null;
    return _legacyCellFromSheet(
      result.readTable(_db.sheetCells),
      result.readTable(_db.sheetColumns),
    );
  }

  @override
  Future<String> createCell(Cell cell) async {
    final saved = await _upsertLegacyCell(cell);
    return saved.id;
  }

  @override
  Future<void> updateCell(Cell cell) async {
    await _upsertLegacyCell(cell);
  }

  @override
  Future<void> deleteCell(String cellId) async {
    await _db.transaction(() async {
      final cellRow = await (_db.select(_db.sheetCells)
            ..where((c) => c.id.equals(cellId) & c.deletedAt.isNull()))
          .getSingleOrNull();
      if (cellRow == null) return;

      final sheetRow = await (_db.select(_db.sheetRows)
            ..where((r) => r.id.equals(cellRow.rowId) & r.deletedAt.isNull()))
          .getSingleOrNull();
      if (sheetRow != null) {
        await assertSpaceUnlocked(_db, sheetRow.spaceId);
      }

      final now = nowEpochMs();
      final deviceId = await _deviceId.getDeviceId();
      final deleted = _sheetCellFromDbRow(cellRow).copyWith(
        sync: _sheetCellFromDbRow(cellRow).sync.markDeleted(
              nowMs: now,
              deviceId: deviceId,
            ),
      );

      await (_db.update(_db.sheetCells)..where((c) => c.id.equals(cellId))).write(
        SheetCellsCompanion(
          version: Value(deleted.sync.version),
          syncStatus: Value(deleted.sync.syncStatus.name),
          updatedByDeviceId: Value(deleted.sync.updatedByDeviceId),
          deletedAt: Value(deleted.sync.deletedAt),
          updatedAt: Value(deleted.sync.updatedAt),
        ),
      );

      await _outbox.enqueue(
        entityType: SyncEntityType.sheetCell,
        entityId: deleted.id,
        operation: SyncOperation.delete,
        payload: deleted.toJson(),
      );
    });
  }

  // Totals operations
  @override
  Future<EventTotals?> getEventTotals(String eventId) async {
    final totals = await _sheetRepo.getSheetTotals(eventId);
    return EventTotals(
      eventId: eventId,
      onlineTotal: totals.onlineTotalMinor / 100.0,
      offlineTotal: totals.offlineTotalMinor / 100.0,
    );
  }

  @override
  Future<void> updateEventTotals(EventTotals totals) async {
    // Totals are computed reactively from sheet_cells in v2.
  }

  @override
  Future<EventTotals> calculateEventTotals(String eventId) async {
    final totals = await _sheetRepo.getSheetTotals(eventId);
    return EventTotals(
      eventId: eventId,
      onlineTotal: totals.onlineTotalMinor / 100.0,
      offlineTotal: totals.offlineTotalMinor / 100.0,
    );
  }

  // Bulk operations
  @override
  Future<void> createEventWithDefaults(Event event) async {
    await _db.transaction(() async {
      final unlockedEvent = event.locked ? event.copyWith(locked: false) : event;
      await _insertCollectionSpaceWithOwner(unlockedEvent);
      await _sheetRepo.createDefaultColumnsAndRows(event.id, rowCount: 5);
      if (event.locked) {
        await updateEvent(event);
      }
    });
  }

  @override
  Future<ExportData> exportEvents(List<String> eventIds) async {
    final eventExports = <EventExportData>[];

    for (final eventId in eventIds) {
      final event = await getEventById(eventId);
      if (event == null) continue;

      final allColumns = await getEventColumns(eventId);
      final columns = [
        for (final column in allColumns)
          if (!_isSyntheticAddColumn(column)) column,
      ];
      final rows = await getEventRows(eventId);
      final cells = await getEventCells(eventId);
      final totals = await getEventTotals(eventId);

      eventExports.add(
        EventExportData(
          event: event,
          columns: columns,
          rows: rows,
          cells: cells,
          totals: totals,
        ),
      );
    }

    return ExportData(events: eventExports);
  }

  @override
  Future<List<String>> importEvents(ExportData exportData) async {
    final importedEventIds = <String>[];

    await _db.transaction(() async {
      for (final eventData in exportData.events) {
        final newEventId = _uuid.v4();
        final targetLocked = eventData.event.locked;
        final importedEvent = eventData.event.copyWith(
          id: newEventId,
          locked: false,
        );

        await _insertCollectionSpaceWithOwner(importedEvent);
        importedEventIds.add(newEventId);

        final columnIdMap = <String, String>{};
        final currencyColumnIds = <String>{};

        for (final column in eventData.columns) {
          if (_isSyntheticAddColumn(column)) {
            continue;
          }
          final newColumnId = _uuid.v4();
          columnIdMap[column.id] = newColumnId;
          final sheetType = _sheetTypeFromLegacy(column.type, column.key);
          if (sheetType == SheetColumnType.currency) {
            currencyColumnIds.add(newColumnId);
          }

          await _sheetRepo.addColumn(
            SheetColumn(
              id: newColumnId,
              spaceId: newEventId,
              key: column.key,
              label: column.label,
              type: sheetType,
              position: column.position,
              isFixed: column.fixed,
              isSummed: column.key == 'amount',
              sync: SyncMetadata.initial(nowMs: nowEpochMs()),
            ),
          );
        }

        final rowIdMap = <String, String>{};
        for (final row in eventData.rows) {
          final newRowId = _uuid.v4();
          rowIdMap[row.id] = newRowId;
          await createRow(
            row.copyWith(id: newRowId, eventId: newEventId),
          );
        }

        for (final cell in eventData.cells) {
          final newRowId = rowIdMap[cell.rowId];
          final newColumnId = columnIdMap[cell.columnId];
          if (newRowId == null || newColumnId == null) continue;

          final isCurrency = currencyColumnIds.contains(newColumnId);
          await _sheetRepo.upsertCell(
            rowId: newRowId,
            columnId: newColumnId,
            valueText: cell.valueText,
            valueNumber: isCurrency ? null : cell.valueNumber,
            valueMinor:
                isCurrency && cell.valueNumber != null
                    ? (cell.valueNumber! * 100).round()
                    : null,
            valueBool: cell.valueBool,
          );
        }

        if (targetLocked) {
          await updateEvent(importedEvent.copyWith(locked: true));
        }

        await calculateEventTotals(newEventId);
      }
    });

    return importedEventIds;
  }

  @override
  Future<void> clearAllData() async {
    await _db.transaction(() async {
      final collectionSpaces = await (_db.select(_db.spaces)
            ..where(
              (s) =>
                  s.kind.equals(SpaceKind.collection.name) &
                  s.deletedAt.isNull(),
            ))
          .get();
      if (collectionSpaces.isEmpty) return;

      final now = nowEpochMs();
      final deviceId = await _deviceId.getDeviceId();
      await _softDeleteCollectionSpaces(collectionSpaces, now, deviceId);
    });
  }

  @override
  Future<int> getEventCount() async {
    final row = await _db.customSelect(
      "SELECT COUNT(*) AS count FROM spaces WHERE kind = 'collection' AND deleted_at IS NULL",
    ).getSingle();
    return readIntAggregate(row, 'count');
  }

  Future<void> _insertCollectionSpaceWithOwner(Event event) async {
    final deviceId = await _deviceId.getDeviceId();
    final createdAtMs = event.createdAt.millisecondsSinceEpoch;
    final updatedAtMs = event.updatedAt.millisecondsSinceEpoch;
    final space = Space(
      id: event.id,
      title: event.title,
      description: event.description,
      kind: SpaceKind.collection,
      currencyCode: 'INR',
      iconKey: 'table',
      colorKey: _colorKeyFromGradient(event.gradientColorA),
      dateMs: event.date.millisecondsSinceEpoch,
      enabledModules: SpaceKind.collection.defaultModules,
      isLocked: event.locked,
      sync: SyncMetadata(
        version: 1,
        syncStatus: SyncStatus.pending,
        updatedByDeviceId: deviceId,
        createdAt: createdAtMs,
        updatedAt: updatedAtMs,
      ),
    );

    await _db.into(_db.spaces).insert(
      SpacesCompanion.insert(
        id: space.id,
        title: space.title,
        description: space.description,
        kind: space.kind.name,
        currencyCode: Value(space.currencyCode),
        iconKey: Value(space.iconKey),
        colorKey: Value(space.colorKey),
        date: space.dateMs,
        enabledModules: encodeModules(space.enabledModules),
        isLocked: Value(space.isLocked),
        version: Value(space.sync.version),
        syncStatus: Value(space.sync.syncStatus.name),
        updatedByDeviceId: Value(space.sync.updatedByDeviceId),
        createdAt: space.sync.createdAt,
        updatedAt: space.sync.updatedAt,
      ),
    );

    await _outbox.enqueue(
      entityType: SyncEntityType.space,
      entityId: space.id,
      operation: SyncOperation.upsert,
      payload: space.toJson(),
    );

    final selfPerson = await (_db.select(_db.people)
          ..where((p) => p.isSelf.equals(true) & p.deletedAt.isNull())
          ..limit(1))
        .getSingleOrNull();

    if (selfPerson != null) {
      final now = nowEpochMs();
      final membership = SpaceMember(
        id: 'member_${space.id}_self',
        spaceId: space.id,
        personId: selfPerson.id,
        role: MemberRole.owner,
        joinedAtMs: createdAtMs,
        sync: SyncMetadata.initial(nowMs: now, deviceId: deviceId),
      );

      await _db.into(_db.spaceMembers).insert(
        SpaceMembersCompanion.insert(
          id: membership.id,
          spaceId: membership.spaceId,
          personId: membership.personId,
          role: Value(membership.role.name),
          joinedAt: membership.joinedAtMs,
          version: Value(membership.sync.version),
          syncStatus: Value(membership.sync.syncStatus.name),
          updatedByDeviceId: Value(membership.sync.updatedByDeviceId),
          createdAt: membership.sync.createdAt,
          updatedAt: membership.sync.updatedAt,
        ),
        mode: InsertMode.insertOrIgnore,
      );

      await _outbox.enqueue(
        entityType: SyncEntityType.spaceMember,
        entityId: membership.id,
        operation: SyncOperation.upsert,
        payload: membership.toJson(),
      );
    }
  }

  Future<void> _softDeleteCollectionSpaces(
    List<SpaceDbRow> spacesToDelete,
    int now,
    String deviceId,
  ) async {
    final spaceIds = [for (final s in spacesToDelete) s.id];

    final columns = await (_db.select(_db.sheetColumns)
          ..where((c) => c.spaceId.isIn(spaceIds) & c.deletedAt.isNull()))
        .get();
    final rows = await (_db.select(_db.sheetRows)
          ..where((r) => r.spaceId.isIn(spaceIds) & r.deletedAt.isNull()))
        .get();
    final rowIds = [for (final r in rows) r.id];
    final cells = rowIds.isEmpty
        ? const <SheetCellDbRow>[]
        : await (_db.select(_db.sheetCells)
              ..where((c) => c.rowId.isIn(rowIds) & c.deletedAt.isNull()))
            .get();

    final deletedSpaces = [
      for (final s in spacesToDelete)
        _spaceFromRow(s).copyWith(
          sync: _spaceFromRow(s).sync.markDeleted(
                nowMs: now,
                deviceId: deviceId,
              ),
        ),
    ];

    await _db.batch((batch) {
      for (final cell in cells) {
        batch.update(
          _db.sheetCells,
          SheetCellsCompanion(
            version: Value(cell.version + 1),
            syncStatus: Value(SyncStatus.pending.name),
            updatedByDeviceId: Value(deviceId),
            deletedAt: Value(now),
            updatedAt: Value(now),
          ),
          where: (t) => t.id.equals(cell.id),
        );
      }
      for (final row in rows) {
        batch.update(
          _db.sheetRows,
          SheetRowsCompanion(
            version: Value(row.version + 1),
            syncStatus: Value(SyncStatus.pending.name),
            updatedByDeviceId: Value(deviceId),
            deletedAt: Value(now),
            updatedAt: Value(now),
          ),
          where: (t) => t.id.equals(row.id),
        );
      }
      for (final column in columns) {
        batch.update(
          _db.sheetColumns,
          SheetColumnsCompanion(
            version: Value(column.version + 1),
            syncStatus: Value(SyncStatus.pending.name),
            updatedByDeviceId: Value(deviceId),
            deletedAt: Value(now),
            updatedAt: Value(now),
          ),
          where: (t) => t.id.equals(column.id),
        );
      }
      for (final space in deletedSpaces) {
        batch.update(
          _db.spaces,
          SpacesCompanion(
            version: Value(space.sync.version),
            syncStatus: Value(space.sync.syncStatus.name),
            updatedByDeviceId: Value(space.sync.updatedByDeviceId),
            deletedAt: Value(space.sync.deletedAt),
            updatedAt: Value(space.sync.updatedAt),
          ),
          where: (t) => t.id.equals(space.id),
        );
      }
    });

    for (final space in deletedSpaces) {
      await _outbox.enqueue(
        entityType: SyncEntityType.space,
        entityId: space.id,
        operation: SyncOperation.delete,
        payload: space.toJson(),
      );
    }
  }

  Future<SheetCell> _upsertLegacyCell(Cell cell) async {
    final column = await (_db.select(_db.sheetColumns)
          ..where((c) => c.id.equals(cell.columnId) & c.deletedAt.isNull()))
        .getSingleOrNull();
    final isCurrency = _isCurrencyColumnRow(column);

    return _sheetRepo.upsertCell(
      rowId: cell.rowId,
      columnId: cell.columnId,
      valueText: cell.valueText,
      valueNumber: isCurrency ? null : cell.valueNumber,
      valueMinor:
          isCurrency && cell.valueNumber != null
              ? (cell.valueNumber! * 100).round()
              : null,
      valueBool: cell.valueBool,
    );
  }

  Event _eventFromSpace(SpaceDbRow row) {
    final (colorA, colorB) =
        _colorKeyGradients[row.colorKey] ?? _defaultGradient;
    return Event(
      id: row.id,
      title: row.title,
      description: row.description,
      date: DateTime.fromMillisecondsSinceEpoch(row.date),
      locked: row.isLocked,
      gradientColorA: colorA,
      gradientColorB: colorB,
      createdAt: DateTime.fromMillisecondsSinceEpoch(row.createdAt),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(row.updatedAt),
    );
  }

  Space _spaceFromRow(SpaceDbRow row) {
    final kind = enumFromName(
      SpaceKind.values,
      row.kind,
      SpaceKind.collection,
    );
    return Space(
      id: row.id,
      title: row.title,
      description: row.description,
      kind: kind,
      currencyCode: row.currencyCode,
      iconKey: row.iconKey,
      colorKey: row.colorKey,
      targetMinor: row.targetMinor,
      perMemberTargetMinor: row.perMemberTargetMinor,
      dateMs: row.date,
      enabledModules: decodeModules(row.enabledModules),
      isLocked: row.isLocked,
      isArchived: row.isArchived,
      isPinned: row.isPinned,
      isDefaultPersonal: row.isDefaultPersonal,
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

  EventColumn _eventColumnFromSheet(SheetColumnDbRow row) {
    final sheetType = enumFromName(
      SheetColumnType.values,
      row.type,
      SheetColumnType.text,
    );
    return EventColumn(
      id: row.id,
      eventId: row.spaceId,
      key: row.key,
      label: row.label,
      type: _legacyTypeFromSheet(sheetType),
      position: row.position,
      fixed: row.isFixed,
    );
  }

  ColumnType _legacyTypeFromSheet(SheetColumnType type) {
    return switch (type) {
      SheetColumnType.serial => ColumnType.serial,
      SheetColumnType.text ||
      SheetColumnType.date ||
      SheetColumnType.select => ColumnType.text,
      SheetColumnType.number || SheetColumnType.currency => ColumnType.number,
      SheetColumnType.boolean => ColumnType.boolean,
    };
  }

  SheetColumnType _sheetTypeFromLegacy(ColumnType type, String key) {
    return switch (type) {
      ColumnType.serial => SheetColumnType.serial,
      ColumnType.text => SheetColumnType.text,
      ColumnType.number =>
        key == 'amount' ? SheetColumnType.currency : SheetColumnType.number,
      ColumnType.boolean => SheetColumnType.boolean,
      ColumnType.action => SheetColumnType.text,
    };
  }

  EventRow _eventRowFromSheet(SheetRowDbRow row) {
    return EventRow(
      id: row.id,
      eventId: row.spaceId,
      position: row.position,
      createdAt: DateTime.fromMillisecondsSinceEpoch(row.createdAt),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(row.updatedAt),
    );
  }

  SheetRow _sheetRowFromDbRow(SheetRowDbRow row) {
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

  SheetRowsCompanion _sheetRowToCompanion(SheetRow row) {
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

  Cell _legacyCellFromSheet(SheetCellDbRow cell, SheetColumnDbRow column) {
    final isCurrency = _isCurrencyColumnRow(column);
    final double? valueNumber = isCurrency
        ? (cell.valueMinor != null ? cell.valueMinor! / 100.0 : cell.valueNumber)
        : cell.valueNumber;
    return Cell(
      id: cell.id,
      rowId: cell.rowId,
      columnId: cell.columnId,
      valueText: cell.valueText,
      valueNumber: valueNumber,
      valueBool: cell.valueBool,
    );
  }

  SheetCell _sheetCellFromDbRow(SheetCellDbRow row) {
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

  bool _isCurrencyColumnRow(SheetColumnDbRow? column) {
    if (column == null) return false;
    return column.type == SheetColumnType.currency.name ||
        column.key == 'amount';
  }

  bool _isSyntheticAddColumn(EventColumn column) {
    return column.type == ColumnType.action ||
        column.key == 'addcol' ||
        _isSyntheticAddColumnId(column.id, eventId: column.eventId);
  }

  bool _isSyntheticAddColumnId(String columnId, {String? eventId}) {
    if (eventId != null && columnId == '${eventId}_addcol') {
      return true;
    }
    return columnId.endsWith('_addcol');
  }

  String _colorKeyFromGradient(String hex) {
    final normalized = hex.trim().toUpperCase();
    for (final entry in _colorKeyGradients.entries) {
      if (entry.value.$1.toUpperCase() == normalized) {
        return entry.key;
      }
    }
    return 'cobalt';
  }
}
