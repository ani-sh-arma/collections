import 'package:collections/core/database/database.dart';
import 'package:collections/core/domain/exceptions.dart';
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/repositories/drift/drift_repo_helpers.dart';
import 'package:collections/core/repositories/transaction_repository.dart';
import 'package:collections/core/sync/device_identity_provider.dart';
import 'package:collections/core/sync/sync_outbox_writer.dart';
import 'package:collections/core/sync/sync_types.dart';
import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

/// Drift-backed implementation of [TransactionRepository].
class DriftTransactionRepository implements TransactionRepository {
  static const int _inClauseChunkSize = 500;
  static const _uuid = Uuid();

  final AppDatabase _db;
  final SyncOutboxWriter _outbox;
  final DeviceIdentityProvider _deviceId;

  DriftTransactionRepository(this._db, this._outbox, this._deviceId);

  @override
  Stream<List<TransactionWithDetails>> watchSpaceTransactions(String spaceId) {
    return _db
        .customSelect(
          'SELECT 1 AS watch_space_transactions',
          readsFrom: {
            _db.transactions,
            _db.transactionPayments,
            _db.transactionSplits,
          },
        )
        .watch()
        .asyncMap((_) => _loadSpaceTransactions(spaceId));
  }

  @override
  Stream<List<TransactionWithDetails>> watchRecentTransactions({
    int limit = 20,
  }) {
    return _db
        .customSelect(
          'SELECT 1 AS watch_recent_transactions',
          readsFrom: {
            _db.transactions,
            _db.transactionPayments,
            _db.transactionSplits,
            _db.spaces,
          },
        )
        .watch()
        .asyncMap((_) => _loadRecentTransactions(limit));
  }

  @override
  Stream<List<LedgerTransaction>> watchTrashedTransactions() {
    final query = _db.select(_db.transactions)
      ..where((t) => t.deletedAt.isNotNull())
      ..orderBy([
        (t) => OrderingTerm.desc(t.deletedAt),
        (t) => OrderingTerm.desc(t.updatedAt),
      ]);
    return query.watch().map((rows) => rows.map(_transactionFromRow).toList());
  }

  @override
  Future<TransactionWithDetails?> getTransactionById(String id) async {
    final row = await (_db.select(_db.transactions)
          ..where((t) => t.id.equals(id) & t.deletedAt.isNull()))
        .getSingleOrNull();
    if (row == null) return null;
    final space = await (_db.select(_db.spaces)
          ..where((s) => s.id.equals(row.spaceId) & s.deletedAt.isNull()))
        .getSingleOrNull();
    if (space == null) return null;
    final hydrated = await _hydrateTransactions([row]);
    return hydrated.first;
  }

