import 'package:collections/core/models/v2_models.dart';

/// Persistence contract for planned line items within a space.
abstract interface class PlanRepository {
  /// Watches non-deleted plan items in [spaceId], ordered by `position ASC, createdAt ASC`,
  /// including each item's `actualMinor` summed from linked non-deleted transactions.
  Stream<List<PlanItemWithActual>> watchPlanItems(String spaceId);

  /// Atomically creates or updates [item] in an unlocked space.
  Future<PlanItem> savePlanItem(PlanItem item);

  /// Updates the status of [itemId] in an unlocked space.
  Future<void> updateStatus(String itemId, PlanItemStatus status);

  /// Reorders plan items in [spaceId] according to [orderedIds].
  Future<void> reorderPlanItems(String spaceId, List<String> orderedIds);

  /// Soft-deletes the plan item with [itemId] and enqueues a sync delete.
  Future<void> softDeletePlanItem(String itemId);

  /// Restores a soft-deleted plan item with [itemId] and enqueues a sync upsert.
  Future<void> restorePlanItem(String itemId);
}
