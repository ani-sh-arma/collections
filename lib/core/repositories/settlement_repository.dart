import 'package:collections/core/domain/settlement_engine.dart';
import 'package:collections/core/models/v2_models.dart';
import 'package:equatable/equatable.dart';

/// Atomic snapshot of a space's balance calculations, pairwise breakdowns,
/// per-transaction traces, and recorded settlements.
class SpaceBalanceDetails extends Equatable {
  final List<DirectTransferBreakdown> directBreakdowns;
  final List<TransactionTransferTrace> transactionTraces;
  final List<Settlement> settlements;
  final List<PersonBalance> balances;

  const SpaceBalanceDetails({
    required this.directBreakdowns,
    required this.transactionTraces,
    required this.settlements,
    required this.balances,
  });

  @override
  List<Object?> get props => [
        directBreakdowns,
        transactionTraces,
        settlements,
        balances,
      ];
}

/// Persistence and reactive balance calculation contract for settlements.
abstract interface class SettlementRepository {
  /// Watches non-deleted settlements in [spaceId], ordered by `settledAt DESC`.
  Stream<List<Settlement>> watchSpaceSettlements(String spaceId);

  /// Validates and records a new [settlement] in an unlocked space.
  Future<Settlement> recordSettlement(Settlement settlement);

  /// Soft-deletes the settlement with [settlementId] and enqueues a sync delete.
  Future<void> softDeleteSettlement(String settlementId);

  /// Restores a soft-deleted settlement with [settlementId] and enqueues a sync upsert.
  Future<void> restoreSettlement(String settlementId);

  /// Reactively computes net balances for participants in [spaceId].
  Stream<List<PersonBalance>> watchSpaceBalances(String spaceId);

  /// Reactively computes minimum debt transfers for [spaceId] using [SettlementEngine.simplify].
  Stream<List<DebtTransfer>> watchSimplifiedTransfers(String spaceId);

  /// Reactively computes direct pairwise debt transfers for [spaceId] using [SettlementEngine.directPairwise].
  Stream<List<DebtTransfer>> watchDirectTransfers(String spaceId);

  /// Reactively computes an atomic snapshot of direct breakdowns, transaction
  /// transfer traces, settlements, and net balances for [spaceId].
  Stream<SpaceBalanceDetails> watchSpaceBalanceDetails(String spaceId);

  /// Reactively computes each non-deleted person's net balance relative to [selfPersonId]
  /// across all non-deleted spaces using per-space direct pairwise attribution.
  ///
  /// Positive `netMinor` / `totalNetMinor` means the person owes [selfPersonId];
  /// negative means [selfPersonId] owes them. Results are sorted by
  /// `totalNetMinor.abs() DESC, person.name ASC`.
  Stream<List<PersonCrossSpaceBalance>> watchCrossSpaceBalances({
    required String selfPersonId,
  });
}
