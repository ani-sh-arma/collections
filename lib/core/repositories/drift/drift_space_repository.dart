import 'package:collections/core/database/database.dart';
import 'package:collections/core/database/seed.dart';
import 'package:collections/core/domain/exceptions.dart';
import 'package:collections/core/models/enums.dart';
import 'package:collections/core/models/person.dart';
import 'package:collections/core/models/space.dart';
import 'package:collections/core/repositories/drift/drift_repo_helpers.dart';
import 'package:collections/core/repositories/space_repository.dart';
import 'package:collections/core/sync/device_identity_provider.dart';
import 'package:collections/core/sync/sync_outbox_writer.dart';
import 'package:collections/core/sync/sync_types.dart';
import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

/// Drift-backed implementation of [SpaceRepository] with sync outbox recording.
class DriftSpaceRepository implements SpaceRepository {
  final AppDatabase _db;
  final SyncOutboxWriter _outbox;
  final DeviceIdentityProvider _deviceId;

  static const _uuid = Uuid();

  DriftSpaceRepository(this._db, this._outbox, this._deviceId);

  @override
  Stream<List<Space>> watchSpaces({bool includeArchived = false}) {
    final query = _db.select(_db.spaces)
      ..where((t) {
        final active = t.deletedAt.isNull();
        return includeArchived ? active : active & t.isArchived.equals(false);
      })
      ..orderBy([
        (t) => OrderingTerm.desc(t.isPinned),
        (t) => OrderingTerm.desc(t.isDefaultPersonal),
        (t) => OrderingTerm.desc(t.updatedAt),
      ]);
    return query.watch().map((rows) => rows.map(_spaceFromRow).toList());
  }

  @override
  Stream<List<Space>> watchTrashedSpaces() {
    final query = _db.select(_db.spaces)
      ..where((t) => t.deletedAt.isNotNull())
      ..orderBy([(t) => OrderingTerm.desc(t.deletedAt)]);
    return query.watch().map((rows) => rows.map(_spaceFromRow).toList());
  }

  @override
  Stream<Space?> watchSpace(String id) {
    final query = _db.select(_db.spaces)
      ..where((t) => t.id.equals(id) & t.deletedAt.isNull());
    return query.watchSingleOrNull().map(
      (row) => row == null ? null : _spaceFromRow(row),
    );
  }

  @override
  Future<Space?> getSpaceById(String id) async {
    final row = await (_db.select(_db.spaces)
          ..where((t) => t.id.equals(id) & t.deletedAt.isNull()))
        .getSingleOrNull();
    return row == null ? null : _spaceFromRow(row);
  }

  @override
  Future<bool> hasMonetaryData(String spaceId) async {
    final row = await _db.customSelect(
      '''
      SELECT (
        EXISTS (SELECT 1 FROM transactions WHERE space_id = ?) OR
        EXISTS (SELECT 1 FROM settlements WHERE space_id = ?) OR
        EXISTS (SELECT 1 FROM plan_items WHERE space_id = ?) OR
        EXISTS (SELECT 1 FROM budgets WHERE space_id = ?) OR
        EXISTS (
          SELECT 1 FROM sheet_cells sc
          INNER JOIN sheet_columns col ON col.id = sc.column_id
          WHERE col.space_id = ?
            AND (sc.value_minor IS NOT NULL OR sc.value_number IS NOT NULL)
        )
      ) AS has_data
      ''',
      variables: [
        Variable.withString(spaceId),
        Variable.withString(spaceId),
        Variable.withString(spaceId),
        Variable.withString(spaceId),
        Variable.withString(spaceId),
      ],
    ).getSingle();
    return readIntAggregate(row, 'has_data') != 0;
  }