  @override
  Future<TransactionWithDetails> saveTransaction({
    required LedgerTransaction transaction,
    List<TransactionPayment> payments = const [],
    List<TransactionSplit> splits = const [],
  }) async {
    if (transaction.amountMinor < 0) {
      throw const DomainValidationException(
        'Transaction amount cannot be negative.',
      );
    }
    for (final payment in payments) {
      if (payment.amountMinor < 0) {
        throw const DomainValidationException(
          'Payment amount cannot be negative.',
        );
      }
    }
    for (final split in splits) {
      if (split.shareMinor < 0) {
        throw const DomainValidationException(
          'Split share cannot be negative.',
        );
      }
    }

    return _db.transaction(() async {
      final space = await assertSpaceUnlocked(_db, transaction.spaceId);

      final txCurrency = transaction.currencyCode.trim().toUpperCase();
      final spaceCurrency = space.currencyCode.trim().toUpperCase();
      if (txCurrency != spaceCurrency) {
        throw DomainValidationException(
          'Transaction currency ($txCurrency) must match space currency ($spaceCurrency).',
        );
      }

      final txId = transaction.id.isEmpty ? _uuid.v4() : transaction.id;
      final normalizedPayments = [
        for (final p in payments)
          p.id.isEmpty ? p.copyWith(id: _uuid.v4()) : p,
      ];
      final normalizedSplits = [
        for (final s in splits)
          s.id.isEmpty ? s.copyWith(id: _uuid.v4()) : s,
      ];

      if (transaction.splitMode != SplitMode.none) {
        final expected = BigInt.from(transaction.amountMinor);
        final paidSum = normalizedPayments.fold<BigInt>(
          BigInt.zero,
          (acc, p) => acc + BigInt.from(p.amountMinor),
        );
        if (paidSum != expected) {
          throw DomainValidationException(
            'Split payments ($paidSum) must equal transaction amount ($expected).',
          );
        }
        final splitSum = normalizedSplits.fold<BigInt>(
          BigInt.zero,
          (acc, s) => acc + BigInt.from(s.shareMinor),
        );
        if (splitSum != expected) {
          throw DomainValidationException(
            'Split shares ($splitSum) must equal transaction amount ($expected).',
          );
        }
      }

      final existingTx = await (_db.select(_db.transactions)
            ..where((t) => t.id.equals(txId)))
          .getSingleOrNull();
      if (existingTx != null && existingTx.spaceId != transaction.spaceId) {
        await assertSpaceUnlocked(_db, existingTx.spaceId);
      }

      if (transaction.planItemId != null) {
        final planItem = await (_db.select(_db.planItems)
              ..where((p) => p.id.equals(transaction.planItemId!)))
            .getSingleOrNull();
        if (planItem == null) {
          throw DomainValidationException(
            'Plan item not found: ${transaction.planItemId}',
          );
        }
        if (planItem.spaceId != transaction.spaceId) {
          throw const DomainValidationException(
            'Plan item must belong to the same space as the transaction.',
          );
        }
        if (planItem.deletedAt != null &&
            existingTx?.planItemId != transaction.planItemId) {
          throw DomainValidationException(
            'Plan item is deleted: ${transaction.planItemId}',
          );
        }
      }

      if (transaction.categoryId != null) {
        final category = await (_db.select(_db.categories)
              ..where((c) => c.id.equals(transaction.categoryId!)))
            .getSingleOrNull();
        if (category == null) {
          throw DomainValidationException(
            'Category not found: ${transaction.categoryId}',
          );
        }
        if (category.deletedAt != null &&
            existingTx?.categoryId != transaction.categoryId) {
          throw DomainValidationException(
            'Category is deleted: ${transaction.categoryId}',
          );
        }
      }

      final referencedPersonIds = <String>{
        for (final p in normalizedPayments) p.personId,
        for (final s in normalizedSplits) s.personId,
      };
      if (referencedPersonIds.isNotEmpty) {
        final allowedExistingPersonIds = <String>{};
        if (existingTx != null) {
          final existingPayments = await (_db.select(_db.transactionPayments)
                ..where((p) => p.transactionId.equals(txId)))
              .get();
          final existingSplits = await (_db.select(_db.transactionSplits)
                ..where((s) => s.transactionId.equals(txId)))
              .get();
          allowedExistingPersonIds.addAll(
            existingPayments.map((p) => p.personId),
          );
          allowedExistingPersonIds.addAll(
            existingSplits.map((s) => s.personId),
          );
        }
        final foundPeople = await (_db.select(_db.people)
              ..where((p) => p.id.isIn(referencedPersonIds.toList())))
            .get();
        final peopleById = {for (final p in foundPeople) p.id: p};
        for (final personId in referencedPersonIds) {
          final person = peopleById[personId];
          if (person == null) {
            throw DomainValidationException('Person not found: $personId');
          }
          if (person.deletedAt != null &&
              !allowedExistingPersonIds.contains(personId)) {
            throw DomainValidationException('Person is deleted: $personId');
          }
        }
      }

      final now = nowEpochMs();
      final deviceId = await _deviceId.getDeviceId();

      final txSync = existingTx == null
          ? SyncMetadata.initial(nowMs: now, deviceId: deviceId)
          : _syncFromTransaction(existingTx)
              .bump(nowMs: now, deviceId: deviceId)
              .copyWith(deletedAt: null);

      final savedTx = transaction.copyWith(
        id: txId,
        currencyCode: txCurrency,
        sync: txSync,
      );
      await _db
          .into(_db.transactions)
          .insertOnConflictUpdate(_transactionToCompanion(savedTx));
      await _outbox.enqueue(
        entityType: SyncEntityType.transaction,
        entityId: savedTx.id,
        operation: SyncOperation.upsert,
        payload: savedTx.toJson(),
      );

      final savedPayments = await _syncPayments(
        transactionId: savedTx.id,
        payments: normalizedPayments,
        now: now,
        deviceId: deviceId,
      );
      final savedSplits = await _syncSplits(
        transactionId: savedTx.id,
        splits: normalizedSplits,
        now: now,
        deviceId: deviceId,
      );

      return TransactionWithDetails(
        transaction: savedTx,
        payments: savedPayments,
        splits: savedSplits,
      );
    });
  }

