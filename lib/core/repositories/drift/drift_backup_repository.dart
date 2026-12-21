import 'dart:convert';

import 'package:collections/core/database/database.dart';
import 'package:collections/core/database/drift_device_identity_provider.dart';
import 'package:collections/core/database/seed.dart';
import 'package:collections/core/domain/exceptions.dart';
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/repositories/backup_repository.dart';
import 'package:collections/core/repositories/drift/drift_repo_helpers.dart';
import 'package:collections/core/sync/conflict_resolver.dart';
import 'package:collections/core/sync/device_identity_provider.dart';
import 'package:collections/core/sync/sync_outbox_writer.dart';
import 'package:collections/core/sync/sync_types.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart' show SqliteException;
import 'package:uuid/uuid.dart';

/// Drift-backed implementation of [BackupRepository] for full and per-space
/// JSON snapshot exports and transactional imports.
class DriftBackupRepository implements BackupRepository {
  static const int _sqliteChunkSize = 500;

  final AppDatabase _db;
  final DeviceIdentityProvider _deviceId;
  final ConflictResolver _conflictResolver;
  final SyncOutboxWriter _outboxWriter;
  final Uuid _uuid;

  DriftBackupRepository(
    this._db,
    this._deviceId, {
    ConflictResolver? conflictResolver,
    SyncOutboxWriter? outboxWriter,
    Uuid? uuid,
  }) : _conflictResolver = conflictResolver ?? const LastWriteWinsResolver(),
       _outboxWriter = outboxWriter ?? const NoOpSyncOutboxWriter(),
       _uuid = uuid ?? const Uuid();

  Iterable<List<T>> _chunk<T>(
    Iterable<T> items, [
    int size = _sqliteChunkSize,
  ]) sync* {
    final list = items is List<T> ? items : items.toList(growable: false);
    for (var i = 0; i < list.length; i += size) {
      final end = (i + size < list.length) ? i + size : list.length;
      yield list.sublist(i, end);
    }
  }

  Future<List<D>> _queryByIds<T extends Table, D>(
    TableInfo<T, D> table,
    Expression<String> Function(T t) idColumn,
    Iterable<String> ids, {
    Expression<bool> Function(T t)? extraWhere,
  }) async {
    final idList = ids.toList(growable: false);
    if (idList.isEmpty) return const [];
    final results = <D>[];
    for (final batch in _chunk(idList)) {
      final rows = await (_db.select(table)..where((t) {
            final inBatch = idColumn(t).isIn(batch);
            return extraWhere == null ? inBatch : (extraWhere(t) & inBatch);
          }))
          .get();
      results.addAll(rows);
    }
    return results;
  }

  @override
  Future<ExportSnapshot> exportSnapshot({List<String>? spaceIds}) async {
    final exportedAtMs = nowEpochMs();
    final deviceId = await _deviceId.getDeviceId();

    final filterSet = spaceIds?.toSet();
    if (filterSet != null && filterSet.isEmpty) {
      return ExportSnapshot(
        exportedAtMs: exportedAtMs,
        deviceId: deviceId,
      );
    }

    return _db.transaction(() async {
      final spaceRows =
          filterSet == null
              ? await (_db.select(_db.spaces)
                    ..where((t) => t.deletedAt.isNull()))
                  .get()
              : await _queryByIds(
                _db.spaces,
                (t) => t.id,
                filterSet,
                extraWhere: (t) => t.deletedAt.isNull(),
              );

      final activeSpaceIds = {for (final row in spaceRows) row.id};
      if (filterSet != null && activeSpaceIds.isEmpty) {
        return ExportSnapshot(
          exportedAtMs: exportedAtMs,
          deviceId: deviceId,
        );
      }

      final spaceIdList = activeSpaceIds.toList(growable: false);

      final memberRows = await _queryByIds(
        _db.spaceMembers,
        (t) => t.spaceId,
        spaceIdList,
        extraWhere: (t) => t.deletedAt.isNull(),
      );

      final txRows = await _queryByIds(
        _db.transactions,
        (t) => t.spaceId,
        spaceIdList,
        extraWhere: (t) => t.deletedAt.isNull(),
      );
      final txIds = [for (final row in txRows) row.id];

      final paymentRows = await _queryByIds(
        _db.transactionPayments,
        (t) => t.transactionId,
        txIds,
        extraWhere: (t) => t.deletedAt.isNull(),
      );

      final splitRows = await _queryByIds(
        _db.transactionSplits,
        (t) => t.transactionId,
        txIds,
        extraWhere: (t) => t.deletedAt.isNull(),
      );

      final settlementRows = await _queryByIds(
        _db.settlements,
        (t) => t.spaceId,
        spaceIdList,
        extraWhere: (t) => t.deletedAt.isNull(),
      );

      final activePlanItemRows = await _queryByIds(
        _db.planItems,
        (t) => t.spaceId,
        spaceIdList,
        extraWhere: (t) => t.deletedAt.isNull(),
      );

      // Include any soft-deleted plan items within the exported spaces that
      // are still referenced by active transactions so restoring never leaves
      // dangling FKs or pulls in cross-space plan items.
      final activePlanItemIds = {for (final row in activePlanItemRows) row.id};
      final missingPlanItemIds = {
        for (final tx in txRows)
          if (tx.planItemId != null &&
              !activePlanItemIds.contains(tx.planItemId))
            tx.planItemId!,
      };
      final candidateTombstonedPlanItems = await _queryByIds(
        _db.planItems,
        (t) => t.id,
        missingPlanItemIds,
      );
      final tombstonedReferencedPlanItems = [
        for (final row in candidateTombstonedPlanItems)
          if (activeSpaceIds.contains(row.spaceId)) row,
      ];
      final planItemRows = [
        ...activePlanItemRows,
        ...tombstonedReferencedPlanItems,
      ];
      final exportedPlanItemIds = {for (final row in planItemRows) row.id};

      final budgetRows = await _queryByIds(
        _db.budgets,
        (t) => t.spaceId,
        spaceIdList,
        extraWhere: (t) => t.deletedAt.isNull(),
      );

      final sheetColRows = await _queryByIds(
        _db.sheetColumns,
        (t) => t.spaceId,
        spaceIdList,
        extraWhere: (t) => t.deletedAt.isNull(),
      );
      final colIds = [for (final row in sheetColRows) row.id];

      final sheetRowRows = await _queryByIds(
        _db.sheetRows,
        (t) => t.spaceId,
        spaceIdList,
        extraWhere: (t) => t.deletedAt.isNull(),
      );
      final rowIds = [for (final row in sheetRowRows) row.id];

      final sheetCellRows = <SheetCellDbRow>[];
      if (rowIds.isNotEmpty && colIds.isNotEmpty) {
        const halfChunk = _sqliteChunkSize ~/ 2;
        for (final rowBatch in _chunk(rowIds, halfChunk)) {
          for (final colBatch in _chunk(colIds, halfChunk)) {
            final rows = await (_db.select(_db.sheetCells)..where(
                  (t) =>
                      t.deletedAt.isNull() &
                      t.rowId.isIn(rowBatch) &
                      t.columnId.isIn(colBatch),
                ))
                .get();
            sheetCellRows.addAll(rows);
          }
        }
      }

      final referencedPeopleIds = <String>{
        for (final m in memberRows) m.personId,
        for (final p in paymentRows) p.personId,
        for (final s in splitRows) s.personId,
        for (final s in settlementRows) s.fromPersonId,
        for (final s in settlementRows) s.toPersonId,
        for (final item in planItemRows)
          if (item.ownerPersonId != null) item.ownerPersonId!,
        for (final row in sheetRowRows)
          if (row.personId != null) row.personId!,
      };
      final referencedCategoryIds = <String>{
        for (final tx in txRows)
          if (tx.categoryId != null) tx.categoryId!,
        for (final item in planItemRows)
          if (item.categoryId != null) item.categoryId!,
        for (final budget in budgetRows)
          if (budget.categoryId != null) budget.categoryId!,
      };

      final List<PersonDbRow> peopleRows;
      final List<CategoryDbRow> categoryRows;
      if (filterSet == null) {
        final activePeople =
            await (_db.select(_db.people)..where((t) => t.deletedAt.isNull()))
                .get();
        final activePeopleIds = {for (final p in activePeople) p.id};
        final missingPeopleIds = referencedPeopleIds.difference(
          activePeopleIds,
        );
        final tombstonedPeople = await _queryByIds(
          _db.people,
          (t) => t.id,
          missingPeopleIds,
        );
        peopleRows = [...activePeople, ...tombstonedPeople];

        final activeCategories =
            await (_db.select(_db.categories)
                  ..where((t) => t.deletedAt.isNull()))
                .get();
        final activeCategoryIds = {for (final c in activeCategories) c.id};
        final missingCategoryIds = referencedCategoryIds.difference(
          activeCategoryIds,
        );
        final tombstonedCategories = await _queryByIds(
          _db.categories,
          (t) => t.id,
          missingCategoryIds,
        );
        categoryRows = [...activeCategories, ...tombstonedCategories];
      } else {
        peopleRows = await _queryByIds(
          _db.people,
          (t) => t.id,
          referencedPeopleIds,
        );
        categoryRows = await _queryByIds(
          _db.categories,
          (t) => t.id,
          referencedCategoryIds,
        );
      }

      // Clear any cross-space planItemId not included in the exported spaces.
      final exportedTransactions = [
        for (final row in txRows)
          (() {
            final tx = _transactionFromRow(row);
            if (tx.planItemId != null &&
                !exportedPlanItemIds.contains(tx.planItemId)) {
              return tx.copyWith(planItemId: null);
            }
            return tx;
          })(),
      ];

      return ExportSnapshot(
        version: '2.0.0',
        schemaVersion: 2,
        exportedAtMs: exportedAtMs,
        deviceId: deviceId,
        spaces: [for (final row in spaceRows) _spaceFromRow(row)],
        people: [for (final row in peopleRows) _personFromRow(row)],
        spaceMembers: [for (final row in memberRows) _spaceMemberFromRow(row)],
        categories: [for (final row in categoryRows) _categoryFromRow(row)],
        transactions: exportedTransactions,
        payments: [for (final row in paymentRows) _paymentFromRow(row)],
        splits: [for (final row in splitRows) _splitFromRow(row)],
        settlements: [for (final row in settlementRows) _settlementFromRow(row)],
        planItems: [for (final row in planItemRows) _planItemFromRow(row)],
        budgets: [for (final row in budgetRows) _budgetFromRow(row)],
        sheetColumns: [for (final row in sheetColRows) _columnFromRow(row)],
        sheetRows: [for (final row in sheetRowRows) _sheetRowFromRow(row)],
        sheetCells: [for (final row in sheetCellRows) _cellFromRow(row)],
      );
    });
  }

