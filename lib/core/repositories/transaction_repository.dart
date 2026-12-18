import 'package:collections/core/models/v2_models.dart';

/// Persistence contract for ledger transactions and their payments/splits.
abstract interface class TransactionRepository {
  /// Watches non-deleted transactions in [spaceId], ordered by `occurredAt DESC, createdAt DESC`,
  /// hydrated with their non-deleted payments and splits.
  Stream<List<TransactionWithDetails>> watchSpaceTransactions(String spaceId);

  /// Watches the most recent non-deleted transactions across all non-deleted,
  /// non-archived spaces, ordered by `occurredAt DESC, createdAt DESC`.
  Stream<List<TransactionWithDetails>> watchRecentTransactions({
    int limit = 20,
  });

  /// Watches soft-deleted transactions (`deletedAt != null`), ordered by `deletedAt DESC`.
  Stream<List<LedgerTransaction>> watchTrashedTransactions();

  /// Returns a non-deleted transaction with its non-deleted payments and splits, or `null`.
  Future<TransactionWithDetails?> getTransactionById(String id);

  /// Atomically creates or updates [transaction] along with its [payments] and [splits].
  Future<TransactionWithDetails> saveTransaction({
    required LedgerTransaction transaction,
    List<TransactionPayment> payments = const [],
    List<TransactionSplit> splits = const [],
  });

  /// Soft-deletes the transaction with [transactionId] and enqueues a sync delete.
  Future<void> softDeleteTransaction(String transactionId);

  /// Restores a soft-deleted transaction with [transactionId] and enqueues a sync upsert.
  Future<void> restoreTransaction(String transactionId);

  /// Permanently deletes the transaction with [transactionId] from local storage.
  Future<void> permanentlyDeleteTransaction(String transactionId);
}