  @override
  Future<void> softDeleteTransaction(String transactionId) async {
    await _db.transaction(() async {
      final existing = await (_db.select(_db.transactions)
            ..where((t) => t.id.equals(transactionId)))
          .getSingleOrNull();
      if (existing == null) {
        throw DomainValidationException(
          'Transaction not found: $transactionId',
        );
      }
      await assertSpaceUnlocked(_db, existing.spaceId);
      if (existing.deletedAt != null) return;

      final now = nowEpochMs();
      final deviceId = await _deviceId.getDeviceId();
      final deleted = _transactionFromRow(existing).copyWith(
        sync: _syncFromTransaction(existing).markDeleted(
          nowMs: now,
          deviceId: deviceId,
        ),
      );

      await (_db.update(_db.transactions)
            ..where((t) => t.id.equals(transactionId)))
          .write(_transactionToCompanion(deleted));
      await _outbox.enqueue(
        entityType: SyncEntityType.transaction,
        entityId: deleted.id,
        operation: SyncOperation.delete,
        payload: deleted.toJson(),
      );

      final activePayments = await (_db.select(_db.transactionPayments)
            ..where(
              (p) =>
                  p.transactionId.equals(transactionId) & p.deletedAt.isNull(),
            ))
          .get();
      for (final p in activePayments) {
        final deletedPayment = _paymentFromRow(p).copyWith(
          sync: _syncFromPayment(p).markDeleted(
            nowMs: now,
            deviceId: deviceId,
          ),
        );
        await (_db.update(_db.transactionPayments)
              ..where((row) => row.id.equals(p.id)))
            .write(_paymentToCompanion(deletedPayment));
        await _outbox.enqueue(
          entityType: SyncEntityType.transactionPayment,
          entityId: deletedPayment.id,
          operation: SyncOperation.delete,
          payload: deletedPayment.toJson(),
        );
      }

      final activeSplits = await (_db.select(_db.transactionSplits)
            ..where(
              (s) =>
                  s.transactionId.equals(transactionId) & s.deletedAt.isNull(),
            ))
          .get();
      for (final s in activeSplits) {
        final deletedSplit = _splitFromRow(s).copyWith(
          sync: _syncFromSplit(s).markDeleted(
            nowMs: now,
            deviceId: deviceId,
          ),
        );
        await (_db.update(_db.transactionSplits)
              ..where((row) => row.id.equals(s.id)))
            .write(_splitToCompanion(deletedSplit));
        await _outbox.enqueue(
          entityType: SyncEntityType.transactionSplit,
          entityId: deletedSplit.id,
          operation: SyncOperation.delete,
          payload: deletedSplit.toJson(),
        );
      }
    });
  }

  @override
  Future<void> restoreTransaction(String transactionId) async {
    await _db.transaction(() async {
      final existing = await (_db.select(_db.transactions)
            ..where((t) => t.id.equals(transactionId)))
          .getSingleOrNull();
      if (existing == null) {
        throw DomainValidationException(
          'Transaction not found: $transactionId',
        );
      }
      await assertSpaceUnlocked(_db, existing.spaceId);
      if (existing.deletedAt == null) return;

      final now = nowEpochMs();
      final deviceId = await _deviceId.getDeviceId();
      final restored = _transactionFromRow(existing).copyWith(
        sync: _syncFromTransaction(existing).restore(
          nowMs: now,
          deviceId: deviceId,
        ),
      );

      await (_db.update(_db.transactions)
            ..where((t) => t.id.equals(transactionId)))
          .write(_transactionToCompanion(restored));
      await _outbox.enqueue(
        entityType: SyncEntityType.transaction,
        entityId: restored.id,
        operation: SyncOperation.upsert,
        payload: restored.toJson(),
      );

      final deletedPayments = await (_db.select(_db.transactionPayments)
            ..where(
              (p) =>
                  p.transactionId.equals(transactionId) &
                  p.deletedAt.isNotNull(),
            ))
          .get();
      for (final p in deletedPayments) {
        final restoredPayment = _paymentFromRow(p).copyWith(
          sync: _syncFromPayment(p).restore(
            nowMs: now,
            deviceId: deviceId,
          ),
        );
        await (_db.update(_db.transactionPayments)
              ..where((row) => row.id.equals(p.id)))
            .write(_paymentToCompanion(restoredPayment));
        await _outbox.enqueue(
          entityType: SyncEntityType.transactionPayment,
          entityId: restoredPayment.id,
          operation: SyncOperation.upsert,
          payload: restoredPayment.toJson(),
        );
      }

      final deletedSplits = await (_db.select(_db.transactionSplits)
            ..where(
              (s) =>
                  s.transactionId.equals(transactionId) &
                  s.deletedAt.isNotNull(),
            ))
          .get();
      for (final s in deletedSplits) {
        final restoredSplit = _splitFromRow(s).copyWith(
          sync: _syncFromSplit(s).restore(
            nowMs: now,
            deviceId: deviceId,
          ),
        );
        await (_db.update(_db.transactionSplits)
              ..where((row) => row.id.equals(s.id)))
            .write(_splitToCompanion(restoredSplit));
        await _outbox.enqueue(
          entityType: SyncEntityType.transactionSplit,
          entityId: restoredSplit.id,
          operation: SyncOperation.upsert,
          payload: restoredSplit.toJson(),
        );
      }
    });
  }

