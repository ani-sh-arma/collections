import 'dart:convert';

import 'package:collections/core/database/database.dart';
import 'package:collections/core/database/seed.dart';
import 'package:collections/core/domain/exceptions.dart';
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/repositories/backup_repository.dart';
import 'package:collections/core/repositories/drift/drift_repo_helpers.dart';
import 'package:collections/core/sync/device_identity_provider.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart' show SqliteException;
import 'package:uuid/uuid.dart';

/// Drift-backed implementation of [BackupRepository] for full and per-space
/// JSON snapshot exports and transactional imports.
class DriftBackupRepository implements BackupRepository {
  final AppDatabase _db;
  final DeviceIdentityProvider _deviceId;
  final Uuid _uuid;

  DriftBackupRepository(this._db, this._deviceId, {Uuid? uuid})
    : _uuid = uuid ?? const Uuid();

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

    final spaceRows =
        filterSet == null
            ? await (_db.select(_db.spaces)
                  ..where((t) => t.deletedAt.isNull()))
                .get()
            : await (_db.select(_db.spaces)
                  ..where(
                    (t) => t.deletedAt.isNull() & t.id.isIn(filterSet.toList()),
                  ))
                .get();

    final activeSpaceIds = {for (final row in spaceRows) row.id};
    if (filterSet != null && activeSpaceIds.isEmpty) {
      return ExportSnapshot(
        exportedAtMs: exportedAtMs,
        deviceId: deviceId,
      );
    }

    final spaceIdList = activeSpaceIds.toList();

    final memberRows =
        activeSpaceIds.isEmpty
            ? const <SpaceMemberDbRow>[]
            : await (_db.select(_db.spaceMembers)..where(
                  (t) => t.deletedAt.isNull() & t.spaceId.isIn(spaceIdList),
                ))
                .get();

    final txRows =
        activeSpaceIds.isEmpty
            ? const <TransactionDbRow>[]
            : await (_db.select(_db.transactions)..where(
                  (t) => t.deletedAt.isNull() & t.spaceId.isIn(spaceIdList),
                ))
                .get();
    final txIds = [for (final row in txRows) row.id];

    final paymentRows =
        txIds.isEmpty
            ? const <TransactionPaymentDbRow>[]
            : await (_db.select(_db.transactionPayments)..where(
                  (t) => t.deletedAt.isNull() & t.transactionId.isIn(txIds),
                ))
                .get();

    final splitRows =
        txIds.isEmpty
            ? const <TransactionSplitDbRow>[]
            : await (_db.select(_db.transactionSplits)..where(
                  (t) => t.deletedAt.isNull() & t.transactionId.isIn(txIds),
                ))
                .get();

    final settlementRows =
        activeSpaceIds.isEmpty
            ? const <SettlementDbRow>[]
            : await (_db.select(_db.settlements)..where(
                  (t) => t.deletedAt.isNull() & t.spaceId.isIn(spaceIdList),
                ))
                .get();

    final activePlanItemRows =
        activeSpaceIds.isEmpty
            ? const <PlanItemDbRow>[]
            : await (_db.select(_db.planItems)..where(
                  (t) => t.deletedAt.isNull() & t.spaceId.isIn(spaceIdList),
                ))
                .get();

    // Include any soft-deleted plan items still referenced by active
    // transactions so restoring the snapshot never leaves dangling FKs.
    final exportedPlanItemIds = {for (final row in activePlanItemRows) row.id};
    final missingPlanItemIds = {
      for (final tx in txRows)
        if (tx.planItemId != null && !exportedPlanItemIds.contains(tx.planItemId))
          tx.planItemId!,
    };
    final tombstonedReferencedPlanItems =
        missingPlanItemIds.isEmpty
            ? const <PlanItemDbRow>[]
            : await (_db.select(_db.planItems)
                  ..where((t) => t.id.isIn(missingPlanItemIds.toList())))
                .get();
    final planItemRows = [...activePlanItemRows, ...tombstonedReferencedPlanItems];

    final budgetRows =
        activeSpaceIds.isEmpty
            ? const <BudgetDbRow>[]
            : await (_db.select(_db.budgets)..where(
                  (t) => t.deletedAt.isNull() & t.spaceId.isIn(spaceIdList),
                ))
                .get();

