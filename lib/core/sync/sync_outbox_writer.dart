import 'sync_types.dart';

/// Records local entity mutations for deferred synchronization.
abstract interface class SyncOutboxWriter {
  /// Enqueues an idempotent mutation for [entityType] / [entityId].
  Future<void> enqueue({
    required SyncEntityType entityType,
    required String entityId,
    required SyncOperation operation,
    required Map<String, Object?> payload,
  });
}

/// Default offline-first outbox writer that performs no work.
class NoOpSyncOutboxWriter implements SyncOutboxWriter {
  const NoOpSyncOutboxWriter();

  @override
  Future<void> enqueue({
    required SyncEntityType entityType,
    required String entityId,
    required SyncOperation operation,
    required Map<String, Object?> payload,
  }) async {}
}
