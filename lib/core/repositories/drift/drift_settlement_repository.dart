import 'package:collections/core/database/database.dart';
import 'package:collections/core/domain/exceptions.dart';
import 'package:collections/core/domain/settlement_engine.dart';
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/repositories/drift/drift_repo_helpers.dart';
import 'package:collections/core/repositories/settlement_repository.dart';
import 'package:collections/core/sync/device_identity_provider.dart';
import 'package:collections/core/sync/sync_outbox_writer.dart';
import 'package:collections/core/sync/sync_types.dart';
import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

/// Drift-backed implementation of [SettlementRepository].
class DriftSettlementRepository implements SettlementRepository {
  static const int _inClauseChunkSize = 500;
  static const _uuid = Uuid();

  final AppDatabase _db;
  final SyncOutboxWriter _outbox;
  final DeviceIdentityProvider _deviceId;

  DriftSettlementRepository(this._db, this._outbox, this._deviceId);

  @override
  Stream<List<Settlement>> watchSpaceSettlements(String spaceId) {
    final query = _db.select(_db.settlements)
      ..where((s) => s.spaceId.equals(spaceId) & s.deletedAt.isNull())
      ..orderBy([
        (s) => OrderingTerm.desc(s.settledAt),
        (s) => OrderingTerm.desc(s.createdAt),
      ]);
    return query.watch().map((rows) => rows.map(_settlementFromRow).toList());
  }

  @override
  Future<Settlement> recordSettlement(Settlement settlement) async {
    if (settlement.amountMinor <= 0) {
      throw const DomainValidationException(
        'Settlement amount must be greater than zero.',
      );
    }
    if (settlement.fromPersonId == settlement.toPersonId) {
      throw const DomainValidationException(
        'Settlement payer and recipient must be different people.',
      );
    }

    return _db.transaction(() async {
      await assertSpaceUnlocked(_db, settlement.spaceId);

      final participantIds = [settlement.fromPersonId, settlement.toPersonId];
      final foundPeople = await (_db.select(_db.people)
            ..where(
              (p) => p.id.isIn(participantIds) & p.deletedAt.isNull(),
            ))
          .get();
      final foundIds = {for (final p in foundPeople) p.id};
      if (!foundIds.contains(settlement.fromPersonId)) {
        throw DomainValidationException(
          'Payer person not found or deleted: ${settlement.fromPersonId}',
        );
      }
      if (!foundIds.contains(settlement.toPersonId)) {
        throw DomainValidationException(
          'Recipient person not found or deleted: ${settlement.toPersonId}',
        );
      }

      final now = nowEpochMs();
      final deviceId = await _deviceId.getDeviceId();
      final settlementId =
          settlement.id.isEmpty ? _uuid.v4() : settlement.id;
      final saved = settlement.copyWith(
        id: settlementId,
        sync: SyncMetadata.initial(nowMs: now, deviceId: deviceId),
      );

      await _db.into(_db.settlements).insert(_settlementToCompanion(saved));
      await _outbox.enqueue(
        entityType: SyncEntityType.settlement,
        entityId: saved.id,
        operation: SyncOperation.upsert,
        payload: saved.toJson(),
      );
      return saved;
    });
  }

  @override
  Future<void> softDeleteSettlement(String settlementId) async {
    await _db.transaction(() async {
      final existing = await (_db.select(_db.settlements)
            ..where((s) => s.id.equals(settlementId)))
          .getSingleOrNull();
      if (existing == null) {
        throw DomainValidationException(
          'Settlement not found: $settlementId',
        );
      }
      await assertSpaceUnlocked(_db, existing.spaceId);
      if (existing.deletedAt != null) return;

      final now = nowEpochMs();
      final deviceId = await _deviceId.getDeviceId();
      final deleted = _settlementFromRow(existing).copyWith(
        sync: _syncFromSettlement(existing).markDeleted(
          nowMs: now,
          deviceId: deviceId,
        ),
      );

      await (_db.update(_db.settlements)
            ..where((s) => s.id.equals(settlementId)))
          .write(_settlementToCompanion(deleted));
      await _outbox.enqueue(
        entityType: SyncEntityType.settlement,
        entityId: deleted.id,
        operation: SyncOperation.delete,
        payload: deleted.toJson(),
      );
    });
  }

