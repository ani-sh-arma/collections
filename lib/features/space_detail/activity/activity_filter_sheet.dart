import 'package:collections/core/domain/money.dart';
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/design/design.dart';
import 'package:collections/features/common/enum_labels.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'activity_filter.dart';

/// Computes inclusive calendar-day bounds covering [transactions] and any
/// existing custom selection, plus a clamped initial picker range.
({DateTime firstDate, DateTime lastDate, DateTimeRange initialRange})
resolveActivityDatePickerBounds({
  required List<TransactionWithDetails> transactions,
  DateTime? customStartDate,
  DateTime? customEndDate,
  DateTime? now,
}) {
  final ref = now ?? DateTime.now();
  final today = DateTime(ref.year, ref.month, ref.day);
  var firstDate = DateTime(2000);
  var lastDate = DateTime(ref.year + 5, 12, 31);

  void includeDay(DateTime date) {
    final day = DateTime(date.year, date.month, date.day);
    if (day.isBefore(firstDate)) firstDate = day;
    if (day.isAfter(lastDate)) lastDate = day;
  }

  for (final details in transactions) {
    includeDay(
      DateTime.fromMillisecondsSinceEpoch(details.transaction.occurredAtMs),
    );
  }
  if (customStartDate != null) includeDay(customStartDate);
  if (customEndDate != null) includeDay(customEndDate);

  DateTime clampDay(DateTime date) {
    final day = DateTime(date.year, date.month, date.day);
    if (day.isBefore(firstDate)) return firstDate;
    if (day.isAfter(lastDate)) return lastDate;
    return day;
  }

  DateTime start;
  DateTime end;
  if (customStartDate != null && customEndDate != null) {
    start = clampDay(customStartDate);
    end = clampDay(customEndDate);
    if (start.isAfter(end)) {
      final tmp = start;
      start = end;
      end = tmp;
    }
  } else if (customStartDate != null) {
    start = end = clampDay(customStartDate);
  } else if (customEndDate != null) {
    start = end = clampDay(customEndDate);
  } else {
    start = clampDay(DateTime(ref.year, ref.month, ref.day - 6));
    end = clampDay(today);
    if (start.isAfter(end)) start = end;
  }

  return (
    firstDate: firstDate,
    lastDate: lastDate,
    initialRange: DateTimeRange(start: start, end: end),
  );
}

/// Opens the multi-parameter Activity filter modal bottom sheet.
///
/// Returns the chosen [ActivityFilter] when the user taps Apply, or `null`
/// if dismissed without applying.
Future<ActivityFilter?> showActivityFilterSheet(
  BuildContext context, {
  required ActivityFilter initialFilter,
  required List<TransactionWithDetails> transactions,
  required Space space,
  required Map<String, Category> categoriesById,
  required Map<String, String> personNames,
  required bool trimZeroDecimals,
  bool Function(TransactionWithDetails details)? searchMatcher,
}) {
  return showModalBottomSheet<ActivityFilter>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: false,
    backgroundColor: Colors.transparent,
    builder: (_) => _ActivityFilterSheet(
      initialFilter: initialFilter,
      transactions: transactions,
      space: space,
      categoriesById: categoriesById,
      personNames: personNames,
      trimZeroDecimals: trimZeroDecimals,
      searchMatcher: searchMatcher,
    ),
  );
}

class _ActivityFilterSheet extends StatefulWidget {
  final ActivityFilter initialFilter;
  final List<TransactionWithDetails> transactions;
  final Space space;
  final Map<String, Category> categoriesById;
  final Map<String, String> personNames;
  final bool trimZeroDecimals;
  final bool Function(TransactionWithDetails details)? searchMatcher;

  const _ActivityFilterSheet({
    required this.initialFilter,
    required this.transactions,
    required this.space,
    required this.categoriesById,
    required this.personNames,
    required this.trimZeroDecimals,
    this.searchMatcher,
  });

