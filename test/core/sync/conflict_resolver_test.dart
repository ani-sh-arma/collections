import 'package:collections/core/sync/sync.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const resolver = LastWriteWinsResolver();

  group('LastWriteWinsResolver', () {
    test('higher updatedAt wins regardless of version or deviceId', () {
      const local = SyncMetadata(
        version: 1,
        updatedByDeviceId: 'device-a',
        createdAt: 1000,
        updatedAt: 2000,
      );
      const remote = SyncMetadata(
        version: 9,
        updatedByDeviceId: 'device-z',
        createdAt: 1000,
        updatedAt: 1999,
      );

      expect(
        resolver.resolve(local: local, remote: remote),
        ConflictWinner.local,
      );
      expect(
        resolver.resolve(local: remote, remote: local),
        ConflictWinner.remote,
      );
    });

    test('breaks updatedAt tie using higher version', () {
      const local = SyncMetadata(
        version: 3,
        updatedByDeviceId: 'device-a',
        createdAt: 1000,
        updatedAt: 2000,
      );
      const remote = SyncMetadata(
        version: 2,
        updatedByDeviceId: 'device-z',
        createdAt: 1000,
        updatedAt: 2000,
      );

      expect(
        resolver.resolve(local: local, remote: remote),
        ConflictWinner.local,
      );
      expect(
        resolver.resolve(local: remote, remote: local),
        ConflictWinner.remote,
      );
    });

    test('breaks updatedAt and version tie using lexicographical deviceId', () {
      const local = SyncMetadata(
        version: 2,
        updatedByDeviceId: 'device-b',
        createdAt: 1000,
        updatedAt: 2000,
      );
      const remote = SyncMetadata(
        version: 2,
        updatedByDeviceId: 'device-a',
        createdAt: 1000,
        updatedAt: 2000,
      );

      expect(
        resolver.resolve(local: local, remote: remote),
        ConflictWinner.local,
      );
      expect(
        resolver.resolve(local: remote, remote: local),
        ConflictWinner.remote,
      );
    });

    test('treats null deviceId as empty string in lexicographical tie-break', () {
      const withDevice = SyncMetadata(
        version: 2,
        updatedByDeviceId: 'device-a',
        createdAt: 1000,
        updatedAt: 2000,
      );
      const withoutDevice = SyncMetadata(
        version: 2,
        updatedByDeviceId: null,
        createdAt: 1000,
        updatedAt: 2000,
      );

      expect(
        resolver.resolve(local: withDevice, remote: withoutDevice),
        ConflictWinner.local,
      );
      expect(
        resolver.resolve(local: withoutDevice, remote: withDevice),
        ConflictWinner.remote,
      );
    });

    test('defaults full tie to remote', () {
      const local = SyncMetadata(
        version: 2,
        updatedByDeviceId: 'device-a',
        createdAt: 1000,
        updatedAt: 2000,
      );
      const remote = SyncMetadata(
        version: 2,
        updatedByDeviceId: 'device-a',
        createdAt: 1000,
        updatedAt: 2000,
      );

      expect(
        resolver.resolve(local: local, remote: remote),
        ConflictWinner.remote,
      );

      const bothNullLocal = SyncMetadata(
        version: 1,
        createdAt: 1000,
        updatedAt: 2000,
      );
      const bothNullRemote = SyncMetadata(
        version: 1,
        createdAt: 1000,
        updatedAt: 2000,
      );

      expect(
        resolver.resolve(local: bothNullLocal, remote: bothNullRemote),
        ConflictWinner.remote,
      );
    });
  });
}
