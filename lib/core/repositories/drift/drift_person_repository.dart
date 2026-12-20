import 'package:collections/core/database/database.dart';
import 'package:collections/core/domain/exceptions.dart';
import 'package:collections/core/models/person.dart';
import 'package:collections/core/repositories/drift/drift_repo_helpers.dart';
import 'package:collections/core/repositories/person_repository.dart';
import 'package:collections/core/sync/device_identity_provider.dart';
import 'package:collections/core/sync/sync_outbox_writer.dart';
import 'package:collections/core/sync/sync_types.dart';
import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

/// Drift-backed implementation of [PersonRepository] with sync outbox recording.
class DriftPersonRepository implements PersonRepository {
  final AppDatabase _db;
  final SyncOutboxWriter _outbox;
  final DeviceIdentityProvider _deviceId;

  static const _uuid = Uuid();

  DriftPersonRepository(this._db, this._outbox, this._deviceId);

  @override
  Stream<List<Person>> watchPeople() {
    final query = _db.select(_db.people)
      ..where((t) => t.deletedAt.isNull())
      ..orderBy([
        (t) => OrderingTerm.desc(t.isSelf),
        (t) => OrderingTerm.asc(t.name),
      ]);
    return query.watch().map((rows) => rows.map(_personFromRow).toList());
  }

  @override
  Stream<Person?> watchPerson(String id) {
    final query = _db.select(_db.people)
      ..where((t) => t.id.equals(id) & t.deletedAt.isNull());
    return query.watchSingleOrNull().map(
      (row) => row == null ? null : _personFromRow(row),
    );
  }

  @override
  Future<Person?> getPersonById(String id) async {
    final row = await (_db.select(_db.people)
          ..where((t) => t.id.equals(id) & t.deletedAt.isNull()))
        .getSingleOrNull();
    return row == null ? null : _personFromRow(row);
  }

  @override
  Future<Person> getSelf() async {
    final row = await (_db.select(_db.people)
          ..where((t) => t.isSelf.equals(true) & t.deletedAt.isNull()))
        .getSingleOrNull();
    if (row == null) {
      throw const DomainValidationException('Self person not found.');
    }
    return _personFromRow(row);
  }

  @override
  Future<Person> createPerson(Person person) {
    return _db.transaction(() async {
      if (person.isSelf) {
        final existingSelf = await (_db.select(_db.people)
              ..where((t) => t.isSelf.equals(true) & t.deletedAt.isNull()))
            .getSingleOrNull();
        if (existingSelf != null) {
          throw const DomainValidationException(
            'A self person already exists.',
          );
        }
      }

      final now = nowEpochMs();
      final deviceId = await _deviceId.getDeviceId();
      final personId = person.id.isEmpty ? _uuid.v4() : person.id;

      final created = person.copyWith(
        id: personId,
        sync: SyncMetadata.initial(nowMs: now, deviceId: deviceId),
      );

      await _db.into(_db.people).insert(_personToCompanion(created));
      await _outbox.enqueue(
        entityType: SyncEntityType.person,
        entityId: created.id,
        operation: SyncOperation.upsert,
        payload: created.toJson(),
      );

      return created;
    });
  }

  @override
  Future<Person> updatePerson(Person person) {
    return _db.transaction(() async {
      final existing = await _requireActivePersonRow(person.id);
      final now = nowEpochMs();
      final deviceId = await _deviceId.getDeviceId();
      final current = _personFromRow(existing);

      final updated = person.copyWith(
        isSelf: existing.isSelf,
        sync: current.sync.bump(nowMs: now, deviceId: deviceId),
      );

      await (_db.update(_db.people)..where((t) => t.id.equals(person.id)))
          .write(_personToCompanion(updated));

      await _outbox.enqueue(
        entityType: SyncEntityType.person,
        entityId: updated.id,
        operation: SyncOperation.upsert,
        payload: updated.toJson(),
      );

      return updated;
    });
  }

  @override
  Future<void> softDeletePerson(String personId) {
    return _db.transaction(() async {
      final existing = await _requireActivePersonRow(personId);
      if (existing.isSelf) {
        throw const DomainValidationException(
          'Cannot delete the self person.',
        );
      }

      final now = nowEpochMs();
      final deviceId = await _deviceId.getDeviceId();
      final current = _personFromRow(existing);
      final deleted = current.copyWith(
        sync: current.sync.markDeleted(nowMs: now, deviceId: deviceId),
      );

      await (_db.update(_db.people)..where((t) => t.id.equals(personId)))
          .write(_personToCompanion(deleted));

      await _outbox.enqueue(
        entityType: SyncEntityType.person,
        entityId: deleted.id,
        operation: SyncOperation.delete,
        payload: deleted.toJson(),
      );
    });
  }

  @override
  Future<void> restorePerson(String personId) {
    return _db.transaction(() async {
      final existing = await (_db.select(_db.people)
            ..where((t) => t.id.equals(personId)))
          .getSingleOrNull();
      if (existing == null) {
        throw DomainValidationException('Person not found: $personId');
      }
      if (existing.deletedAt == null) return;

      if (existing.isSelf && existing.deletedAt != null) {
        final activeSelf = await (_db.select(_db.people)
              ..where((t) => t.isSelf.equals(true) & t.deletedAt.isNull()))
            .getSingleOrNull();
        if (activeSelf != null) {
          throw const DomainValidationException(
            'An active self person already exists.',
          );
        }
      }

      final now = nowEpochMs();
      final deviceId = await _deviceId.getDeviceId();
      final current = _personFromRow(existing);
      final restored = current.copyWith(
        sync: current.sync.restore(nowMs: now, deviceId: deviceId),
      );

      await (_db.update(_db.people)..where((t) => t.id.equals(personId)))
          .write(_personToCompanion(restored));

      await _outbox.enqueue(
        entityType: SyncEntityType.person,
        entityId: restored.id,
        operation: SyncOperation.upsert,
        payload: restored.toJson(),
      );
    });
  }

  Future<PersonDbRow> _requireActivePersonRow(String personId) async {
    final row = await (_db.select(_db.people)
          ..where((t) => t.id.equals(personId) & t.deletedAt.isNull()))
        .getSingleOrNull();
    if (row == null) {
      throw DomainValidationException('Person not found: $personId');
    }
    return row;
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

  PeopleCompanion _personToCompanion(Person person) {
    return PeopleCompanion(
      id: Value(person.id),
      name: Value(person.name),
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
      createdAt: Value(person.sync.createdAt),
      updatedAt: Value(person.sync.updatedAt),
    );
  }
}
