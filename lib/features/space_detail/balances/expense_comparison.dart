import 'package:collections/core/database/seed.dart' as seed show selfPersonId;
import 'package:collections/core/domain/domain.dart';
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/features/common/date_labels.dart';
import 'package:equatable/equatable.dart';

/// An expense or IOU split equally (within 1 minor unit) across all comparison
/// participants.
class CommonExpenseItem extends Equatable {
  final LedgerTransaction transaction;
  final int totalMinor;
  final Map<String, int> sharesByPerson;
  final Map<String, int> paidByPerson;

  const CommonExpenseItem({
    required this.transaction,
    required this.totalMinor,
    required this.sharesByPerson,
    required this.paidByPerson,
  });

  bool get isPerPersonExact {
    final values = sharesByPerson.values;
    if (values.isEmpty) return true;
    final first = values.first;
    return values.every((share) => share == first);
  }

  @override
  List<Object?> get props => [
    transaction,
    totalMinor,
    sharesByPerson,
    paidByPerson,
  ];
}

/// An expense or IOU whose shares differ across participants or exclude one or
/// more participants.
class VaryingExpenseItem extends Equatable {
  final LedgerTransaction transaction;
  final int totalMinor;
  final Map<String, int> sharesByPerson;
  final Map<String, int> paidByPerson;
  final List<String> includedPersonIds;
  final List<String> excludedPersonIds;
  final bool isSubsetEqual;

  const VaryingExpenseItem({
    required this.transaction,
    required this.totalMinor,
    required this.sharesByPerson,
    required this.paidByPerson,
    required this.includedPersonIds,
    required this.excludedPersonIds,
    required this.isSubsetEqual,
  });

  @override
  List<Object?> get props => [
    transaction,
    totalMinor,
    sharesByPerson,
    paidByPerson,
    includedPersonIds,
    excludedPersonIds,
    isSubsetEqual,
  ];
}

/// Per-person comparison separating equally shared common expenses from
/// varying/individual expenses.
class PersonExpenseComparison extends Equatable {
  final String personId;
  final int commonMinor;
  final int individualMinor;
  final int totalMinor;
  final int paidMinor;
  final int individualExpenseCount;
  final int deltaFromMinMinor;

  const PersonExpenseComparison({
    required this.personId,
    required this.commonMinor,
    required this.individualMinor,
    required this.totalMinor,
    required this.paidMinor,
    required this.individualExpenseCount,
    required this.deltaFromMinMinor,
  });

  @override
  List<Object?> get props => [
    personId,
    commonMinor,
    individualMinor,
    totalMinor,
    paidMinor,
    individualExpenseCount,
    deltaFromMinMinor,
  ];
}

/// Complete breakdown comparing common vs varying expenses across participants
/// in a space.
class ExpenseComparisonResult extends Equatable {
  final List<String> participantIds;
  final List<CommonExpenseItem> commonExpenses;
  final List<VaryingExpenseItem> varyingExpenses;
  final List<PersonExpenseComparison> personComparisons;
  final int commonTotalMinor;
  final int commonPerPersonMinor;
  final int varyingTotalMinor;
  final int grandTotalMinor;
  final int maxPersonTotalMinor;
  final int minPersonTotalMinor;

  const ExpenseComparisonResult({
    required this.participantIds,
    required this.commonExpenses,
    required this.varyingExpenses,
    required this.personComparisons,
    required this.commonTotalMinor,
    required this.commonPerPersonMinor,
    required this.varyingTotalMinor,
    required this.grandTotalMinor,
    required this.maxPersonTotalMinor,
    required this.minPersonTotalMinor,
  });

  bool get hasDifference => maxPersonTotalMinor > minPersonTotalMinor;

  bool get hasCommonRoundingDifference {
    if (personComparisons.length < 2) return false;
    var minCommon = personComparisons.first.commonMinor;
    var maxCommon = minCommon;
    for (final person in personComparisons.skip(1)) {
      if (person.commonMinor < minCommon) minCommon = person.commonMinor;
      if (person.commonMinor > maxCommon) maxCommon = person.commonMinor;
    }
    return minCommon != maxCommon;
  }

  @override
  List<Object?> get props => [
    participantIds,
    commonExpenses,
    varyingExpenses,
    personComparisons,
    commonTotalMinor,
    commonPerPersonMinor,
    varyingTotalMinor,
    grandTotalMinor,
    maxPersonTotalMinor,
    minPersonTotalMinor,
  ];
}

