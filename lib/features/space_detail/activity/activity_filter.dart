import 'package:collections/core/domain/money.dart';
import 'package:collections/core/models/v2_models.dart';
import 'package:equatable/equatable.dart';
import 'package:intl/intl.dart';

/// Synthetic category filter key matching transactions where `categoryId == null`.
const String uncategorizedFilterKey = '__uncategorized__';

/// Date filter presets available for Activity filtering.
enum ActivityDatePreset { all, last7Days, last30Days, thisMonth, custom }

/// Human-readable UI labels for [ActivityDatePreset].
extension ActivityDatePresetLabelX on ActivityDatePreset {
  String get label => switch (this) {
        ActivityDatePreset.all => 'All dates',
        ActivityDatePreset.last7Days => 'Last 7 days',
        ActivityDatePreset.last30Days => 'Last 30 days',
        ActivityDatePreset.thisMonth => 'This month',
        ActivityDatePreset.custom => 'Custom',
      };
}

/// Human-readable UI labels for [TransactionType] filter chips.
extension TransactionTypeFilterLabelX on TransactionType {
  String get filterLabel => switch (this) {
        TransactionType.expense => 'Expense',
        TransactionType.income => 'Income',
        TransactionType.iou => 'IOU',
        TransactionType.poolIn => 'Pool in',
        TransactionType.poolOut => 'Pool out',
      };
}

/// Immutable multi-parameter filter criteria for [ActivityTab].
///
/// Dimensions combine with logical `AND`; selections within any multi-select
/// set combine with logical `OR`. An empty set or null bound means "no
/// restriction" for that dimension.
class ActivityFilter extends Equatable {
  final Set<TransactionType> types;
  final Set<String> categoryIds;
  final Set<String> paidByPersonIds;
  final Set<String> participantPersonIds;
  final Set<PaymentMethod> paymentMethods;
  final Set<SplitMode> splitModes;
  final ActivityDatePreset datePreset;
  final DateTime? customStartDate;
  final DateTime? customEndDate;
  final int? minAmountMinor;
  final int? maxAmountMinor;

  const ActivityFilter({
    this.types = const {},
    this.categoryIds = const {},
    this.paidByPersonIds = const {},
    this.participantPersonIds = const {},
    this.paymentMethods = const {},
    this.splitModes = const {},
    this.datePreset = ActivityDatePreset.all,
    this.customStartDate,
    this.customEndDate,
    this.minAmountMinor,
    this.maxAmountMinor,
  });

  /// Whether a date range constraint is actively applied.
  bool get hasDateFilter =>
      datePreset != ActivityDatePreset.all &&
      (datePreset != ActivityDatePreset.custom ||
          customStartDate != null ||
          customEndDate != null);

  /// Whether an amount bound constraint is actively applied.
  bool get hasAmountFilter => minAmountMinor != null || maxAmountMinor != null;

  /// Number of distinct filter dimensions currently restricting results.
  int get activeCriteriaCount {
    var count = 0;
    if (types.isNotEmpty) count++;
    if (categoryIds.isNotEmpty) count++;
    if (paidByPersonIds.isNotEmpty) count++;
    if (participantPersonIds.isNotEmpty) count++;
    if (paymentMethods.isNotEmpty) count++;
    if (splitModes.isNotEmpty) count++;
    if (hasDateFilter) count++;
    if (hasAmountFilter) count++;
    return count;
  }

  bool get isEmpty => activeCriteriaCount == 0;
  bool get isNotEmpty => activeCriteriaCount > 0;