  @override
  Future<Space> createSpace(
    Space space, {
    List<String> memberPersonIds = const [],
  }) {
    return _db.transaction(() async {
      final now = nowEpochMs();
      final deviceId = await _deviceId.getDeviceId();
      final spaceId = space.id.isEmpty ? _uuid.v4() : space.id;

      if (space.isDefaultPersonal) {
        final existingDefault = await (_db.select(_db.spaces)
              ..where(
                (t) =>
                    t.isDefaultPersonal.equals(true) & t.deletedAt.isNull(),
              ))
            .getSingleOrNull();
        if (existingDefault != null) {
          throw const DomainValidationException(
            'A default personal space already exists.',
          );
        }
      }

      final existingSelf = await (_db.select(_db.people)
            ..where((t) => t.isSelf.equals(true) & t.deletedAt.isNull()))
          .getSingleOrNull();
      final ownerPersonId = existingSelf?.id ?? selfPersonId;
      if (existingSelf == null) {
        final fallbackOwner = await (_db.select(_db.people)
              ..where((t) => t.id.equals(ownerPersonId) & t.deletedAt.isNull()))
            .getSingleOrNull();
        if (fallbackOwner == null) {
          throw const DomainValidationException('Self person not found.');
        }
      }

      final extraMemberIds = <String>{
        for (final id in memberPersonIds)
          if (id != ownerPersonId) id,
      };
      if (extraMemberIds.isNotEmpty) {
        final foundPeople = await (_db.select(_db.people)
              ..where(
                (t) => t.id.isIn(extraMemberIds.toList()) & t.deletedAt.isNull(),
              ))
            .get();
        final foundIds = {for (final p in foundPeople) p.id};
        for (final requestedId in extraMemberIds) {
          if (!foundIds.contains(requestedId)) {
            throw DomainValidationException('Person not found: $requestedId');
          }
        }
      }

      final trimmedTitle = space.title.trim();
      if (trimmedTitle.isEmpty) {
        throw const DomainValidationException('Space title cannot be empty.');
      }
      if (space.targetMinor != null && space.targetMinor! < 0) {
        throw const DomainValidationException(
          'Space target amount cannot be negative.',
        );
      }
      if (space.perMemberTargetMinor != null &&
          space.perMemberTargetMinor! < 0) {
        throw const DomainValidationException(
          'Per-member target amount cannot be negative.',
        );
      }
      final normalizedCurrency = space.currencyCode.trim().toUpperCase();
      final resolvedCurrency =
          normalizedCurrency.isEmpty ? 'INR' : normalizedCurrency;

      final createdSpace = space.copyWith(
        id: spaceId,
        title: trimmedTitle,
        currencyCode: resolvedCurrency,
        sync: SyncMetadata.initial(nowMs: now, deviceId: deviceId),
      );

      await _db.into(_db.spaces).insert(_spaceToCompanion(createdSpace));
      await _outbox.enqueue(
        entityType: SyncEntityType.space,
        entityId: createdSpace.id,
        operation: SyncOperation.upsert,
        payload: createdSpace.toJson(),
      );

      final ownerMember = SpaceMember(
        id: _uuid.v4(),
        spaceId: createdSpace.id,
        personId: ownerPersonId,
        role: MemberRole.owner,
        joinedAtMs: now,
        sync: SyncMetadata.initial(nowMs: now, deviceId: deviceId),
      );
      await _db.into(_db.spaceMembers).insert(_memberToCompanion(ownerMember));
      await _outbox.enqueue(
        entityType: SyncEntityType.spaceMember,
        entityId: ownerMember.id,
        operation: SyncOperation.upsert,
        payload: ownerMember.toJson(),
      );

      for (final memberPersonId in extraMemberIds) {
        final member = SpaceMember(
          id: _uuid.v4(),
          spaceId: createdSpace.id,
          personId: memberPersonId,
          role: MemberRole.member,
          joinedAtMs: now,
          sync: SyncMetadata.initial(nowMs: now, deviceId: deviceId),
        );
        await _db.into(_db.spaceMembers).insert(_memberToCompanion(member));
        await _outbox.enqueue(
          entityType: SyncEntityType.spaceMember,
          entityId: member.id,
          operation: SyncOperation.upsert,
          payload: member.toJson(),
        );
      }

      return createdSpace;
    });
  }

