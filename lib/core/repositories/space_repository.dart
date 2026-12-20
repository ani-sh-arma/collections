import 'package:collections/core/models/enums.dart';
import 'package:collections/core/models/person.dart';
import 'package:collections/core/models/space.dart';

/// Persistence contract for spaces, space memberships, and reactive summaries.
abstract interface class SpaceRepository {
  /// Watches active (non-trashed) spaces, ordered by pinned, default personal,
  /// and last updated descending.
  Stream<List<Space>> watchSpaces({bool includeArchived = false});

  /// Watches soft-deleted spaces ordered by deletion time descending.
  Stream<List<Space>> watchTrashedSpaces();

  /// Watches a single active space by [id], or `null` if missing/deleted.
  Stream<Space?> watchSpace(String id);

  /// Fetches an active space by [id], or `null` if missing/deleted.
  Future<Space?> getSpaceById(String id);

  /// Returns `true` if [spaceId] has any recorded monetary data (active or
  /// trashed transactions, settlements, plan items, budgets, or numeric sheet
  /// cells).
  Future<bool> hasMonetaryData(String spaceId);

  /// Creates [space] along with owner membership for self and any
  /// [memberPersonIds], enqueuing sync outbox records.
  Future<Space> createSpace(
    Space space, {
    List<String> memberPersonIds = const [],
  });

  /// Updates an unlocked space, bumps sync version, and enqueues an upsert.
  Future<Space> updateSpace(Space space);

  /// Locks or unlocks a space (works even when already locked).
  Future<void> setLocked(String spaceId, bool locked);

  /// Archives or unarchives a space (works even when locked).
  Future<void> setArchived(String spaceId, bool archived);

  /// Pins or unpins a space (works even when locked).
  Future<void> setPinned(String spaceId, bool pinned);

  /// Soft-deletes an unlocked non-default space and enqueues a delete.
  Future<void> softDeleteSpace(String spaceId);

  /// Restores a soft-deleted space from trash and enqueues an upsert.
  Future<void> restoreSpace(String spaceId);

  /// Permanently removes a non-default space from local storage.
  Future<void> permanentlyDeleteSpace(String spaceId);

  /// Watches active members of [spaceId], ordered with self first then name.
  Stream<List<Person>> watchSpaceMembers(String spaceId);

  /// Adds [personId] to an unlocked space (restoring soft-deleted membership).
  Future<void> addMember(
    String spaceId,
    String personId, {
    MemberRole role = MemberRole.member,
  });

  /// Soft-deletes [personId]'s membership in an unlocked space.
  Future<void> removeMember(String spaceId, String personId);

  /// Watches active spaces with aggregated ledger, balance, member, and sheet
  /// summary metrics.
  Stream<List<SpaceSummary>> watchSpaceSummaries({bool includeArchived = false});
}