  @override
  Future<void> permanentlyDeleteTransaction(String transactionId) async {
    await _db.transaction(() async {
      final existing = await (_db.select(_db.transactions)
            ..where((t) => t.id.equals(transactionId)))
          .getSingleOrNull();
      if (existing == null) return;

      if (existing.deletedAt == null) {
        await assertSpaceUnlocked(_db, existing.spaceId);
      }
      final now = nowEpochMs();
      final deviceId = await _deviceId.getDeviceId();

      final paymentRows = await (_db.select(_db.transactionPayments)
            ..where(
              (t) => t.transactionId.equals(transactionId) & t.deletedAt.isNull(),
            ))
          .get();
      final splitRows = await (_db.select(_db.transactionSplits)
            ..where(
              (t) => t.transactionId.equals(transactionId) & t.deletedAt.isNull(),
            ))
          .get();

      await (_db.delete(_db.transactionPayments)
            ..where((t) => t.transactionId.equals(transactionId)))
          .go();
      await (_db.delete(_db.transactionSplits)
            ..where((t) => t.transactionId.equals(transactionId)))
          .go();
      await (_db.delete(_db.transactions)
            ..where((t) => t.id.equals(transactionId)))
          .go();

      for (final p in paymentRows) {
        final model = _paymentFromRow(p);
        final deleted = model.copyWith(
          sync: model.sync.markDeleted(nowMs: now, deviceId: deviceId),
        );
        await _outbox.enqueue(
          entityType: SyncEntityType.transactionPayment,
          entityId: deleted.id,
          operation: SyncOperation.delete,
          payload: deleted.toJson(),
        );
      }
      for (final s in splitRows) {
        final model = _splitFromRow(s);
        final deleted = model.copyWith(
          sync: model.sync.markDeleted(nowMs: now, deviceId: deviceId),
        );
        await _outbox.enqueue(
          entityType: SyncEntityType.transactionSplit,
          entityId: deleted.id,
          operation: SyncOperation.delete,
          payload: deleted.toJson(),
        );
      }
      if (existing.deletedAt == null) {
        final model = _transactionFromRow(existing);
        final deleted = model.copyWith(
          sync: model.sync.markDeleted(nowMs: now, deviceId: deviceId),
        );
        await _outbox.enqueue(
          entityType: SyncEntityType.transaction,
          entityId: deleted.id,
          operation: SyncOperation.delete,
          payload: deleted.toJson(),
        );
      }
    });
  }

  Future<List<TransactionWithDetails>> _loadSpaceTransactions(
    String spaceId,
  ) async {
    final txRows = await (_db.select(_db.transactions)
          ..where((t) => t.spaceId.equals(spaceId) & t.deletedAt.isNull())
          ..orderBy([
            (t) => OrderingTerm.desc(t.occurredAt),
            (t) => OrderingTerm.desc(t.createdAt),
          ]))
        .get();
    return _hydrateTransactions(txRows);
  }

