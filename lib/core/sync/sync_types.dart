import 'package:collections/core/models/model_helpers.dart';
import 'package:equatable/equatable.dart';

/// Synchronization state of a local record relative to a remote backend.
enum SyncStatus {
  pending,
  synced,
  conflict,
  localOnly;

  /// Parses [value] into a [SyncStatus], returning [fallback] when unknown or null.
  static SyncStatus fromName(
    String? value, {
    SyncStatus fallback = SyncStatus.pending,
  }) {
    if (value == null) return fallback;
    return SyncStatus.values.asNameMap()[value] ?? fallback;
  }
}

/// Mutation operation recorded in the sync outbox or received from remote.
enum SyncOperation {
  upsert,
  delete;

  /// Parses [value] into a [SyncOperation], returning [fallback] when unknown or null.
  static SyncOperation fromName(
    String? value, {
    SyncOperation fallback = SyncOperation.upsert,
  }) {
    if (value == null) return fallback;
    return SyncOperation.values.asNameMap()[value] ?? fallback;
  }
}

/// Entity types supported by the sync layer.
enum SyncEntityType {
  space,
  person,
  spaceMember,
  category,
  transaction,
  transactionPayment,
  transactionSplit,
  settlement,
  planItem,
  budget,
  sheetColumn,
  sheetRow,
  sheetCell;

  /// Parses [value] into a [SyncEntityType], throwing [ArgumentError] if invalid.
  static SyncEntityType fromName(String? value) {
    if (value == null) {
      throw ArgumentError.notNull('value');
    }
    final match = SyncEntityType.values.asNameMap()[value];
    if (match == null) {
      throw ArgumentError.value(value, 'value', 'Unknown SyncEntityType');
    }
    return match;
  }
}

/// Transport and engine connectivity lifecycle state.
enum SyncConnectionState {
  offline,
  connecting,
  connected,
  syncing,
  error,
}

/// Synchronization metadata attached to syncable domain entities.
class SyncMetadata extends Equatable {
  static const Object _unset = Object();

  final int version;
  final SyncStatus syncStatus;
  final int? lastSyncedAt;
  final String? updatedByDeviceId;
  final String? remoteId;
  final int? deletedAt;
  final int createdAt;
  final int updatedAt;

  const SyncMetadata({
    this.version = 1,
    this.syncStatus = SyncStatus.pending,
    this.lastSyncedAt,
    this.updatedByDeviceId,
    this.remoteId,
    this.deletedAt,
    required this.createdAt,
    required this.updatedAt,
  });

  /// Creates initial metadata for a newly created entity at [nowMs].
  factory SyncMetadata.initial({
    required int nowMs,
    String? deviceId,
    SyncStatus status = SyncStatus.pending,
  }) {
    return SyncMetadata(
      version: 1,
      syncStatus: status,
      updatedByDeviceId: deviceId,
      createdAt: nowMs,
      updatedAt: nowMs,
    );
  }

  /// Whether this entity carries a soft-delete tombstone.
  bool get isDeleted => deletedAt != null;

