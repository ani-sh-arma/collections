import 'package:collections/core/database/seed.dart' as seed show selfPersonId;
import 'package:collections/core/domain/domain.dart';
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/features/common/date_labels.dart';
import 'package:collections/features/common/enum_labels.dart';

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
