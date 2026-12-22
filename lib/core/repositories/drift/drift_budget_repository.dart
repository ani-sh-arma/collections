import 'package:collections/core/database/database.dart';
import 'package:collections/core/domain/exceptions.dart';
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/repositories/budget_repository.dart';
import 'package:collections/core/repositories/drift/drift_repo_helpers.dart';
import 'package:collections/core/sync/device_identity_provider.dart';
import 'package:collections/core/sync/sync_outbox_writer.dart';
import 'package:collections/core/sync/sync_types.dart';
import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

/// Drift-backed implementation of [BudgetRepository].
class DriftBudgetRepository implements BudgetRepository {
  static final RegExp _monthKeyPattern = RegExp(r'^(\d{4})-(\d{2})$');

  final AppDatabase _db;
  final SyncOutboxWriter _outbox;
  final DeviceIdentityProvider _deviceId;
  final Uuid _uuid;

  DriftBudgetRepository(
    this._db,
    this._outbox,
    this._deviceId, {
    Uuid? uuid,
  }) : _uuid = uuid ?? const Uuid();

  @override
  Stream<List<BudgetWithSpent>> watchBudgets(
    String spaceId, {
    required String monthKey,
  }) {
    final bounds = _monthBoundsLocal(monthKey);
    return _db
        .customSelect(
          'SELECT 1 AS watch_budgets',
          readsFrom: {_db.budgets, _db.transactions, _db.spaces},
        )
        .watch()
        .asyncMap(
          (_) => _loadBudgets(
            spaceId,
            monthKey: monthKey,
            monthStartMs: bounds.startMs,
            monthEndMs: bounds.endMs,
          ),
        );
  }

  @override
  Stream<bool> watchHasMonthlyBudgets(String spaceId) {
    final query = _db.select(_db.budgets)
      ..where(
        (b) =>
            b.spaceId.equals(spaceId) &
            b.period.equals(BudgetPeriod.monthly.name) &
            b.deletedAt.isNull(),
      )
      ..limit(1);
    return query.watch().map((rows) => rows.isNotEmpty);
  }

  @override
  Future<Budget> saveBudget(Budget budget) async {
    if (budget.limitMinor < 0) {
      throw const DomainValidationException(
        'Budget limit cannot be negative.',
      );
    }
    if (budget.period == BudgetPeriod.total && budget.monthKey != null) {
      throw const DomainValidationException(
        'Total budgets cannot have a monthKey.',
      );
    }
    if (budget.monthKey != null) {
      _monthBoundsLocal(budget.monthKey!);
    }

    return _db.transaction(() async {
      await assertSpaceUnlocked(_db, budget.spaceId);

      final effectiveId = budget.id.isEmpty ? _uuid.v4() : budget.id;
      final existing = await (_db.select(_db.budgets)
            ..where((b) => b.id.equals(effectiveId)))
          .getSingleOrNull();
      if (existing != null && existing.spaceId != budget.spaceId) {
        await assertSpaceUnlocked(_db, existing.spaceId);
      }

      if (budget.categoryId != null &&
          budget.categoryId != existing?.categoryId) {
        final category = await (_db.select(_db.categories)
              ..where(
                (c) => c.id.equals(budget.categoryId!) & c.deletedAt.isNull(),
              ))
            .getSingleOrNull();
        if (category == null) {
          throw DomainValidationException(
            'Category not found: ${budget.categoryId}',
          );
        }
      }

      final duplicate = await (_db.select(_db.budgets)
            ..where((b) {
              Expression<bool> expr = b.spaceId.equals(budget.spaceId) &
                  b.period.equals(budget.period.name) &
                  b.deletedAt.isNull() &
                  b.id.isNotIn([effectiveId]);
              expr = expr &
                  (budget.categoryId == null
                      ? b.categoryId.isNull()
                      : b.categoryId.equals(budget.categoryId!));
              expr = expr &
                  (budget.monthKey == null
                      ? b.monthKey.isNull()
                      : b.monthKey.equals(budget.monthKey!));
              return expr;
            })
            ..limit(1))
          .getSingleOrNull();
      if (duplicate != null) {
        throw const DomainValidationException(
          'A budget for this category and period already exists.',
        );
      }

      final now = nowEpochMs();
      final deviceId = await _deviceId.getDeviceId();
      final sync = existing == null
          ? SyncMetadata.initial(nowMs: now, deviceId: deviceId)
          : _syncFromBudget(existing)
              .bump(nowMs: now, deviceId: deviceId)
              .copyWith(deletedAt: null);

      final saved = budget.copyWith(id: effectiveId, sync: sync);
      await _db
          .into(_db.budgets)
          .insertOnConflictUpdate(_budgetToCompanion(saved));
      await _outbox.enqueue(
        entityType: SyncEntityType.budget,
        entityId: saved.id,
        operation: SyncOperation.upsert,
        payload: saved.toJson(),
      );
      return saved;
    });
  }