  static String _normalizeCurrency(String code) {
    final normalized = code.trim().toUpperCase();
    return normalized.isEmpty ? 'INR' : normalized;
  }

  void _validateSnapshot(ExportSnapshot snapshot) {
    void requireId(String value, String label) {
      if (value.trim().isEmpty) {
        throw DomainValidationException('Backup contains an empty $label.');
      }
    }

    final spaceCurrencyById = <String, String>{};
    for (final s in snapshot.spaces) {
      requireId(s.id, 'space ID');
      spaceCurrencyById[s.id] = _normalizeCurrency(s.currencyCode);
    }
    for (final p in snapshot.people) {
      requireId(p.id, 'person ID');
    }
    for (final c in snapshot.categories) {
      requireId(c.id, 'category ID');
    }
    for (final m in snapshot.spaceMembers) {
      requireId(m.id, 'space member ID');
      requireId(m.spaceId, 'space member spaceId');
      requireId(m.personId, 'space member personId');
    }

    final planItemSpaceById = <String, String>{};
    for (final item in snapshot.planItems) {
      requireId(item.id, 'plan item ID');
      requireId(item.spaceId, 'plan item spaceId');
      if (item.estimatedMinor < 0) {
        throw DomainValidationException(
          'Plan item "${item.id}" has a negative estimatedMinor.',
        );
      }
      planItemSpaceById[item.id] = item.spaceId;
    }

    for (final tx in snapshot.transactions) {
      requireId(tx.id, 'transaction ID');
      requireId(tx.spaceId, 'transaction spaceId');
      if (tx.amountMinor < 0) {
        throw DomainValidationException(
          'Transaction "${tx.id}" has a negative amountMinor.',
        );
      }
      final spaceCurrency = spaceCurrencyById[tx.spaceId];
      if (spaceCurrency != null &&
          _normalizeCurrency(tx.currencyCode) != spaceCurrency) {
        throw DomainValidationException(
          'Transaction "${tx.id}" currency "${_normalizeCurrency(tx.currencyCode)}" '
          'does not match space "${tx.spaceId}" currency "$spaceCurrency".',
        );
      }
      if (tx.planItemId != null) {
        final planSpaceId = planItemSpaceById[tx.planItemId!];
        if (planSpaceId != null && planSpaceId != tx.spaceId) {
          throw DomainValidationException(
            'Transaction "${tx.id}" references plan item "${tx.planItemId}" '
            'from a different space.',
          );
        }
      }
    }

    for (final pay in snapshot.payments) {
      requireId(pay.id, 'payment ID');
      requireId(pay.transactionId, 'payment transactionId');
      requireId(pay.personId, 'payment personId');
      if (pay.amountMinor < 0) {
        throw DomainValidationException(
          'Payment "${pay.id}" has a negative amountMinor.',
        );
      }
    }

    for (final split in snapshot.splits) {
      requireId(split.id, 'split ID');
      requireId(split.transactionId, 'split transactionId');
      requireId(split.personId, 'split personId');
      if (split.shareMinor < 0) {
        throw DomainValidationException(
          'Split "${split.id}" has a negative shareMinor.',
        );
      }
    }

    for (final settlement in snapshot.settlements) {
      requireId(settlement.id, 'settlement ID');
      requireId(settlement.spaceId, 'settlement spaceId');
      requireId(settlement.fromPersonId, 'settlement fromPersonId');
      requireId(settlement.toPersonId, 'settlement toPersonId');
      if (settlement.amountMinor < 0) {
        throw DomainValidationException(
          'Settlement "${settlement.id}" has a negative amountMinor.',
        );
      }
      if (settlement.fromPersonId == settlement.toPersonId) {
        throw DomainValidationException(
          'Settlement "${settlement.id}" cannot be self-to-self.',
        );
      }
    }

    for (final budget in snapshot.budgets) {
      requireId(budget.id, 'budget ID');
      requireId(budget.spaceId, 'budget spaceId');
      if (budget.limitMinor < 0) {
        throw DomainValidationException(
          'Budget "${budget.id}" has a negative limitMinor.',
        );
      }
    }

    final colSpaceById = <String, String>{};
    for (final col in snapshot.sheetColumns) {
      requireId(col.id, 'sheet column ID');
      requireId(col.spaceId, 'sheet column spaceId');
      colSpaceById[col.id] = col.spaceId;
    }

    final rowSpaceById = <String, String>{};
    for (final row in snapshot.sheetRows) {
      requireId(row.id, 'sheet row ID');
      requireId(row.spaceId, 'sheet row spaceId');
      rowSpaceById[row.id] = row.spaceId;
    }

    for (final cell in snapshot.sheetCells) {
      requireId(cell.id, 'sheet cell ID');
      requireId(cell.rowId, 'sheet cell rowId');
      requireId(cell.columnId, 'sheet cell columnId');
      final rowSpace = rowSpaceById[cell.rowId];
      final colSpace = colSpaceById[cell.columnId];
      if (rowSpace != null && colSpace != null && rowSpace != colSpace) {
        throw DomainValidationException(
          'Sheet cell "${cell.id}" references a row and column from '
          'different spaces.',
        );
      }
    }
  }

  bool _incomingWins({
    required BackupImportMode mode,
    required SyncMetadata incoming,
    required int existingVersion,
    required String existingSyncStatus,
    required int? existingLastSyncedAt,
    required String? existingUpdatedByDeviceId,
    required String? existingRemoteId,
    required int? existingDeletedAt,
    required int existingCreatedAt,
    required int existingUpdatedAt,
  }) {
    if (mode != BackupImportMode.merge) return true;
    final localMeta = syncFromColumns(
      version: existingVersion,
      syncStatus: existingSyncStatus,
      lastSyncedAt: existingLastSyncedAt,
      updatedByDeviceId: existingUpdatedByDeviceId,
      remoteId: existingRemoteId,
      deletedAt: existingDeletedAt,
      createdAt: existingCreatedAt,
      updatedAt: existingUpdatedAt,
    );
    return _conflictResolver.resolve(local: localMeta, remote: incoming) ==
        ConflictWinner.remote;
  }

