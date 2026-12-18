import 'sync_types.dart';

/// Orchestrates local outbox flushing, remote change application, and status.
abstract interface class SyncEngine {
  /// Streams the current synchronization connection/activity state.
  Stream<SyncConnectionState> watchStatus();

  /// Triggers an immediate synchronization cycle.
  Future<void> syncNow();

  /// Starts background synchronization listeners and subscriptions.
  Future<void> start();

  /// Stops background synchronization and closes active connections.
  Future<void> stop();
}

/// Default offline-first engine that emits [SyncConnectionState.offline].
class NoOpSyncEngine implements SyncEngine {
  const NoOpSyncEngine();

  @override
  Stream<SyncConnectionState> watchStatus() =>
      Stream<SyncConnectionState>.value(SyncConnectionState.offline);

  @override
  Future<void> syncNow() async {}

  @override
  Future<void> start() async {}

  @override
  Future<void> stop() async {}
}
