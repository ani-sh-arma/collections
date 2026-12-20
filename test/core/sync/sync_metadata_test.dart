import 'package:collections/core/sync/sync.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('SyncMetadata', () {
    test('initial sets defaults and provided deviceId/status', () {
      final meta = SyncMetadata.initial(
        nowMs: 1000,
        deviceId: 'dev-1',
        status: SyncStatus.localOnly,
      );

      expect(meta.version, 1);
      expect(meta.syncStatus, SyncStatus.localOnly);
      expect(meta.lastSyncedAt, isNull);
      expect(meta.updatedByDeviceId, 'dev-1');
      expect(meta.remoteId, isNull);
      expect(meta.deletedAt, isNull);
      expect(meta.createdAt, 1000);
      expect(meta.updatedAt, 1000);
      expect(meta.isDeleted, isFalse);
    });

    test('bump increments version, marks pending, and preserves deviceId when null', () {
      final initial = SyncMetadata(
        version: 2,
        syncStatus: SyncStatus.synced,
        lastSyncedAt: 1500,
        updatedByDeviceId: 'dev-1',
        remoteId: 'remote-123',
        createdAt: 1000,
        updatedAt: 1500,
      );

      final bumpedSameDevice = initial.bump(nowMs: 2000);
      expect(bumpedSameDevice.version, 3);
      expect(bumpedSameDevice.syncStatus, SyncStatus.pending);
      expect(bumpedSameDevice.updatedAt, 2000);
      expect(bumpedSameDevice.updatedByDeviceId, 'dev-1');
      expect(bumpedSameDevice.lastSyncedAt, 1500);
      expect(bumpedSameDevice.remoteId, 'remote-123');

      final bumpedNewDevice = bumpedSameDevice.bump(
        nowMs: 2500,
        deviceId: 'dev-2',
      );
      expect(bumpedNewDevice.version, 4);
      expect(bumpedNewDevice.syncStatus, SyncStatus.pending);
      expect(bumpedNewDevice.updatedAt, 2500);
      expect(bumpedNewDevice.updatedByDeviceId, 'dev-2');
    });

    test('markDeleted bumps metadata and sets deletedAt tombstone', () {
      final synced = SyncMetadata(
        version: 1,
        syncStatus: SyncStatus.synced,
        lastSyncedAt: 1200,
        updatedByDeviceId: 'dev-1',
        createdAt: 1000,
        updatedAt: 1200,
      );

      final deleted = synced.markDeleted(nowMs: 3000, deviceId: 'dev-2');

      expect(deleted.version, 2);
      expect(deleted.syncStatus, SyncStatus.pending);
      expect(deleted.updatedAt, 3000);
      expect(deleted.updatedByDeviceId, 'dev-2');
      expect(deleted.deletedAt, 3000);
      expect(deleted.isDeleted, isTrue);
    });

    test('restore bumps metadata and clears deletedAt to null', () {
      final deleted = SyncMetadata(
        version: 3,
        syncStatus: SyncStatus.synced,
        lastSyncedAt: 3100,
        updatedByDeviceId: 'dev-1',
        deletedAt: 3000,
        createdAt: 1000,
        updatedAt: 3000,
      );

      final restored = deleted.restore(nowMs: 4000);

      expect(restored.version, 4);
      expect(restored.syncStatus, SyncStatus.pending);
      expect(restored.updatedAt, 4000);
      expect(restored.updatedByDeviceId, 'dev-1');
      expect(restored.deletedAt, isNull);
      expect(restored.isDeleted, isFalse);
    });

    test('copyWith preserves omitted nullable fields and clears explicit nulls', () {
      const original = SyncMetadata(
        version: 5,
        syncStatus: SyncStatus.conflict,
        lastSyncedAt: 2000,
        updatedByDeviceId: 'dev-1',
        remoteId: 'convex-id-1',
        deletedAt: 2500,
        createdAt: 1000,
        updatedAt: 2500,
      );

      final unchanged = original.copyWith(version: 6);
      expect(unchanged.version, 6);
      expect(unchanged.lastSyncedAt, 2000);
      expect(unchanged.updatedByDeviceId, 'dev-1');
      expect(unchanged.remoteId, 'convex-id-1');
      expect(unchanged.deletedAt, 2500);

      final cleared = original.copyWith(
        lastSyncedAt: null,
        updatedByDeviceId: null,
        remoteId: null,
        deletedAt: null,
      );
      expect(cleared.lastSyncedAt, isNull);
      expect(cleared.updatedByDeviceId, isNull);
      expect(cleared.remoteId, isNull);
      expect(cleared.deletedAt, isNull);
      expect(cleared.isDeleted, isFalse);
      expect(cleared.version, 5);
      expect(cleared.createdAt, 1000);
      expect(cleared.updatedAt, 2500);
    });

    test('toJson and fromJson round-trip with populated and null fields', () {
      const full = SyncMetadata(
        version: 4,
        syncStatus: SyncStatus.synced,
        lastSyncedAt: 5000,
        updatedByDeviceId: 'dev-9',
        remoteId: 'k17abc',
        deletedAt: 6000,
        createdAt: 1000,
        updatedAt: 6000,
      );

      final fullJson = full.toJson();
      expect(fullJson, <String, Object?>{
        'version': 4,
        'syncStatus': 'synced',
        'lastSyncedAt': 5000,
        'updatedByDeviceId': 'dev-9',
        'remoteId': 'k17abc',
        'deletedAt': 6000,
        'createdAt': 1000,
        'updatedAt': 6000,
      });
      expect(SyncMetadata.fromJson(fullJson), full);

      final sparse = SyncMetadata.initial(nowMs: 1234);
      expect(SyncMetadata.fromJson(sparse.toJson()), sparse);
    });

    test('fromJson handles optional wrongly-typed fields safely and rejects missing required timestamps', () {
      final parsed = SyncMetadata.fromJson({
        'version': 'bad',
        'syncStatus': 123,
        'lastSyncedAt': double.nan,
        'updatedByDeviceId': 42,
        'remoteId': true,
        'deletedAt': double.infinity,
        'createdAt': 1000,
        'updatedAt': 2000,
      });

      expect(parsed.version, 1);
      expect(parsed.syncStatus, SyncStatus.pending);
      expect(parsed.lastSyncedAt, isNull);
      expect(parsed.updatedByDeviceId, isNull);
      expect(parsed.remoteId, isNull);
      expect(parsed.deletedAt, isNull);
      expect(parsed.createdAt, 1000);
      expect(parsed.updatedAt, 2000);

      expect(
        () => SyncMetadata.fromJson({'createdAt': null, 'updatedAt': 'oops'}),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => SyncMetadata.fromJson({'createdAt': double.nan, 'updatedAt': 2000}),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('Sync enums and models', () {
    test('enum fromName handles valid, null, and unknown values', () {
      expect(SyncStatus.fromName('conflict'), SyncStatus.conflict);
      expect(SyncStatus.fromName(null), SyncStatus.pending);
      expect(
        SyncStatus.fromName('unknown', fallback: SyncStatus.localOnly),
        SyncStatus.localOnly,
      );

      expect(SyncOperation.fromName('delete'), SyncOperation.delete);
      expect(SyncOperation.fromName(null), SyncOperation.upsert);
      expect(
        SyncOperation.fromName('bad', fallback: SyncOperation.delete),
        SyncOperation.delete,
      );

      expect(SyncEntityType.fromName('spaceMember'), SyncEntityType.spaceMember);
      expect(
        () => SyncEntityType.fromName(null),
        throwsArgumentError,
      );
      expect(
        () => SyncEntityType.fromName('nonExistent'),
        throwsArgumentError,
      );
    });

    test('OutboxEntry copyWith and JSON round-trip', () {
      const entry = OutboxEntry(
        id: 'ob-1',
        entityType: SyncEntityType.transaction,
        entityId: 'tx-1',
        operation: SyncOperation.upsert,
        payloadJson: '{"amount":100}',
        clientTimestamp: 5000,
        attempts: 2,
        lastError: 'timeout',
        createdAt: 4900,
      );

      expect(OutboxEntry.fromJson(entry.toJson()), entry);
      final retried = entry.copyWith(attempts: 3, lastError: null);
      expect(retried.attempts, 3);
      expect(retried.lastError, isNull);
    });

    test('RemoteChangeEvent and BackupMetadata JSON round-trip', () {
      const change = RemoteChangeEvent(
        entityType: SyncEntityType.budget,
        entityId: 'b-1',
        operation: SyncOperation.delete,
        payload: {'id': 'b-1'},
        serverTimestamp: 9000,
        remoteId: 'r-1',
      );
      expect(RemoteChangeEvent.fromJson(change.toJson()), change);

      const backup = BackupMetadata(
        id: 'bak-1',
        createdAt: 8000,
        sizeBytes: 2048,
        appVersion: '1.0.0+1',
        schemaVersion: 3,
        spaceCount: 4,
        deviceId: 'dev-1',
      );
      expect(BackupMetadata.fromJson(backup.toJson()), backup);
    });

    test('default no-op implementations and InMemoryDeviceIdentityProvider', () async {
      const outbox = NoOpSyncOutboxWriter();
      await outbox.enqueue(
        entityType: SyncEntityType.space,
        entityId: 's-1',
        operation: SyncOperation.upsert,
        payload: const {'id': 's-1'},
      );

      const engine = NoOpSyncEngine();
      await engine.start();
      await engine.syncNow();
      expect(await engine.watchStatus().first, SyncConnectionState.offline);
      await engine.stop();

      final generatedProvider = InMemoryDeviceIdentityProvider();
      final id1 = await generatedProvider.getDeviceId();
      final id2 = await generatedProvider.getDeviceId();
      expect(id1, isNotEmpty);
      expect(id1, id2);

      final fixedProvider = InMemoryDeviceIdentityProvider(deviceId: 'fixed-id');
      expect(await fixedProvider.getDeviceId(), 'fixed-id');
    });
  });
}
