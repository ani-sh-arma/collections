import 'package:collections/core/domain/domain.dart';
import 'package:collections/core/models/v2_models.dart';

/// Sentence-case UI label for a [PlanItemStatus].
String planItemStatusLabel(PlanItemStatus status) => switch (status) {
      PlanItemStatus.planned => 'Planned',
      PlanItemStatus.booked => 'Booked',
      PlanItemStatus.paid => 'Paid',
      PlanItemStatus.cancelled => 'Cancelled',
    };

/// Formats a [Space]'s plan items into clean, WhatsApp-ready plain text.
///
/// Totals exclude [PlanItemStatus.cancelled] items; if any cancelled items are
/// present, their count is noted directly beneath the summary totals.
String formatSpacePlanSummary({
  required Space space,
  required List<PlanItemWithActual> items,
  required Map<String, Person> peopleById,
  bool trimZeroDecimals = true,
}) {
  final currency = space.currencyCode;
  var totalEstimatedMinor = 0;
  var totalActualMinor = 0;
  var cancelledCount = 0;

  for (final entry in items) {
    if (entry.item.status == PlanItemStatus.cancelled) {
      cancelledCount++;
      continue;
    }
    totalEstimatedMinor += entry.item.estimatedMinor;
    totalActualMinor += entry.actualMinor;
  }

  final varianceMinor = totalEstimatedMinor - totalActualMinor;
  String formatMoney(int minor) =>
      Money(minor, currency).format(trimZeroDecimals: trimZeroDecimals);

  final varianceText = varianceMinor == 0
      ? 'On budget'
      : varianceMinor > 0
      ? '${formatMoney(varianceMinor)} under'
      : '${formatMoney(-varianceMinor)} over';

  final buffer = StringBuffer()
    ..writeln('${space.title} plan')
    ..writeln('Estimated: ${formatMoney(totalEstimatedMinor)}')
    ..writeln('Actual: ${formatMoney(totalActualMinor)}')
    ..writeln('Variance: $varianceText');

  if (cancelledCount > 0) {
    final noun = cancelledCount == 1 ? 'item' : 'items';
    buffer.writeln('Cancelled excluded: $cancelledCount $noun');
  }

  buffer.writeln();
  if (items.isEmpty) {
    buffer.write('No plan items yet.');
    return buffer.toString();
  }

  buffer.writeln('Items:');
  for (var i = 0; i < items.length; i++) {
    final entry = items[i];
    final item = entry.item;
    final ownerName = item.ownerPersonId == null
        ? null
        : peopleById[item.ownerPersonId]?.name;
    final ownerSegment =
        ownerName == null || ownerName.trim().isEmpty ? '' : ' ($ownerName)';
    final statusText = planItemStatusLabel(item.status);
    final line = '- ${item.title} [$statusText]$ownerSegment — '
        'Est ${formatMoney(item.estimatedMinor)}, '
        'Actual ${formatMoney(entry.actualMinor)}';
    if (i < items.length - 1) {
      buffer.writeln(line);
    } else {
      buffer.write(line);
    }
  }

  return buffer.toString();
}
