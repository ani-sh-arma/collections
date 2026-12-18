import 'sync_types.dart';

/// Backend-agnostic transport contract for pushing/pulling sync mutations.
///
/// Designed to adapt cleanly to Convex (idempotent mutations + reactive
/// subscriptions) or REST/WebSocket backends without leaking SDK types.
abstract interface class SyncTransport {
  /// Pushes a batch of local outbox entries idempotently to the remote backend.
  Future<SyncPushResult> pushMutations(List<OutboxEntry> entries);

  /// Pulls remote changes starting after [cursor], if provided.
  Future<SyncPullResult> pullChanges({String? cursor});

  /// Streams real-time remote change events while connected.
  Stream<RemoteChangeEvent> watchRemoteChanges();

  /// Streams transport connection state transitions.
  Stream<SyncConnectionState> watchConnectionState();

  /// Opens the transport connection or subscription channel.
  Future<void> connect();

  /// Closes the transport connection and releases subscriptions.
  Future<void> disconnect();
}