  @override
  Future<Space> updateSpace(Space space) {
    return _db.transaction(() async {
      final existing = await assertSpaceUnlocked(_db, space.id);
      final trimmedTitle = space.title.trim();
      if (trimmedTitle.isEmpty) {
        throw const DomainValidationException('Space title cannot be empty.');
      }
      if (space.targetMinor != null && space.targetMinor! < 0) {
        throw const DomainValidationException(
          'Space target amount cannot be negative.',
        );
      }
      if (space.perMemberTargetMinor != null &&
          space.perMemberTargetMinor! < 0) {
        throw const DomainValidationException(
          'Per-member target amount cannot be negative.',
        );
      }

      final nextCurrency = space.currencyCode.trim().toUpperCase();
      final existingCurrency = existing.currencyCode.trim().toUpperCase();
      final resolvedCurrency =
          nextCurrency.isEmpty ? existingCurrency : nextCurrency;
      if (resolvedCurrency != existingCurrency &&
          await hasMonetaryData(space.id)) {
        throw const DomainValidationException(
          'Cannot change currency once a space has recorded amounts.',
        );
      }
      if (existing.isDefaultPersonal && space.kind.name != existing.kind) {
        throw const DomainValidationException(
          'Cannot change the kind of the default Personal space.',
        );
      }
      if (existing.isDefaultPersonal && space.isArchived) {
        throw const DomainValidationException(
          'Cannot archive the default Personal space.',
        );
      }

      final now = nowEpochMs();
      final deviceId = await _deviceId.getDeviceId();

      final updated = space.copyWith(
        title: trimmedTitle,
        currencyCode: resolvedCurrency,
        isDefaultPersonal: existing.isDefaultPersonal,
        sync: _syncFromRow(
          version: existing.version,
          syncStatus: existing.syncStatus,
          lastSyncedAt: existing.lastSyncedAt,
          updatedByDeviceId: existing.updatedByDeviceId,
          remoteId: existing.remoteId,
          deletedAt: existing.deletedAt,
          createdAt: existing.createdAt,
          updatedAt: existing.updatedAt,
        ).bump(nowMs: now, deviceId: deviceId),
      );

      await (_db.update(_db.spaces)..where((t) => t.id.equals(space.id)))
          .write(_spaceToCompanion(updated));

      await _outbox.enqueue(
        entityType: SyncEntityType.space,
        entityId: updated.id,
        operation: SyncOperation.upsert,
        payload: updated.toJson(),
      );

      if (existing.perMemberTargetMinor != updated.perMemberTargetMinor) {
        await recalculateSheetRowPaymentStatusesInTx(
          _db,
          outbox: _outbox,
          spaceId: updated.id,
          perMemberTargetMinor: updated.perMemberTargetMinor,
          nowMs: now,
          deviceId: deviceId,
        );
      }

      return updated;
    });
  }

  @override
  Future<void> setLocked(String spaceId, bool locked) {
    return _mutateActiveSpaceFlags(
      spaceId,
      (current) => current.copyWith(isLocked: locked),
    );
  }

  @override
  Future<void> setArchived(String spaceId, bool archived) {
    return _mutateActiveSpaceFlags(spaceId, (current) {
      if (current.isDefaultPersonal && archived) {
        throw const DomainValidationException(
          'Cannot archive the default Personal space.',
        );
      }
      return current.copyWith(isArchived: archived);
    });
  }

  @override
  Future<void> setPinned(String spaceId, bool pinned) {
    return _mutateActiveSpaceFlags(
      spaceId,
      (current) => current.copyWith(isPinned: pinned),
    );
  }

  Future<void> _mutateActiveSpaceFlags(
    String spaceId,
    Space Function(Space current) transform,
  ) {
    return _db.transaction(() async {
      final existing = await (_db.select(_db.spaces)
            ..where((t) => t.id.equals(spaceId) & t.deletedAt.isNull()))
          .getSingleOrNull();
      if (existing == null) {
        throw DomainValidationException('Space not found: $spaceId');
      }

      final now = nowEpochMs();
      final deviceId = await _deviceId.getDeviceId();
      final current = _spaceFromRow(existing);
      final updated = transform(
        current,
      ).copyWith(sync: current.sync.bump(nowMs: now, deviceId: deviceId));

      await (_db.update(_db.spaces)..where((t) => t.id.equals(spaceId)))
          .write(_spaceToCompanion(updated));

      await _outbox.enqueue(
        entityType: SyncEntityType.space,
        entityId: updated.id,
        operation: SyncOperation.upsert,
        payload: updated.toJson(),
      );
    });
  }