bool _isMemberExpenseTx(LedgerTransaction tx) =>
    tx.type == TransactionType.expense || tx.type == TransactionType.iou;

({Map<String, int> shares, Map<String, int> paid}) _extractTxSharesAndPaid(
  TransactionWithDetails details,
) {
  final tx = details.transaction;
  final shares = <String, int>{};
  final paid = <String, int>{};

  for (final payment in details.payments) {
    paid[payment.personId] =
        (paid[payment.personId] ?? 0) + payment.amountMinor;
  }

  if (details.splits.isNotEmpty) {
    for (final split in details.splits) {
      shares[split.personId] =
          (shares[split.personId] ?? 0) + split.shareMinor;
    }
  } else if (tx.type == TransactionType.expense && details.payments.isNotEmpty) {
    for (final payment in details.payments) {
      shares[payment.personId] =
          (shares[payment.personId] ?? 0) + payment.amountMinor;
    }
  }

  return (shares: shares, paid: paid);
}

String _displayNameOf(
  String personId, {
  required Map<String, Person> peopleById,
  required String selfPersonId,
}) {
  final name = peopleById[personId]?.name;
  if (name != null && name.isNotEmpty) return name;
  return personId == selfPersonId ? 'You' : 'Member';
}

/// Computes a comparison separating common (equally split among all
/// participants) expenses from varying/individual expenses.
///
/// A ±1 minor-unit rounding tolerance is applied only to [SplitMode.equal]
/// expenses; other split modes require exact equality across all participants
/// to be classified as common.
ExpenseComparisonResult computeExpenseComparison(
  List<TransactionWithDetails> transactions, {
  required Map<String, Person> peopleById,
  List<Person> spaceMembers = const [],
  String selfPersonId = seed.selfPersonId,
}) {
  String nameOf(String personId) => _displayNameOf(
    personId,
    peopleById: peopleById,
    selfPersonId: selfPersonId,
  );

  int compareByNameThenId(String a, String b) {
    final nameCmp = nameOf(a).toLowerCase().compareTo(nameOf(b).toLowerCase());
    if (nameCmp != 0) return nameCmp;
    return a.compareTo(b);
  }

  final matching = <({
    LedgerTransaction transaction,
    Map<String, int> shares,
    Map<String, int> paid,
  })>[];
  final participantIdSet = <String>{for (final member in spaceMembers) member.id};
  final positivePayers = <String>{};
  final paidByPerson = <String, int>{};

  for (final details in transactions) {
    final tx = details.transaction;
    if (!_isMemberExpenseTx(tx)) continue;

    final extracted = _extractTxSharesAndPaid(details);
    for (final entry in extracted.paid.entries) {
      paidByPerson[entry.key] = (paidByPerson[entry.key] ?? 0) + entry.value;
      if (entry.value > 0) {
        positivePayers.add(entry.key);
      }
    }
    for (final entry in extracted.shares.entries) {
      if (entry.value > 0) {
        participantIdSet.add(entry.key);
      }
    }

    matching.add((
      transaction: tx,
      shares: extracted.shares,
      paid: extracted.paid,
    ));
  }

  if (participantIdSet.isEmpty) {
    participantIdSet.addAll(positivePayers);
  }

  final participantIds = participantIdSet.toList()
    ..sort((a, b) {
      if (a == selfPersonId && b != selfPersonId) return -1;
      if (b == selfPersonId && a != selfPersonId) return 1;
      return compareByNameThenId(a, b);
    });

  final commonExpenses = <CommonExpenseItem>[];
  final varyingExpenses = <VaryingExpenseItem>[];
  final commonByPerson = <String, int>{};
  final individualByPerson = <String, int>{};
  final individualCountByPerson = <String, int>{};

  for (final entry in matching) {
    final positiveShareEntries = [
      for (final share in entry.shares.entries)
        if (share.value > 0) share,
    ];
    final txTotalMinor = positiveShareEntries.fold<int>(
      0,
      (sum, share) => sum + share.value,
    );
    if (txTotalMinor <= 0) continue;

    final paidUnmodifiable = Map<String, int>.unmodifiable(entry.paid);

    final allParticipantsPositive = participantIds.every(
      (personId) => (entry.shares[personId] ?? 0) > 0,
    );

    var isCommon = false;
    if (participantIds.length >= 2 &&
        allParticipantsPositive &&
        positiveShareEntries.length == participantIds.length) {
      var minShare = entry.shares[participantIds.first]!;
      var maxShare = minShare;
      for (final personId in participantIds.skip(1)) {
        final share = entry.shares[personId]!;
        if (share < minShare) minShare = share;
        if (share > maxShare) maxShare = share;
      }
      final allowRoundingRemainder =
          entry.transaction.splitMode == SplitMode.equal;
      isCommon = allowRoundingRemainder
          ? (maxShare - minShare) <= 1
          : maxShare == minShare;
    }

    if (isCommon) {
      final sharesByPerson = Map<String, int>.unmodifiable({
        for (final personId in participantIds) personId: entry.shares[personId]!,
      });
      commonExpenses.add(
        CommonExpenseItem(
          transaction: entry.transaction,
          totalMinor: txTotalMinor,
          sharesByPerson: sharesByPerson,
          paidByPerson: paidUnmodifiable,
        ),
      );
      for (final personId in participantIds) {
        commonByPerson[personId] =
            (commonByPerson[personId] ?? 0) + sharesByPerson[personId]!;
      }
    } else {
      final normalizedShares = Map<String, int>.unmodifiable({
        for (final personId in participantIds)
          personId: (entry.shares[personId] ?? 0) > 0
              ? entry.shares[personId]!
              : 0,
      });

      final included = [
        for (final personId in participantIds)
          if (normalizedShares[personId]! > 0) personId,
      ]..sort((a, b) {
          final shareCmp =
              normalizedShares[b]!.compareTo(normalizedShares[a]!);
          if (shareCmp != 0) return shareCmp;
          return compareByNameThenId(a, b);
        });

      final excluded = [
        for (final personId in participantIds)
          if (normalizedShares[personId]! == 0) personId,
      ];

      var isSubsetEqual = false;
      if (excluded.isNotEmpty && included.isNotEmpty) {
        var minIncluded = normalizedShares[included.first]!;
        var maxIncluded = minIncluded;
        for (final personId in included.skip(1)) {
          final share = normalizedShares[personId]!;
          if (share < minIncluded) minIncluded = share;
          if (share > maxIncluded) maxIncluded = share;
        }
        isSubsetEqual = (maxIncluded - minIncluded) <= 1;
      }

      varyingExpenses.add(
        VaryingExpenseItem(
          transaction: entry.transaction,
          totalMinor: txTotalMinor,
          sharesByPerson: normalizedShares,
          paidByPerson: paidUnmodifiable,
          includedPersonIds: List<String>.unmodifiable(included),
          excludedPersonIds: List<String>.unmodifiable(excluded),
          isSubsetEqual: isSubsetEqual,
        ),
      );

      for (final personId in included) {
        individualByPerson[personId] =
            (individualByPerson[personId] ?? 0) + normalizedShares[personId]!;
        individualCountByPerson[personId] =
            (individualCountByPerson[personId] ?? 0) + 1;
      }
    }
  }

  int compareTxNewestFirst(LedgerTransaction a, LedgerTransaction b) {
    final dateCmp = b.occurredAtMs.compareTo(a.occurredAtMs);
    if (dateCmp != 0) return dateCmp;
    return a.id.compareTo(b.id);
  }

  commonExpenses.sort((a, b) => compareTxNewestFirst(a.transaction, b.transaction));
  varyingExpenses.sort((a, b) => compareTxNewestFirst(a.transaction, b.transaction));

  final commonTotalMinor = commonExpenses.fold<int>(
    0,
    (sum, item) => sum + item.totalMinor,
  );
  final commonPerPersonMinor = participantIds.isEmpty
      ? 0
      : (commonTotalMinor / participantIds.length).round();
  final varyingTotalMinor = varyingExpenses.fold<int>(
    0,
    (sum, item) => sum + item.totalMinor,
  );
  final grandTotalMinor = commonTotalMinor + varyingTotalMinor;

  var minPersonTotalMinor = 0;
  var maxPersonTotalMinor = 0;
  final personTotals = <String, int>{};

  for (final personId in participantIds) {
    final total =
        (commonByPerson[personId] ?? 0) + (individualByPerson[personId] ?? 0);
    personTotals[personId] = total;
  }

  if (participantIds.isNotEmpty) {
    minPersonTotalMinor = personTotals[participantIds.first]!;
    maxPersonTotalMinor = minPersonTotalMinor;
    for (final personId in participantIds.skip(1)) {
      final total = personTotals[personId]!;
      if (total < minPersonTotalMinor) minPersonTotalMinor = total;
      if (total > maxPersonTotalMinor) maxPersonTotalMinor = total;
    }
  }

  final personComparisons = [
    for (final personId in participantIds)
      PersonExpenseComparison(
        personId: personId,
        commonMinor: commonByPerson[personId] ?? 0,
        individualMinor: individualByPerson[personId] ?? 0,
        totalMinor: personTotals[personId]!,
        paidMinor: paidByPerson[personId] ?? 0,
        individualExpenseCount: individualCountByPerson[personId] ?? 0,
        deltaFromMinMinor: personTotals[personId]! - minPersonTotalMinor,
      ),
  ]..sort((a, b) {
      final totalCmp = b.totalMinor.compareTo(a.totalMinor);
      if (totalCmp != 0) return totalCmp;
      final individualCmp = b.individualMinor.compareTo(a.individualMinor);
      if (individualCmp != 0) return individualCmp;
      return compareByNameThenId(a.personId, b.personId);
    });

  return ExpenseComparisonResult(
    participantIds: List<String>.unmodifiable(participantIds),
    commonExpenses: List<CommonExpenseItem>.unmodifiable(commonExpenses),
    varyingExpenses: List<VaryingExpenseItem>.unmodifiable(varyingExpenses),
    personComparisons: List<PersonExpenseComparison>.unmodifiable(personComparisons),
    commonTotalMinor: commonTotalMinor,
    commonPerPersonMinor: commonPerPersonMinor,
    varyingTotalMinor: varyingTotalMinor,
    grandTotalMinor: grandTotalMinor,
    maxPersonTotalMinor: maxPersonTotalMinor,
    minPersonTotalMinor: minPersonTotalMinor,
  );
}

