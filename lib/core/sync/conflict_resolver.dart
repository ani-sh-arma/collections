import 'sync_types.dart';

/// Winning side when resolving a sync conflict between local and remote state.
enum ConflictWinner { local, remote }

/// Strategy for choosing a winner between diverging [SyncMetadata] versions.
abstract interface class ConflictResolver {
  /// Determines whether [local] or [remote] wins.
  ConflictWinner resolve({
    required SyncMetadata local,
    required SyncMetadata remote,
  });
}

/// Deterministic Last-Write-Wins resolver using timestamp, version, and device ID.
class LastWriteWinsResolver implements ConflictResolver {
  const LastWriteWinsResolver();

  @override
  ConflictWinner resolve({
    required SyncMetadata local,
    required SyncMetadata remote,
  }) {
    if (local.updatedAt != remote.updatedAt) {
      return local.updatedAt > remote.updatedAt
          ? ConflictWinner.local
          : ConflictWinner.remote;
    }

    if (local.version != remote.version) {
      return local.version > remote.version
          ? ConflictWinner.local
          : ConflictWinner.remote;
    }

    final localDevice = local.updatedByDeviceId ?? '';
    final remoteDevice = remote.updatedByDeviceId ?? '';
    final deviceComparison = localDevice.compareTo(remoteDevice);
    if (deviceComparison != 0) {
      return deviceComparison > 0
          ? ConflictWinner.local
          : ConflictWinner.remote;
    }

    return ConflictWinner.remote;
  }
}