  /// Returns a copy with updated fields; nullable fields accept explicit `null`.
  SyncMetadata copyWith({
    int? version,
    SyncStatus? syncStatus,
    Object? lastSyncedAt = _unset,
    Object? updatedByDeviceId = _unset,
    Object? remoteId = _unset,
    Object? deletedAt = _unset,
    int? createdAt,
    int? updatedAt,
  }) {
    return SyncMetadata(
      version: version ?? this.version,
      syncStatus: syncStatus ?? this.syncStatus,
      lastSyncedAt: identical(lastSyncedAt, _unset)
          ? this.lastSyncedAt
          : lastSyncedAt as int?,
      updatedByDeviceId: identical(updatedByDeviceId, _unset)
          ? this.updatedByDeviceId
          : updatedByDeviceId as String?,
      remoteId:
          identical(remoteId, _unset) ? this.remoteId : remoteId as String?,
      deletedAt:
          identical(deletedAt, _unset) ? this.deletedAt : deletedAt as int?,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  /// Increments [version], marks status pending, and updates timestamp/device.
  SyncMetadata bump({required int nowMs, String? deviceId}) {
    return copyWith(
      version: version + 1,
      syncStatus: SyncStatus.pending,
      updatedAt: nowMs,
      updatedByDeviceId: deviceId ?? updatedByDeviceId,
    );
  }

  /// Bumps metadata and sets [deletedAt] to [nowMs].
  SyncMetadata markDeleted({required int nowMs, String? deviceId}) {
    return bump(nowMs: nowMs, deviceId: deviceId).copyWith(deletedAt: nowMs);
  }

  /// Bumps metadata and clears [deletedAt] to `null`.
  SyncMetadata restore({required int nowMs, String? deviceId}) {
    return bump(nowMs: nowMs, deviceId: deviceId).copyWith(deletedAt: null);
  }

  /// Serializes to a flat camelCase JSON map compatible with Convex `v.object`.
  Map<String, Object?> toJson() {
    return {
      'version': version,
      'syncStatus': syncStatus.name,
      'lastSyncedAt': lastSyncedAt,
      'updatedByDeviceId': updatedByDeviceId,
      'remoteId': remoteId,
      'deletedAt': deletedAt,
      'createdAt': createdAt,
      'updatedAt': updatedAt,
    };
  }

  /// Deserializes from a flat camelCase JSON map.
  factory SyncMetadata.fromJson(Map<String, Object?> json) {
    final createdAt = jsonNullableInt(json, 'createdAt');
    final updatedAt = jsonNullableInt(json, 'updatedAt');
    if (createdAt == null || updatedAt == null) {
      throw const FormatException(
        'SyncMetadata requires finite numeric createdAt and updatedAt.',
      );
    }
    return SyncMetadata(
      version: jsonInt(json, 'version', 1),
      syncStatus: SyncStatus.fromName(jsonNullableString(json, 'syncStatus')),
      lastSyncedAt: jsonNullableInt(json, 'lastSyncedAt'),
      updatedByDeviceId: jsonNullableString(json, 'updatedByDeviceId'),
      remoteId: jsonNullableString(json, 'remoteId'),
      deletedAt: jsonNullableInt(json, 'deletedAt'),
      createdAt: createdAt,
      updatedAt: updatedAt,
    );
  }

  @override
  List<Object?> get props => [
        version,
        syncStatus,
        lastSyncedAt,
        updatedByDeviceId,
        remoteId,
        deletedAt,
        createdAt,
        updatedAt,
      ];
}

/// Queued local mutation awaiting push to the remote sync transport.
class OutboxEntry extends Equatable {
  static const Object _unset = Object();

  final String id;
  final SyncEntityType entityType;
  final String entityId;
  final SyncOperation operation;
  final String payloadJson;
  final int clientTimestamp;
  final int attempts;
  final String? lastError;
  final int createdAt;

  const OutboxEntry({
    required this.id,
    required this.entityType,
    required this.entityId,
    required this.operation,
    required this.payloadJson,
    required this.clientTimestamp,
    this.attempts = 0,
    this.lastError,
    required this.createdAt,
  });

  /// Returns a copy with updated fields; [lastError] accepts explicit `null`.
  OutboxEntry copyWith({
    String? id,
    SyncEntityType? entityType,
    String? entityId,
    SyncOperation? operation,
    String? payloadJson,
    int? clientTimestamp,
    int? attempts,
    Object? lastError = _unset,
    int? createdAt,
  }) {
    return OutboxEntry(
      id: id ?? this.id,
      entityType: entityType ?? this.entityType,
      entityId: entityId ?? this.entityId,
      operation: operation ?? this.operation,
      payloadJson: payloadJson ?? this.payloadJson,
      clientTimestamp: clientTimestamp ?? this.clientTimestamp,
      attempts: attempts ?? this.attempts,
      lastError: identical(lastError, _unset)
          ? this.lastError
          : lastError as String?,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  Map<String, Object?> toJson() {
    return {
      'id': id,
      'entityType': entityType.name,
      'entityId': entityId,
      'operation': operation.name,
      'payloadJson': payloadJson,
      'clientTimestamp': clientTimestamp,
      'attempts': attempts,
      'lastError': lastError,
      'createdAt': createdAt,
    };
  }

  factory OutboxEntry.fromJson(Map<String, Object?> json) {
    return OutboxEntry(
      id: json['id'] as String,
      entityType: SyncEntityType.fromName(json['entityType'] as String?),
      entityId: json['entityId'] as String,
      operation: SyncOperation.fromName(json['operation'] as String?),
      payloadJson: json['payloadJson'] as String,
      clientTimestamp: (json['clientTimestamp'] as num).toInt(),
      attempts: (json['attempts'] as num?)?.toInt() ?? 0,
      lastError: json['lastError'] as String?,
      createdAt: (json['createdAt'] as num).toInt(),
    );
  }

  @override
  List<Object?> get props => [
        id,
        entityType,
        entityId,
        operation,
        payloadJson,
        clientTimestamp,
        attempts,
        lastError,
        createdAt,
      ];
}

/// Change notification received from a remote sync backend.
class RemoteChangeEvent extends Equatable {
  final SyncEntityType entityType;
  final String entityId;
  final SyncOperation operation;
  final Map<String, Object?> payload;
  final int serverTimestamp;
  final String? remoteId;

  const RemoteChangeEvent({
    required this.entityType,
    required this.entityId,
    required this.operation,
    required this.payload,
    required this.serverTimestamp,
    this.remoteId,
  });

  Map<String, Object?> toJson() {
    return {
      'entityType': entityType.name,
      'entityId': entityId,
      'operation': operation.name,
      'payload': payload,
      'serverTimestamp': serverTimestamp,
      'remoteId': remoteId,
    };
  }

  factory RemoteChangeEvent.fromJson(Map<String, Object?> json) {
    return RemoteChangeEvent(
      entityType: SyncEntityType.fromName(json['entityType'] as String?),
      entityId: json['entityId'] as String,
      operation: SyncOperation.fromName(json['operation'] as String?),
      payload: Map<String, Object?>.from(json['payload'] as Map),
      serverTimestamp: (json['serverTimestamp'] as num).toInt(),
      remoteId: json['remoteId'] as String?,
    );
  }

  @override
  List<Object?> get props => [
        entityType,
        entityId,
        operation,
        payload,
        serverTimestamp,
        remoteId,
      ];
}

/// Result of pushing a batch of [OutboxEntry] mutations to a remote transport.
class SyncPushResult extends Equatable {
  final List<String> acknowledgedIds;
  final Map<String, String> failedIdsWithReason;
  final Map<String, String> remoteIdByClientId;

  const SyncPushResult({
    this.acknowledgedIds = const [],
    this.failedIdsWithReason = const {},
    this.remoteIdByClientId = const {},
  });

  @override
  List<Object?> get props => [
        acknowledgedIds,
        failedIdsWithReason,
        remoteIdByClientId,
      ];
}

/// Paginated batch of remote changes returned by [SyncTransport.pullChanges].
class SyncPullResult extends Equatable {
  final List<RemoteChangeEvent> changes;
  final String? nextCursor;
  final bool hasMore;

  const SyncPullResult({
    this.changes = const [],
    this.nextCursor,
    this.hasMore = false,
  });

  @override
  List<Object?> get props => [changes, nextCursor, hasMore];
}

/// Metadata describing an encrypted or serialized cloud backup snapshot.
class BackupMetadata extends Equatable {
  final String id;
  final int createdAt;
  final int sizeBytes;
  final String appVersion;
  final int schemaVersion;
  final int spaceCount;
  final String? deviceId;

  const BackupMetadata({
    required this.id,
    required this.createdAt,
    required this.sizeBytes,
    required this.appVersion,
    required this.schemaVersion,
    required this.spaceCount,
    this.deviceId,
  });

  Map<String, Object?> toJson() {
    return {
      'id': id,
      'createdAt': createdAt,
      'sizeBytes': sizeBytes,
      'appVersion': appVersion,
      'schemaVersion': schemaVersion,
      'spaceCount': spaceCount,
      'deviceId': deviceId,
    };
  }

  factory BackupMetadata.fromJson(Map<String, Object?> json) {
    return BackupMetadata(
      id: json['id'] as String,
      createdAt: (json['createdAt'] as num).toInt(),
      sizeBytes: (json['sizeBytes'] as num).toInt(),
      appVersion: json['appVersion'] as String,
      schemaVersion: (json['schemaVersion'] as num).toInt(),
      spaceCount: (json['spaceCount'] as num).toInt(),
      deviceId: json['deviceId'] as String?,
    );
  }

  @override
  List<Object?> get props => [
        id,
        createdAt,
        sizeBytes,
        appVersion,
        schemaVersion,
        spaceCount,
        deviceId,
      ];
}
