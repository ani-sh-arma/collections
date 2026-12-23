import 'package:collections/core/database/seed.dart' as seed;
import 'package:collections/core/models/person.dart';

/// Returns `true` when [name] is absent, blank, or still the default `'You'`
/// placeholder (case-insensitive, trimmed).
bool isDefaultSelfName(String? name) {
  if (name == null) return true;
  final trimmed = name.trim();
  return trimmed.isEmpty || trimmed.toLowerCase() == 'you';
}

/// Returns [selfPerson]'s trimmed name when non-empty, otherwise [fallback].
String resolveSelfDisplayName(Person? selfPerson, {String fallback = 'You'}) {
  final trimmed = selfPerson?.name.trim() ?? '';
  return trimmed.isEmpty ? fallback : trimmed;
}

/// Resolves a display name for [personId] from [peopleById], then
/// [fallbackPerson] (when its ID matches [personId]), and finally `'You'` for
/// [selfPersonId] or `'Member'` otherwise.
String resolvePersonDisplayName(
  String personId, {
  required Map<String, Person> peopleById,
  String selfPersonId = seed.selfPersonId,
  Person? fallbackPerson,
}) {
  final fromMap = peopleById[personId]?.name.trim() ?? '';
  if (fromMap.isNotEmpty) return fromMap;

  if (fallbackPerson != null && fallbackPerson.id == personId) {
    final fromFallback = fallbackPerson.name.trim();
    if (fromFallback.isNotEmpty) return fromFallback;
  }

  return personId == selfPersonId ? 'You' : 'Member';
}

/// Grammar-aware label for expenses paid by the current user, e.g. `'You paid'`
/// or `'Anish paid'`.
String selfPaidLabel(String? selfName) =>
    isDefaultSelfName(selfName) ? 'You paid' : '${selfName!.trim()} paid';

/// Grammar-aware label for the current user's share, e.g. `'Your share'` or
/// `"Anish's share"`.
String selfShareLabel(String? selfName) =>
    isDefaultSelfName(selfName) ? 'Your share' : "${selfName!.trim()}'s share";

/// Grammar-aware section title for the current user's expenses, e.g.
/// `'Your expenses'` or `"Anish's expenses"`.
String selfExpensesTitle(String? selfName) => isDefaultSelfName(selfName)
    ? 'Your expenses'
    : "${selfName!.trim()}'s expenses";

/// Grammar-aware balance summary label when others owe the current user, e.g.
/// `"You're owed"` or `'Owed to Anish'`.
String selfOwedSummaryLabel(String? selfName) => isDefaultSelfName(selfName)
    ? "You're owed"
    : 'Owed to ${selfName!.trim()}';

/// Grammar-aware balance summary label when the current user owes others, e.g.
/// `'You owe'` or `'Anish owes'`.
String selfOweSummaryLabel(String? selfName) =>
    isDefaultSelfName(selfName) ? 'You owe' : '${selfName!.trim()} owes';

/// Grammar-aware directional badge when a contact owes the current user, e.g.
/// `'Owes you'` or `'Owes Anish'`.
String owesSelfLabel(String? selfName) =>
    isDefaultSelfName(selfName) ? 'Owes you' : 'Owes ${selfName!.trim()}';

/// Grammar-aware sentence when the current user owes [otherName], e.g.
/// `'You owe Priya ₹250'` or `'Anish owes Priya ₹250'`.
String selfOwesOtherLabel(
  String? selfName,
  String otherName,
  String formattedAmount,
) => isDefaultSelfName(selfName)
    ? 'You owe $otherName $formattedAmount'
    : '${selfName!.trim()} owes $otherName $formattedAmount';

/// Grammar-aware sentence when [otherName] owes the current user, e.g.
/// `'Priya owes you ₹250'` or `'Priya owes Anish ₹250'`.
String otherOwesSelfLabel(
  String? selfName,
  String otherName,
  String formattedAmount,
) => isDefaultSelfName(selfName)
    ? '$otherName owes you $formattedAmount'
    : '$otherName owes ${selfName!.trim()} $formattedAmount';
