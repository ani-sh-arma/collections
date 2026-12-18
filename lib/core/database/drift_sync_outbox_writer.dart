import 'dart:convert';

import 'package:collections/core/sync/sync_outbox_writer.dart';
import 'package:collections/core/sync/sync_types.dart';
import 'package:uuid/uuid.dart';

import 'database.dart';

/// Drift-backed implementation of [SyncOutboxWriter] that persists pending
/// entity mutations into the `sync_outbox` table.
class DriftSyncOutboxWriter implements SyncOutboxWriter {
  final AppDatabase _db;
  final Uuid _uuid;

  DriftSyncOutboxWriter(this._db, {Uuid? uuid}) : _uuid = uuid ?? const Uuid();

  @override
  Future<void> enqueue({
    required SyncEntityType entityType,
    required String entityId,
    required SyncOperation operation,
    required Map<String, Object?> payload,
    int? clientTimestamp,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    await _db.into(_db.syncOutbox).insert(
          SyncOutboxCompanion.insert(
            id: _uuid.v4(),
            entityType: entityType.name,
            entityId: entityId,
            operation: operation.name,
            payloadJson: jsonEncode(payload),
            clientTimestamp: clientTimestamp ?? now,
            createdAt: now,
          ),
        );
  }
}