  @override
  Future<BackupImportSummary> importSnapshot(
    ExportSnapshot snapshot, {
    BackupImportMode mode = BackupImportMode.merge,
    String sourceVersion = '2.0.0',
  }) async {
    _validateSnapshot(snapshot);
    final now = nowEpochMs();

    // SQLite ignores PRAGMA foreign_keys = OFF inside an active transaction,
    // so toggle it around the transaction for replaceAll and always restore in
    // finally. PRAGMA foreign_key_check still runs inside the transaction so
    // any integrity error rolls back atomically.
    if (mode == BackupImportMode.replaceAll) {
      await _db.customStatement('PRAGMA foreign_keys = OFF;');
    }

    try {
      return await _db.transaction(() async {
        if (mode == BackupImportMode.replaceAll) {
          await _clearAllDomainTables();
        }

        // Resolve local self person & default personal space (in replaceAll,
        // tables are empty so both will be null until restored or re-seeded).
        var localSelf =
            await (_db.select(_db.people)..where(
                  (t) => t.isSelf.equals(true) & t.deletedAt.isNull(),
                ))
                .getSingleOrNull();
        var localDefaultPersonal =
            await (_db.select(_db.spaces)..where(
                  (t) =>
                      t.isDefaultPersonal.equals(true) & t.deletedAt.isNull(),
                ))
                .getSingleOrNull();

        if (mode == BackupImportMode.merge && localSelf == null) {
          await seedInitialData(_db, nowMs: now);
          localSelf =
              await (_db.select(_db.people)..where(
                    (t) => t.isSelf.equals(true) & t.deletedAt.isNull(),
                  ))
                  .getSingleOrNull();
          localDefaultPersonal =
              await (_db.select(_db.spaces)..where(
                    (t) =>
                        t.isDefaultPersonal.equals(true) & t.deletedAt.isNull(),
                  ))
                  .getSingleOrNull();
        }

        // 1. Categories (respect LWW on merge)
        for (final category in snapshot.categories) {
          if (mode == BackupImportMode.merge) {
            final existing =
                await (_db.select(_db.categories)
                      ..where((t) => t.id.equals(category.id)))
                    .getSingleOrNull();
            if (existing != null &&
                !_incomingWins(
                  mode: mode,
                  incoming: category.sync,
                  existingVersion: existing.version,
                  existingSyncStatus: existing.syncStatus,
                  existingLastSyncedAt: existing.lastSyncedAt,
                  existingUpdatedByDeviceId: existing.updatedByDeviceId,
                  existingRemoteId: existing.remoteId,
                  existingDeletedAt: existing.deletedAt,
                  existingCreatedAt: existing.createdAt,
                  existingUpdatedAt: existing.updatedAt,
                )) {
              continue;
            }
          }
          await _db
              .into(_db.categories)
              .insertOnConflictUpdate(_categoryToCompanion(category));
        }

        // 2. People (with single-active-self protection, ID remapping, LWW)
        final personIdMap = <String, String>{};
        String? chosenSelfId = localSelf?.id;

        if (mode == BackupImportMode.replaceAll && chosenSelfId == null) {
          final activeSelfCandidates = [
            for (final p in snapshot.people)
              if (p.isSelf && p.sync.deletedAt == null) p,
          ];
          if (activeSelfCandidates.isNotEmpty) {
            chosenSelfId =
                activeSelfCandidates
                    .firstWhere(
                      (p) => p.id == selfPersonId,
                      orElse: () => activeSelfCandidates.first,
                    )
                    .id;
          }
        }

        for (final person in snapshot.people) {
          final isActiveSelf = person.isSelf && person.sync.deletedAt == null;
          if (mode == BackupImportMode.merge && localSelf != null) {
            // Preserve local self profile fields on merge; never overwrite or
            // demote localSelf with an incoming record.
            if (person.id == localSelf.id) {
              continue;
            }
            if (isActiveSelf) {
              personIdMap[person.id] = localSelf.id;
              continue;
            }
          }

          if (mode == BackupImportMode.merge) {
            final existing =
                await (_db.select(_db.people)
                      ..where((t) => t.id.equals(person.id)))
                    .getSingleOrNull();
            if (existing != null &&
                !_incomingWins(
                  mode: mode,
                  incoming: person.sync,
                  existingVersion: existing.version,
                  existingSyncStatus: existing.syncStatus,
                  existingLastSyncedAt: existing.lastSyncedAt,
                  existingUpdatedByDeviceId: existing.updatedByDeviceId,
                  existingRemoteId: existing.remoteId,
                  existingDeletedAt: existing.deletedAt,
                  existingCreatedAt: existing.createdAt,
                  existingUpdatedAt: existing.updatedAt,
                )) {
              continue;
            }
          }

          final effectiveIsSelf =
              isActiveSelf && person.id == chosenSelfId;
          final effectivePerson =
              person.isSelf == effectiveIsSelf
                  ? person
                  : person.copyWith(isSelf: effectiveIsSelf);

          await _db
              .into(_db.people)
              .insertOnConflictUpdate(_personToCompanion(effectivePerson));
        }

        String remapPersonId(String id) => personIdMap[id] ?? id;
        String? remapNullablePersonId(String? id) =>
            id == null ? null : (personIdMap[id] ?? id);

        // 3. Spaces (with single-active-default-personal protection & LWW)
        String? chosenDefaultPersonalId = localDefaultPersonal?.id;
        if (mode == BackupImportMode.replaceAll &&
            chosenDefaultPersonalId == null) {
          final candidates = [
            for (final s in snapshot.spaces)
              if (s.isDefaultPersonal && s.sync.deletedAt == null) s,
          ];
          if (candidates.isNotEmpty) {
            chosenDefaultPersonalId =
                candidates
                    .firstWhere(
                      (s) => s.id == defaultPersonalSpaceId,
                      orElse: () => candidates.first,
                    )
                    .id;
          }
        }

        bool hasIncomingChildRecords(String spaceId) {
          return snapshot.transactions.any((t) => t.spaceId == spaceId) ||
              snapshot.settlements.any((s) => s.spaceId == spaceId) ||
              snapshot.planItems.any((p) => p.spaceId == spaceId) ||
              snapshot.budgets.any((b) => b.spaceId == spaceId) ||
              snapshot.sheetColumns.any((c) => c.spaceId == spaceId) ||
              snapshot.sheetRows.any((r) => r.spaceId == spaceId);
        }

        final incomingSheetRowSpaceById = <String, String>{
          for (final row in snapshot.sheetRows) row.id: row.spaceId,
        };
        bool hasIncomingMonetaryData(String spaceId) {
          return snapshot.transactions.any((t) => t.spaceId == spaceId) ||
              snapshot.settlements.any((s) => s.spaceId == spaceId) ||
              snapshot.planItems.any((p) => p.spaceId == spaceId) ||
              snapshot.budgets.any((b) => b.spaceId == spaceId) ||
              snapshot.sheetCells.any(
                (c) => incomingSheetRowSpaceById[c.rowId] == spaceId,
              );
        }

        int? normalizeTarget(int? t) => (t != null && t > 0) ? t : null;

        // Pre-merge local payment-input snapshot for source-vs-merged sheet
        // paymentStatus reconciliation.
        final touchedSheetSpaceIds = <String>{};
        final localTargetBeforeBySpaceId = <String, int?>{};
        final localSummedColIdsBefore = <String>{};
        final localRowSumBeforeByRowId = <String, int>{};
        final incomingWonRowIds = <String>{};

        if (mode == BackupImportMode.merge &&
            (snapshot.spaces.isNotEmpty ||
                snapshot.sheetColumns.isNotEmpty ||
                snapshot.sheetRows.isNotEmpty ||
                snapshot.sheetCells.isNotEmpty)) {
          final candidateSpaceIds = <String>{};
          for (final s in snapshot.spaces) {
            candidateSpaceIds.add(s.id);
            if (localDefaultPersonal != null &&
                s.id == localDefaultPersonal.id) {
              final incomingCurrency = _normalizeCurrency(s.currencyCode);
              final localCurrency = _normalizeCurrency(
                localDefaultPersonal.currencyCode,
              );
              if (incomingCurrency != localCurrency) {
                candidateSpaceIds.add(
                  '${s.id}_imported_${incomingCurrency.toLowerCase()}',
                );
              }
            }
          }
          for (final c in snapshot.sheetColumns) {
            candidateSpaceIds.add(c.spaceId);
          }
          for (final r in snapshot.sheetRows) {
            candidateSpaceIds.add(r.spaceId);
          }

          if (snapshot.sheetCells.isNotEmpty) {
            final snapshotRowIds = {
              for (final r in snapshot.sheetRows) r.id,
            };
            final cellOnlyRowIds = {
              for (final cell in snapshot.sheetCells)
                if (!snapshotRowIds.contains(cell.rowId)) cell.rowId,
            };
            if (cellOnlyRowIds.isNotEmpty) {
              final cellOnlyRows = await _queryByIds(
                _db.sheetRows,
                (t) => t.id,
                cellOnlyRowIds,
              );
              for (final row in cellOnlyRows) {
                candidateSpaceIds.add(row.spaceId);
                touchedSheetSpaceIds.add(row.spaceId);
              }
            }
          }

          if (candidateSpaceIds.isNotEmpty) {
            final localSpacesBefore = await _queryByIds(
              _db.spaces,
              (t) => t.id,
              candidateSpaceIds,
            );
            for (final spaceRow in localSpacesBefore) {
              localTargetBeforeBySpaceId[spaceRow.id] = normalizeTarget(
                spaceRow.perMemberTargetMinor,
              );
            }
            if (localTargetBeforeBySpaceId.isNotEmpty) {
              final existingSpaceIds =
                  localTargetBeforeBySpaceId.keys.toSet();
              final localColsBefore = await _queryByIds(
                _db.sheetColumns,
                (t) => t.spaceId,
                existingSpaceIds,
                extraWhere:
                    (t) =>
                        t.deletedAt.isNull() &
                        t.type.equals(SheetColumnType.currency.name) &
                        t.isSummed.equals(true),
              );
              for (final col in localColsBefore) {
                localSummedColIdsBefore.add(col.id);
              }
              localRowSumBeforeByRowId.addAll(
                await _querySummedRowTotalsBySpaceIds(existingSpaceIds),
              );
            }
          }
        }

        final spaceIdMap = <String, String>{};
        final importedEffectiveSpaces = <Space>[];
        for (final space in snapshot.spaces) {
          var candidateSpace = space;

          // Preserve local default Personal space settings on merge; never
          // overwrite its currencyCode/title/enabledModules or delete it.
          // If the incoming default Personal space uses a different currency
          // and has child records, remap it to a deterministic non-default
          // space so currencies are never silently mixed.
          if (mode == BackupImportMode.merge &&
              localDefaultPersonal != null &&
              space.id == localDefaultPersonal.id) {
            final incomingCurrency = _normalizeCurrency(space.currencyCode);
            final localCurrency = _normalizeCurrency(
              localDefaultPersonal.currencyCode,
            );
            if (incomingCurrency == localCurrency) {
              continue;
            }
            if (!hasIncomingChildRecords(space.id)) {
              continue;
            }
            final remappedId =
                '${space.id}_imported_${incomingCurrency.toLowerCase()}';
            final suffix = ' ($incomingCurrency)';
            final remappedTitle =
                space.title.endsWith(suffix)
                    ? space.title
                    : '${space.title}$suffix';
            spaceIdMap[space.id] = remappedId;
            candidateSpace = space.copyWith(
              id: remappedId,
              title: remappedTitle,
              isDefaultPersonal: false,
            );
          }

          final isCandidateActiveDefault =
              candidateSpace.isDefaultPersonal &&
              candidateSpace.sync.deletedAt == null;
          if (isCandidateActiveDefault && chosenDefaultPersonalId == null) {
            chosenDefaultPersonalId = candidateSpace.id;
          }
          final effectiveIsDefault =
              isCandidateActiveDefault &&
              candidateSpace.id == chosenDefaultPersonalId;
          final effectiveSpace =
              candidateSpace.isDefaultPersonal == effectiveIsDefault
                  ? candidateSpace
                  : candidateSpace.copyWith(
                      isDefaultPersonal: effectiveIsDefault,
                    );

          if (mode == BackupImportMode.merge) {
            touchedSheetSpaceIds.add(effectiveSpace.id);
            final existing =
                await (_db.select(_db.spaces)
                      ..where((t) => t.id.equals(effectiveSpace.id)))
                    .getSingleOrNull();
            if (existing != null) {
              final existingCurrency = _normalizeCurrency(
                existing.currencyCode,
              );
              final incomingCurrency = _normalizeCurrency(
                effectiveSpace.currencyCode,
              );
              final incomingWins = _incomingWins(
                mode: mode,
                incoming: effectiveSpace.sync,
                existingVersion: existing.version,
                existingSyncStatus: existing.syncStatus,
                existingLastSyncedAt: existing.lastSyncedAt,
                existingUpdatedByDeviceId: existing.updatedByDeviceId,
                existingRemoteId: existing.remoteId,
                existingDeletedAt: existing.deletedAt,
                existingCreatedAt: existing.createdAt,
                existingUpdatedAt: existing.updatedAt,
              );
              if (existingCurrency != incomingCurrency) {
                final hasLocalMonetary = await _spaceHasLocalMonetaryData(
                  existing.id,
                );
                if (hasLocalMonetary) {
                  throw DomainValidationException(
                    'Cannot merge space "${effectiveSpace.title}" '
                    '($incomingCurrency) into existing space with currency '
                    '$existingCurrency.',
                  );
                }
                if (!incomingWins) {
                  if (hasIncomingMonetaryData(space.id)) {
                    throw DomainValidationException(
                      'Cannot merge space "${effectiveSpace.title}" '
                      '($incomingCurrency) into existing space with currency '
                      '$existingCurrency.',
                    );
                  }
                  continue;
                }
              } else if (!incomingWins) {
                continue;
              }
            }
          }

          importedEffectiveSpaces.add(effectiveSpace);
          await _db
              .into(_db.spaces)
              .insertOnConflictUpdate(_spaceToCompanion(effectiveSpace));
        }

        String remapSpaceId(String id) => spaceIdMap[id] ?? id;

        // Ensure self and default personal space rows exist before importing
        // spaceMembers, but defer seedInitialData / owner membership ensure
        // until after spaceMembers to avoid PK collision on member_personal_self.
        final resolvedSelfId = await _ensureActiveSelfId(now);
        final resolvedDefaultPersonalId =
            await _ensureActiveDefaultPersonalSpaceRow(now);

        // 4. SpaceMembers (handle UNIQUE(space_id, person_id) cleanly & LWW)
        for (final member in snapshot.spaceMembers) {
          final remappedSpaceId = remapSpaceId(member.spaceId);
          final remappedPersonId = remapPersonId(member.personId);
          var remappedMemberId = member.id;
          if (spaceIdMap.containsKey(member.spaceId)) {
            final conflictingMember =
                await (_db.select(_db.spaceMembers)
                      ..where((t) => t.id.equals(member.id)))
                    .getSingleOrNull();
            if (member.id == 'member_personal_self' ||
                (conflictingMember != null &&
                    conflictingMember.spaceId != remappedSpaceId)) {
              remappedMemberId = 'member_${remappedSpaceId}_$remappedPersonId';
            }
          }
          final remapped = member.copyWith(
            id: remappedMemberId,
            spaceId: remappedSpaceId,
            personId: remappedPersonId,
          );
          await _upsertSpaceMember(remapped, mode: mode);
        }

        // Now ensure baseline seed invariants and owner membership on default
        // personal space without colliding with imported spaceMembers.
        await seedInitialData(_db, nowMs: now);
        await _ensureOwnerMembership(
          spaceId: resolvedDefaultPersonalId,
          personId: resolvedSelfId,
          now: now,
          preferredId: 'member_personal_self',
        );

        // Ensure self is an active member of every active non-default imported
        // space (including demoted foreign personal spaces).
        for (final space in importedEffectiveSpaces) {
          if (space.sync.deletedAt != null || space.isDefaultPersonal) {
            continue;
          }
          await _ensureOwnerMembership(
            spaceId: space.id,
            personId: resolvedSelfId,
            now: now,
            preferredId: 'member_${space.id}_self',
            joinedAtMs: space.dateMs,
            createdAtMs: space.sync.createdAt,
            updatedAtMs: space.sync.updatedAt,
          );
        }

        // 5. PlanItems (before transactions due to planItemId FK)
        for (final item in snapshot.planItems) {
          final remapped = item.copyWith(
            spaceId: remapSpaceId(item.spaceId),
            ownerPersonId: remapNullablePersonId(item.ownerPersonId),
          );
          if (mode == BackupImportMode.merge) {
            final existing =
                await (_db.select(_db.planItems)
                      ..where((t) => t.id.equals(remapped.id)))
                    .getSingleOrNull();
            if (existing != null &&
                !_incomingWins(
                  mode: mode,
                  incoming: remapped.sync,
                  existingVersion: existing.version,
                  existingSyncStatus: existing.syncStatus,
                  existingLastSyncedAt: existing.lastSyncedAt,
                  existingUpdatedByDeviceId: existing.updatedByDeviceId,
                  existingRemoteId: existing.remoteId,
                  existingDeletedAt: existing.deletedAt,
                  existingCreatedAt: existing.createdAt,
                  existingUpdatedAt: existing.updatedAt,
                )) {
              continue;
            }
          }
          await _db
              .into(_db.planItems)
              .insertOnConflictUpdate(_planItemToCompanion(remapped));
        }

        // 6. Transactions (track winners for child reconciliation)
        final spaceCurrencyCache = <String, String>{};
        final snapshotTxIds = <String>{
          for (final tx in snapshot.transactions) tx.id,
        };
        final wonTxIds = <String>{};
        for (final tx in snapshot.transactions) {
          final remapped = tx.copyWith(spaceId: remapSpaceId(tx.spaceId));
          if (mode == BackupImportMode.merge) {
            var targetSpaceCurrency = spaceCurrencyCache[remapped.spaceId];
            if (targetSpaceCurrency == null) {
              final spaceRow =
                  await (_db.select(_db.spaces)
                        ..where((t) => t.id.equals(remapped.spaceId)))
                      .getSingleOrNull();
              if (spaceRow != null) {
                targetSpaceCurrency = _normalizeCurrency(spaceRow.currencyCode);
                spaceCurrencyCache[remapped.spaceId] = targetSpaceCurrency;
              }
            }
            if (targetSpaceCurrency != null &&
                _normalizeCurrency(remapped.currencyCode) !=
                    targetSpaceCurrency) {
              throw DomainValidationException(
                'Transaction "${remapped.id}" currency '
                '"${_normalizeCurrency(remapped.currencyCode)}" does not match '
                'target space "${remapped.spaceId}" currency '
                '"$targetSpaceCurrency".',
              );
            }
          }
          if (mode == BackupImportMode.merge) {
            final existing =
                await (_db.select(_db.transactions)
                      ..where((t) => t.id.equals(remapped.id)))
                    .getSingleOrNull();
            if (existing != null &&
                !_incomingWins(
                  mode: mode,
                  incoming: remapped.sync,
                  existingVersion: existing.version,
                  existingSyncStatus: existing.syncStatus,
                  existingLastSyncedAt: existing.lastSyncedAt,
                  existingUpdatedByDeviceId: existing.updatedByDeviceId,
                  existingRemoteId: existing.remoteId,
                  existingDeletedAt: existing.deletedAt,
                  existingCreatedAt: existing.createdAt,
                  existingUpdatedAt: existing.updatedAt,
                )) {
              continue;
            }
          }
          wonTxIds.add(remapped.id);
          await _db
              .into(_db.transactions)
              .insertOnConflictUpdate(_transactionToCompanion(remapped));
        }

        // 7. TransactionPayments (reconcile obsolete rows for winning txs)
        final incomingPaymentIdsByTx = <String, Set<String>>{};
        for (final payment in snapshot.payments) {
          incomingPaymentIdsByTx
              .putIfAbsent(payment.transactionId, () => <String>{})
              .add(payment.id);
        }
        if (mode == BackupImportMode.merge) {
          for (final txId in wonTxIds) {
            final keepIds = incomingPaymentIdsByTx[txId] ?? const <String>{};
            if (keepIds.isEmpty) {
              await (_db.delete(_db.transactionPayments)
                    ..where((t) => t.transactionId.equals(txId)))
                  .go();
            } else {
              await (_db.delete(_db.transactionPayments)..where(
                    (t) =>
                        t.transactionId.equals(txId) & t.id.isNotIn(keepIds),
                  ))
                  .go();
            }
          }
        }
        for (final payment in snapshot.payments) {
          if (mode == BackupImportMode.merge &&
              !wonTxIds.contains(payment.transactionId)) {
            if (snapshotTxIds.contains(payment.transactionId)) {
              continue;
            }
            final existing =
                await (_db.select(_db.transactionPayments)
                      ..where((t) => t.id.equals(payment.id)))
                    .getSingleOrNull();
            if (existing != null &&
                !_incomingWins(
                  mode: mode,
                  incoming: payment.sync,
                  existingVersion: existing.version,
                  existingSyncStatus: existing.syncStatus,
                  existingLastSyncedAt: existing.lastSyncedAt,
                  existingUpdatedByDeviceId: existing.updatedByDeviceId,
                  existingRemoteId: existing.remoteId,
                  existingDeletedAt: existing.deletedAt,
                  existingCreatedAt: existing.createdAt,
                  existingUpdatedAt: existing.updatedAt,
                )) {
              continue;
            }
          }
          final remapped = payment.copyWith(
            personId: remapPersonId(payment.personId),
          );
          await _db
              .into(_db.transactionPayments)
              .insertOnConflictUpdate(_paymentToCompanion(remapped));
        }

        // 8. TransactionSplits (reconcile obsolete rows for winning txs)
        final incomingSplitIdsByTx = <String, Set<String>>{};
        for (final split in snapshot.splits) {
          incomingSplitIdsByTx
              .putIfAbsent(split.transactionId, () => <String>{})
              .add(split.id);
        }
        if (mode == BackupImportMode.merge) {
          for (final txId in wonTxIds) {
            final keepIds = incomingSplitIdsByTx[txId] ?? const <String>{};
            if (keepIds.isEmpty) {
              await (_db.delete(_db.transactionSplits)
                    ..where((t) => t.transactionId.equals(txId)))
                  .go();
            } else {
              await (_db.delete(_db.transactionSplits)..where(
                    (t) =>
                        t.transactionId.equals(txId) & t.id.isNotIn(keepIds),
                  ))
                  .go();
            }
          }
        }
        for (final split in snapshot.splits) {
          if (mode == BackupImportMode.merge &&
              !wonTxIds.contains(split.transactionId)) {
            if (snapshotTxIds.contains(split.transactionId)) {
              continue;
            }
            final existing =
                await (_db.select(_db.transactionSplits)
                      ..where((t) => t.id.equals(split.id)))
                    .getSingleOrNull();
            if (existing != null &&
                !_incomingWins(
                  mode: mode,
                  incoming: split.sync,
                  existingVersion: existing.version,
                  existingSyncStatus: existing.syncStatus,
                  existingLastSyncedAt: existing.lastSyncedAt,
                  existingUpdatedByDeviceId: existing.updatedByDeviceId,
                  existingRemoteId: existing.remoteId,
                  existingDeletedAt: existing.deletedAt,
                  existingCreatedAt: existing.createdAt,
                  existingUpdatedAt: existing.updatedAt,
                )) {
              continue;
            }
          }
          final remapped = split.copyWith(
            personId: remapPersonId(split.personId),
          );
          await _db
              .into(_db.transactionSplits)
              .insertOnConflictUpdate(_splitToCompanion(remapped));
        }

        // 9. Settlements (skip if remapping collapsed both ends to same person)
        for (final settlement in snapshot.settlements) {
          final remappedFrom = remapPersonId(settlement.fromPersonId);
          final remappedTo = remapPersonId(settlement.toPersonId);
          if (remappedFrom == remappedTo) {
            continue;
          }
          final remapped = settlement.copyWith(
            spaceId: remapSpaceId(settlement.spaceId),
            fromPersonId: remappedFrom,
            toPersonId: remappedTo,
          );
          if (mode == BackupImportMode.merge) {
            final existing =
                await (_db.select(_db.settlements)
                      ..where((t) => t.id.equals(remapped.id)))
                    .getSingleOrNull();
            if (existing != null &&
                !_incomingWins(
                  mode: mode,
                  incoming: remapped.sync,
                  existingVersion: existing.version,
                  existingSyncStatus: existing.syncStatus,
                  existingLastSyncedAt: existing.lastSyncedAt,
                  existingUpdatedByDeviceId: existing.updatedByDeviceId,
                  existingRemoteId: existing.remoteId,
                  existingDeletedAt: existing.deletedAt,
                  existingCreatedAt: existing.createdAt,
                  existingUpdatedAt: existing.updatedAt,
                )) {
              continue;
            }
          }
          await _db
              .into(_db.settlements)
              .insertOnConflictUpdate(_settlementToCompanion(remapped));
        }

        // 10. Budgets
        for (final budget in snapshot.budgets) {
          final remapped = budget.copyWith(
            spaceId: remapSpaceId(budget.spaceId),
          );
          if (mode == BackupImportMode.merge) {
            final existing =
                await (_db.select(_db.budgets)
                      ..where((t) => t.id.equals(remapped.id)))
                    .getSingleOrNull();
            if (existing != null &&
                !_incomingWins(
                  mode: mode,
                  incoming: remapped.sync,
                  existingVersion: existing.version,
                  existingSyncStatus: existing.syncStatus,
                  existingLastSyncedAt: existing.lastSyncedAt,
                  existingUpdatedByDeviceId: existing.updatedByDeviceId,
                  existingRemoteId: existing.remoteId,
                  existingDeletedAt: existing.deletedAt,
                  existingCreatedAt: existing.createdAt,
                  existingUpdatedAt: existing.updatedAt,
                )) {
              continue;
            }
          }
          await _db
              .into(_db.budgets)
              .insertOnConflictUpdate(_budgetToCompanion(remapped));
        }

        // 11. SheetColumns
        for (final col in snapshot.sheetColumns) {
          final remapped = col.copyWith(spaceId: remapSpaceId(col.spaceId));
          if (mode == BackupImportMode.merge) {
            touchedSheetSpaceIds.add(remapped.spaceId);
            final existing =
                await (_db.select(_db.sheetColumns)
                      ..where((t) => t.id.equals(remapped.id)))
                    .getSingleOrNull();
            if (existing != null &&
                !_incomingWins(
                  mode: mode,
                  incoming: remapped.sync,
                  existingVersion: existing.version,
                  existingSyncStatus: existing.syncStatus,
                  existingLastSyncedAt: existing.lastSyncedAt,
                  existingUpdatedByDeviceId: existing.updatedByDeviceId,
                  existingRemoteId: existing.remoteId,
                  existingDeletedAt: existing.deletedAt,
                  existingCreatedAt: existing.createdAt,
                  existingUpdatedAt: existing.updatedAt,
                )) {
              continue;
            }
          }
          await _db
              .into(_db.sheetColumns)
              .insertOnConflictUpdate(_columnToCompanion(remapped));
        }

        // 12. SheetRows
        for (final row in snapshot.sheetRows) {
          final remapped = row.copyWith(
            spaceId: remapSpaceId(row.spaceId),
            personId: remapNullablePersonId(row.personId),
          );
          if (mode == BackupImportMode.merge) {
            touchedSheetSpaceIds.add(remapped.spaceId);
            final existing =
                await (_db.select(_db.sheetRows)
                      ..where((t) => t.id.equals(remapped.id)))
                    .getSingleOrNull();
            if (existing != null &&
                !_incomingWins(
                  mode: mode,
                  incoming: remapped.sync,
                  existingVersion: existing.version,
                  existingSyncStatus: existing.syncStatus,
                  existingLastSyncedAt: existing.lastSyncedAt,
                  existingUpdatedByDeviceId: existing.updatedByDeviceId,
                  existingRemoteId: existing.remoteId,
                  existingDeletedAt: existing.deletedAt,
                  existingCreatedAt: existing.createdAt,
                  existingUpdatedAt: existing.updatedAt,
                )) {
              continue;
            }
            incomingWonRowIds.add(remapped.id);
          }
          await _db
              .into(_db.sheetRows)
              .insertOnConflictUpdate(_sheetRowToCompanion(remapped));
        }

        // 13. SheetCells (handle UNIQUE(row_id, column_id) cleanly & LWW)
        for (final cell in snapshot.sheetCells) {
          await _upsertSheetCell(cell, mode: mode);
        }

        // Reconcile sheet row paymentStatus by comparing each winning row's
        // source payment inputs (target + summed currency total) against the
        // final merged state.
        if (mode == BackupImportMode.merge && touchedSheetSpaceIds.isNotEmpty) {
          final incomingTargetBySpaceId = <String, int?>{
            for (final s in snapshot.spaces)
              remapSpaceId(s.id): normalizeTarget(s.perMemberTargetMinor),
          };
          final snapshotColIds = <String>{
            for (final c in snapshot.sheetColumns) c.id,
          };
          final incomingSummedColIds = <String>{
            for (final c in snapshot.sheetColumns)
              if (c.type == SheetColumnType.currency &&
                  c.isSummed &&
                  c.sync.deletedAt == null)
                c.id,
            for (final cell in snapshot.sheetCells)
              if (!snapshotColIds.contains(cell.columnId) &&
                  localSummedColIdsBefore.contains(cell.columnId))
                cell.columnId,
          };
          final incomingRowSumByRowId = <String, int>{};
          for (final cell in snapshot.sheetCells) {
            if (cell.sync.deletedAt != null) continue;
            if (!incomingSummedColIds.contains(cell.columnId)) continue;
            incomingRowSumByRowId[cell.rowId] =
                (incomingRowSumByRowId[cell.rowId] ?? 0) +
                (cell.valueMinor ?? 0);
          }

          final finalSpaces = await _queryByIds(
            _db.spaces,
            (t) => t.id,
            touchedSheetSpaceIds,
            extraWhere: (t) => t.deletedAt.isNull(),
          );
          final spaceById = {for (final s in finalSpaces) s.id: s};
          if (spaceById.isNotEmpty) {
            final finalActiveRows = await _queryByIds(
              _db.sheetRows,
              (t) => t.spaceId,
              spaceById.keys,
              extraWhere: (t) => t.deletedAt.isNull(),
            );
            if (finalActiveRows.isNotEmpty) {
              final finalRowSumByRowId = await _querySummedRowTotalsBySpaceIds(
                spaceById.keys.toSet(),
              );
              final rowsToRecalcBySpaceId = <String, Set<String>>{};
              for (final row in finalActiveRows) {
                final spaceRow = spaceById[row.spaceId];
                if (spaceRow == null) continue;
                final finalTarget = normalizeTarget(
                  spaceRow.perMemberTargetMinor,
                );
                final finalSum = finalRowSumByRowId[row.id] ?? 0;

                final int? sourceTarget;
                final int sourceSum;
                if (incomingWonRowIds.contains(row.id)) {
                  sourceTarget =
                      incomingTargetBySpaceId.containsKey(row.spaceId)
                          ? incomingTargetBySpaceId[row.spaceId]
                          : (localTargetBeforeBySpaceId.containsKey(row.spaceId)
                              ? localTargetBeforeBySpaceId[row.spaceId]
                              : finalTarget);
                  sourceSum = incomingRowSumByRowId[row.id] ?? 0;
                } else {
                  if (!localTargetBeforeBySpaceId.containsKey(row.spaceId)) {
                    continue;
                  }
                  sourceTarget = localTargetBeforeBySpaceId[row.spaceId];
                  sourceSum = localRowSumBeforeByRowId[row.id] ?? 0;
                }

                if (sourceTarget != finalTarget || sourceSum != finalSum) {
                  rowsToRecalcBySpaceId
                      .putIfAbsent(row.spaceId, () => <String>{})
                      .add(row.id);
                }
              }

              if (rowsToRecalcBySpaceId.isNotEmpty) {
                final deviceId = await _deviceId.getDeviceId();
                for (final entry in rowsToRecalcBySpaceId.entries) {
                  await recalculateSheetRowPaymentStatusesInTx(
                    _db,
                    outbox: _outboxWriter,
                    spaceId: entry.key,
                    perMemberTargetMinor:
                        spaceById[entry.key]!.perMemberTargetMinor,
                    nowMs: now,
                    deviceId: deviceId,
                    onlyRowIds: entry.value,
                  );
                }
              }
            }
          }
        }

        final fkViolations =
            await _db.customSelect('PRAGMA foreign_key_check;').get();
        if (fkViolations.isNotEmpty) {
          throw DomainValidationException(
            'Backup import failed foreign key integrity check '
            '(${fkViolations.length} violation(s)).',
          );
        }

        return BackupImportSummary(
          spacesCount: snapshot.spaces.length,
          peopleCount: snapshot.people.length,
          transactionsCount: snapshot.transactions.length,
          settlementsCount: snapshot.settlements.length,
          planItemsCount: snapshot.planItems.length,
          budgetsCount: snapshot.budgets.length,
          sheetRowsCount: snapshot.sheetRows.length,
          sourceVersion: sourceVersion,
        );
      });
    } on SqliteException catch (e) {
      throw DomainValidationException(
        'Backup contains invalid or incomplete references: ${e.message}',
      );
    } finally {
      if (mode == BackupImportMode.replaceAll) {
        await _db.customStatement('PRAGMA foreign_keys = ON;');
      }
    }
  }