  @override
  Future<void> softDeleteSpace(String spaceId) {
    return _db.transaction(() async {
      final existing = await (_db.select(_db.spaces)
            ..where((t) => t.id.equals(spaceId) & t.deletedAt.isNull()))
          .getSingleOrNull();
      if (existing == null) {
        throw DomainValidationException('Space not found: $spaceId');
      }
      if (existing.isDefaultPersonal) {
        throw const DomainValidationException(
          'Cannot delete the default personal space.',
        );
      }
      await assertSpaceUnlocked(_db, spaceId);

      final now = nowEpochMs();
      final deviceId = await _deviceId.getDeviceId();
      final current = _spaceFromRow(existing);
      final deleted = current.copyWith(
        sync: current.sync.markDeleted(nowMs: now, deviceId: deviceId),
      );

      await (_db.update(_db.spaces)..where((t) => t.id.equals(spaceId)))
          .write(_spaceToCompanion(deleted));

      await _outbox.enqueue(
        entityType: SyncEntityType.space,
        entityId: deleted.id,
        operation: SyncOperation.delete,
        payload: deleted.toJson(),
      );
    });
  }

  @override
  Future<void> restoreSpace(String spaceId) {
    return _db.transaction(() async {
      final existing = await (_db.select(_db.spaces)
            ..where((t) => t.id.equals(spaceId)))
          .getSingleOrNull();
      if (existing == null) {
        throw DomainValidationException('Space not found: $spaceId');
      }
      if (existing.deletedAt == null) return;

      if (existing.isDefaultPersonal) {
        final otherDefault = await (_db.select(_db.spaces)
              ..where(
                (t) =>
                    t.isDefaultPersonal.equals(true) &
                    t.deletedAt.isNull() &
                    t.id.equals(spaceId).not(),
              ))
            .getSingleOrNull();
        if (otherDefault != null) {
          throw const DomainValidationException(
            'Another active default Personal space already exists.',
          );
        }
      }

      final now = nowEpochMs();
      final deviceId = await _deviceId.getDeviceId();
      final current = _spaceFromRow(existing);
      final restored = current.copyWith(
        sync: current.sync.restore(nowMs: now, deviceId: deviceId),
      );

      await (_db.update(_db.spaces)..where((t) => t.id.equals(spaceId)))
          .write(_spaceToCompanion(restored));

      await _outbox.enqueue(
        entityType: SyncEntityType.space,
        entityId: restored.id,
        operation: SyncOperation.upsert,
        payload: restored.toJson(),
      );
    });
  }

  @override
  Future<void> permanentlyDeleteSpace(String spaceId) {
    return _db.transaction(() async {
      final existing = await (_db.select(_db.spaces)
            ..where((t) => t.id.equals(spaceId)))
          .getSingleOrNull();
      if (existing == null) {
        throw DomainValidationException('Space not found: $spaceId');
      }
      if (existing.isDefaultPersonal) {
        throw const DomainValidationException(
          'Cannot permanently delete the default personal space.',
        );
      }
      if (existing.deletedAt == null && existing.isLocked) {
        throw SpaceLockedException(spaceId);
      }

      final now = nowEpochMs();
      final deviceId = await _deviceId.getDeviceId();
      final current = _spaceFromRow(existing);
      final tombstone = existing.deletedAt == null
          ? current.copyWith(
              sync: current.sync.markDeleted(nowMs: now, deviceId: deviceId),
            )
          : current;

      await (_db.delete(_db.spaces)..where((t) => t.id.equals(spaceId))).go();

      await _outbox.enqueue(
        entityType: SyncEntityType.space,
        entityId: spaceId,
        operation: SyncOperation.delete,
        payload: tombstone.toJson(),
      );
    });
  }

