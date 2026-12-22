import 'package:collections/core/database/seed.dart' as seed show selfPersonId;
import 'package:collections/core/domain/domain.dart';
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/features/common/date_labels.dart';
import 'package:collections/features/common/enum_labels.dart';
import 'package:equatable/equatable.dart';

/// Aggregated expense totals for a single member inside a [Space].
class MemberSpaceExpenseSummary extends Equatable {
  final String personId;
  final int totalShareMinor;
  final int totalPaidMinor;
  final int expenseCount;

  const MemberSpaceExpenseSummary({
    required this.personId,
    required this.totalShareMinor,
    required this.totalPaidMinor,
    required this.expenseCount,
  });

  @override
  List<Object?> get props => [
        personId,
        totalShareMinor,
        totalPaidMinor,
        expenseCount,
      ];
}

/// A single space expense/IOU item with one person's share and paid amount.
class PersonSpaceExpenseItem extends Equatable {
  final LedgerTransaction transaction;
  final int shareMinor;
  final int paidMinor;
  final Map<String, int> paidMinorByPerson;

  const PersonSpaceExpenseItem({
    required this.transaction,
    required this.shareMinor,
    required this.paidMinor,
    this.paidMinorByPerson = const {},
  });

  @override
  List<Object?> get props => [
        transaction,
        shareMinor,
        paidMinor,
        paidMinorByPerson,
      ];
}

/// Computed itemized expense list and aggregate totals for a person in a space.
class PersonSpaceExpensesBreakdown extends Equatable {
  final List<PersonSpaceExpenseItem> items;
  final int totalShareMinor;
  final int totalPaidMinor;

  const PersonSpaceExpensesBreakdown({
    required this.items,
    required this.totalShareMinor,
    required this.totalPaidMinor,
  });

