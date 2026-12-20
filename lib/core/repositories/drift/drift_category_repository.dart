import 'package:collections/core/database/database.dart';
import 'package:collections/core/domain/exceptions.dart';
import 'package:collections/core/models/budget.dart';
import 'package:collections/core/models/category.dart';
import 'package:collections/core/models/enums.dart';
import 'package:collections/core/repositories/category_repository.dart';
import 'package:collections/core/repositories/drift/drift_repo_helpers.dart';
import 'package:collections/core/sync/device_identity_provider.dart';
import 'package:collections/core/sync/sync_outbox_writer.dart';
import 'package:collections/core/sync/sync_types.dart';
import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

/// Drift-backed implementation of [CategoryRepository] with sync outbox recording.
class DriftCategoryRepository implements CategoryRepository {
  final AppDatabase _db;
  final SyncOutboxWriter _outbox;
  final DeviceIdentityProvider _deviceId;

  static const _uuid = Uuid();

  DriftCategoryRepository(this._db, this._outbox, this._deviceId);

  @override
  Stream<List<Category>> watchCategories({CategoryKind? kind}) {
    final query = _db.select(_db.categories)
      ..where((t) {
        final active = t.deletedAt.isNull();
        if (kind == null) return active;
        return active & t.kind.isIn([kind.name, CategoryKind.both.name]);
      })
      ..orderBy([
        (t) => OrderingTerm.asc(t.position),
        (t) => OrderingTerm.asc(t.name),
      ]);
    return query.watch().map((rows) => rows.map(_categoryFromRow).toList());
  }

  @override
  Future<Category?> getCategoryById(String id) async {
    final row = await (_db.select(_db.categories)
          ..where((t) => t.id.equals(id) & t.deletedAt.isNull()))
        .getSingleOrNull();
    return row == null ? null : _categoryFromRow(row);
  }

  @override
  Future<Category> createCategory(Category category) {
    return _db.transaction(() async {
      final trimmedName = category.name.trim();
      if (trimmedName.isEmpty) {
        throw const DomainValidationException('Category name cannot be empty.');
      }

      final now = nowEpochMs();
      final deviceId = await _deviceId.getDeviceId();
      final categoryId = category.id.isEmpty ? _uuid.v4() : category.id;

      final created = category.copyWith(
        id: categoryId,
        name: trimmedName,
        isSystem: false,
        sync: SyncMetadata.initial(nowMs: now, deviceId: deviceId),
      );

      await _db.into(_db.categories).insert(_categoryToCompanion(created));
      await _outbox.enqueue(
        entityType: SyncEntityType.category,
        entityId: created.id,
        operation: SyncOperation.upsert,
        payload: created.toJson(),
      );

      return created;
    });
  }

  @override
  Future<Category> updateCategory(Category category) {
    return _db.transaction(() async {
      final existing = await _requireActiveCategoryRow(category.id);
      final trimmedName = category.name.trim();
      if (trimmedName.isEmpty) {
        throw const DomainValidationException('Category name cannot be empty.');
      }
      final now = nowEpochMs();
      final deviceId = await _deviceId.getDeviceId();
      final current = _categoryFromRow(existing);

      final updated = category.copyWith(
        name: trimmedName,
        isSystem: existing.isSystem,
        sync: current.sync.bump(nowMs: now, deviceId: deviceId),
      );

      await (_db.update(_db.categories)
            ..where((t) => t.id.equals(category.id)))
          .write(_categoryToCompanion(updated));

      await _outbox.enqueue(
        entityType: SyncEntityType.category,
        entityId: updated.id,
        operation: SyncOperation.upsert,
        payload: updated.toJson(),
      );

      return updated;
    });
  }