  @override
  State<_ActivityFilterSheet> createState() => _ActivityFilterSheetState();
}

class _ActivityFilterSheetState extends State<_ActivityFilterSheet> {
  late ActivityFilter _draft;
  late final ActivityFilterOptions _options;
  late final CurrencyInfo _currency;

  final TextEditingController _minController = TextEditingController();
  final TextEditingController _maxController = TextEditingController();
  final FocusNode _minFocusNode = FocusNode();
  final FocusNode _maxFocusNode = FocusNode();

  @override
  void initState() {
    super.initState();
    _draft = widget.initialFilter;
    _currency = CurrencyInfo.of(widget.space.currencyCode);
    _options = deriveActivityFilterOptions(
      widget.transactions,
      categoriesById: widget.categoriesById,
      personNames: widget.personNames,
    );

    if (_draft.minAmountMinor != null) {
      _minController.text = formatMinorForInput(
        _draft.minAmountMinor!,
        widget.space.currencyCode,
      );
    }
    if (_draft.maxAmountMinor != null) {
      _maxController.text = formatMinorForInput(
        _draft.maxAmountMinor!,
        widget.space.currencyCode,
      );
    }
  }

  @override
  void dispose() {
    _minController.dispose();
    _maxController.dispose();
    _minFocusNode.dispose();
    _maxFocusNode.dispose();
    super.dispose();
  }

  int _computeSearchMatchCount() {
    final matcher = widget.searchMatcher;
    if (matcher == null) return widget.transactions.length;
    var count = 0;
    for (final details in widget.transactions) {
      if (matcher(details)) count++;
    }
    return count;
  }

  int _computeMatchCount(DateTime now) {
    final matcher = widget.searchMatcher;
    if (_draft.isEmpty && matcher == null) {
      return widget.transactions.length;
    }
    var count = 0;
    for (final details in widget.transactions) {
      if (matcher != null && !matcher(details)) continue;
      if (_draft.matches(details, now: now)) count++;
    }
    return count;
  }

  void _toggleInSet<T>(
    Set<T> current,
    T value,
    ActivityFilter Function(Set<T> next) update,
  ) {
    AppHaptics.selection();
    final next = Set<T>.of(current);
    if (!next.add(value)) {
      next.remove(value);
    }
    setState(() => _draft = update(next));
  }

  void _handleReset() {
    AppHaptics.selection();
    FocusScope.of(context).unfocus();
    _minController.clear();
    _maxController.clear();
    setState(() => _draft = const ActivityFilter());
  }

  void _handleAmountChanged({required bool isMin, required String raw}) {
    final parsed = parseMajorAmountToMinor(raw, widget.space.currencyCode);
    setState(() {
      if (isMin) {
        _draft = parsed == null
            ? _draft.copyWith(clearMinAmount: true)
            : _draft.copyWith(minAmountMinor: parsed);
      } else {
        _draft = parsed == null
            ? _draft.copyWith(clearMaxAmount: true)
            : _draft.copyWith(maxAmountMinor: parsed);
      }
    });
  }

  Future<void> _selectDatePreset(ActivityDatePreset preset) async {
    AppHaptics.selection();
    if (preset != ActivityDatePreset.custom) {
      setState(() => _draft = _draft.copyWith(datePreset: preset));
      return;
    }

    final bounds = resolveActivityDatePickerBounds(
      transactions: widget.transactions,
      customStartDate: _draft.customStartDate,
      customEndDate: _draft.customEndDate,
    );

    final picked = await showDateRangePicker(
      context: context,
      firstDate: bounds.firstDate,
      lastDate: bounds.lastDate,
      initialDateRange: bounds.initialRange,
      helpText: 'Select date range',
      saveText: 'Apply',
    );
    if (!mounted || picked == null) return;
    setState(() {
      _draft = _draft.copyWith(
        datePreset: ActivityDatePreset.custom,
        customStartDate: picked.start,
        customEndDate: picked.end,
      );
    });
  }