  Future<Map<String, int>> _querySummedRowTotalsBySpaceIds(
    Set<String> spaceIds,
  ) async {
    final totals = <String, int>{};
    if (spaceIds.isEmpty) return totals;
    for (final batch in _chunk(spaceIds)) {
      final placeholders = List.filled(batch.length, '?').join(', ');
      final rows = await _db
          .customSelect(
            'SELECT sc.row_id AS row_id, '
            'COALESCE(SUM(COALESCE(sc.value_minor, 0)), 0) AS total_minor '
            'FROM sheet_cells sc '
            'INNER JOIN sheet_rows sr ON sr.id = sc.row_id '
            'INNER JOIN sheet_columns scol ON scol.id = sc.column_id '
            'WHERE sr.space_id IN ($placeholders) '
            'AND sr.deleted_at IS NULL '
            'AND sc.deleted_at IS NULL '
            'AND scol.deleted_at IS NULL '
            'AND scol.type = ? '
            'AND scol.is_summed = 1 '
            'GROUP BY sc.row_id',
            variables: [
              for (final id in batch) Variable.withString(id),
              Variable.withString(SheetColumnType.currency.name),
            ],
          )
          .get();
      for (final row in rows) {
        totals[row.read<String>('row_id')] = row.read<int>('total_minor');
      }
    }
    return totals;
  }