  @override
  Stream<List<Person>> watchSpaceMembers(String spaceId) {
    final query = _db.select(_db.people).join([
      innerJoin(
        _db.spaceMembers,
        _db.spaceMembers.personId.equalsExp(_db.people.id),
      ),
    ])
      ..where(
        _db.spaceMembers.spaceId.equals(spaceId) &
            _db.spaceMembers.deletedAt.isNull() &
            _db.people.deletedAt.isNull(),
      )
      ..orderBy([
        OrderingTerm.desc(_db.people.isSelf),
        OrderingTerm.asc(_db.people.name),
      ]);

    return query.watch().map(
      (rows) => rows
          .map((row) => _personFromRow(row.readTable(_db.people)))
          .toList(),
    );
  }

  @override
  Future<void> addMember(
    String spaceId,
    String personId, {
    MemberRole role = MemberRole.member,
  }) {
    return _db.transaction(() async {
      await assertSpaceUnlocked(_db, spaceId);

      final person = await (_db.select(_db.people)
            ..where((t) => t.id.equals(personId) & t.deletedAt.isNull()))
          .getSingleOrNull();
      if (person == null) {
        throw DomainValidationException('Person not found: $personId');
      }

      final existing = await (_db.select(_db.spaceMembers)
            ..where(
              (t) => t.spaceId.equals(spaceId) & t.personId.equals(personId),
            ))
          .getSingleOrNull();

      if (existing != null && existing.deletedAt == null) {
        return;
      }

      final now = nowEpochMs();
      final deviceId = await _deviceId.getDeviceId();

      if (existing != null) {
        final current = _memberFromRow(existing);
        final restored = current.copyWith(
          role: role,
          joinedAtMs: now,
          sync: current.sync.restore(nowMs: now, deviceId: deviceId),
        );
        await (_db.update(_db.spaceMembers)
              ..where((t) => t.id.equals(existing.id)))
            .write(_memberToCompanion(restored));
        await _outbox.enqueue(
          entityType: SyncEntityType.spaceMember,
          entityId: restored.id,
          operation: SyncOperation.upsert,
          payload: restored.toJson(),
        );
        return;
      }

      final member = SpaceMember(
        id: _uuid.v4(),
        spaceId: spaceId,
        personId: personId,
        role: role,
        joinedAtMs: now,
        sync: SyncMetadata.initial(nowMs: now, deviceId: deviceId),
      );
      await _db.into(_db.spaceMembers).insert(_memberToCompanion(member));
      await _outbox.enqueue(
        entityType: SyncEntityType.spaceMember,
        entityId: member.id,
        operation: SyncOperation.upsert,
        payload: member.toJson(),
      );
    });
  }

  @override
  Future<void> removeMember(String spaceId, String personId) {
    return _db.transaction(() async {
      await assertSpaceUnlocked(_db, spaceId);

      final existing = await (_db.select(_db.spaceMembers)
            ..where(
              (t) =>
                  t.spaceId.equals(spaceId) &
                  t.personId.equals(personId) &
                  t.deletedAt.isNull(),
            ))
          .getSingleOrNull();
      if (existing == null) {
        return;
      }
      if (existing.role == MemberRole.owner.name) {
        throw const DomainValidationException(
          'Cannot remove the space owner.',
        );
      }
      final person = await (_db.select(_db.people)
            ..where((p) => p.id.equals(personId)))
          .getSingleOrNull();
      if (person != null && person.isSelf) {
        throw const DomainValidationException(
          'Cannot remove yourself from a space.',
        );
      }

      final now = nowEpochMs();
      final deviceId = await _deviceId.getDeviceId();
      final current = _memberFromRow(existing);
      final deleted = current.copyWith(
        sync: current.sync.markDeleted(nowMs: now, deviceId: deviceId),
      );

      await (_db.update(_db.spaceMembers)
            ..where((t) => t.id.equals(existing.id)))
          .write(_memberToCompanion(deleted));

      await _outbox.enqueue(
        entityType: SyncEntityType.spaceMember,
        entityId: deleted.id,
        operation: SyncOperation.delete,
        payload: deleted.toJson(),
      );
    });
  }