  @override
  Future<void> softDeleteCategory(String categoryId) {
    return _db.transaction(() async {
      final existing = await _requireActiveCategoryRow(categoryId);
      if (existing.isSystem) {
        throw const DomainValidationException(
          'Cannot delete a system category.',
        );
      }

      final now = nowEpochMs();
      final deviceId = await _deviceId.getDeviceId();
      final current = _categoryFromRow(existing);
      final deleted = current.copyWith(
        sync: current.sync.markDeleted(nowMs: now, deviceId: deviceId),
      );

      await (_db.update(_db.categories)
            ..where((t) => t.id.equals(categoryId)))
          .write(_categoryToCompanion(deleted));

      await _outbox.enqueue(
        entityType: SyncEntityType.category,
        entityId: deleted.id,
        operation: SyncOperation.delete,
        payload: deleted.toJson(),
      );

      final linkedBudgets = await (_db.select(_db.budgets)
            ..where(
              (b) => b.categoryId.equals(categoryId) & b.deletedAt.isNull(),
            ))
          .get();
      for (final row in linkedBudgets) {
        final budgetSync = syncFromColumns(
          version: row.version,
          syncStatus: row.syncStatus,
          lastSyncedAt: row.lastSyncedAt,
          updatedByDeviceId: row.updatedByDeviceId,
          remoteId: row.remoteId,
          deletedAt: row.deletedAt,
          createdAt: row.createdAt,
          updatedAt: row.updatedAt,
        ).markDeleted(nowMs: now, deviceId: deviceId);
        final deletedBudget = Budget(
          id: row.id,
          spaceId: row.spaceId,
          categoryId: row.categoryId,
          limitMinor: row.limitMinor,
          period: enumFromName(
            BudgetPeriod.values,
            row.period,
            BudgetPeriod.monthly,
          ),
          monthKey: row.monthKey,
          sync: budgetSync,
        );
        await (_db.update(_db.budgets)..where((b) => b.id.equals(row.id)))
            .write(
          BudgetsCompanion(
            version: Value(deletedBudget.sync.version),
            syncStatus: Value(deletedBudget.sync.syncStatus.name),
            lastSyncedAt: Value(deletedBudget.sync.lastSyncedAt),
            updatedByDeviceId: Value(deletedBudget.sync.updatedByDeviceId),
            remoteId: Value(deletedBudget.sync.remoteId),
            deletedAt: Value(deletedBudget.sync.deletedAt),
            createdAt: Value(deletedBudget.sync.createdAt),
            updatedAt: Value(deletedBudget.sync.updatedAt),
          ),
        );
        await _outbox.enqueue(
          entityType: SyncEntityType.budget,
          entityId: deletedBudget.id,
          operation: SyncOperation.delete,
          payload: deletedBudget.toJson(),
        );
      }
    });
  }

  Future<CategoryDbRow> _requireActiveCategoryRow(String categoryId) async {
    final row = await (_db.select(_db.categories)
          ..where((t) => t.id.equals(categoryId) & t.deletedAt.isNull()))
        .getSingleOrNull();
    if (row == null) {
      throw DomainValidationException('Category not found: $categoryId');
    }
    return row;
  }

  Category _categoryFromRow(CategoryDbRow row) {
    return Category(
      id: row.id,
      name: row.name,
      iconKey: row.iconKey,
      colorKey: row.colorKey,
      kind: enumFromName(
        CategoryKind.values,
        row.kind,
        CategoryKind.expense,
      ),
      isSystem: row.isSystem,
      position: row.position,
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

  CategoriesCompanion _categoryToCompanion(Category category) {
    return CategoriesCompanion(
      id: Value(category.id),
      name: Value(category.name),
      iconKey: Value(category.iconKey),
      colorKey: Value(category.colorKey),
      kind: Value(category.kind.name),
      isSystem: Value(category.isSystem),
      position: Value(category.position),
      version: Value(category.sync.version),
      syncStatus: Value(category.sync.syncStatus.name),
      lastSyncedAt: Value(category.sync.lastSyncedAt),
      updatedByDeviceId: Value(category.sync.updatedByDeviceId),
      remoteId: Value(category.sync.remoteId),
      deletedAt: Value(category.sync.deletedAt),
      createdAt: Value(category.sync.createdAt),
      updatedAt: Value(category.sync.updatedAt),
    );
  }
}