  /// Returns `true` when [details] satisfies every active criterion.
  bool matches(TransactionWithDetails details, {DateTime? now}) {
    final tx = details.transaction;

    if (types.isNotEmpty && !types.contains(tx.type)) {
      return false;
    }

    if (categoryIds.isNotEmpty) {
      final categoryId = tx.categoryId;
      final key = categoryId ?? uncategorizedFilterKey;
      if (!categoryIds.contains(key)) {
        return false;
      }
    }

    if (paidByPersonIds.isNotEmpty) {
      final matchedPayer = details.payments.any(
        (payment) =>
            payment.amountMinor > 0 &&
            paidByPersonIds.contains(payment.personId),
      );
      if (!matchedPayer) {
        return false;
      }
    }

    if (participantPersonIds.isNotEmpty) {
      final matchedSplit = details.splits.any(
        (split) =>
            split.shareMinor > 0 &&
            participantPersonIds.contains(split.personId),
      );
      final matchedUnsplitExpensePayer =
          tx.splitMode == SplitMode.none &&
          tx.type == TransactionType.expense &&
          details.payments.any(
            (payment) =>
                payment.amountMinor > 0 &&
                participantPersonIds.contains(payment.personId),
          );
      if (!matchedSplit && !matchedUnsplitExpensePayer) {
        return false;
      }
    }

    if (paymentMethods.isNotEmpty &&
        !paymentMethods.contains(tx.paymentMethod)) {
      return false;
    }

    if (splitModes.isNotEmpty && !splitModes.contains(tx.splitMode)) {
      return false;
    }

    if (hasDateFilter && !_matchesDate(tx.occurredAtMs, now: now)) {
      return false;
    }

    if (minAmountMinor != null && tx.amountMinor < minAmountMinor!) {
      return false;
    }

    if (maxAmountMinor != null && tx.amountMinor > maxAmountMinor!) {
      return false;
    }

    return true;
  }

  bool _matchesDate(int occurredAtMs, {DateTime? now}) {
    final txDate = DateTime.fromMillisecondsSinceEpoch(occurredAtMs);
    final txDay = DateTime(txDate.year, txDate.month, txDate.day);
    final ref = now ?? DateTime.now();
    final today = DateTime(ref.year, ref.month, ref.day);

    return switch (datePreset) {
      ActivityDatePreset.all => true,
      ActivityDatePreset.last7Days =>
        !txDay.isBefore(DateTime(ref.year, ref.month, ref.day - 6)) &&
            !txDay.isAfter(today),
      ActivityDatePreset.last30Days =>
        !txDay.isBefore(DateTime(ref.year, ref.month, ref.day - 29)) &&
            !txDay.isAfter(today),
      ActivityDatePreset.thisMonth =>
        txDate.year == ref.year && txDate.month == ref.month,
      ActivityDatePreset.custom => _matchesCustomDate(txDay),
    };
  }

  bool _matchesCustomDate(DateTime txDay) {
    if (customStartDate != null) {
      final startDay = DateTime(
        customStartDate!.year,
        customStartDate!.month,
        customStartDate!.day,
      );
      if (txDay.isBefore(startDay)) return false;
    }
    if (customEndDate != null) {
      final endDay = DateTime(
        customEndDate!.year,
        customEndDate!.month,
        customEndDate!.day,
      );
      if (txDay.isAfter(endDay)) return false;
    }
    return true;
  }

  /// Returns a copy with updated fields and explicit clear flags for nullables.
  ActivityFilter copyWith({
    Set<TransactionType>? types,
    Set<String>? categoryIds,
    Set<String>? paidByPersonIds,
    Set<String>? participantPersonIds,
    Set<PaymentMethod>? paymentMethods,
    Set<SplitMode>? splitModes,
    ActivityDatePreset? datePreset,
    DateTime? customStartDate,
    DateTime? customEndDate,
    int? minAmountMinor,
    int? maxAmountMinor,
    bool clearDateRange = false,
    bool clearMinAmount = false,
    bool clearMaxAmount = false,
  }) {
    final nextPreset = clearDateRange
        ? ActivityDatePreset.all
        : (datePreset ?? this.datePreset);
    final DateTime? nextStart;
    final DateTime? nextEnd;
    if (clearDateRange || nextPreset != ActivityDatePreset.custom) {
      nextStart = null;
      nextEnd = null;
    } else {
      nextStart = customStartDate ?? this.customStartDate;
      nextEnd = customEndDate ?? this.customEndDate;
    }

    return ActivityFilter(
      types: types != null ? Set<TransactionType>.unmodifiable(types) : this.types,
      categoryIds: categoryIds != null
          ? Set<String>.unmodifiable(categoryIds)
          : this.categoryIds,
      paidByPersonIds: paidByPersonIds != null
          ? Set<String>.unmodifiable(paidByPersonIds)
          : this.paidByPersonIds,
      participantPersonIds: participantPersonIds != null
          ? Set<String>.unmodifiable(participantPersonIds)
          : this.participantPersonIds,
      paymentMethods: paymentMethods != null
          ? Set<PaymentMethod>.unmodifiable(paymentMethods)
          : this.paymentMethods,
      splitModes: splitModes != null
          ? Set<SplitMode>.unmodifiable(splitModes)
          : this.splitModes,
      datePreset: nextPreset,
      customStartDate: nextStart,
      customEndDate: nextEnd,
      minAmountMinor: clearMinAmount
          ? null
          : (minAmountMinor ?? this.minAmountMinor),
      maxAmountMinor: clearMaxAmount
          ? null
          : (maxAmountMinor ?? this.maxAmountMinor),
    );
  }