  @override
  Stream<List<SpaceSummary>> watchSpaceSummaries({
    bool includeArchived = false,
  }) {
    final archivedFilter = includeArchived ? '' : 'AND s.is_archived = 0';
    final sql = '''
      SELECT
        s.*,
        COALESCE((
          SELECT SUM(
            CASE WHEN t.type IN ('expense', 'poolOut') THEN t.amount_minor ELSE 0 END
          )
          FROM transactions t
          WHERE t.space_id = s.id AND t.deleted_at IS NULL
        ), 0) AS total_spent_minor,
        (
          COALESCE((
            SELECT SUM(
              CASE WHEN t.type IN ('poolIn', 'income') THEN t.amount_minor ELSE 0 END
            )
            FROM transactions t
            WHERE t.space_id = s.id AND t.deleted_at IS NULL
          ), 0)
          + COALESCE((
            SELECT SUM(COALESCE(sc.value_minor, 0))
            FROM sheet_cells sc
            INNER JOIN sheet_rows sr ON sr.id = sc.row_id
            INNER JOIN sheet_columns col ON col.id = sc.column_id
            WHERE sr.space_id = s.id
              AND col.space_id = s.id
              AND sr.deleted_at IS NULL
              AND col.deleted_at IS NULL
              AND sc.deleted_at IS NULL
              AND col.type = 'currency'
              AND col.is_summed = 1
          ), 0)
        ) AS total_collected_minor,
        COALESCE((
          SELECT COUNT(*)
          FROM space_members sm
          INNER JOIN people p ON p.id = sm.person_id AND p.deleted_at IS NULL
          WHERE sm.space_id = s.id AND sm.deleted_at IS NULL
        ), 0) AS member_count,
        COALESCE((
          SELECT COUNT(*)
          FROM sheet_rows sr
          WHERE sr.space_id = s.id
            AND sr.deleted_at IS NULL
            AND sr.payment_status = 'paid'
        ), 0) AS paid_row_count,
        COALESCE((
          SELECT COUNT(*)
          FROM sheet_rows sr
          WHERE sr.space_id = s.id
            AND sr.deleted_at IS NULL
        ), 0) AS total_row_count,
        (
          COALESCE((
            SELECT SUM(tp.amount_minor)
            FROM transaction_payments tp
            INNER JOIN transactions t ON t.id = tp.transaction_id
            WHERE t.space_id = s.id
              AND t.deleted_at IS NULL
              AND t.type IN ('expense', 'iou')
              AND t.split_mode != 'none'
              AND EXISTS (
                SELECT 1 FROM transaction_splits ts_chk
                WHERE ts_chk.transaction_id = t.id AND ts_chk.deleted_at IS NULL
              )
              AND tp.deleted_at IS NULL
              AND tp.person_id = (
                SELECT p.id FROM people p WHERE p.is_self = 1 AND p.deleted_at IS NULL LIMIT 1
              )
          ), 0)
          - COALESCE((
            SELECT SUM(ts.share_minor)
            FROM transaction_splits ts
            INNER JOIN transactions t ON t.id = ts.transaction_id
            WHERE t.space_id = s.id
              AND t.deleted_at IS NULL
              AND t.type IN ('expense', 'iou')
              AND t.split_mode != 'none'
              AND EXISTS (
                SELECT 1 FROM transaction_payments tp_chk
                WHERE tp_chk.transaction_id = t.id AND tp_chk.deleted_at IS NULL
              )
              AND ts.deleted_at IS NULL
              AND ts.person_id = (
                SELECT p.id FROM people p WHERE p.is_self = 1 AND p.deleted_at IS NULL LIMIT 1
              )
          ), 0)
          + COALESCE((
            SELECT SUM(st.amount_minor)
            FROM settlements st
            WHERE st.space_id = s.id
              AND st.deleted_at IS NULL
              AND st.from_person_id = (
                SELECT p.id FROM people p WHERE p.is_self = 1 AND p.deleted_at IS NULL LIMIT 1
              )
          ), 0)
          - COALESCE((
            SELECT SUM(st.amount_minor)
            FROM settlements st
            WHERE st.space_id = s.id
              AND st.deleted_at IS NULL
              AND st.to_person_id = (
                SELECT p.id FROM people p WHERE p.is_self = 1 AND p.deleted_at IS NULL LIMIT 1
              )
          ), 0)
        ) AS user_net_minor
      FROM spaces s
      WHERE s.deleted_at IS NULL
        $archivedFilter
      ORDER BY s.is_pinned DESC, s.is_default_personal DESC, s.updated_at DESC
    ''';

    return _db
        .customSelect(
          sql,
          readsFrom: {
            _db.spaces,
            _db.transactions,
            _db.transactionPayments,
            _db.transactionSplits,
            _db.settlements,
            _db.spaceMembers,
            _db.sheetRows,
            _db.sheetColumns,
            _db.sheetCells,
            _db.people,
          },
        )
        .watch()
        .map(
          (rows) => rows.map((row) {
            final spaceRow = _db.spaces.map(row.data);
            return SpaceSummary(
              space: _spaceFromRow(spaceRow),
              totalSpentMinor: readIntAggregate(row, 'total_spent_minor'),
              totalCollectedMinor: readIntAggregate(
                row,
                'total_collected_minor',
              ),
              userNetMinor: readIntAggregate(row, 'user_net_minor'),
              memberCount: readIntAggregate(row, 'member_count'),
              paidRowCount: readIntAggregate(row, 'paid_row_count'),
              totalRowCount: readIntAggregate(row, 'total_row_count'),
            );
          }).toList(),
        );
  }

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
      sync: _syncFromRow(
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

  SpacesCompanion _spaceToCompanion(Space space) {
    return SpacesCompanion(
      id: Value(space.id),
      title: Value(space.title),
      description: Value(space.description),
      kind: Value(space.kind.name),
      currencyCode: Value(space.currencyCode),
      iconKey: Value(space.iconKey),
      colorKey: Value(space.colorKey),
      targetMinor: Value(space.targetMinor),
      perMemberTargetMinor: Value(space.perMemberTargetMinor),
      date: Value(space.dateMs),
      enabledModules: Value(encodeModules(space.enabledModules)),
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
      createdAt: Value(space.sync.createdAt),
      updatedAt: Value(space.sync.updatedAt),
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
      sync: _syncFromRow(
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

  SpaceMember _memberFromRow(SpaceMemberDbRow row) {
    return SpaceMember(
      id: row.id,
      spaceId: row.spaceId,
      personId: row.personId,
      role: enumFromName(MemberRole.values, row.role, MemberRole.member),
      joinedAtMs: row.joinedAt,
      sync: _syncFromRow(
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

  SpaceMembersCompanion _memberToCompanion(SpaceMember member) {
    return SpaceMembersCompanion(
      id: Value(member.id),
      spaceId: Value(member.spaceId),
      personId: Value(member.personId),
      role: Value(member.role.name),
      joinedAt: Value(member.joinedAtMs),
      version: Value(member.sync.version),
      syncStatus: Value(member.sync.syncStatus.name),
      lastSyncedAt: Value(member.sync.lastSyncedAt),
      updatedByDeviceId: Value(member.sync.updatedByDeviceId),
      remoteId: Value(member.sync.remoteId),
      deletedAt: Value(member.sync.deletedAt),
      createdAt: Value(member.sync.createdAt),
      updatedAt: Value(member.sync.updatedAt),
    );
  }

  SyncMetadata _syncFromRow({
    required int version,
    required String syncStatus,
    required int? lastSyncedAt,
    required String? updatedByDeviceId,
    required String? remoteId,
    required int? deletedAt,
    required int createdAt,
    required int updatedAt,
  }) {
    return syncFromColumns(
      version: version,
      syncStatus: syncStatus,
      lastSyncedAt: lastSyncedAt,
      updatedByDeviceId: updatedByDeviceId,
      remoteId: remoteId,
      deletedAt: deletedAt,
      createdAt: createdAt,
      updatedAt: updatedAt,
    );
  }
}