  Future<List<TransactionWithDetails>> _loadRecentTransactions(int limit) async {
    if (limit <= 0) return const [];
    final query = _db.select(_db.transactions).join([
      innerJoin(_db.spaces, _db.spaces.id.equalsExp(_db.transactions.spaceId)),
    ])
      ..where(
        _db.transactions.deletedAt.isNull() &
            _db.spaces.deletedAt.isNull() &
            _db.spaces.isArchived.equals(false),
      )
      ..orderBy([
        OrderingTerm.desc(_db.transactions.occurredAt),
        OrderingTerm.desc(_db.transactions.createdAt),
      ])
      ..limit(limit);

    final joined = await query.get();
    final txRows = joined.map((r) => r.readTable(_db.transactions)).toList();
    return _hydrateTransactions(txRows);
  }

  Future<List<TransactionWithDetails>> _hydrateTransactions(
    List<TransactionDbRow> txRows,
  ) async {
    if (txRows.isEmpty) return const [];

    final txIds = txRows.map((t) => t.id).toList();
    final paymentsByTx = <String, List<TransactionPayment>>{};
    final splitsByTx = <String, List<TransactionSplit>>{};

    for (var i = 0; i < txIds.length; i += _inClauseChunkSize) {
      final end = (i + _inClauseChunkSize < txIds.length)
          ? i + _inClauseChunkSize
          : txIds.length;
      final chunk = txIds.sublist(i, end);

      final paymentRows = await (_db.select(_db.transactionPayments)
            ..where(
              (p) => p.transactionId.isIn(chunk) & p.deletedAt.isNull(),
            )
            ..orderBy([
              (p) => OrderingTerm.asc(p.createdAt),
              (p) => OrderingTerm.asc(p.id),
            ]))
          .get();
      for (final row in paymentRows) {
        paymentsByTx
            .putIfAbsent(row.transactionId, () => [])
            .add(_paymentFromRow(row));
      }

      final splitRows = await (_db.select(_db.transactionSplits)
            ..where(
              (s) => s.transactionId.isIn(chunk) & s.deletedAt.isNull(),
            )
            ..orderBy([
              (s) => OrderingTerm.asc(s.createdAt),
              (s) => OrderingTerm.asc(s.id),
            ]))
          .get();
      for (final row in splitRows) {
        splitsByTx
            .putIfAbsent(row.transactionId, () => [])
            .add(_splitFromRow(row));
      }
    }

    return [
      for (final txRow in txRows)
        TransactionWithDetails(
          transaction: _transactionFromRow(txRow),
          payments: paymentsByTx[txRow.id] ?? const [],
          splits: splitsByTx[txRow.id] ?? const [],
        ),
    ];
  }

  Future<List<TransactionPayment>> _syncPayments({
    required String transactionId,
    required List<TransactionPayment> payments,
    required int now,
    required String deviceId,
  }) async {
    final existingRows = await (_db.select(_db.transactionPayments)
          ..where((p) => p.transactionId.equals(transactionId)))
        .get();
    final existingById = {for (final row in existingRows) row.id: row};
    final incomingIds = <String>{};
    for (final payment in payments) {
      if (!incomingIds.add(payment.id)) {
        throw DomainValidationException('Duplicate payment id: ${payment.id}');
      }
    }
    final newIds = [
      for (final id in incomingIds)
        if (!existingById.containsKey(id)) id,
    ];
    if (newIds.isNotEmpty) {
      final conflicting = await (_db.select(_db.transactionPayments)
            ..where(
              (p) =>
                  p.id.isIn(newIds) &
                  p.transactionId.equals(transactionId).not(),
            ))
          .get();
      if (conflicting.isNotEmpty) {
        throw DomainValidationException(
          'Payment id ${conflicting.first.id} already belongs to another transaction.',
        );
      }
    }

    for (final old in existingRows) {
      if (!incomingIds.contains(old.id)) {
        await (_db.delete(_db.transactionPayments)
              ..where((p) => p.id.equals(old.id)))
            .go();
        if (old.deletedAt == null) {
          final deletedModel = _paymentFromRow(old).copyWith(
            sync: _syncFromPayment(old).markDeleted(
              nowMs: now,
              deviceId: deviceId,
            ),
          );
          await _outbox.enqueue(
            entityType: SyncEntityType.transactionPayment,
            entityId: old.id,
            operation: SyncOperation.delete,
            payload: deletedModel.toJson(),
          );
        }
      }
    }

    final saved = <TransactionPayment>[];
    for (final payment in payments) {
      final old = existingById[payment.id];
      final sync = old == null
          ? SyncMetadata.initial(nowMs: now, deviceId: deviceId)
          : _syncFromPayment(old)
              .bump(nowMs: now, deviceId: deviceId)
              .copyWith(deletedAt: null);
      final model = payment.copyWith(transactionId: transactionId, sync: sync);
      await _db
          .into(_db.transactionPayments)
          .insertOnConflictUpdate(_paymentToCompanion(model));
      await _outbox.enqueue(
        entityType: SyncEntityType.transactionPayment,
        entityId: model.id,
        operation: SyncOperation.upsert,
        payload: model.toJson(),
      );
      saved.add(model);
    }
    return saved;
  }

