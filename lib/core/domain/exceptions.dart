/// Thrown when a mutation is attempted on a locked space.
class SpaceLockedException implements Exception {
  final String spaceId;
  final String message;

  const SpaceLockedException(
    this.spaceId, [
    this.message = 'Space is locked.',
  ]);

  @override
  String toString() => 'SpaceLockedException($spaceId): $message';
}

/// Thrown when domain invariants or validation rules are violated.
class DomainValidationException implements Exception {
  final String message;

  const DomainValidationException(this.message);

  @override
  String toString() => 'DomainValidationException: $message';
}

/// Thrown when database initialization or migration fails.
class DatabaseInitializationException implements Exception {
  final String message;
  final Object? cause;

  const DatabaseInitializationException(this.message, [this.cause]);

  @override
  String toString() => cause == null
      ? 'DatabaseInitializationException: $message'
      : 'DatabaseInitializationException: $message (cause: $cause)';
}
