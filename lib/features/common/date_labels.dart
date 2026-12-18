import 'package:intl/intl.dart';

/// Returns a concise, sentence-case relative date heading (e.g. `Today`,
/// `Yesterday`, `18 Dec`, or `18 Dec 2025` when in a different year).
String formatRelativeDay(int epochMs, {DateTime? now}) {
  final target = DateTime.fromMillisecondsSinceEpoch(epochMs);
  final ref = now ?? DateTime.now();
  final today = DateTime.utc(ref.year, ref.month, ref.day);
  final day = DateTime.utc(target.year, target.month, target.day);
  final diffDays = today.difference(day).inDays;

  if (diffDays == 0) return 'Today';
  if (diffDays == 1) return 'Yesterday';
  if (diffDays == -1) return 'Tomorrow';
  if (target.year == ref.year) {
    return DateFormat('d MMM').format(target);
  }
  return DateFormat('d MMM yyyy').format(target);
}

/// Returns a short date string for chips and metadata (e.g. `Today`, `18 Dec`).
String formatShortDate(int epochMs, {DateTime? now}) =>
    formatRelativeDay(epochMs, now: now);

/// Returns a canonical `YYYY-MM` key for [date].
String monthKeyOf(DateTime date) {
  final m = date.month.toString().padLeft(2, '0');
  return '${date.year}-$m';
}

/// Returns the `YYYY-MM` key for the current month.
String currentMonthKey({DateTime? now}) => monthKeyOf(now ?? DateTime.now());

/// Shifts a `YYYY-MM` key by [deltaMonths] (positive or negative).
String shiftMonthKey(String monthKey, int deltaMonths) {
  final parsed = parseMonthKey(monthKey);
  return monthKeyOf(DateTime(parsed.year, parsed.month + deltaMonths));
}

/// Parses a `YYYY-MM` key into a local first-of-month [DateTime].
DateTime parseMonthKey(String monthKey) {
  final parts = monthKey.split('-');
  if (parts.length == 2) {
    final year = int.tryParse(parts[0]);
    final month = int.tryParse(parts[1]);
    if (year != null && month != null && month >= 1 && month <= 12) {
      return DateTime(year, month);
    }
  }
  final now = DateTime.now();
  return DateTime(now.year, now.month);
}

/// Formats a `YYYY-MM` key as `Dec 2026`.
String formatMonthKey(String monthKey) =>
    DateFormat('MMM yyyy').format(parseMonthKey(monthKey));

/// Formats a `YYYY-MM` key as a short axis label (e.g. `Dec`).
String formatShortMonth(String monthKey) =>
    DateFormat('MMM').format(parseMonthKey(monthKey));