  Future<List<TransactionSplit>> _syncSplits({
    required String transactionId,
    required List<TransactionSplit> splits,
    required int now,
    required String deviceId,
  }) async {
    final existingRows = await (_db.select(_db.transactionSplits)
          ..where((s) => s.transactionId.equals(transactionId)))
        .get();
    final existingById = {for (final row in existingRows) row.id: row};
    final incomingIds = <String>{};
    for (final split in splits) {
      if (!incomingIds.add(split.id)) {
        throw DomainValidationException('Duplicate split id: ${split.id}');
      }
    }
    final newIds = [
      for (final id in incomingIds)
        if (!existingById.containsKey(id)) id,
    ];
    if (newIds.isNotEmpty) {
      final conflicting = await (_db.select(_db.transactionSplits)
            ..where(
              (s) =>
                  s.id.isIn(newIds) &
                  s.transactionId.equals(transactionId).not(),
            ))
          .get();
      if (conflicting.isNotEmpty) {
        throw DomainValidationException(
          'Split id ${conflicting.first.id} already belongs to another transaction.',
        );
      }
    }

    for (final old in existingRows) {
      if (!incomingIds.contains(old.id)) {
        await (_db.delete(_db.transactionSplits)
              ..where((s) => s.id.equals(old.id)))
            .go();
        if (old.deletedAt == null) {
          final deletedModel = _splitFromRow(old).copyWith(
            sync: _syncFromSplit(old).markDeleted(
              nowMs: now,
              deviceId: deviceId,
            ),
          );
          await _outbox.enqueue(
            entityType: SyncEntityType.transactionSplit,
            entityId: old.id,
            operation: SyncOperation.delete,
            payload: deletedModel.toJson(),
          );
        }
      }
    }

    final saved = <TransactionSplit>[];
    for (final split in splits) {
      final old = existingById[split.id];
      final sync = old == null
          ? SyncMetadata.initial(nowMs: now, deviceId: deviceId)
          : _syncFromSplit(old)
              .bump(nowMs: now, deviceId: deviceId)
              .copyWith(deletedAt: null);
      final model = split.copyWith(transactionId: transactionId, sync: sync);
      await _db
          .into(_db.transactionSplits)
          .insertOnConflictUpdate(_splitToCompanion(model));
      await _outbox.enqueue(
        entityType: SyncEntityType.transactionSplit,
        entityId: model.id,
        operation: SyncOperation.upsert,
        payload: model.toJson(),
      );
      saved.add(model);
    }
    return saved;
  }

  SyncMetadata _syncFromTransaction(TransactionDbRow row) => syncFromColumns(
        version: row.version,
        syncStatus: row.syncStatus,
        lastSyncedAt: row.lastSyncedAt,
        updatedByDeviceId: row.updatedByDeviceId,
        remoteId: row.remoteId,
        deletedAt: row.deletedAt,
        createdAt: row.createdAt,
        updatedAt: row.updatedAt,
      );

  SyncMetadata _syncFromPayment(TransactionPaymentDbRow row) => syncFromColumns(
        version: row.version,
        syncStatus: row.syncStatus,
        lastSyncedAt: row.lastSyncedAt,
        updatedByDeviceId: row.updatedByDeviceId,
        remoteId: row.remoteId,
        deletedAt: row.deletedAt,
        createdAt: row.createdAt,
        updatedAt: row.updatedAt,
      );