  @override
  List<Object?> get props => [items, totalShareMinor, totalPaidMinor];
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

/// Aggregates each member's total expense share, paid amount, and count across
/// all expense/IOU transactions in a space.
List<MemberSpaceExpenseSummary> computeMemberSpaceExpenses(
  List<TransactionWithDetails> transactions, {
  required Map<String, Person> peopleById,
  String selfPersonId = seed.selfPersonId,
}) {
  final totalShare = <String, int>{};
  final totalPaid = <String, int>{};
  final expenseCount = <String, int>{};

  for (final details in transactions) {
    if (!_isMemberExpenseTx(details.transaction)) continue;
    final extracted = _extractTxSharesAndPaid(details);

    for (final entry in extracted.paid.entries) {
      totalPaid[entry.key] = (totalPaid[entry.key] ?? 0) + entry.value;
    }
    for (final entry in extracted.shares.entries) {
      if (entry.value > 0) {
        totalShare[entry.key] = (totalShare[entry.key] ?? 0) + entry.value;
        expenseCount[entry.key] = (expenseCount[entry.key] ?? 0) + 1;
      }
    }
  }

  String nameOf(String personId) {
    final name = peopleById[personId]?.name;
    if (name != null && name.isNotEmpty) return name;
    return personId == selfPersonId ? 'You' : 'Member';
  }

  final personIds = <String>{
    ...totalShare.keys,
    ...totalPaid.keys,
    ...expenseCount.keys,
  };

  final summaries = [
    for (final id in personIds)
      if ((totalShare[id] ?? 0) > 0 || (totalPaid[id] ?? 0) > 0)
        MemberSpaceExpenseSummary(
          personId: id,
          totalShareMinor: totalShare[id] ?? 0,
          totalPaidMinor: totalPaid[id] ?? 0,
          expenseCount: expenseCount[id] ?? 0,
        ),
  ];

  summaries.sort((a, b) {
    final shareCmp = b.totalShareMinor.compareTo(a.totalShareMinor);
    if (shareCmp != 0) return shareCmp;
    final paidCmp = b.totalPaidMinor.compareTo(a.totalPaidMinor);
    if (paidCmp != 0) return paidCmp;
    final nameCmp =
        nameOf(a.personId).toLowerCase().compareTo(nameOf(b.personId).toLowerCase());
    if (nameCmp != 0) return nameCmp;
    return a.personId.compareTo(b.personId);
  });

  return summaries;
}

/// Computes all expense/IOU items where [personId] has a positive share, sorted
/// newest-first (`occurredAtMs DESC`, tie-break `tx.id ASC`), along with total
/// share and total paid across all expense/IOU transactions in the space.
PersonSpaceExpensesBreakdown computePersonSpaceExpenses(
  List<TransactionWithDetails> transactions, {
  required String personId,
}) {
  final items = <PersonSpaceExpenseItem>[];
  var totalShareMinor = 0;
  var totalPaidMinor = 0;

  for (final details in transactions) {
    final tx = details.transaction;
    if (!_isMemberExpenseTx(tx)) continue;
    final extracted = _extractTxSharesAndPaid(details);

    final paidForPerson = extracted.paid[personId] ?? 0;
    totalPaidMinor += paidForPerson;

    final shareForPerson = extracted.shares[personId] ?? 0;
    if (shareForPerson > 0) {
      totalShareMinor += shareForPerson;
      items.add(
        PersonSpaceExpenseItem(
          transaction: tx,
          shareMinor: shareForPerson,
          paidMinor: paidForPerson,
          paidMinorByPerson: Map<String, int>.unmodifiable(extracted.paid),
        ),
      );
    }
  }

  items.sort((a, b) {
    final dateCmp =
        b.transaction.occurredAtMs.compareTo(a.transaction.occurredAtMs);
    if (dateCmp != 0) return dateCmp;
    return a.transaction.id.compareTo(b.transaction.id);
  });

  return PersonSpaceExpensesBreakdown(
    items: items,
    totalShareMinor: totalShareMinor,
    totalPaidMinor: totalPaidMinor,
  );
}

/// Formats a space's balances, optional pool summary, and suggested transfers
/// as clean, WhatsApp-ready plain text.
String formatSpaceBalancesSummary({
  required Space space,
  required List<PersonBalance> balances,
  required List<DebtTransfer> transfers,
  required Map<String, Person> peopleById,
  required bool simplified,
  String selfPersonId = seed.selfPersonId,
  int poolCollectedMinor = 0,
  int poolSpentMinor = 0,
  bool trimZeroDecimals = true,
}) {
  final currency = space.currencyCode;
  String fmt(int minor) =>
      Money(minor, currency).format(trimZeroDecimals: trimZeroDecimals);
  String nameOf(String personId) {
    final name = peopleById[personId]?.name;
    if (name != null && name.isNotEmpty) return name;
    return personId == selfPersonId ? 'You' : 'Member';
  }

  final lines = <String>[space.title];

  if (poolCollectedMinor != 0 || poolSpentMinor != 0) {
    final remaining = poolCollectedMinor - poolSpentMinor;
    lines
      ..add('')
      ..add('Pool fund')
      ..add('- Collected: ${fmt(poolCollectedMinor)}')
      ..add('- Spent from pool: ${fmt(poolSpentMinor)}')
      ..add('- Remaining: ${fmt(remaining)}');
  }

  if (balances.isNotEmpty) {
    lines
      ..add('')
      ..add('Balances');
    for (final balance in balances) {
      final name = nameOf(balance.personId);
      if (balance.netMinor > 0) {
        lines.add('- $name: gets back ${fmt(balance.netMinor)}');
      } else if (balance.netMinor < 0) {
        lines.add('- $name: owes ${fmt(-balance.netMinor)}');
      } else {
        lines.add('- $name: settled');
      }
    }
  }

  lines
    ..add('')
    ..add(
      simplified
          ? 'Suggested transfers (simplified)'
          : 'Suggested transfers (direct)',
    );

  if (transfers.isEmpty) {
    lines.add('All settled!');
  } else {
    for (final transfer in transfers) {
      final fromName = nameOf(transfer.fromPersonId);
      final toPerson = peopleById[transfer.toPersonId];
      final toName = nameOf(transfer.toPersonId);
      final upi = toPerson?.upiId?.trim() ?? '';
      final upiSuffix = upi.isNotEmpty ? ' ($upi)' : '';
      lines.add(
        '- $fromName pays $toName ${fmt(transfer.amountMinor)}$upiSuffix',
      );
    }
  }

  return lines.join('\n');
}

/// Formats a space's per-transaction payment traces and recorded settlements
/// as clean plain text for sharing or copying to the clipboard.
String formatFullPaymentDetailsSummary({
  required Space space,
  required List<TransactionTransferTrace> traces,
  required List<Settlement> settlements,
  required Map<String, Person> peopleById,
  String selfPersonId = seed.selfPersonId,
  bool trimZeroDecimals = true,
}) {
  final currency = space.currencyCode;
  String fmt(int minor) =>
      Money(minor, currency).format(trimZeroDecimals: trimZeroDecimals);
  String nameOf(String personId) {
    final name = peopleById[personId]?.name;
    if (name != null && name.isNotEmpty) return name;
    return personId == selfPersonId ? 'You' : 'Member';
  }

  final lines = <String>[
    space.title,
    'Full payment details',
  ];

  if (traces.isEmpty && settlements.isEmpty) {
    lines
      ..add('')
      ..add('No payment details yet.');
    return lines.join('\n');
  }

  for (final trace in traces) {
    final dateLabel = formatShortDate(trace.occurredAtMs);
    final payerEntries = trace.paidMinor.entries
        .where((e) => e.value > 0)
        .toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    final paidByText = payerEntries.length == 1
        ? 'Paid by ${nameOf(payerEntries.first.key)}'
        : payerEntries.isEmpty
            ? 'Paid by —'
            : 'Paid by ${payerEntries.map((e) => '${nameOf(e.key)} (${fmt(e.value)})').join(', ')}';

    lines
      ..add('')
      ..add('${trace.title} ($dateLabel) — ${fmt(trace.totalAmountMinor)}')
      ..add(paidByText);

    if (trace.obligations.isEmpty) {
      lines.add('- No transfer needed (self-paid)');
    } else {
      for (final ob in trace.obligations) {
        lines.add(
          '- ${nameOf(ob.fromPersonId)} pays ${nameOf(ob.toPersonId)} ${fmt(ob.amountMinor)}',
        );
      }
    }
  }

  if (settlements.isNotEmpty) {
    lines
      ..add('')
      ..add('Recorded settlements');
    for (final s in settlements) {
      final dateLabel = formatShortDate(s.settledAtMs);
      final note = s.note?.trim() ?? '';
      final meta = note.isEmpty
          ? '$dateLabel, ${s.paymentMethod.label}'
          : '$dateLabel, ${s.paymentMethod.label}, $note';
      lines.add(
        '- ${nameOf(s.fromPersonId)} paid ${nameOf(s.toPersonId)} ${fmt(s.amountMinor)} ($meta)',
      );
    }
  }

  return lines.join('\n');
}

/// Formats one person's itemized expenses and totals inside a [Space] as clean
/// plain text for sharing or copying to the clipboard.
String formatPersonSpaceExpensesSummary({
  required Space space,
  required Person person,
  required List<PersonSpaceExpenseItem> items,
  required int totalShareMinor,
  required int totalPaidMinor,
  bool trimZeroDecimals = true,
}) {
  final currency = space.currencyCode;
  String fmt(int minor) =>
      Money(minor, currency).format(trimZeroDecimals: trimZeroDecimals);

  final countLabel =
      items.length == 1 ? '1 expense' : '${items.length} expenses';
  final lines = <String>[
    "${space.title} — ${person.name}'s expenses",
    'Total expense: ${fmt(totalShareMinor)} ($countLabel)',
    'Total paid: ${fmt(totalPaidMinor)}',
  ];

  if (items.isEmpty) {
    lines
      ..add('')
      ..add('No expenses yet.');
    return lines.join('\n');
  }

  lines
    ..add('')
    ..add('Expenses');
  for (final item in items) {
    final tx = item.transaction;
    final dateLabel = formatShortDate(tx.occurredAtMs);
    lines.add(
      '- ${tx.title} ($dateLabel): ${fmt(item.shareMinor)} share (of ${fmt(tx.amountMinor)})',
    );
  }

  return lines.join('\n');
}