  Future<bool> _spaceHasLocalMonetaryData(String spaceId) async {
    final tx =
        await (_db.select(_db.transactions)
              ..where((t) => t.spaceId.equals(spaceId))
              ..limit(1))
            .getSingleOrNull();
    if (tx != null) return true;

    final settlement =
        await (_db.select(_db.settlements)
              ..where((t) => t.spaceId.equals(spaceId))
              ..limit(1))
            .getSingleOrNull();
    if (settlement != null) return true;

    final planItem =
        await (_db.select(_db.planItems)
              ..where((t) => t.spaceId.equals(spaceId))
              ..limit(1))
            .getSingleOrNull();
    if (planItem != null) return true;

    final budget =
        await (_db.select(_db.budgets)
              ..where((t) => t.spaceId.equals(spaceId))
              ..limit(1))
            .getSingleOrNull();
    if (budget != null) return true;

    final sheetCellRow =
        await _db
            .customSelect(
              'SELECT 1 FROM sheet_cells sc '
              'INNER JOIN sheet_rows sr ON sr.id = sc.row_id '
              'WHERE sr.space_id = ? '
              'AND (sc.value_minor IS NOT NULL OR sc.value_number IS NOT NULL) '
              'LIMIT 1',
              variables: [Variable.withString(spaceId)],
            )
            .getSingleOrNull();
    return sheetCellRow != null;
  }

