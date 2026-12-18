import 'package:collections/core/database/database.dart';
import 'package:collections/core/domain/exceptions.dart';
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