  @override
  List<Object?> get props => [
        types,
        categoryIds,
        paidByPersonIds,
        participantPersonIds,
        paymentMethods,
        splitModes,
        datePreset,
        customStartDate == null
            ? null
            : DateTime(
                customStartDate!.year,
                customStartDate!.month,
                customStartDate!.day,
              ),
        customEndDate == null
            ? null
            : DateTime(
                customEndDate!.year,
                customEndDate!.month,
                customEndDate!.day,
              ),
        minAmountMinor,
        maxAmountMinor,
      ];
}

/// Available filter chip options derived from the transactions present in a space.
class ActivityFilterOptions extends Equatable {
  final List<TransactionType> availableTypes;
  final List<Category> availableCategories;
  final bool hasUncategorized;
  final List<String> availablePayerIds;
  final List<String> availableParticipantIds;
  final List<PaymentMethod> availablePaymentMethods;
  final List<SplitMode> availableSplitModes;

  const ActivityFilterOptions({
    this.availableTypes = const [],
    this.availableCategories = const [],
    this.hasUncategorized = false,
    this.availablePayerIds = const [],
    this.availableParticipantIds = const [],
    this.availablePaymentMethods = const [],
    this.availableSplitModes = const [],
  });

  @override
  List<Object?> get props => [
        availableTypes,
        availableCategories,
        hasUncategorized,
        availablePayerIds,
        availableParticipantIds,
        availablePaymentMethods,
        availableSplitModes,
      ];
}

const List<TransactionType> _typeOrder = [
  TransactionType.expense,
  TransactionType.income,
  TransactionType.iou,
  TransactionType.poolIn,
  TransactionType.poolOut,
];

const List<SplitMode> _splitModeOrder = [
  SplitMode.equal,
  SplitMode.exact,
  SplitMode.percent,
  SplitMode.shares,
  SplitMode.adjustment,
  SplitMode.none,
];

/// Inspects [transactions] to derive relevant filter options so the filter sheet
/// avoids cluttering the user with unused dimensions.
ActivityFilterOptions deriveActivityFilterOptions(
  List<TransactionWithDetails> transactions, {
  required Map<String, Category> categoriesById,
  required Map<String, String> personNames,
}) {
  final typeSet = <TransactionType>{};
  final categoryIdSet = <String>{};
  var hasUncategorized = false;
  final payerIdSet = <String>{};
  final splitParticipantSet = <String>{};
  final unsplitExpensePayerSet = <String>{};
  final methodSet = <PaymentMethod>{};
  final splitModeSet = <SplitMode>{};

  for (final details in transactions) {
    final tx = details.transaction;
    typeSet.add(tx.type);
    methodSet.add(tx.paymentMethod);
    splitModeSet.add(tx.splitMode);

    if (tx.categoryId == null) {
      hasUncategorized = true;
    } else if (categoriesById.containsKey(tx.categoryId)) {
      categoryIdSet.add(tx.categoryId!);
    }

    for (final payment in details.payments) {
      if (payment.amountMinor > 0) {
        payerIdSet.add(payment.personId);
        if (tx.splitMode == SplitMode.none &&
            tx.type == TransactionType.expense) {
          unsplitExpensePayerSet.add(payment.personId);
        }
      }
    }

    for (final split in details.splits) {
      if (split.shareMinor > 0) {
        splitParticipantSet.add(split.personId);
      }
    }
  }

  int comparePersonIds(String a, String b) {
    final nameA = (personNames[a] ?? a).toLowerCase();
    final nameB = (personNames[b] ?? b).toLowerCase();
    final byName = nameA.compareTo(nameB);
    return byName != 0 ? byName : a.compareTo(b);
  }

  final categories = [
    for (final id in categoryIdSet) categoriesById[id]!,
  ]..sort((a, b) {
      final byPosition = a.position.compareTo(b.position);
      if (byPosition != 0) return byPosition;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });

  final payerIds = payerIdSet.toList()..sort(comparePersonIds);

  // Only surface participant filtering when at least one split exists.
  final participantIds = splitParticipantSet.isEmpty
      ? const <String>[]
      : ((<String>{...splitParticipantSet, ...unsplitExpensePayerSet}).toList()
        ..sort(comparePersonIds));

  final types = [
    for (final type in _typeOrder)
      if (typeSet.contains(type)) type,
  ];
  final methods = [
    for (final method in PaymentMethod.values)
      if (methodSet.contains(method)) method,
  ];
  final splitModes = [
    for (final mode in _splitModeOrder)
      if (splitModeSet.contains(mode)) mode,
  ];

  return ActivityFilterOptions(
    availableTypes: List.unmodifiable(types),
    availableCategories: List.unmodifiable(categories),
    hasUncategorized: hasUncategorized,
    availablePayerIds: List.unmodifiable(payerIds),
    availableParticipantIds: List.unmodifiable(participantIds),
    availablePaymentMethods: List.unmodifiable(methods),
    availableSplitModes: List.unmodifiable(splitModes),
  );
}