  Future<String> _ensureActiveSelfId(int now) async {
    final activeSelf =
        await (_db.select(_db.people)..where(
              (t) => t.isSelf.equals(true) & t.deletedAt.isNull(),
            ))
            .getSingleOrNull();
    if (activeSelf != null) return activeSelf.id;

    final canonical =
        await (_db.select(_db.people)
              ..where((t) => t.id.equals(selfPersonId)))
            .getSingleOrNull();
    if (canonical != null && canonical.isSelf) {
      await (_db.update(_db.people)..where((t) => t.id.equals(selfPersonId)))
          .write(
            PeopleCompanion(
              isSelf: const Value(true),
              deletedAt: const Value(null),
              updatedAt: Value(now),
            ),
          );
      return selfPersonId;
    }

    final id = canonical == null ? selfPersonId : _uuid.v4();
    await _db
        .into(_db.people)
        .insert(
          PeopleCompanion.insert(
            id: id,
            name: 'You',
            avatarColorKey: const Value('cobalt'),
            isSelf: const Value(true),
            version: const Value(1),
            syncStatus: const Value('pending'),
            createdAt: now,
            updatedAt: now,
          ),
        );
    return id;
  }

  Future<String> _ensureActiveDefaultPersonalSpaceRow(int now) async {
    final activeDefault =
        await (_db.select(_db.spaces)..where(
              (t) => t.isDefaultPersonal.equals(true) & t.deletedAt.isNull(),
            ))
            .getSingleOrNull();
    if (activeDefault != null) return activeDefault.id;

    final canonical =
        await (_db.select(_db.spaces)
              ..where((t) => t.id.equals(defaultPersonalSpaceId)))
            .getSingleOrNull();
    if (canonical != null &&
        (canonical.isDefaultPersonal ||
            canonical.kind == SpaceKind.personal.name)) {
      await (_db.update(_db.spaces)
            ..where((t) => t.id.equals(defaultPersonalSpaceId)))
          .write(
            SpacesCompanion(
              kind: Value(SpaceKind.personal.name),
              isDefaultPersonal: const Value(true),
              isArchived: const Value(false),
              deletedAt: const Value(null),
              updatedAt: Value(now),
            ),
          );
      return defaultPersonalSpaceId;
    }

    final id = canonical == null ? defaultPersonalSpaceId : _uuid.v4();
    await _db
        .into(_db.spaces)
        .insert(
          SpacesCompanion.insert(
            id: id,
            title: 'Personal',
            description: '',
            kind: SpaceKind.personal.name,
            currencyCode: const Value('INR'),
            iconKey: const Value('person'),
            colorKey: const Value('cobalt'),
            date: now,
            enabledModules: encodeModules(SpaceKind.personal.defaultModules),
            isPinned: const Value(true),
            isDefaultPersonal: const Value(true),
            version: const Value(1),
            syncStatus: const Value('pending'),
            createdAt: now,
            updatedAt: now,
          ),
        );
    return id;
  }

  Future<void> _ensureOwnerMembership({
    required String spaceId,
    required String personId,
    required int now,
    required String preferredId,
    int? joinedAtMs,
    int? createdAtMs,
    int? updatedAtMs,
  }) async {
    final existingMembership =
        await (_db.select(_db.spaceMembers)..where(
              (t) =>
                  t.spaceId.equals(spaceId) & t.personId.equals(personId),
            ))
            .getSingleOrNull();
    if (existingMembership == null) {
      final idTaken =
          await (_db.select(_db.spaceMembers)
                ..where((t) => t.id.equals(preferredId)))
              .getSingleOrNull();
      final memberId = idTaken == null ? preferredId : _uuid.v4();
      await _db
          .into(_db.spaceMembers)
          .insert(
            SpaceMembersCompanion.insert(
              id: memberId,
              spaceId: spaceId,
              personId: personId,
              role: const Value('owner'),
              joinedAt: joinedAtMs ?? now,
              version: const Value(1),
              syncStatus: const Value('pending'),
              createdAt: createdAtMs ?? now,
              updatedAt: updatedAtMs ?? now,
            ),
          );
    } else if (existingMembership.deletedAt != null) {
      await (_db.update(_db.spaceMembers)
            ..where((t) => t.id.equals(existingMembership.id)))
          .write(
            SpaceMembersCompanion(
              role: const Value('owner'),
              deletedAt: const Value(null),
              version: Value(existingMembership.version + 1),
              syncStatus: const Value('pending'),
              updatedAt: Value(now),
            ),
          );
    }
  }

