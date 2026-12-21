import 'package:collections/core/database/database.dart';
import 'package:collections/core/domain/exceptions.dart';
import 'package:collections/core/models/enums.dart';
import 'package:collections/core/models/sheet_models.dart';
import 'package:collections/core/sync/sync_outbox_writer.dart';
import 'package:collections/core/sync/sync_types.dart';
import 'package:drift/drift.dart';

/// Current UTC timestamp in epoch milliseconds.
int nowEpochMs() => DateTime.now().toUtc().millisecondsSinceEpoch;

/// Verifies that [spaceId] exists (not soft-deleted) and is not locked.
///
/// Must be called inside the repository write transaction before mutating any
/// row belonging to the space (except unlocking the space itself).
Future<SpaceDbRow> assertSpaceUnlocked(AppDatabase db, String spaceId) async {
  final row = await (db.select(db.spaces)
        ..where((t) => t.id.equals(spaceId) & t.deletedAt.isNull()))
      .getSingleOrNull();
  if (row == null) {
    throw DomainValidationException('Space not found: $spaceId');
  }
  if (row.isLocked) {
    throw SpaceLockedException(spaceId);
  }
  return row;
}

/// Builds a [SyncMetadata] value from raw Drift `SyncableColumns` fields.
SyncMetadata syncFromColumns({
  required int version,
  required String syncStatus,
  required int? lastSyncedAt,
  required String? updatedByDeviceId,
  required String? remoteId,
  required int? deletedAt,
  required int createdAt,
  required int updatedAt,
}) {
  return SyncMetadata(
    version: version,
    syncStatus: SyncStatus.fromName(syncStatus),
    lastSyncedAt: lastSyncedAt,
    updatedByDeviceId: updatedByDeviceId,
    remoteId: remoteId,
    deletedAt: deletedAt,
    createdAt: createdAt,
    updatedAt: updatedAt,
  );
}

/// Safely reads an integer column value from a Drift [QueryRow] aggregate.
int readIntAggregate(QueryRow row, String columnName) {
  final raw = row.data[columnName];
  if (raw == null) return 0;
  if (raw is int) return raw;
  if (raw is BigInt) return raw.toInt();
  if (raw is num) return raw.toInt();
  return int.tryParse(raw.toString()) ?? 0;
}

/// Recalculates `sheet_rows.payment_status` for active rows in [spaceId] inside
/// an open database transaction, bumping sync metadata and enqueuing outbox
/// upserts for every row whose status changes.
Future<void> recalculateSheetRowPaymentStatusesInTx(
  AppDatabase db, {
  required SyncOutboxWriter outbox,
  required String spaceId,
  required int? perMemberTargetMinor,
  required int nowMs,
  required String deviceId,
  Set<String>? onlyRowIds,
}) async {
  if (onlyRowIds != null && onlyRowIds.isEmpty) return;

  final allRowRows = await (db.select(db.sheetRows)
        ..where((r) => r.spaceId.equals(spaceId) & r.deletedAt.isNull()))
      .get();
  final rowRows = onlyRowIds == null
      ? allRowRows
      : [
          for (final row in allRowRows)
            if (onlyRowIds.contains(row.id)) row,
        ];
  if (rowRows.isEmpty) return;

  final summedColumnRows = await (db.select(db.sheetColumns)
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
    final cellRows = await (db.select(db.sheetCells).join([
      innerJoin(
        db.sheetRows,
        db.sheetRows.id.equalsExp(db.sheetCells.rowId),
      ),
      innerJoin(
        db.sheetColumns,
        db.sheetColumns.id.equalsExp(db.sheetCells.columnId),
      ),
    ])
          ..where(
            db.sheetRows.spaceId.equals(spaceId) &
                db.sheetRows.deletedAt.isNull() &
                db.sheetColumns.deletedAt.isNull() &
                db.sheetColumns.type.equals(SheetColumnType.currency.name) &
                db.sheetColumns.isSummed.equals(true) &
                db.sheetCells.deletedAt.isNull(),
          ))
        .get();

    for (final joined in cellRows) {
      final cell = joined.readTable(db.sheetCells);
      totalsByRowId[cell.rowId] =
          (totalsByRowId[cell.rowId] ?? 0) + (cell.valueMinor ?? 0);
    }
  }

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
      nextStatus =
          rowTotalMinor > 0 ? RowPaymentStatus.paid : RowPaymentStatus.unpaid;
    }

    final existing = _sheetRowFromDbRow(rowRow);
    if (existing.paymentStatus != nextStatus) {
      updatedRows.add(
        existing.copyWith(
          paymentStatus: nextStatus,
          sync: existing.sync.bump(nowMs: nowMs, deviceId: deviceId),
        ),
      );
    }
  }

  if (updatedRows.isEmpty) return;

  await db.batch((batch) {
    for (final row in updatedRows) {
      batch.update(
        db.sheetRows,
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
    await outbox.enqueue(
      entityType: SyncEntityType.sheetRow,
      entityId: row.id,
      operation: SyncOperation.upsert,
      payload: row.toJson(),
    );
  }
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
