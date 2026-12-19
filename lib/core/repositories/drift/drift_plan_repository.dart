import 'package:collections/core/database/database.dart';
import 'package:collections/core/domain/exceptions.dart';
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/repositories/drift/drift_repo_helpers.dart';
import 'package:collections/core/repositories/plan_repository.dart';
import 'package:collections/core/sync/device_identity_provider.dart';
import 'package:collections/core/sync/sync_outbox_writer.dart';
import 'package:collections/core/sync/sync_types.dart';
import 'package:drift/drift.dart';

/// Drift-backed implementation of [PlanRepository].
class DriftPlanRepository implements PlanRepository {
  final AppDatabase _db;
  final SyncOutboxWriter _outbox;
  final DeviceIdentityProvider _deviceId;

  DriftPlanRepository(this._db, this._outbox, this._deviceId);

  @override
  Stream<List<PlanItemWithActual>> watchPlanItems(String spaceId) {
    return _db
        .customSelect(
          'SELECT 1 AS watch_plan_items',
          readsFrom: {_db.planItems, _db.transactions},
        )
        .watch()
        .asyncMap((_) => _loadPlanItems(spaceId));
  }

  @override
  Future<PlanItem> savePlanItem(PlanItem item) async {
    if (item.estimatedMinor < 0) {
      throw const DomainValidationException(
        'Estimated amount cannot be negative.',
      );
    }

    return _db.transaction(() async {
      await assertSpaceUnlocked(_db, item.spaceId);

      final existing = await (_db.select(_db.planItems)
            ..where((p) => p.id.equals(item.id)))
          .getSingleOrNull();
      if (existing != null && existing.spaceId != item.spaceId) {
        await assertSpaceUnlocked(_db, existing.spaceId);
      }

      final now = nowEpochMs();
      final deviceId = await _deviceId.getDeviceId();
      final sync = existing == null
          ? SyncMetadata.initial(nowMs: now, deviceId: deviceId)
          : _syncFromPlanItem(existing)
              .bump(nowMs: now, deviceId: deviceId)
              .copyWith(deletedAt: null);

      final saved = item.copyWith(sync: sync);
      await _db
          .into(_db.planItems)
          .insertOnConflictUpdate(_planItemToCompanion(saved));
      await _outbox.enqueue(
        entityType: SyncEntityType.planItem,
        entityId: saved.id,
        operation: SyncOperation.upsert,
        payload: saved.toJson(),
      );
      return saved;
    });
  }

  @override
  Future<void> updateStatus(String itemId, PlanItemStatus status) async {
    await _db.transaction(() async {
      final existing = await (_db.select(_db.planItems)
            ..where((p) => p.id.equals(itemId)))
          .getSingleOrNull();
      if (existing == null) {
        throw DomainValidationException('Plan item not found: $itemId');
      }
      await assertSpaceUnlocked(_db, existing.spaceId);

      final now = nowEpochMs();
      final deviceId = await _deviceId.getDeviceId();
      final updated = _planItemFromRow(existing).copyWith(
        status: status,
        sync: _syncFromPlanItem(existing).bump(nowMs: now, deviceId: deviceId),
      );

      await (_db.update(_db.planItems)..where((p) => p.id.equals(itemId)))
          .write(_planItemToCompanion(updated));
      await _outbox.enqueue(
        entityType: SyncEntityType.planItem,
        entityId: updated.id,
        operation: SyncOperation.upsert,
        payload: updated.toJson(),
      );
    });
  }

  @override
  Future<void> reorderPlanItems(String spaceId, List<String> orderedIds) async {
    await _db.transaction(() async {
      await assertSpaceUnlocked(_db, spaceId);
      if (orderedIds.isEmpty) return;

      final existingRows = await (_db.select(_db.planItems)
            ..where((p) => p.spaceId.equals(spaceId) & p.deletedAt.isNull()))
          .get();
      final byId = {for (final row in existingRows) row.id: row};

      final now = nowEpochMs();
      final deviceId = await _deviceId.getDeviceId();
      final updatedModels = <PlanItem>[];

      await _db.batch((batch) {
        for (final id in orderedIds) {
          final existing = byId.remove(id);
          if (existing == null) continue;

          final updated = _planItemFromRow(existing).copyWith(
            position: updatedModels.length,
            sync: _syncFromPlanItem(existing).bump(
              nowMs: now,
              deviceId: deviceId,
            ),
          );
          updatedModels.add(updated);

          batch.update(
            _db.planItems,
            PlanItemsCompanion(
              position: Value(updated.position),
              version: Value(updated.sync.version),
              syncStatus: Value(updated.sync.syncStatus.name),
              updatedAt: Value(updated.sync.updatedAt),
              updatedByDeviceId: Value(updated.sync.updatedByDeviceId),
            ),
            where: (p) => p.id.equals(id) & p.spaceId.equals(spaceId),
          );
        }
      });

      for (final model in updatedModels) {
        await _outbox.enqueue(
          entityType: SyncEntityType.planItem,
          entityId: model.id,
          operation: SyncOperation.upsert,
          payload: model.toJson(),
        );
      }
    });
  }

