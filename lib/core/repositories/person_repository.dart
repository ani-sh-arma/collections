import 'package:collections/core/models/person.dart';

/// Persistence contract for people / contacts across spaces.
abstract interface class PersonRepository {
  /// Watches all active people ordered with self first, then alphabetically.
  Stream<List<Person>> watchPeople();

  /// Watches a single active person by [id], or `null` if missing/deleted.
  Stream<Person?> watchPerson(String id);

  /// Fetches an active person by [id], or `null` if missing/deleted.
  Future<Person?> getPersonById(String id);

  /// Returns the active self person record.
  Future<Person> getSelf();

  /// Creates [person], rejecting duplicate active self records.
  Future<Person> createPerson(Person person);

  /// Updates [person], preserving `isSelf` and bumping sync version.
  Future<Person> updatePerson(Person person);

  /// Soft-deletes a non-self person and enqueues a sync delete.
  Future<void> softDeletePerson(String personId);

  /// Restores a soft-deleted person and enqueues a sync upsert.
  Future<void> restorePerson(String personId);
}