  @override
  Future<void> softDeleteBudget(String budgetId) async {
    await _db.transaction(() async {
      final existing = await (_db.select(_db.budgets)
            ..where((b) => b.id.equals(budgetId)))
          .getSingleOrNull();
      if (existing == null) {
        throw DomainValidationException('Budget not found: $budgetId');
      }
      await assertSpaceUnlocked(_db, existing.spaceId);
      if (existing.deletedAt != null) return;

      final now = nowEpochMs();
      final deviceId = await _deviceId.getDeviceId();
      final deleted = _budgetFromRow(existing).copyWith(
        sync: _syncFromBudget(existing).markDeleted(
          nowMs: now,
          deviceId: deviceId,
        ),
      );

      await (_db.update(_db.budgets)..where((b) => b.id.equals(budgetId)))
          .write(_budgetToCompanion(deleted));
      await _outbox.enqueue(
        entityType: SyncEntityType.budget,
        entityId: deleted.id,
        operation: SyncOperation.delete,
        payload: deleted.toJson(),
      );
    });
  }

  Future<List<BudgetWithSpent>> _loadBudgets(
    String spaceId, {
    required String monthKey,
    required int monthStartMs,
    required int monthEndMs,
  }) async {
    final budgetRows = await (_db.select(_db.budgets)
          ..where(
            (b) =>
                b.spaceId.equals(spaceId) &
                b.deletedAt.isNull() &
                (b.period.equals(BudgetPeriod.total.name) |
                    b.monthKey.isNull() |
                    b.monthKey.equals(monthKey)),
          )
          ..orderBy([
            (b) => OrderingTerm.asc(b.createdAt),
            (b) => OrderingTerm.asc(b.id),
          ]))
        .get();
    if (budgetRows.isEmpty) return const [];

    final space = await (_db.select(_db.spaces)
          ..where((s) => s.id.equals(spaceId) & s.deletedAt.isNull()))
        .getSingleOrNull();
    if (space == null) return const [];

    final hasTotalBudget = budgetRows.any(
      (b) => b.period == BudgetPeriod.total.name,
    );

    final expenseRows = await (_db.select(_db.transactions)
          ..where((t) {
            Expression<bool> expr = t.spaceId.equals(spaceId) &
                t.deletedAt.isNull() &
                t.currencyCode.upper().equals(
                  space.currencyCode.trim().toUpperCase(),
                ) &
                t.type.isIn([
                  TransactionType.expense.name,
                  TransactionType.poolOut.name,
                ]);
            if (!hasTotalBudget) {
              expr = expr &
                  t.occurredAt.isBiggerOrEqualValue(monthStartMs) &
                  t.occurredAt.isSmallerThanValue(monthEndMs);
            }
            return expr;
          }))
        .get();

    var totalAllCategories = 0;
    var monthlyAllCategories = 0;
    final totalByCategory = <String, int>{};
    final monthlyByCategory = <String, int>{};

    for (final tx in expenseRows) {
      totalAllCategories += tx.amountMinor;
      final catId = tx.categoryId;
      if (catId != null) {
        totalByCategory[catId] = (totalByCategory[catId] ?? 0) + tx.amountMinor;
      }

      if (tx.occurredAt >= monthStartMs && tx.occurredAt < monthEndMs) {
        monthlyAllCategories += tx.amountMinor;
        if (catId != null) {
          monthlyByCategory[catId] =
              (monthlyByCategory[catId] ?? 0) + tx.amountMinor;
        }
      }
    }

    return [
      for (final row in budgetRows)
        _buildBudgetWithSpent(
          _budgetFromRow(row),
          totalAllCategories: totalAllCategories,
          monthlyAllCategories: monthlyAllCategories,
          totalByCategory: totalByCategory,
          monthlyByCategory: monthlyByCategory,
        ),
    ];
  }