  @override
  Future<void> softDeletePlanItem(String itemId) async {
    await _db.transaction(() async {
      final existing = await (_db.select(_db.planItems)
            ..where((p) => p.id.equals(itemId)))
          .getSingleOrNull();
      if (existing == null) {
        throw DomainValidationException('Plan item not found: $itemId');
      }
      await assertSpaceUnlocked(_db, existing.spaceId);
      if (existing.deletedAt != null) return;

      final now = nowEpochMs();
      final deviceId = await _deviceId.getDeviceId();
      final deleted = _planItemFromRow(existing).copyWith(
        sync: _syncFromPlanItem(existing).markDeleted(
          nowMs: now,
          deviceId: deviceId,
        ),
      );

      await (_db.update(_db.planItems)..where((p) => p.id.equals(itemId)))
          .write(_planItemToCompanion(deleted));
      await _outbox.enqueue(
        entityType: SyncEntityType.planItem,
        entityId: deleted.id,
        operation: SyncOperation.delete,
        payload: deleted.toJson(),
      );
    });
  }

  @override
  Future<void> restorePlanItem(String itemId) async {
    await _db.transaction(() async {
      final existing = await (_db.select(_db.planItems)
            ..where((p) => p.id.equals(itemId)))
          .getSingleOrNull();
      if (existing == null) {
        throw DomainValidationException('Plan item not found: $itemId');
      }
      await assertSpaceUnlocked(_db, existing.spaceId);
      if (existing.deletedAt == null) return;

      final now = nowEpochMs();
      final deviceId = await _deviceId.getDeviceId();
      final restored = _planItemFromRow(existing).copyWith(
        sync: _syncFromPlanItem(existing).restore(
          nowMs: now,
          deviceId: deviceId,
        ),
      );

      await (_db.update(_db.planItems)..where((p) => p.id.equals(itemId)))
          .write(_planItemToCompanion(restored));
      await _outbox.enqueue(
        entityType: SyncEntityType.planItem,
        entityId: restored.id,
        operation: SyncOperation.upsert,
        payload: restored.toJson(),
      );
    });
  }

  Future<List<PlanItemWithActual>> _loadPlanItems(String spaceId) async {
    final rows = await (_db.select(_db.planItems)
          ..where((p) => p.spaceId.equals(spaceId) & p.deletedAt.isNull())
          ..orderBy([
            (p) => OrderingTerm.asc(p.position),
            (p) => OrderingTerm.asc(p.createdAt),
          ]))
        .get();
    if (rows.isEmpty) return const [];

    final actualRows = await _db
        .customSelect(
          'SELECT plan_item_id, COALESCE(SUM(amount_minor), 0) AS actual_minor '
          'FROM transactions '
          "WHERE space_id = ? AND deleted_at IS NULL AND plan_item_id IS NOT NULL "
          "AND type IN ('expense', 'poolOut') "
          'GROUP BY plan_item_id',
          variables: [Variable.withString(spaceId)],
          readsFrom: {_db.transactions},
        )
        .get();

    final actualByItemId = <String, int>{};
    for (final row in actualRows) {
      final planItemId = row.data['plan_item_id'] as String?;
      if (planItemId != null) {
        actualByItemId[planItemId] = readIntAggregate(row, 'actual_minor');
      }
    }

    return [
      for (final row in rows)
        PlanItemWithActual(
          item: _planItemFromRow(row),
          actualMinor: actualByItemId[row.id] ?? 0,
        ),
    ];
  }

  SyncMetadata _syncFromPlanItem(PlanItemDbRow row) => syncFromColumns(
        version: row.version,
        syncStatus: row.syncStatus,
        lastSyncedAt: row.lastSyncedAt,
        updatedByDeviceId: row.updatedByDeviceId,
        remoteId: row.remoteId,
        deletedAt: row.deletedAt,
        createdAt: row.createdAt,
        updatedAt: row.updatedAt,
      );

  PlanItem _planItemFromRow(PlanItemDbRow row) {
    return PlanItem(
      id: row.id,
      spaceId: row.spaceId,
      title: row.title,
      note: row.note,
      categoryId: row.categoryId,
      ownerPersonId: row.ownerPersonId,
      estimatedMinor: row.estimatedMinor,
      status: enumFromName(
        PlanItemStatus.values,
        row.status,
        PlanItemStatus.planned,
      ),
      position: row.position,
      dueAtMs: row.dueAt,
      sync: _syncFromPlanItem(row),
    );
  }

  PlanItemsCompanion _planItemToCompanion(PlanItem item) {
    return PlanItemsCompanion(
      version: Value(item.sync.version),
      syncStatus: Value(item.sync.syncStatus.name),
      lastSyncedAt: Value(item.sync.lastSyncedAt),
      updatedByDeviceId: Value(item.sync.updatedByDeviceId),
      remoteId: Value(item.sync.remoteId),
      deletedAt: Value(item.sync.deletedAt),
      createdAt: Value(item.sync.createdAt),
      updatedAt: Value(item.sync.updatedAt),
      id: Value(item.id),
      spaceId: Value(item.spaceId),
      title: Value(item.title),
      note: Value(item.note),
      categoryId: Value(item.categoryId),
      ownerPersonId: Value(item.ownerPersonId),
      estimatedMinor: Value(item.estimatedMinor),
      status: Value(item.status.name),
      position: Value(item.position),
      dueAt: Value(item.dueAtMs),
    );
  }
}