  @override
  Future<void> restoreSettlement(String settlementId) async {
    await _db.transaction(() async {
      final existing = await (_db.select(_db.settlements)
            ..where((s) => s.id.equals(settlementId)))
          .getSingleOrNull();
      if (existing == null) {
        throw DomainValidationException(
          'Settlement not found: $settlementId',
        );
      }
      await assertSpaceUnlocked(_db, existing.spaceId);
      if (existing.deletedAt == null) return;

      final now = nowEpochMs();
      final deviceId = await _deviceId.getDeviceId();
      final restored = _settlementFromRow(existing).copyWith(
        sync: _syncFromSettlement(existing).restore(
          nowMs: now,
          deviceId: deviceId,
        ),
      );

      await (_db.update(_db.settlements)
            ..where((s) => s.id.equals(settlementId)))
          .write(_settlementToCompanion(restored));
      await _outbox.enqueue(
        entityType: SyncEntityType.settlement,
        entityId: restored.id,
        operation: SyncOperation.upsert,
        payload: restored.toJson(),
      );
    });
  }

  @override
  Stream<List<PersonBalance>> watchSpaceBalances(String spaceId) {
    return _watchSpaceLedgerTables().asyncMap((_) async {
      final ledger = await _loadSpaceLedger(spaceId);
      return SettlementEngine.computeNetBalances(
        ledger.entries,
        ledger.settlements,
      );
    });
  }

  @override
  Stream<List<DebtTransfer>> watchSimplifiedTransfers(String spaceId) {
    return watchSpaceBalances(spaceId).map(
      (balances) => SettlementEngine.simplify({
        for (final balance in balances) balance.personId: balance.netMinor,
      }),
    );
  }

  @override
  Stream<List<DebtTransfer>> watchDirectTransfers(String spaceId) {
    return _watchSpaceLedgerTables().asyncMap((_) async {
      final ledger = await _loadSpaceLedger(spaceId);
      return SettlementEngine.directPairwise(
        ledger.entries,
        ledger.settlements,
      );
    });
  }

  @override
  Stream<SpaceBalanceDetails> watchSpaceBalanceDetails(String spaceId) {
    return _watchSpaceLedgerTables().asyncMap((_) async {
      final snapshot = await _db.transaction(() async {
        final txRows = await (_db.select(_db.transactions)
              ..where((t) => t.spaceId.equals(spaceId) & t.deletedAt.isNull()))
            .get();
        final settlementRows = await (_db.select(_db.settlements)
              ..where((s) => s.spaceId.equals(spaceId) & s.deletedAt.isNull())
              ..orderBy([
                (s) => OrderingTerm.desc(s.settledAt),
                (s) => OrderingTerm.desc(s.createdAt),
              ]))
            .get();

        final txIds = txRows.map((t) => t.id).toList();
        final paymentsByTx = <String, List<TransactionPaymentDbRow>>{};
        final splitsByTx = <String, List<TransactionSplitDbRow>>{};

        await _loadPaymentsAndSplits(txIds, paymentsByTx, splitsByTx);

        final detailedEntries =
            _buildDetailedLedgerEntries(txRows, paymentsByTx, splitsByTx);
        final settlements = [
          for (final row in settlementRows) _settlementFromRow(row),
        ];

        return (entries: detailedEntries, settlements: settlements);
      });

      final ledgerEntries = [
        for (final entry in snapshot.entries) entry.toLedgerEntry(),
      ];
      final settlementInputs = [
        for (final s in snapshot.settlements)
          SettlementRecordInput(
            fromPersonId: s.fromPersonId,
            toPersonId: s.toPersonId,
            amountMinor: s.amountMinor,
          ),
      ];
      final detailedSettlements = [
        for (final s in snapshot.settlements)
          DetailedSettlementInput(
            settlementId: s.id,
            fromPersonId: s.fromPersonId,
            toPersonId: s.toPersonId,
            amountMinor: s.amountMinor,
            settledAtMs: s.settledAtMs,
            note: s.note,
          ),
      ];

      return SpaceBalanceDetails(
        directBreakdowns: SettlementEngine.directPairwiseBreakdown(
          snapshot.entries,
          detailedSettlements,
        ),
        transactionTraces:
            SettlementEngine.traceTransactions(snapshot.entries),
        settlements: snapshot.settlements,
        balances: SettlementEngine.computeNetBalances(
          ledgerEntries,
          settlementInputs,
        ),
      );
    });
  }