  String _personLabel(String personId) {
    final name = widget.personNames[personId]?.trim();
    return (name != null && name.isNotEmpty) ? name : 'Member';
  }

  List<TransactionType> _visibleTypes() {
    final combined = <TransactionType>{
      ..._options.availableTypes,
      ..._draft.types,
    };
    return [
      for (final type in const [
        TransactionType.expense,
        TransactionType.income,
        TransactionType.iou,
        TransactionType.poolIn,
        TransactionType.poolOut,
      ])
        if (combined.contains(type)) type,
    ];
  }

  List<Category> _visibleCategories() {
    final byId = <String, Category>{
      for (final category in _options.availableCategories)
        category.id: category,
    };
    for (final id in _draft.categoryIds) {
      if (id == uncategorizedFilterKey) continue;
      final category = widget.categoriesById[id];
      if (category != null) byId[id] = category;
    }
    return byId.values.toList()
      ..sort((a, b) {
        final byPos = a.position.compareTo(b.position);
        if (byPos != 0) return byPos;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
  }

  List<String> _visiblePersonIds(
    List<String> available,
    Set<String> selected,
  ) {
    final combined = <String>{...available, ...selected};
    return combined.toList()
      ..sort((a, b) {
        final byName = _personLabel(a)
            .toLowerCase()
            .compareTo(_personLabel(b).toLowerCase());
        return byName != 0 ? byName : a.compareTo(b);
      });
  }

  List<PaymentMethod> _visiblePaymentMethods() {
    final combined = <PaymentMethod>{
      ..._options.availablePaymentMethods,
      ..._draft.paymentMethods,
    };
    return [
      for (final method in PaymentMethod.values)
        if (combined.contains(method)) method,
    ];
  }

  List<SplitMode> _visibleSplitModes() {
    final combined = <SplitMode>{
      ..._options.availableSplitModes,
      ..._draft.splitModes,
    };
    return [
      for (final mode in const [
        SplitMode.equal,
        SplitMode.exact,
        SplitMode.percent,
        SplitMode.shares,
        SplitMode.adjustment,
        SplitMode.none,
      ])
        if (combined.contains(mode)) mode,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final media = MediaQuery.of(context);
    final now = DateTime.now();
    final totalCount = _computeSearchMatchCount();
    final matchCount = _computeMatchCount(now);

    final types = _visibleTypes();
    final categories = _visibleCategories();
    final showUncategorized =
        _options.hasUncategorized ||
        _draft.categoryIds.contains(uncategorizedFilterKey);
    final payerIds = _visiblePersonIds(
      _options.availablePayerIds,
      _draft.paidByPersonIds,
    );
    final participantIds = _visiblePersonIds(
      _options.availableParticipantIds,
      _draft.participantPersonIds,
    );
    final paymentMethods = _visiblePaymentMethods();
    final splitModes = _visibleSplitModes();

    final showTypes = types.length > 1 || _draft.types.isNotEmpty;
    final showCategories = categories.isNotEmpty || showUncategorized;
    final showPayers =
        payerIds.length > 1 ||
        (widget.space.kind != SpaceKind.personal && payerIds.isNotEmpty) ||
        _draft.paidByPersonIds.isNotEmpty;
    final showParticipants = participantIds.isNotEmpty;
    final showPaymentMethods =
        paymentMethods.length > 1 || _draft.paymentMethods.isNotEmpty;
    final showSplitModes =
        (widget.space.kind != SpaceKind.personal && splitModes.isNotEmpty) ||
        splitModes.length > 1 ||
        _draft.splitModes.isNotEmpty;
    final hasInvalidAmountRange =
        _draft.minAmountMinor != null &&
        _draft.maxAmountMinor != null &&
        _draft.minAmountMinor! > _draft.maxAmountMinor!;

    final currencyPrefix = _currency.symbol.trim();
    final availableHeight =
        (media.size.height - media.viewInsets.bottom).clamp(240.0, 900.0);

    return Padding(
      padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: palette.surface,
          borderRadius: const BorderRadius.vertical(
            top: Radius.circular(AppRadii.xl),
          ),
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: availableHeight * 0.88),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: AppSpacing.sm),
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: palette.hairline,
                    borderRadius: AppRadii.pillBorder,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  AppSpacing.sm,
                  AppSpacing.sm,
                  AppSpacing.sm,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: AppSpacing.sm,
                        runSpacing: AppSpacing.xs,
                        children: [
                          Text(
                            'Filter activity',
                            style: theme.textTheme.titleLarge,
                          ),
                          Container(
                            key: const Key('activity_filter_match_count'),
                            padding: const EdgeInsets.symmetric(
                              horizontal: AppSpacing.sm,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: _draft.isNotEmpty
                                  ? palette.accentSubtle
                                  : palette.surfaceRaised,
                              borderRadius: AppRadii.pillBorder,
                            ),
                            child: Text(
                              '$matchCount of $totalCount ${totalCount == 1 ? 'entry' : 'entries'}',
                              style: theme.textTheme.labelSmall?.tabular.copyWith(
                                color: _draft.isNotEmpty
                                    ? palette.accent
                                    : palette.inkSecondary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    TextButton(
                      key: const Key('activity_filter_reset_button'),
                      onPressed: _draft.isNotEmpty ? _handleReset : null,
                      child: const Text('Reset'),
                    ),
                  ],
                ),
              ),
              Divider(height: 1, thickness: 1, color: palette.hairline),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.lg,
                    AppSpacing.lg,
                    AppSpacing.lg,
                    AppSpacing.xl,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (showTypes) ...[
                        _FilterSection(
                          title: 'Entry type',
                          child: Wrap(
                            spacing: AppSpacing.sm,
                            runSpacing: AppSpacing.sm,
                            children: [
                              for (final type in types)
                                FilterChip(
                                  label: Text(type.filterLabel),
                                  selected: _draft.types.contains(type),
                                  onSelected: (_) => _toggleInSet(
                                    _draft.types,
                                    type,
                                    (next) => _draft.copyWith(types: next),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: AppSpacing.xl),
                      ],
                      if (showCategories) ...[
                        _FilterSection(
                          title: 'Category',
                          child: Wrap(
                            spacing: AppSpacing.sm,
                            runSpacing: AppSpacing.sm,
                            children: [
                              for (final category in categories)
                                _CategoryFilterChip(
                                  category: category,
                                  selected: _draft.categoryIds.contains(
                                    category.id,
                                  ),
                                  onSelected: (_) => _toggleInSet(
                                    _draft.categoryIds,
                                    category.id,
                                    (next) =>
                                        _draft.copyWith(categoryIds: next),
                                  ),
                                ),
                              if (showUncategorized)
                                FilterChip(
                                  showCheckmark: false,
                                  avatar: Icon(
                                    Icons.label_off_outlined,
                                    size: 16,
                                    color: _draft.categoryIds.contains(
                                      uncategorizedFilterKey,
                                    )
                                        ? palette.accent
                                        : palette.inkSecondary,
                                  ),
                                  label: const Text('Uncategorized'),
                                  selected: _draft.categoryIds.contains(
                                    uncategorizedFilterKey,
                                  ),
                                  onSelected: (_) => _toggleInSet(
                                    _draft.categoryIds,
                                    uncategorizedFilterKey,
                                    (next) =>
                                        _draft.copyWith(categoryIds: next),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: AppSpacing.xl),
                      ],
                      if (showPayers) ...[
                        _FilterSection(
                          title: 'Paid by',
                          child: Wrap(
                            spacing: AppSpacing.sm,
                            runSpacing: AppSpacing.sm,
                            children: [
                              for (final personId in payerIds)
                                FilterChip(
                                  label: Text(_personLabel(personId)),
                                  selected: _draft.paidByPersonIds.contains(
                                    personId,
                                  ),
                                  onSelected: (_) => _toggleInSet(
                                    _draft.paidByPersonIds,
                                    personId,
                                    (next) => _draft.copyWith(
                                      paidByPersonIds: next,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: AppSpacing.xl),
                      ],
                      if (showParticipants) ...[
                        _FilterSection(
                          title: 'Split with',
                          child: Wrap(
                            spacing: AppSpacing.sm,
                            runSpacing: AppSpacing.sm,
                            children: [
                              for (final personId in participantIds)
                                FilterChip(
                                  label: Text(_personLabel(personId)),
                                  selected: _draft.participantPersonIds
                                      .contains(personId),
                                  onSelected: (_) => _toggleInSet(
                                    _draft.participantPersonIds,
                                    personId,
                                    (next) => _draft.copyWith(
                                      participantPersonIds: next,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: AppSpacing.xl),
                      ],
                      if (showPaymentMethods) ...[
                        _FilterSection(
                          title: 'Payment method',
                          child: Wrap(
                            spacing: AppSpacing.sm,
                            runSpacing: AppSpacing.sm,
                            children: [
                              for (final method in paymentMethods)
                                FilterChip(
                                  label: Text(method.label),
                                  selected: _draft.paymentMethods.contains(
                                    method,
                                  ),
                                  onSelected: (_) => _toggleInSet(
                                    _draft.paymentMethods,
                                    method,
                                    (next) =>
                                        _draft.copyWith(paymentMethods: next),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: AppSpacing.xl),
                      ],
                      if (showSplitModes) ...[
                        _FilterSection(
                          title: 'Split mode',
                          child: Wrap(
                            spacing: AppSpacing.sm,
                            runSpacing: AppSpacing.sm,
                            children: [
                              for (final mode in splitModes)
                                FilterChip(
                                  label: Text(mode.label),
                                  selected: _draft.splitModes.contains(mode),
                                  onSelected: (_) => _toggleInSet(
                                    _draft.splitModes,
                                    mode,
                                    (next) =>
                                        _draft.copyWith(splitModes: next),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: AppSpacing.xl),
                      ],
                      _FilterSection(
                        title: 'Date range',
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: AppSpacing.sm,
                              runSpacing: AppSpacing.sm,
                              children: [
                                for (final preset in ActivityDatePreset.values)
                                  ChoiceChip(
                                    label: Text(preset.label),
                                    selected: _draft.datePreset == preset,
                                    onSelected: (_) =>
                                        _selectDatePreset(preset),
                                  ),
                              ],
                            ),
                            if (_draft.datePreset == ActivityDatePreset.custom &&
                                (_draft.customStartDate != null ||
                                    _draft.customEndDate != null)) ...[
                              const SizedBox(height: AppSpacing.sm),
                              TactilePressable(
                                onTap: () => _selectDatePreset(
                                  ActivityDatePreset.custom,
                                ),
                                borderRadius: AppRadii.smBorder,
                                haptic: true,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: AppSpacing.md,
                                    vertical: AppSpacing.sm,
                                  ),
                                  decoration: BoxDecoration(
                                    color: palette.accentSubtle,
                                    borderRadius: AppRadii.smBorder,
                                    border: Border.all(
                                      color: palette.accent.withValues(
                                        alpha: 0.35,
                                      ),
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.calendar_today_rounded,
                                        size: 14,
                                        color: palette.accent,
                                      ),
                                      const SizedBox(width: AppSpacing.sm),
                                      Text(
                                        formatCustomDateRange(
                                          _draft.customStartDate,
                                          _draft.customEndDate,
                                          now: now,
                                        ),
                                        style: theme.textTheme.labelMedium
                                            ?.copyWith(color: palette.accent),
                                      ),
                                      const SizedBox(width: AppSpacing.sm),
                                      Text(
                                        'Change',
                                        style: theme.textTheme.labelSmall
                                            ?.copyWith(
                                              color: palette.inkSecondary,
                                            ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: AppSpacing.xl),
                      _FilterSection(
                        title: 'Amount range',
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: TextField(
                                    key: const Key(
                                      'activity_filter_min_amount_field',
                                    ),
                                    controller: _minController,
                                    focusNode: _minFocusNode,
                                    autofocus: false,
                                    keyboardType: TextInputType.numberWithOptions(
                                      decimal: _currency.decimalDigits > 0,
                                    ),
                                    textInputAction: TextInputAction.next,
                                    inputFormatters: [
                                      FilteringTextInputFormatter.allow(
                                        _currency.decimalDigits > 0
                                            ? RegExp(r'[0-9.,]')
                                            : RegExp(r'[0-9,]'),
                                      ),
                                    ],
                                    onChanged: (value) => _handleAmountChanged(
                                      isMin: true,
                                      raw: value,
                                    ),
                                    onSubmitted: (_) =>
                                        _maxFocusNode.requestFocus(),
                                    style: theme.textTheme.bodyMedium?.tabular,
                                    decoration: InputDecoration(
                                      labelText: 'Min',
                                      prefixText: '$currencyPrefix ',
                                      hintText: '0',
                                    ),
                                  ),
                                ),
                                const SizedBox(width: AppSpacing.md),
                                Expanded(
                                  child: TextField(
                                    key: const Key(
                                      'activity_filter_max_amount_field',
                                    ),
                                    controller: _maxController,
                                    focusNode: _maxFocusNode,
                                    autofocus: false,
                                    keyboardType: TextInputType.numberWithOptions(
                                      decimal: _currency.decimalDigits > 0,
                                    ),
                                    textInputAction: TextInputAction.done,
                                    inputFormatters: [
                                      FilteringTextInputFormatter.allow(
                                        _currency.decimalDigits > 0
                                            ? RegExp(r'[0-9.,]')
                                            : RegExp(r'[0-9,]'),
                                      ),
                                    ],
                                    onChanged: (value) => _handleAmountChanged(
                                      isMin: false,
                                      raw: value,
                                    ),
                                    style: theme.textTheme.bodyMedium?.tabular,
                                    decoration: InputDecoration(
                                      labelText: 'Max',
                                      prefixText: '$currencyPrefix ',
                                      hintText: 'Any',
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            if (hasInvalidAmountRange) ...[
                              const SizedBox(height: AppSpacing.xs),
                              Text(
                                'Minimum amount is greater than maximum.',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: palette.outflow,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Divider(height: 1, thickness: 1, color: palette.hairline),
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.lg,
                    AppSpacing.md,
                    AppSpacing.lg,
                    AppSpacing.md,
                  ),
                  child: FilledButton(
                    key: const Key('activity_filter_apply_button'),
                    onPressed: () {
                      AppHaptics.selection();
                      Navigator.of(context).pop(_draft);
                    },
                    child: Text(
                      'Show $matchCount ${matchCount == 1 ? 'entry' : 'entries'}',
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FilterSection extends StatelessWidget {
  final String title;
  final Widget child;

  const _FilterSection({required this.title, required this.child});

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          title,
          style: theme.textTheme.titleSmall?.copyWith(
            color: palette.inkSecondary,
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        child,
      ],
    );
  }
}

class _CategoryFilterChip extends StatelessWidget {
  final Category category;
  final bool selected;
  final ValueChanged<bool> onSelected;

  const _CategoryFilterChip({
    required this.category,
    required this.selected,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final tint = palette.tintFor(category.colorKey);
    final hasIcon = category.iconKey.trim().isNotEmpty;

    return FilterChip(
      showCheckmark: false,
      avatar: hasIcon
          ? Icon(
              AppIcons.forKey(category.iconKey),
              size: 16,
              color: selected ? palette.accent : tint.foreground,
            )
          : Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                color: selected ? palette.accent : tint.foreground,
                shape: BoxShape.circle,
              ),
            ),
      label: Text(category.name),
      selected: selected,
      onSelected: onSelected,
    );
  }
}