/// Formats a custom inclusive date range concisely for chips and subtitles.
String formatCustomDateRange(
  DateTime? start,
  DateTime? end, {
  DateTime? now,
}) {
  if (start == null && end == null) return ActivityDatePreset.custom.label;
  final refYear = (now ?? DateTime.now()).year;

  String fmt(DateTime date, {bool forceYear = false}) {
    final pattern = (forceYear || date.year != refYear) ? 'd MMM yyyy' : 'd MMM';
    return DateFormat(pattern).format(date);
  }

  if (start != null && end != null) {
    final sameDay = start.year == end.year &&
        start.month == end.month &&
        start.day == end.day;
    if (sameDay) return fmt(start);
    final crossYear = start.year != end.year;
    return '${fmt(start, forceYear: crossYear)} – ${fmt(end, forceYear: crossYear)}';
  }
  if (start != null) return 'From ${fmt(start)}';
  return 'Until ${fmt(end!)}';
}

/// Formats an active min/max minor-unit bound for display in filter chips.
String formatAmountFilterLabel({
  required int? minAmountMinor,
  required int? maxAmountMinor,
  required String currencyCode,
  bool trimZeroDecimals = true,
}) {
  String fmt(int minor) => Money(minor, currencyCode).format(
        trimZeroDecimals: trimZeroDecimals,
      );

  if (minAmountMinor != null && maxAmountMinor != null) {
    return '${fmt(minAmountMinor)} – ${fmt(maxAmountMinor)}';
  }
  if (minAmountMinor != null) {
    return '≥ ${fmt(minAmountMinor)}';
  }
  if (maxAmountMinor != null) {
    return '≤ ${fmt(maxAmountMinor)}';
  }
  return '';
}

