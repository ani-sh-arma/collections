import 'package:collections/core/sync/device_identity_provider.dart';
import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import 'database.dart';

/// Drift-backed [DeviceIdentityProvider] that persists a stable device UUID
/// in `sync_state` under `'device_id'` and caches it in memory.
class DriftDeviceIdentityProvider implements DeviceIdentityProvider {
  static const String deviceIdKey = 'device_id';

  final AppDatabase _db;
  final Uuid _uuid;

  String? _cachedDeviceId;
  Future<String>? _inFlight;

  DriftDeviceIdentityProvider(this._db, {Uuid? uuid})
      : _uuid = uuid ?? const Uuid();

  @override
  Future<String> getDeviceId() {
    final cached = _cachedDeviceId;
    if (cached != null) {
      return Future<String>.value(cached);
    }

    final pending = _inFlight;
    if (pending != null) {
      return pending;
    }

    final future = _loadOrCreateDeviceId();
    _inFlight = future;
    return future.whenComplete(() {
      if (identical(_inFlight, future)) {
        _inFlight = null;
      }
    });
  }

  /// Clears the in-memory cached device ID so the next call re-reads from DB.
  void invalidateCache() {
    _cachedDeviceId = null;
  }

  Future<String> _loadOrCreateDeviceId() async {
    final existing = await (_db.select(_db.syncState)
          ..where((t) => t.key.equals(deviceIdKey)))
        .getSingleOrNull();
    if (existing != null && existing.value.trim().isNotEmpty) {
      _cachedDeviceId = existing.value;
      return existing.value;
    }

    final generated = _uuid.v4();
    final now = DateTime.now().millisecondsSinceEpoch;
    final companion = SyncStateCompanion.insert(
      key: deviceIdKey,
      value: generated,
      updatedAt: now,
    );
    if (existing != null) {
      await _db.into(_db.syncState).insertOnConflictUpdate(companion);
    } else {
      await _db.into(_db.syncState).insert(
            companion,
            mode: InsertMode.insertOrIgnore,
          );
    }

    final persisted = await (_db.select(_db.syncState)
          ..where((t) => t.key.equals(deviceIdKey)))
        .getSingleOrNull();
    final resolved =
        (persisted != null && persisted.value.trim().isNotEmpty)
            ? persisted.value
            : generated;
    _cachedDeviceId = resolved;
    return resolved;
  }
}