  Future<void> _clearAllDomainTables() async {
    await _db.delete(_db.sheetCells).go();
    await _db.delete(_db.sheetRows).go();
    await _db.delete(_db.sheetColumns).go();
    await _db.delete(_db.budgets).go();
    await _db.delete(_db.transactionPayments).go();
    await _db.delete(_db.transactionSplits).go();
    await _db.delete(_db.transactions).go();
    await _db.delete(_db.planItems).go();
    await _db.delete(_db.settlements).go();
    await _db.delete(_db.spaceMembers).go();
    await _db.delete(_db.spaces).go();
    await _db.delete(_db.categories).go();
    await _db.delete(_db.people).go();
    await _db.delete(_db.syncOutbox).go();
    await (_db.delete(_db.syncState)..where(
          (t) => t.key.isNotValue(DriftDeviceIdentityProvider.deviceIdKey),
        ))
        .go();
  }

  Future<void> _upsertSpaceMember(
    SpaceMember member, {
    required BackupImportMode mode,
  }) async {
    final existingByPair =
        await (_db.select(_db.spaceMembers)..where(
              (t) =>
                  t.spaceId.equals(member.spaceId) &
                  t.personId.equals(member.personId),
            ))
            .getSingleOrNull();
    if (existingByPair != null) {
      final existingActive = existingByPair.deletedAt == null;
      final incomingActive = member.sync.deletedAt == null;
      // Never let a soft-deleted duplicate overwrite an active membership.
      if (existingActive && !incomingActive) {
        return;
      }
      if (mode == BackupImportMode.merge &&
          !_incomingWins(
            mode: mode,
            incoming: member.sync,
            existingVersion: existingByPair.version,
            existingSyncStatus: existingByPair.syncStatus,
            existingLastSyncedAt: existingByPair.lastSyncedAt,
            existingUpdatedByDeviceId: existingByPair.updatedByDeviceId,
            existingRemoteId: existingByPair.remoteId,
            existingDeletedAt: existingByPair.deletedAt,
            existingCreatedAt: existingByPair.createdAt,
            existingUpdatedAt: existingByPair.updatedAt,
          )) {
        return;
      }
      final preserveOwner =
          existingActive &&
          existingByPair.role == MemberRole.owner.name &&
          member.role != MemberRole.owner;
      final effectiveRole =
          preserveOwner ? existingByPair.role : member.role.name;
      final effectiveUpdatedAt =
          member.sync.updatedAt >= existingByPair.updatedAt
              ? member.sync.updatedAt
              : existingByPair.updatedAt;
      await (_db.update(_db.spaceMembers)
            ..where((t) => t.id.equals(existingByPair.id)))
          .write(
            SpaceMembersCompanion(
              role: Value(effectiveRole),
              joinedAt: Value(member.joinedAtMs),
              version: Value(member.sync.version),
              syncStatus: Value(member.sync.syncStatus.name),
              lastSyncedAt: Value(member.sync.lastSyncedAt),
              updatedByDeviceId: Value(member.sync.updatedByDeviceId),
              remoteId: Value(member.sync.remoteId),
              deletedAt: Value(member.sync.deletedAt),
              createdAt: Value(member.sync.createdAt),
              updatedAt: Value(effectiveUpdatedAt),
            ),
          );
      return;
    }

    if (mode == BackupImportMode.merge) {
      final existingById =
          await (_db.select(_db.spaceMembers)
                ..where((t) => t.id.equals(member.id)))
              .getSingleOrNull();
      if (existingById != null &&
          !_incomingWins(
            mode: mode,
            incoming: member.sync,
            existingVersion: existingById.version,
            existingSyncStatus: existingById.syncStatus,
            existingLastSyncedAt: existingById.lastSyncedAt,
            existingUpdatedByDeviceId: existingById.updatedByDeviceId,
            existingRemoteId: existingById.remoteId,
            existingDeletedAt: existingById.deletedAt,
            existingCreatedAt: existingById.createdAt,
            existingUpdatedAt: existingById.updatedAt,
          )) {
        return;
      }
    }

    await _db
        .into(_db.spaceMembers)
        .insertOnConflictUpdate(_spaceMemberToCompanion(member));
  }

  Future<void> _upsertSheetCell(
    SheetCell cell, {
    required BackupImportMode mode,
  }) async {
    final existingByPair =
        await (_db.select(_db.sheetCells)..where(
              (t) =>
                  t.rowId.equals(cell.rowId) &
                  t.columnId.equals(cell.columnId),
            ))
            .getSingleOrNull();
    if (existingByPair != null) {
      if (mode == BackupImportMode.merge &&
          !_incomingWins(
            mode: mode,
            incoming: cell.sync,
            existingVersion: existingByPair.version,
            existingSyncStatus: existingByPair.syncStatus,
            existingLastSyncedAt: existingByPair.lastSyncedAt,
            existingUpdatedByDeviceId: existingByPair.updatedByDeviceId,
            existingRemoteId: existingByPair.remoteId,
            existingDeletedAt: existingByPair.deletedAt,
            existingCreatedAt: existingByPair.createdAt,
            existingUpdatedAt: existingByPair.updatedAt,
          )) {
        return;
      }
      await (_db.update(_db.sheetCells)
            ..where((t) => t.id.equals(existingByPair.id)))
          .write(
            SheetCellsCompanion(
              valueText: Value(cell.valueText),
              valueNumber: Value(cell.valueNumber),
              valueMinor: Value(cell.valueMinor),
              valueBool: Value(cell.valueBool),
              version: Value(cell.sync.version),
              syncStatus: Value(cell.sync.syncStatus.name),
              lastSyncedAt: Value(cell.sync.lastSyncedAt),
              updatedByDeviceId: Value(cell.sync.updatedByDeviceId),
              remoteId: Value(cell.sync.remoteId),
              deletedAt: Value(cell.sync.deletedAt),
              createdAt: Value(cell.sync.createdAt),
              updatedAt: Value(cell.sync.updatedAt),
            ),
          );
      return;
    }

    if (mode == BackupImportMode.merge) {
      final existingById =
          await (_db.select(_db.sheetCells)
                ..where((t) => t.id.equals(cell.id)))
              .getSingleOrNull();
      if (existingById != null &&
          !_incomingWins(
            mode: mode,
            incoming: cell.sync,
            existingVersion: existingById.version,
            existingSyncStatus: existingById.syncStatus,
            existingLastSyncedAt: existingById.lastSyncedAt,
            existingUpdatedByDeviceId: existingById.updatedByDeviceId,
            existingRemoteId: existingById.remoteId,
            existingDeletedAt: existingById.deletedAt,
            existingCreatedAt: existingById.createdAt,
            existingUpdatedAt: existingById.updatedAt,
          )) {
        return;
      }
    }

    await _db
        .into(_db.sheetCells)
        .insertOnConflictUpdate(_cellToCompanion(cell));
  }

  // ---- Row -> Domain mappers ----