/// Parses a user-entered major-unit numeric string into non-negative minor units.
///
/// Honors locale decimal and grouping separators from [CurrencyInfo.defaultLocale]
/// (for example, `'12,50'` and `'1.250,50'` for EUR, `'1,250.5'` for INR),
/// while still accepting unambiguous dot decimals for comma-decimal locales.
///
/// Returns `null` when [raw] is blank or invalid.
int? parseMajorAmountToMinor(String raw, String currencyCode) {
  var cleaned = raw.trim().replaceAll(RegExp(r'[\s\u00A0\u202F]+'), '');
  if (cleaned.isEmpty) return null;
  if (cleaned.startsWith('-')) return null;
  if (cleaned.startsWith('+')) {
    cleaned = cleaned.substring(1);
    if (cleaned.isEmpty) return null;
  }
  if (!RegExp(r'^[0-9.,]+$').hasMatch(cleaned)) return null;

  final info = CurrencyInfo.of(currencyCode);
  final symbols = NumberFormat.decimalPattern(info.defaultLocale).symbols;
  final decimalSep = symbols.DECIMAL_SEP;
  final groupSep = symbols.GROUP_SEP;

  if (info.decimalDigits == 0) {
    final String digits;
    if (cleaned.contains(groupSep)) {
      final groupPattern = RegExp(
        '^\\d{1,3}(?:${RegExp.escape(groupSep)}\\d{3})+\$',
      );
      if (!groupPattern.hasMatch(cleaned)) return null;
      digits = cleaned.replaceAll(groupSep, '');
    } else {
      digits = cleaned;
    }
    if (!RegExp(r'^[0-9]+$').hasMatch(digits)) return null;
    final parsed = int.tryParse(digits);
    if (parsed == null || parsed < 0 || parsed > 9007199254740991) return null;
    return parsed;
  }

  final hasComma = cleaned.contains(',');
  final hasDot = cleaned.contains('.');
  final String normalized;
  if (hasComma && hasDot) {
    final lastComma = cleaned.lastIndexOf(',');
    final lastDot = cleaned.lastIndexOf('.');
    if (lastComma > lastDot) {
      // Comma is the decimal separator (e.g. '1.250,50').
      if (','.allMatches(cleaned).length > 1) return null;
      final intPart = cleaned.substring(0, lastComma);
      final fracPart = cleaned.substring(lastComma + 1);
      if (!RegExp(r'^\d{1,3}(\.\d{3})+$').hasMatch(intPart)) return null;
      if (fracPart.contains('.')) return null;
      normalized = '${intPart.replaceAll('.', '')}.$fracPart';
    } else {
      // Period is the decimal separator (e.g. '1,250.50' or '1,00,000.50').
      if ('.'.allMatches(cleaned).length > 1) return null;
      final intPart = cleaned.substring(0, lastDot);
      final fracPart = cleaned.substring(lastDot + 1);
      final validGroupedInt =
          RegExp(r'^\d{1,3}(,\d{3})+$').hasMatch(intPart) ||
          RegExp(r'^\d{1,2}(,\d{2})*,\d{3}$').hasMatch(intPart);
      if (!validGroupedInt) return null;
      if (fracPart.contains(',')) return null;
      normalized = '${intPart.replaceAll(',', '')}.$fracPart';
    }
  } else if (decimalSep == ',') {
    if (hasComma) {
      if (','.allMatches(cleaned).length > 1) return null;
      normalized = cleaned.replaceAll(',', '.');
    } else if (hasDot) {
      if (RegExp(r'^\d{1,3}(\.\d{3})+$').hasMatch(cleaned)) {
        normalized = cleaned.replaceAll('.', '');
      } else if ('.'.allMatches(cleaned).length == 1) {
        normalized = cleaned;
      } else {
        return null;
      }
    } else {
      normalized = cleaned;
    }
  } else {
    final withoutGroup = cleaned.replaceAll(',', '');
    if ('.'.allMatches(withoutGroup).length > 1) return null;
    normalized = withoutGroup;
  }

  final parsed = double.tryParse(normalized);
  if (parsed == null || !parsed.isFinite || parsed < 0) return null;
  var scale = 1;
  for (var i = 0; i < info.decimalDigits; i++) {
    scale *= 10;
  }
  final minor = parsed * scale;
  if (!minor.isFinite || minor > 9007199254740991.0) return null;
  return minor.round();
}

/// Formats minor units as a plain editable numeric string (no currency symbol),
/// using the currency locale's decimal separator.
String formatMinorForInput(int amountMinor, String currencyCode) {
  final info = CurrencyInfo.of(currencyCode);
  if (info.decimalDigits == 0) return amountMinor.toString();
  var scale = 1;
  for (var i = 0; i < info.decimalDigits; i++) {
    scale *= 10;
  }
  if (amountMinor % scale == 0) {
    return (amountMinor ~/ scale).toString();
  }
  final symbols = NumberFormat.decimalPattern(info.defaultLocale).symbols;
  final major = amountMinor / scale;
  final fixed = major.toStringAsFixed(info.decimalDigits);
  final trimmed =
      fixed.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
  if (symbols.DECIMAL_SEP == '.') return trimmed;
  return trimmed.replaceAll('.', symbols.DECIMAL_SEP);
}
