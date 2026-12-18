import 'dart:typed_data';

import 'sync_types.dart';

/// Cloud storage contract for full snapshot backups (e.g. Drive, S3, iCloud).
abstract interface class CloudBackupProvider {
  /// Uploads snapshot [bytes] with [metadata] and returns stored metadata.
  Future<BackupMetadata> uploadSnapshot(
    Uint8List bytes,
    BackupMetadata metadata,
  );

  /// Lists available backup snapshots in remote storage.
  Future<List<BackupMetadata>> listSnapshots();

  /// Downloads the raw snapshot bytes identified by [backupId].
  Future<Uint8List> downloadSnapshot(String backupId);

  /// Deletes the snapshot identified by [backupId] from remote storage.
  Future<void> deleteSnapshot(String backupId);
}