  Space _spaceFromRow(SpaceDbRow row) {
    return Space(
      id: row.id,
      title: row.title,
      description: row.description,
      kind: enumFromName(SpaceKind.values, row.kind, SpaceKind.personal),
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

  Person _personFromRow(PersonDbRow row) {
    return Person(
      id: row.id,
      name: row.name,
      phone: row.phone,
      upiId: row.upiId,
      note: row.note,
      isSelf: row.isSelf,
      avatarColorKey: row.avatarColorKey,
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

  SpaceMember _spaceMemberFromRow(SpaceMemberDbRow row) {
    return SpaceMember(
      id: row.id,
      spaceId: row.spaceId,
      personId: row.personId,
      role: enumFromName(MemberRole.values, row.role, MemberRole.member),
      joinedAtMs: row.joinedAt,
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

  Category _categoryFromRow(CategoryDbRow row) {
    return Category(
      id: row.id,
      name: row.name,
      iconKey: row.iconKey,
      colorKey: row.colorKey,
      kind: enumFromName(CategoryKind.values, row.kind, CategoryKind.expense),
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

  LedgerTransaction _transactionFromRow(TransactionDbRow row) {
    return LedgerTransaction(
      id: row.id,
      spaceId: row.spaceId,
      title: row.title,
      note: row.note,
      type: enumFromName(
        TransactionType.values,
        row.type,
        TransactionType.expense,
      ),
      amountMinor: row.amountMinor,
      currencyCode: row.currencyCode,
      paymentMethod: enumFromName(
        PaymentMethod.values,
        row.paymentMethod,
        PaymentMethod.upi,
      ),
      splitMode: SplitMode.fromName(row.splitMode, fallback: SplitMode.none),
      categoryId: row.categoryId,
      planItemId: row.planItemId,
      occurredAtMs: row.occurredAt,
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

  TransactionPayment _paymentFromRow(TransactionPaymentDbRow row) {
    return TransactionPayment(
      id: row.id,
      transactionId: row.transactionId,
      personId: row.personId,
      amountMinor: row.amountMinor,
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

  TransactionSplit _splitFromRow(TransactionSplitDbRow row) {
    return TransactionSplit(
      id: row.id,
      transactionId: row.transactionId,
      personId: row.personId,
      shareMinor: row.shareMinor,
      inputValue: row.inputValue,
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

  Settlement _settlementFromRow(SettlementDbRow row) {
    return Settlement(
      id: row.id,
      spaceId: row.spaceId,
      fromPersonId: row.fromPersonId,
      toPersonId: row.toPersonId,
      amountMinor: row.amountMinor,
      paymentMethod: enumFromName(
        PaymentMethod.values,
        row.paymentMethod,
        PaymentMethod.upi,
      ),
      note: row.note,
      settledAtMs: row.settledAt,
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

  SheetRow _sheetRowFromRow(SheetRowDbRow row) {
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

  // ---- Domain -> Companion mappers ----

  SpacesCompanion _spaceToCompanion(Space space) {
    return SpacesCompanion.insert(
      id: space.id,
      title: space.title,
      description: space.description,
      kind: space.kind.name,
      currencyCode: Value(space.currencyCode),
      iconKey: Value(space.iconKey),
      colorKey: Value(space.colorKey),
      targetMinor: Value(space.targetMinor),
      perMemberTargetMinor: Value(space.perMemberTargetMinor),
      date: space.dateMs,
      enabledModules: encodeModules(space.enabledModules),
      isLocked: Value(space.isLocked),
      isArchived: Value(space.isArchived),
      isPinned: Value(space.isPinned),
      isDefaultPersonal: Value(space.isDefaultPersonal),
      version: Value(space.sync.version),
      syncStatus: Value(space.sync.syncStatus.name),
      lastSyncedAt: Value(space.sync.lastSyncedAt),
      updatedByDeviceId: Value(space.sync.updatedByDeviceId),
      remoteId: Value(space.sync.remoteId),
      deletedAt: Value(space.sync.deletedAt),
      createdAt: space.sync.createdAt,
      updatedAt: space.sync.updatedAt,
    );
  }

  PeopleCompanion _personToCompanion(Person person) {
    return PeopleCompanion.insert(
      id: person.id,
      name: person.name,
      phone: Value(person.phone),
      upiId: Value(person.upiId),
      note: Value(person.note),
      isSelf: Value(person.isSelf),
      avatarColorKey: Value(person.avatarColorKey),
      version: Value(person.sync.version),
      syncStatus: Value(person.sync.syncStatus.name),
      lastSyncedAt: Value(person.sync.lastSyncedAt),
      updatedByDeviceId: Value(person.sync.updatedByDeviceId),
      remoteId: Value(person.sync.remoteId),
      deletedAt: Value(person.sync.deletedAt),
      createdAt: person.sync.createdAt,
      updatedAt: person.sync.updatedAt,
    );
  }

  SpaceMembersCompanion _spaceMemberToCompanion(SpaceMember member) {
    return SpaceMembersCompanion.insert(
      id: member.id,
      spaceId: member.spaceId,
      personId: member.personId,
      role: Value(member.role.name),
      joinedAt: member.joinedAtMs,
      version: Value(member.sync.version),
      syncStatus: Value(member.sync.syncStatus.name),
      lastSyncedAt: Value(member.sync.lastSyncedAt),
      updatedByDeviceId: Value(member.sync.updatedByDeviceId),
      remoteId: Value(member.sync.remoteId),
      deletedAt: Value(member.sync.deletedAt),
      createdAt: member.sync.createdAt,
      updatedAt: member.sync.updatedAt,
    );
  }

  CategoriesCompanion _categoryToCompanion(Category category) {
    return CategoriesCompanion.insert(
      id: category.id,
      name: category.name,
      iconKey: category.iconKey,
      colorKey: category.colorKey,
      kind: Value(category.kind.name),
      isSystem: Value(category.isSystem),
      position: Value(category.position),
      version: Value(category.sync.version),
      syncStatus: Value(category.sync.syncStatus.name),
      lastSyncedAt: Value(category.sync.lastSyncedAt),
      updatedByDeviceId: Value(category.sync.updatedByDeviceId),
      remoteId: Value(category.sync.remoteId),
      deletedAt: Value(category.sync.deletedAt),
      createdAt: category.sync.createdAt,
      updatedAt: category.sync.updatedAt,
    );
  }

  TransactionsCompanion _transactionToCompanion(LedgerTransaction tx) {
    return TransactionsCompanion.insert(
      id: tx.id,
      spaceId: tx.spaceId,
      title: tx.title,
      note: Value(tx.note),
      type: tx.type.name,
      amountMinor: tx.amountMinor,
      currencyCode: Value(tx.currencyCode),
      paymentMethod: Value(tx.paymentMethod.name),
      splitMode: Value(tx.splitMode.name),
      categoryId: Value(tx.categoryId),
      planItemId: Value(tx.planItemId),
      occurredAt: tx.occurredAtMs,
      version: Value(tx.sync.version),
      syncStatus: Value(tx.sync.syncStatus.name),
      lastSyncedAt: Value(tx.sync.lastSyncedAt),
      updatedByDeviceId: Value(tx.sync.updatedByDeviceId),
      remoteId: Value(tx.sync.remoteId),
      deletedAt: Value(tx.sync.deletedAt),
      createdAt: tx.sync.createdAt,
      updatedAt: tx.sync.updatedAt,
    );
  }

  TransactionPaymentsCompanion _paymentToCompanion(TransactionPayment payment) {
    return TransactionPaymentsCompanion.insert(
      id: payment.id,
      transactionId: payment.transactionId,
      personId: payment.personId,
      amountMinor: payment.amountMinor,
      version: Value(payment.sync.version),
      syncStatus: Value(payment.sync.syncStatus.name),
      lastSyncedAt: Value(payment.sync.lastSyncedAt),
      updatedByDeviceId: Value(payment.sync.updatedByDeviceId),
      remoteId: Value(payment.sync.remoteId),
      deletedAt: Value(payment.sync.deletedAt),
      createdAt: payment.sync.createdAt,
      updatedAt: payment.sync.updatedAt,
    );
  }

  TransactionSplitsCompanion _splitToCompanion(TransactionSplit split) {
    return TransactionSplitsCompanion.insert(
      id: split.id,
      transactionId: split.transactionId,
      personId: split.personId,
      shareMinor: split.shareMinor,
      inputValue: Value(split.inputValue),
      version: Value(split.sync.version),
      syncStatus: Value(split.sync.syncStatus.name),
      lastSyncedAt: Value(split.sync.lastSyncedAt),
      updatedByDeviceId: Value(split.sync.updatedByDeviceId),
      remoteId: Value(split.sync.remoteId),
      deletedAt: Value(split.sync.deletedAt),
      createdAt: split.sync.createdAt,
      updatedAt: split.sync.updatedAt,
    );
  }

  SettlementsCompanion _settlementToCompanion(Settlement settlement) {
    return SettlementsCompanion.insert(
      id: settlement.id,
      spaceId: settlement.spaceId,
      fromPersonId: settlement.fromPersonId,
      toPersonId: settlement.toPersonId,
      amountMinor: settlement.amountMinor,
      paymentMethod: Value(settlement.paymentMethod.name),
      note: Value(settlement.note),
      settledAt: settlement.settledAtMs,
      version: Value(settlement.sync.version),
      syncStatus: Value(settlement.sync.syncStatus.name),
      lastSyncedAt: Value(settlement.sync.lastSyncedAt),
      updatedByDeviceId: Value(settlement.sync.updatedByDeviceId),
      remoteId: Value(settlement.sync.remoteId),
      deletedAt: Value(settlement.sync.deletedAt),
      createdAt: settlement.sync.createdAt,
      updatedAt: settlement.sync.updatedAt,
    );
  }

  PlanItemsCompanion _planItemToCompanion(PlanItem item) {
    return PlanItemsCompanion.insert(
      id: item.id,
      spaceId: item.spaceId,
      title: item.title,
      note: Value(item.note),
      categoryId: Value(item.categoryId),
      ownerPersonId: Value(item.ownerPersonId),
      estimatedMinor: Value(item.estimatedMinor),
      status: Value(item.status.name),
      position: Value(item.position),
      dueAt: Value(item.dueAtMs),
      version: Value(item.sync.version),
      syncStatus: Value(item.sync.syncStatus.name),
      lastSyncedAt: Value(item.sync.lastSyncedAt),
      updatedByDeviceId: Value(item.sync.updatedByDeviceId),
      remoteId: Value(item.sync.remoteId),
      deletedAt: Value(item.sync.deletedAt),
      createdAt: item.sync.createdAt,
      updatedAt: item.sync.updatedAt,
    );
  }

  BudgetsCompanion _budgetToCompanion(Budget budget) {
    return BudgetsCompanion.insert(
      id: budget.id,
      spaceId: budget.spaceId,
      categoryId: Value(budget.categoryId),
      limitMinor: budget.limitMinor,
      period: Value(budget.period.name),
      monthKey: Value(budget.monthKey),
      version: Value(budget.sync.version),
      syncStatus: Value(budget.sync.syncStatus.name),
      lastSyncedAt: Value(budget.sync.lastSyncedAt),
      updatedByDeviceId: Value(budget.sync.updatedByDeviceId),
      remoteId: Value(budget.sync.remoteId),
      deletedAt: Value(budget.sync.deletedAt),
      createdAt: budget.sync.createdAt,
      updatedAt: budget.sync.updatedAt,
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

  SheetCellsCompanion _cellToCompanion(SheetCell cell) {
    return SheetCellsCompanion.insert(
      id: cell.id,
      rowId: cell.rowId,
      columnId: cell.columnId,
      valueText: Value(cell.valueText),
      valueNumber: Value(cell.valueNumber),
      valueMinor: Value(cell.valueMinor),
      valueBool: Value(cell.valueBool),
      version: Value(cell.sync.version),
      syncStatus: Value(cell.sync.syncStatus.name),
      lastSyncedAt: Value(cell.sync.lastSyncedAt),
      updatedByDeviceId: Value(cell.sync.updatedByDeviceId),
      remoteId: Value(cell.sync.remoteId),
      deletedAt: Value(cell.sync.deletedAt),
      createdAt: cell.sync.createdAt,
      updatedAt: cell.sync.updatedAt,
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
