import 'package:drift/drift.dart';

/// Shared sync metadata and timestamp columns for all syncable tables.
mixin SyncableColumns on Table {
  IntColumn get version => integer().withDefault(const Constant(1))();
  TextColumn get syncStatus => text().withDefault(const Constant('pending'))();
  IntColumn get lastSyncedAt => integer().nullable()();
  TextColumn get updatedByDeviceId => text().nullable()();
  TextColumn get remoteId => text().nullable()();
  IntColumn get deletedAt => integer().nullable()();
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer()();
}