    final sheetColRows =
        activeSpaceIds.isEmpty
            ? const <SheetColumnDbRow>[]
            : await (_db.select(_db.sheetColumns)..where(
                  (t) => t.deletedAt.isNull() & t.spaceId.isIn(spaceIdList),
                ))
                .get();
    final colIds = [for (final row in sheetColRows) row.id];

    final sheetRowRows =
        activeSpaceIds.isEmpty
            ? const <SheetRowDbRow>[]
            : await (_db.select(_db.sheetRows)..where(
                  (t) => t.deletedAt.isNull() & t.spaceId.isIn(spaceIdList),
                ))
                .get();
    final rowIds = [for (final row in sheetRowRows) row.id];

    final sheetCellRows =
        (rowIds.isEmpty || colIds.isEmpty)
            ? const <SheetCellDbRow>[]
            : await (_db.select(_db.sheetCells)..where(
                  (t) =>
                      t.deletedAt.isNull() &
                      t.rowId.isIn(rowIds) &
                      t.columnId.isIn(colIds),
                ))
                .get();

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
      final missingPeopleIds = referencedPeopleIds.difference(activePeopleIds);
      final tombstonedPeople =
          missingPeopleIds.isEmpty
              ? const <PersonDbRow>[]
              : await (_db.select(_db.people)
                    ..where((t) => t.id.isIn(missingPeopleIds.toList())))
                  .get();
      peopleRows = [...activePeople, ...tombstonedPeople];