  /// Uses [SettlementEngine.directPairwise] per non-deleted space so that
  /// cross-space summaries ("Rohan owes you ₹X") preserve true 1-on-1 pairwise
  /// attribution instead of rerouting debts across third parties.
  ///
  /// Positive `netMinor` / `totalNetMinor` means the person owes [selfPersonId];
  /// negative means [selfPersonId] owes them.
  @override
  Stream<List<PersonCrossSpaceBalance>> watchCrossSpaceBalances({
    required String selfPersonId,
  }) {
    return _db
        .customSelect(
          'SELECT 1 AS watch_cross_space_balances',
          readsFrom: {
            _db.spaces,
            _db.people,
            _db.transactions,
            _db.transactionPayments,
            _db.transactionSplits,
            _db.settlements,
          },
        )
        .watch()
        .asyncMap((_) => _loadCrossSpaceBalances(selfPersonId));
  }

  Stream<List<QueryRow>> _watchSpaceLedgerTables() {
    return _db
        .customSelect(
          'SELECT 1 AS watch_space_ledger',
          readsFrom: {
            _db.transactions,
            _db.transactionPayments,
            _db.transactionSplits,
            _db.settlements,
          },
        )
        .watch();
  }

  Future<({List<SettlementLedgerEntry> entries, List<SettlementRecordInput> settlements})>
      _loadSpaceLedger(String spaceId) {
    return _db.transaction(() async {
      final txRows = await (_db.select(_db.transactions)
            ..where((t) => t.spaceId.equals(spaceId) & t.deletedAt.isNull()))
          .get();
      final settlementRows = await (_db.select(_db.settlements)
            ..where((s) => s.spaceId.equals(spaceId) & s.deletedAt.isNull()))
          .get();

      final txIds = txRows.map((t) => t.id).toList();
      final paymentsByTx = <String, List<TransactionPaymentDbRow>>{};
      final splitsByTx = <String, List<TransactionSplitDbRow>>{};

      await _loadPaymentsAndSplits(txIds, paymentsByTx, splitsByTx);

      final entries = _buildLedgerEntries(txRows, paymentsByTx, splitsByTx);
      final settlements = [
        for (final row in settlementRows)
          SettlementRecordInput(
            fromPersonId: row.fromPersonId,
            toPersonId: row.toPersonId,
            amountMinor: row.amountMinor,
          ),
      ];

      return (entries: entries, settlements: settlements);
    });
  }