/// Formats an [ExpenseComparisonResult] as clean, WhatsApp-ready plain text.
String formatExpenseComparisonSummary({
  required Space space,
  required ExpenseComparisonResult comparison,
  required Map<String, Person> peopleById,
  String selfPersonId = seed.selfPersonId,
  bool trimZeroDecimals = true,
}) {
  final currency = space.currencyCode;
  String fmt(int minor) =>
      Money(minor, currency).format(trimZeroDecimals: trimZeroDecimals);
  String nameOf(String personId) => _displayNameOf(
    personId,
    peopleById: peopleById,
    selfPersonId: selfPersonId,
  );

  final lines = <String>[
    space.title,
    'Expense comparison',
  ];

  if (comparison.participantIds.isEmpty &&
      comparison.commonExpenses.isEmpty &&
      comparison.varyingExpenses.isEmpty) {
    lines
      ..add('')
      ..add('No expenses yet.');
    return lines.join('\n');
  }

  final commonCountLabel = comparison.commonExpenses.length == 1
      ? '1 expense'
      : '${comparison.commonExpenses.length} expenses';
  final approxPrefix = comparison.hasCommonRoundingDifference ? '~' : '';
  lines
    ..add('')
    ..add(
      'Equally shared by everyone: $approxPrefix${fmt(comparison.commonPerPersonMinor)}/person '
      '(Total ${fmt(comparison.commonTotalMinor)} across $commonCountLabel)',
    );

  if (comparison.personComparisons.isNotEmpty) {
    lines
      ..add('')
      ..add('Per person');
    for (final person in comparison.personComparisons) {
      lines.add(
        '- ${nameOf(person.personId)}: '
        'Common ${fmt(person.commonMinor)} + '
        'Individual ${fmt(person.individualMinor)} = '
        '${fmt(person.totalMinor)}',
      );
    }
  }

  lines
    ..add('')
    ..add('Expenses creating differences');

  if (comparison.varyingExpenses.isEmpty) {
    lines.add(
      comparison.hasDifference
          ? 'All expenses are equally split (minor rounding differences only).'
          : 'All expenses are equally shared.',
    );
  } else {
    for (final item in comparison.varyingExpenses) {
      final dateLabel = formatShortDate(item.transaction.occurredAtMs);
      final includedText = item.includedPersonIds
          .map((id) => '${nameOf(id)} ${fmt(item.sharesByPerson[id] ?? 0)}')
          .join(', ');
      final excludedSuffix = item.excludedPersonIds.isEmpty
          ? ''
          : ' (excluded: ${item.excludedPersonIds.map(nameOf).join(', ')})';
      lines.add(
        '- ${item.transaction.title} ($dateLabel) — ${fmt(item.totalMinor)}: '
        '$includedText$excludedSuffix',
      );
    }
  }

  return lines.join('\n');
}
