import 'package:collections/core/models/v2_models.dart';

/// Persistence contract for space budgets and spend tracking.
abstract interface class BudgetRepository {
  /// Watches non-deleted budgets for [spaceId] matching `total` period or [monthKey]
  /// (including budgets with `monthKey == null`), hydrated with `spentMinor` from
  /// non-deleted expense transactions.
  Stream<List<BudgetWithSpent>> watchBudgets(
    String spaceId, {
    required String monthKey,
  });

  /// Watches whether [spaceId] has any non-deleted `monthly` budget across any month.
  Stream<bool> watchHasMonthlyBudgets(String spaceId);

  /// Atomically creates or updates [budget] in an unlocked space.
  Future<Budget> saveBudget(Budget budget);

  /// Soft-deletes the budget with [budgetId] and enqueues a sync delete.
  Future<void> softDeleteBudget(String budgetId);
}