  Future<List<PersonCrossSpaceBalance>> _loadCrossSpaceBalances(
    String selfPersonId,
  ) {
    return _db.transaction(() async {
      final spaces = await (_db.select(_db.spaces)
            ..where((s) => s.deletedAt.isNull()))
          .get();
      final otherPeopleRows = await (_db.select(_db.people)
            ..where(
              (p) => p.deletedAt.isNull() & p.id.equals(selfPersonId).not(),
            ))
          .get();

      if (otherPeopleRows.isEmpty) return const [];

      final spaceById = {for (final s in spaces) s.id: s};
      final allTxRows = await (_db.select(_db.transactions)
            ..where((t) => t.deletedAt.isNull()))
          .get();
      final activeTxRows = [
        for (final tx in allTxRows)
          if (spaceById.containsKey(tx.spaceId)) tx,
      ];

      final txIds = activeTxRows.map((t) => t.id).toList();
      final paymentsByTx = <String, List<TransactionPaymentDbRow>>{};
      final splitsByTx = <String, List<TransactionSplitDbRow>>{};
      await _loadPaymentsAndSplits(txIds, paymentsByTx, splitsByTx);

      final txBySpace = <String, List<TransactionDbRow>>{};
      for (final tx in activeTxRows) {
        txBySpace.putIfAbsent(tx.spaceId, () => []).add(tx);
      }

      final allSettlementRows = await (_db.select(_db.settlements)
            ..where((s) => s.deletedAt.isNull()))
          .get();
      final settlementsBySpace = <String, List<SettlementRecordInput>>{};
      for (final s in allSettlementRows) {
        if (!spaceById.containsKey(s.spaceId)) continue;
        settlementsBySpace
            .putIfAbsent(s.spaceId, () => [])
            .add(
              SettlementRecordInput(
                fromPersonId: s.fromPersonId,
                toPersonId: s.toPersonId,
                amountMinor: s.amountMinor,
              ),
            );
      }

      final breakdownByPerson = <String, List<PersonSpaceBalance>>{};
      for (final space in spaces) {
        final entries = _buildLedgerEntries(
          txBySpace[space.id] ?? const [],
          paymentsByTx,
          splitsByTx,
        );
        final spaceSettlements = settlementsBySpace[space.id] ?? const [];
        if (entries.isEmpty && spaceSettlements.isEmpty) continue;

        final rawCurrency = space.currencyCode.trim().toUpperCase();
        final currencyCode = rawCurrency.isEmpty ? 'INR' : rawCurrency;

        final transfers = SettlementEngine.directPairwise(
          entries,
          spaceSettlements,
        );
        for (final transfer in transfers) {
          if (transfer.toPersonId == selfPersonId &&
              transfer.fromPersonId != selfPersonId) {
            breakdownByPerson
                .putIfAbsent(transfer.fromPersonId, () => [])
                .add(
                  PersonSpaceBalance(
                    spaceId: space.id,
                    spaceTitle: space.title,
                    netMinor: transfer.amountMinor,
                    currencyCode: currencyCode,
                  ),
                );
          } else if (transfer.fromPersonId == selfPersonId &&
              transfer.toPersonId != selfPersonId) {
            breakdownByPerson
                .putIfAbsent(transfer.toPersonId, () => [])
                .add(
                  PersonSpaceBalance(
                    spaceId: space.id,
                    spaceTitle: space.title,
                    netMinor: -transfer.amountMinor,
                    currencyCode: currencyCode,
                  ),
                );
          }
        }
      }

      final results = <PersonCrossSpaceBalance>[];
      for (final personRow in otherPeopleRows) {
        final person = _personFromRow(personRow);
        final breakdown = List<PersonSpaceBalance>.from(
          breakdownByPerson[person.id] ?? const [],
        )..sort((a, b) {
            final titleCmp = a.spaceTitle.compareTo(b.spaceTitle);
            return titleCmp != 0 ? titleCmp : a.spaceId.compareTo(b.spaceId);
          });
        final draft = PersonCrossSpaceBalance(
          person: person,
          totalNetMinor: 0,
          breakdown: breakdown,
        );
        final totalsByCurrency = draft.totalsByCurrencyMinor;
        final totalNetMinor = totalsByCurrency.isEmpty
            ? 0
            : totalsByCurrency.values.first;
        results.add(
          PersonCrossSpaceBalance(
            person: person,
            totalNetMinor: totalNetMinor,
            breakdown: breakdown,
          ),
        );
      }

      int sortWeight(PersonCrossSpaceBalance balance) {
        return balance.totalsByCurrencyMinor.values.fold<int>(
          0,
          (sum, value) => sum + value.abs(),
        );
      }

      results.sort((a, b) {
        final absCmp = sortWeight(b).compareTo(sortWeight(a));
        if (absCmp != 0) return absCmp;
        return a.person.name.compareTo(b.person.name);
      });
      return results;
    });
  }

  Future<void> _loadPaymentsAndSplits(
    List<String> txIds,
    Map<String, List<TransactionPaymentDbRow>> paymentsByTx,
    Map<String, List<TransactionSplitDbRow>> splitsByTx,
  ) async {
    for (var i = 0; i < txIds.length; i += _inClauseChunkSize) {
      final end = (i + _inClauseChunkSize < txIds.length)
          ? i + _inClauseChunkSize
          : txIds.length;
      final chunk = txIds.sublist(i, end);

      final paymentRows = await (_db.select(_db.transactionPayments)
            ..where(
              (p) => p.transactionId.isIn(chunk) & p.deletedAt.isNull(),
            ))
          .get();
      for (final row in paymentRows) {
        paymentsByTx.putIfAbsent(row.transactionId, () => []).add(row);
      }

      final splitRows = await (_db.select(_db.transactionSplits)
            ..where(
              (s) => s.transactionId.isIn(chunk) & s.deletedAt.isNull(),
            ))
          .get();
      for (final row in splitRows) {
        splitsByTx.putIfAbsent(row.transactionId, () => []).add(row);
      }
    }
  }