      final activeCategories =
          await (_db.select(_db.categories)..where((t) => t.deletedAt.isNull()))
              .get();
      final activeCategoryIds = {for (final c in activeCategories) c.id};
      final missingCategoryIds = referencedCategoryIds.difference(
        activeCategoryIds,
      );
      final tombstonedCategories =
          missingCategoryIds.isEmpty
              ? const <CategoryDbRow>[]
              : await (_db.select(_db.categories)
                    ..where((t) => t.id.isIn(missingCategoryIds.toList())))
                  .get();
      categoryRows = [...activeCategories, ...tombstonedCategories];
    } else {
      peopleRows =
          referencedPeopleIds.isEmpty
              ? const <PersonDbRow>[]
              : await (_db.select(_db.people)
                    ..where((t) => t.id.isIn(referencedPeopleIds.toList())))
                  .get();

      categoryRows =
          referencedCategoryIds.isEmpty
              ? const <CategoryDbRow>[]
              : await (_db.select(_db.categories)
                    ..where((t) => t.id.isIn(referencedCategoryIds.toList())))
                  .get();
    }

    return ExportSnapshot(
      version: '2.0.0',
      schemaVersion: 2,
      exportedAtMs: exportedAtMs,
      deviceId: deviceId,
      spaces: [for (final row in spaceRows) _spaceFromRow(row)],
      people: [for (final row in peopleRows) _personFromRow(row)],
      spaceMembers: [for (final row in memberRows) _spaceMemberFromRow(row)],
      categories: [for (final row in categoryRows) _categoryFromRow(row)],
      transactions: [for (final row in txRows) _transactionFromRow(row)],
      payments: [for (final row in paymentRows) _paymentFromRow(row)],
      splits: [for (final row in splitRows) _splitFromRow(row)],
      settlements: [for (final row in settlementRows) _settlementFromRow(row)],
      planItems: [for (final row in planItemRows) _planItemFromRow(row)],
      budgets: [for (final row in budgetRows) _budgetFromRow(row)],
      sheetColumns: [for (final row in sheetColRows) _columnFromRow(row)],
      sheetRows: [for (final row in sheetRowRows) _sheetRowFromRow(row)],
      sheetCells: [for (final row in sheetCellRows) _cellFromRow(row)],
    );
  }

  @override
  Future<BackupImportSummary> importSnapshot(
    ExportSnapshot snapshot, {
    BackupImportMode mode = BackupImportMode.merge,
    String sourceVersion = '2.0.0',
  }) async {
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

        // 1. Categories
        for (final category in snapshot.categories) {
          await _db
              .into(_db.categories)
              .insertOnConflictUpdate(_categoryToCompanion(category));
        }

        // 2. People (with single-active-self protection and ID remapping)
        final personIdMap = <String, String>{};
        String? chosenSelfId = localSelf?.id;

        if (mode == BackupImportMode.replaceAll && chosenSelfId == null) {
          // Prefer `selfPersonId` when multiple active isSelf records exist.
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
            // Never overwrite the active local self row with a deleted or
            // demoted incoming record sharing the same ID.
            if (person.id == localSelf.id && !isActiveSelf) {
              continue;
            }
            if (isActiveSelf && person.id != localSelf.id) {
              personIdMap[person.id] = localSelf.id;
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

        // 3. Spaces (with single-active-default-personal protection)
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

        final importedEffectiveSpaces = <Space>[];
        for (final space in snapshot.spaces) {
          final isActiveDefault =
              space.isDefaultPersonal && space.sync.deletedAt == null;
          // Never overwrite the active local default Personal space with a
          // deleted or demoted incoming record sharing the same ID.
          if (mode == BackupImportMode.merge &&
              localDefaultPersonal != null &&
              space.id == localDefaultPersonal.id &&
              !isActiveDefault) {
            continue;
          }
          if (isActiveDefault && chosenDefaultPersonalId == null) {
            chosenDefaultPersonalId = space.id;
          }
          final effectiveIsDefault =
              isActiveDefault && space.id == chosenDefaultPersonalId;
          final effectiveSpace =
              space.isDefaultPersonal == effectiveIsDefault
                  ? space
                  : space.copyWith(isDefaultPersonal: effectiveIsDefault);

          importedEffectiveSpaces.add(effectiveSpace);
          await _db
              .into(_db.spaces)
              .insertOnConflictUpdate(_spaceToCompanion(effectiveSpace));
        }

        // In replaceAll (or if snapshot lacked self / default personal /
        // default categories), ensure baseline seed invariants exist.
        await seedInitialData(_db, nowMs: now);
        final resolvedSelfId = await _ensureActiveSelfId(now);
        await _ensureActiveDefaultPersonalSpace(now);

        // 4. SpaceMembers (handle UNIQUE(space_id, person_id) cleanly)
        for (final member in snapshot.spaceMembers) {
          final remapped = member.copyWith(
            personId: remapPersonId(member.personId),
          );
          await _upsertSpaceMember(remapped);
        }

        // Ensure self is an active member of every active non-default imported
        // space (including demoted foreign personal spaces).
        for (final space in importedEffectiveSpaces) {
          if (space.sync.deletedAt != null || space.isDefaultPersonal) {
            continue;
          }
          final existingMembership =
              await (_db.select(_db.spaceMembers)..where(
                    (t) =>
                        t.spaceId.equals(space.id) &
                        t.personId.equals(resolvedSelfId),
                  ))
                  .getSingleOrNull();
          if (existingMembership == null) {
            final deterministicId = 'member_${space.id}_self';
            final idTaken =
                await (_db.select(_db.spaceMembers)
                      ..where((t) => t.id.equals(deterministicId)))
                    .getSingleOrNull();
            final memberId = idTaken == null ? deterministicId : _uuid.v4();
            await _db
                .into(_db.spaceMembers)
                .insert(
                  SpaceMembersCompanion.insert(
                    id: memberId,
                    spaceId: space.id,
                    personId: resolvedSelfId,
                    role: const Value('owner'),
                    joinedAt: space.dateMs,
                    version: const Value(1),
                    syncStatus: const Value('pending'),
                    createdAt: space.sync.createdAt,
                    updatedAt: space.sync.updatedAt,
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

        // 5. PlanItems (before transactions due to planItemId FK)
        for (final item in snapshot.planItems) {
          final remapped = item.copyWith(
            ownerPersonId: remapNullablePersonId(item.ownerPersonId),
          );
          await _db
              .into(_db.planItems)
              .insertOnConflictUpdate(_planItemToCompanion(remapped));
        }

        // 6. Transactions
        for (final tx in snapshot.transactions) {
          await _db
              .into(_db.transactions)
              .insertOnConflictUpdate(_transactionToCompanion(tx));
        }

        // 7. TransactionPayments
        for (final payment in snapshot.payments) {
          final remapped = payment.copyWith(
            personId: remapPersonId(payment.personId),
          );
          await _db
              .into(_db.transactionPayments)
              .insertOnConflictUpdate(_paymentToCompanion(remapped));
        }

        // 8. TransactionSplits
        for (final split in snapshot.splits) {
          final remapped = split.copyWith(
            personId: remapPersonId(split.personId),
          );
          await _db
              .into(_db.transactionSplits)
              .insertOnConflictUpdate(_splitToCompanion(remapped));
        }

        // 9. Settlements
        for (final settlement in snapshot.settlements) {
          final remapped = settlement.copyWith(
            fromPersonId: remapPersonId(settlement.fromPersonId),
            toPersonId: remapPersonId(settlement.toPersonId),
          );
          await _db
              .into(_db.settlements)
              .insertOnConflictUpdate(_settlementToCompanion(remapped));
        }

        // 10. Budgets
        for (final budget in snapshot.budgets) {
          await _db
              .into(_db.budgets)
              .insertOnConflictUpdate(_budgetToCompanion(budget));
        }

        // 11. SheetColumns
        for (final col in snapshot.sheetColumns) {
          await _db
              .into(_db.sheetColumns)
              .insertOnConflictUpdate(_columnToCompanion(col));
        }

        // 12. SheetRows
        for (final row in snapshot.sheetRows) {
          final remapped = row.copyWith(
            personId: remapNullablePersonId(row.personId),
          );
          await _db
              .into(_db.sheetRows)
              .insertOnConflictUpdate(_sheetRowToCompanion(remapped));
        }

        // 13. SheetCells (handle UNIQUE(row_id, column_id) cleanly)
        for (final cell in snapshot.sheetCells) {
          await _upsertSheetCell(cell);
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
    if (canonical != null) {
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

    final id = _uuid.v4();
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

  Future<void> _ensureActiveDefaultPersonalSpace(int now) async {
    final activeDefault =
        await (_db.select(_db.spaces)..where(
              (t) => t.isDefaultPersonal.equals(true) & t.deletedAt.isNull(),
            ))
            .getSingleOrNull();
    if (activeDefault != null) return;

    final canonical =
        await (_db.select(_db.spaces)
              ..where((t) => t.id.equals(defaultPersonalSpaceId)))
            .getSingleOrNull();
    if (canonical != null) {
      await (_db.update(_db.spaces)
            ..where((t) => t.id.equals(defaultPersonalSpaceId)))
          .write(
            SpacesCompanion(
              isDefaultPersonal: const Value(true),
              deletedAt: const Value(null),
              updatedAt: Value(now),
            ),
          );
      return;
    }

    await _db
        .into(_db.spaces)
        .insert(
          SpacesCompanion.insert(
            id: _uuid.v4(),
            title: 'Personal',
            description: '',
            kind: SpaceKind.personal.name,
            currencyCode: const Value('INR'),
            iconKey: const Value('wallet'),
            colorKey: const Value('cobalt'),
            date: now,
            enabledModules: jsonEncode([
              SpaceModule.activity.name,
              SpaceModule.budgets.name,
              SpaceModule.insights.name,
            ]),
            isDefaultPersonal: const Value(true),
            version: const Value(1),
            syncStatus: const Value('pending'),
            createdAt: now,
            updatedAt: now,
          ),
        );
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
    await _db.delete(_db.syncState).go();
  }

  Future<void> _upsertSpaceMember(SpaceMember member) async {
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

    await _db
        .into(_db.spaceMembers)
        .insertOnConflictUpdate(_spaceMemberToCompanion(member));
  }

  Future<void> _upsertSheetCell(SheetCell cell) async {
    final existingByPair =
        await (_db.select(_db.sheetCells)..where(
              (t) =>
                  t.rowId.equals(cell.rowId) &
                  t.columnId.equals(cell.columnId),
            ))
            .getSingleOrNull();
    if (existingByPair != null) {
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
      splitMode: SplitMode.fromName(row.splitMode),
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