  BudgetWithSpent _buildBudgetWithSpent(
    Budget budget, {
    required int totalAllCategories,
    required int monthlyAllCategories,
    required Map<String, int> totalByCategory,
    required Map<String, int> monthlyByCategory,
  }) {
    final categoryId = budget.categoryId;
    final spentMinor = switch (budget.period) {
      BudgetPeriod.total =>
        categoryId == null ? totalAllCategories : (totalByCategory[categoryId] ?? 0),
      BudgetPeriod.monthly =>
        categoryId == null
            ? monthlyAllCategories
            : (monthlyByCategory[categoryId] ?? 0),
    };
    return BudgetWithSpent(budget: budget, spentMinor: spentMinor);
  }

  ({int startMs, int endMs}) _monthBoundsLocal(String monthKey) {
    final match = _monthKeyPattern.firstMatch(monthKey);
    if (match == null) {
      throw DomainValidationException(
        'Invalid monthKey format: $monthKey. Expected YYYY-MM.',
      );
    }
    final year = int.parse(match.group(1)!);
    final month = int.parse(match.group(2)!);
    if (month < 1 || month > 12) {
      throw DomainValidationException(
        'Invalid monthKey month: $monthKey. Expected 01..12.',
      );
    }
    final startMs = DateTime(year, month, 1).millisecondsSinceEpoch;
    final endMs = DateTime(year, month + 1, 1).millisecondsSinceEpoch;
    return (startMs: startMs, endMs: endMs);
  }

  SyncMetadata _syncFromBudget(BudgetDbRow row) => syncFromColumns(
        version: row.version,
        syncStatus: row.syncStatus,
        lastSyncedAt: row.lastSyncedAt,
        updatedByDeviceId: row.updatedByDeviceId,
        remoteId: row.remoteId,
        deletedAt: row.deletedAt,
        createdAt: row.createdAt,
        updatedAt: row.updatedAt,
      );

  Budget _budgetFromRow(BudgetDbRow row) {
    return Budget(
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
      sync: _syncFromBudget(row),
    );
  }

  BudgetsCompanion _budgetToCompanion(Budget budget) {
    return BudgetsCompanion(
      version: Value(budget.sync.version),
      syncStatus: Value(budget.sync.syncStatus.name),
      lastSyncedAt: Value(budget.sync.lastSyncedAt),
      updatedByDeviceId: Value(budget.sync.updatedByDeviceId),
      remoteId: Value(budget.sync.remoteId),
      deletedAt: Value(budget.sync.deletedAt),
      createdAt: Value(budget.sync.createdAt),
      updatedAt: Value(budget.sync.updatedAt),
      id: Value(budget.id),
      spaceId: Value(budget.spaceId),
      categoryId: Value(budget.categoryId),
      limitMinor: Value(budget.limitMinor),
      period: Value(budget.period.name),
      monthKey: Value(budget.monthKey),
    );
  }
}