  SyncMetadata _syncFromSplit(TransactionSplitDbRow row) => syncFromColumns(
        version: row.version,
        syncStatus: row.syncStatus,
        lastSyncedAt: row.lastSyncedAt,
        updatedByDeviceId: row.updatedByDeviceId,
        remoteId: row.remoteId,
        deletedAt: row.deletedAt,
        createdAt: row.createdAt,
        updatedAt: row.updatedAt,
      );

  LedgerTransaction _transactionFromRow(TransactionDbRow row) {
    return LedgerTransaction(
      id: row.id,
      spaceId: row.spaceId,
      title: row.title,
      note: row.note,
      type: enumFromName(
        TransactionType.values,
        row.type,
        TransactionType.expense,
      ),
      amountMinor: row.amountMinor,
      currencyCode: row.currencyCode,
      paymentMethod: enumFromName(
        PaymentMethod.values,
        row.paymentMethod,
        PaymentMethod.upi,
      ),
      splitMode: SplitMode.fromName(row.splitMode, fallback: SplitMode.none),
      categoryId: row.categoryId,
      planItemId: row.planItemId,
      occurredAtMs: row.occurredAt,
      sync: _syncFromTransaction(row),
    );
  }

  TransactionPayment _paymentFromRow(TransactionPaymentDbRow row) {
    return TransactionPayment(
      id: row.id,
      transactionId: row.transactionId,
      personId: row.personId,
      amountMinor: row.amountMinor,
      sync: _syncFromPayment(row),
    );
  }

  TransactionSplit _splitFromRow(TransactionSplitDbRow row) {
    return TransactionSplit(
      id: row.id,
      transactionId: row.transactionId,
      personId: row.personId,
      shareMinor: row.shareMinor,
      inputValue: row.inputValue,
      sync: _syncFromSplit(row),
    );
  }

  TransactionsCompanion _transactionToCompanion(LedgerTransaction tx) {
    return TransactionsCompanion(
      version: Value(tx.sync.version),
      syncStatus: Value(tx.sync.syncStatus.name),
      lastSyncedAt: Value(tx.sync.lastSyncedAt),
      updatedByDeviceId: Value(tx.sync.updatedByDeviceId),
      remoteId: Value(tx.sync.remoteId),
      deletedAt: Value(tx.sync.deletedAt),
      createdAt: Value(tx.sync.createdAt),
      updatedAt: Value(tx.sync.updatedAt),
      id: Value(tx.id),
      spaceId: Value(tx.spaceId),
      title: Value(tx.title),
      note: Value(tx.note),
      type: Value(tx.type.name),
      amountMinor: Value(tx.amountMinor),
      currencyCode: Value(tx.currencyCode),
      paymentMethod: Value(tx.paymentMethod.name),
      splitMode: Value(tx.splitMode.name),
      categoryId: Value(tx.categoryId),
      planItemId: Value(tx.planItemId),
      occurredAt: Value(tx.occurredAtMs),
    );
  }

  TransactionPaymentsCompanion _paymentToCompanion(TransactionPayment payment) {
    return TransactionPaymentsCompanion(
      version: Value(payment.sync.version),
      syncStatus: Value(payment.sync.syncStatus.name),
      lastSyncedAt: Value(payment.sync.lastSyncedAt),
      updatedByDeviceId: Value(payment.sync.updatedByDeviceId),
      remoteId: Value(payment.sync.remoteId),
      deletedAt: Value(payment.sync.deletedAt),
      createdAt: Value(payment.sync.createdAt),
      updatedAt: Value(payment.sync.updatedAt),
      id: Value(payment.id),
      transactionId: Value(payment.transactionId),
      personId: Value(payment.personId),
      amountMinor: Value(payment.amountMinor),
    );
  }

  TransactionSplitsCompanion _splitToCompanion(TransactionSplit split) {
    return TransactionSplitsCompanion(
      version: Value(split.sync.version),
      syncStatus: Value(split.sync.syncStatus.name),
      lastSyncedAt: Value(split.sync.lastSyncedAt),
      updatedByDeviceId: Value(split.sync.updatedByDeviceId),
      remoteId: Value(split.sync.remoteId),
      deletedAt: Value(split.sync.deletedAt),
      createdAt: Value(split.sync.createdAt),
      updatedAt: Value(split.sync.updatedAt),
      id: Value(split.id),
      transactionId: Value(split.transactionId),
      personId: Value(split.personId),
      shareMinor: Value(split.shareMinor),
      inputValue: Value(split.inputValue),
    );
  }
}