  List<DetailedLedgerEntry> _buildDetailedLedgerEntries(
    List<TransactionDbRow> txRows,
    Map<String, List<TransactionPaymentDbRow>> paymentsByTx,
    Map<String, List<TransactionSplitDbRow>> splitsByTx,
  ) {
    final entries = <DetailedLedgerEntry>[];
    for (final tx in txRows) {
      if (tx.type != TransactionType.expense.name &&
          tx.type != TransactionType.iou.name) {
        continue;
      }
      if (tx.splitMode == SplitMode.none.name) continue;
      final payments = paymentsByTx[tx.id];
      final splits = splitsByTx[tx.id];
      if (payments == null ||
          payments.isEmpty ||
          splits == null ||
          splits.isEmpty) {
        continue;
      }

      final paidMinor = <String, int>{};
      for (final p in payments) {
        paidMinor[p.personId] = (paidMinor[p.personId] ?? 0) + p.amountMinor;
      }
      final owedMinor = <String, int>{};
      for (final s in splits) {
        owedMinor[s.personId] = (owedMinor[s.personId] ?? 0) + s.shareMinor;
      }

      entries.add(
        DetailedLedgerEntry(
          transactionId: tx.id,
          title: tx.title,
          occurredAtMs: tx.occurredAt,
          totalAmountMinor: tx.amountMinor,
          paidMinor: paidMinor,
          owedMinor: owedMinor,
        ),
      );
    }
    return entries;
  }

  List<SettlementLedgerEntry> _buildLedgerEntries(
    List<TransactionDbRow> txRows,
    Map<String, List<TransactionPaymentDbRow>> paymentsByTx,
    Map<String, List<TransactionSplitDbRow>> splitsByTx,
  ) {
    return [
      for (final entry in _buildDetailedLedgerEntries(
        txRows,
        paymentsByTx,
        splitsByTx,
      ))
        entry.toLedgerEntry(),
    ];
  }

  SyncMetadata _syncFromSettlement(SettlementDbRow row) => syncFromColumns(
        version: row.version,
        syncStatus: row.syncStatus,
        lastSyncedAt: row.lastSyncedAt,
        updatedByDeviceId: row.updatedByDeviceId,
        remoteId: row.remoteId,
        deletedAt: row.deletedAt,
        createdAt: row.createdAt,
        updatedAt: row.updatedAt,
      );

  Settlement _settlementFromRow(SettlementDbRow row) {
    return Settlement(
      id: row.id,
      spaceId: row.spaceId,
      fromPersonId: row.fromPersonId,
      toPersonId: row.toPersonId,
      amountMinor: row.amountMinor,
      paymentMethod: enumFromName(
        PaymentMethod.values,
        row.paymentMethod,
        PaymentMethod.upi,
      ),
      note: row.note,
      settledAtMs: row.settledAt,
      sync: _syncFromSettlement(row),
    );
  }

  SettlementsCompanion _settlementToCompanion(Settlement settlement) {
    return SettlementsCompanion(
      version: Value(settlement.sync.version),
      syncStatus: Value(settlement.sync.syncStatus.name),
      lastSyncedAt: Value(settlement.sync.lastSyncedAt),
      updatedByDeviceId: Value(settlement.sync.updatedByDeviceId),
      remoteId: Value(settlement.sync.remoteId),
      deletedAt: Value(settlement.sync.deletedAt),
      createdAt: Value(settlement.sync.createdAt),
      updatedAt: Value(settlement.sync.updatedAt),
      id: Value(settlement.id),
      spaceId: Value(settlement.spaceId),
      fromPersonId: Value(settlement.fromPersonId),
      toPersonId: Value(settlement.toPersonId),
      amountMinor: Value(settlement.amountMinor),
      paymentMethod: Value(settlement.paymentMethod.name),
      note: Value(settlement.note),
      settledAt: Value(settlement.settledAtMs),
    );
  }

  Person _personFromRow(PersonDbRow row) {
    return Person(
      id: row.id,
      name: row.name,
      phone: row.phone,
      upiId: row.upiId,
      note: row.note,
      isSelf: row.isSelf,
      avatarColorKey: row.avatarColorKey,
      sync: syncFromColumns(
        version: row.version,
        syncStatus: row.syncStatus,
        lastSyncedAt: row.lastSyncedAt,
        updatedByDeviceId: row.updatedByDeviceId,
        remoteId: row.remoteId,
        deletedAt: row.deletedAt,
        createdAt: row.createdAt,
        updatedAt: row.updatedAt,
      ),
    );
  }
}
