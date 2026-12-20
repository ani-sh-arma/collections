import 'dart:async';

import 'package:collections/core/domain/domain.dart';
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/repositories/repositories.dart';
import 'package:collections/core/sync/sync_types.dart';
import 'package:collections/design/design.dart';
import 'package:collections/features/common/date_labels.dart';
import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import 'plan_summary_formatter.dart';

/// Opens a modal bottom sheet to create or edit a [PlanItem].
///
/// Returns the persisted [PlanItem] when saved, or `null` if dismissed or
/// deleted.
Future<PlanItem?> showPlanItemSheet(
  BuildContext context, {
  required Space space,
  PlanItem? existing,
  int actualMinor = 0,
  required List<Category> categories,
  required List<Person> members,
  Map<String, Person> peopleById = const {},
  required PlanRepository planRepo,
  int nextPosition = 0,
  bool trimZeroDecimals = true,
  ValueChanged<PlanItem>? onDeleted,
}) {
  return showModalBottomSheet<PlanItem>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (sheetContext) => _PlanItemSheet(
      space: space,
      existing: existing,
      actualMinor: actualMinor,
      categories: categories,
      members: members,
      peopleById: peopleById,
      planRepo: planRepo,
      nextPosition: nextPosition,
      trimZeroDecimals: trimZeroDecimals,
      onDeleted: onDeleted,
    ),
  );
}

class _PlanItemSheet extends StatefulWidget {
  final Space space;
  final PlanItem? existing;
  final int actualMinor;
  final List<Category> categories;
  final List<Person> members;
  final Map<String, Person> peopleById;
  final PlanRepository planRepo;
  final int nextPosition;
  final bool trimZeroDecimals;
  final ValueChanged<PlanItem>? onDeleted;

  const _PlanItemSheet({
    required this.space,
    this.existing,
    this.actualMinor = 0,
    required this.categories,
    required this.members,
    this.peopleById = const {},
    required this.planRepo,
    required this.nextPosition,
    required this.trimZeroDecimals,
    this.onDeleted,
  });

  @override
  State<_PlanItemSheet> createState() => _PlanItemSheetState();
}

class _PlanItemSheetState extends State<_PlanItemSheet> {
  static const _uuid = Uuid();

  late final TextEditingController _titleController;
  late final TextEditingController _amountController;
  late final TextEditingController _noteController;

  final FocusNode _titleFocusNode = FocusNode();
  final FocusNode _amountFocusNode = FocusNode();
  final FocusNode _noteFocusNode = FocusNode();
  bool _didRequestInitialFocus = false;

  late PlanItemStatus _status;
  late String? _selectedCategoryId;
  late String? _selectedOwnerId;
  late int? _dueAtMs;

  bool _saving = false;
  String? _error;

  bool get _isEditing => widget.existing != null;
  CurrencyInfo get _currency => CurrencyInfo.of(widget.space.currencyCode);

  List<Category> get _selectableCategories {
    final existingCatId = widget.existing?.categoryId;
    final list = widget.categories
        .where((c) => c.kind != CategoryKind.income || c.id == existingCatId)
        .toList();
    list.sort((a, b) {
      final pos = a.position.compareTo(b.position);
      return pos != 0 ? pos : a.name.compareTo(b.name);
    });
    return list;
  }

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _titleController = TextEditingController(text: existing?.title ?? '');
    _amountController = TextEditingController(
      text: existing == null || existing.estimatedMinor == 0
          ? ''
          : _formatInitialAmount(existing.estimatedMinor),
    );
    _noteController = TextEditingController(text: existing?.note ?? '');
    _status = existing?.status ?? PlanItemStatus.planned;
    _selectedCategoryId = existing?.categoryId;
    _selectedOwnerId = existing?.ownerPersonId;
    _dueAtMs = existing?.dueAtMs;

    _titleController.addListener(_clearErrorOnEdit);
    _amountController.addListener(_onAmountChanged);

    if (!_isEditing) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _didRequestInitialFocus) return;
        _didRequestInitialFocus = true;
        _titleFocusNode.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    _titleController.removeListener(_clearErrorOnEdit);
    _amountController.removeListener(_onAmountChanged);
    _titleController.dispose();
    _amountController.dispose();
    _noteController.dispose();
    _titleFocusNode.dispose();
    _amountFocusNode.dispose();
    _noteFocusNode.dispose();
    super.dispose();
  }

  void _clearErrorOnEdit() {
    if (_error != null) {
      setState(() => _error = null);
    }
  }

  void _onAmountChanged() {
    setState(() {
      if (_error != null) _error = null;
    });
  }

  String _formatInitialAmount(int amountMinor) {
    final digits = _currency.decimalDigits;
    if (digits == 0) return '$amountMinor';
    var divisor = 1;
    for (var i = 0; i < digits; i++) {
      divisor *= 10;
    }
    if (amountMinor % divisor == 0) {
      return '${amountMinor ~/ divisor}';
    }
    return (amountMinor / divisor).toStringAsFixed(digits);
  }

  int? get _parsedEstimatedMinor {
    final raw = _amountController.text.trim();
    if (raw.isEmpty) return 0;
    return ExpressionParser.evaluateToMinor(
      raw,
      decimalDigits: _currency.decimalDigits,
    );
  }

  Future<void> _pickDueDate() async {
    final now = DateTime.now();
    final initial = _dueAtMs == null
        ? now
        : DateTime.fromMillisecondsSinceEpoch(_dueAtMs!);
    final firstDate = DateTime(now.year - 5, 1, 1);
    final lastDate = DateTime(now.year + 10, 12, 31);
    final clampedInitial = initial.isBefore(firstDate)
        ? firstDate
        : initial.isAfter(lastDate)
            ? lastDate
            : initial;

    final picked = await showDatePicker(
      context: context,
      initialDate: clampedInitial,
      firstDate: firstDate,
      lastDate: lastDate,
    );
    if (picked == null || !mounted) return;
    setState(() => _dueAtMs = picked.millisecondsSinceEpoch);
  }

  Future<void> _save() async {
    final title = _titleController.text.trim();
    if (title.isEmpty) {
      setState(() => _error = 'Enter a title for this plan item.');
      return;
    }

    final estimatedMinor = _parsedEstimatedMinor;
    if (estimatedMinor == null || estimatedMinor < 0) {
      setState(
        () => _error = 'Enter a valid estimated amount (zero or greater).',
      );
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });

    final now = DateTime.now().millisecondsSinceEpoch;
    final existing = widget.existing;
    final rawNote = _noteController.text.trim();
    final item = PlanItem(
      id: existing?.id ?? _uuid.v4(),
      spaceId: widget.space.id,
      title: title,
      note: rawNote.isEmpty ? null : rawNote,
      categoryId: _selectedCategoryId,
      ownerPersonId: _selectedOwnerId,
      estimatedMinor: estimatedMinor,
      status: _status,
      position: existing?.position ?? widget.nextPosition,
      dueAtMs: _dueAtMs,
      sync: existing?.sync ?? SyncMetadata.initial(nowMs: now),
    );

    try {
      final saved = await widget.planRepo.savePlanItem(item);
      unawaited(AppHaptics.medium());
      if (!mounted) return;
      Navigator.of(context).pop(saved);
    } on SpaceLockedException {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'Unlock this space to edit plan items.';
      });
    } on DomainValidationException catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'Could not save plan item.';
      });
    }
  }

  Future<void> _delete() async {
    final existing = widget.existing;
    if (existing == null) return;

    final palette = context.palette;
    final hasLinkedSpend = widget.actualMinor > 0;
    final formattedSpend = Money(
      widget.actualMinor,
      widget.space.currencyCode,
    ).format(trimZeroDecimals: widget.trimZeroDecimals);

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete plan item?'),
        content: Text(
          hasLinkedSpend
              ? '"${existing.title}" has $formattedSpend in linked spend. You can undo this right after deleting.'
              : 'Remove "${existing.title}" from the plan? You can undo this right after deleting.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: palette.outflow,
              foregroundColor: palette.onOutflow,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      await widget.planRepo.softDeletePlanItem(existing.id);
      unawaited(AppHaptics.light());
      if (!mounted) return;
      Navigator.of(context).pop(null);
      widget.onDeleted?.call(existing);
    } on SpaceLockedException {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'Unlock this space to edit plan items.';
      });
    } on DomainValidationException catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'Could not delete plan item.';
      });
    }
  }

  (Color fg, Color bg) _statusColors(
    AppPalette palette,
    PlanItemStatus status,
  ) =>
      switch (status) {
        PlanItemStatus.planned => (palette.planned, palette.plannedSubtle),
        PlanItemStatus.booked => (palette.accent, palette.accentSubtle),
        PlanItemStatus.paid => (palette.inflow, palette.inflowSubtle),
        PlanItemStatus.cancelled => (palette.inkMuted, palette.surfaceRaised),
      };

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final rawAmount = _amountController.text;
    final showPreview = ExpressionParser.isExpression(rawAmount);
    final previewMinor = showPreview ? _parsedEstimatedMinor : null;
    final categories = _selectableCategories;
    final isDecimal = _currency.decimalDigits > 0;
    final badgeDuration = AppMotion.effective(context, AppMotion.fast);
    final ownerIdsInMembers = {for (final m in widget.members) m.id};
    final orphanedOwnerId = (_selectedOwnerId != null &&
            !ownerIdsInMembers.contains(_selectedOwnerId))
        ? _selectedOwnerId
        : null;
    final orphanedOwner =
        orphanedOwnerId == null ? null : widget.peopleById[orphanedOwnerId];

    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          AppSpacing.lg,
          AppSpacing.xs,
          AppSpacing.lg,
          AppSpacing.lg + bottomInset,
        ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    _isEditing ? 'Edit plan item' : 'Add plan item',
                    style: theme.textTheme.titleLarge,
                  ),
                ),
                if (_isEditing && !widget.space.isLocked)
                  IconButton(
                    tooltip: 'Delete plan item',
                    onPressed: _saving ? null : _delete,
                    icon: Icon(
                      Icons.delete_outline_rounded,
                      color: palette.outflow,
                    ),
                  ),
                IconButton(
                  tooltip: 'Close',
                  onPressed:
                      _saving ? null : () => Navigator.of(context).pop(null),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            Text(
              'Title',
              style: theme.textTheme.labelLarge?.copyWith(
                color: palette.inkSecondary,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            TextField(
              key: const ValueKey('plan_item_title_field'),
              controller: _titleController,
              focusNode: _titleFocusNode,
              textCapitalization: TextCapitalization.sentences,
              textInputAction: TextInputAction.next,
              onSubmitted: (_) => _amountFocusNode.requestFocus(),
              decoration: const InputDecoration(
                hintText: 'e.g. Resort booking',
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            Text(
              'Estimated amount',
              style: theme.textTheme.labelLarge?.copyWith(
                color: palette.inkSecondary,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            TextField(
              key: const ValueKey('plan_item_amount_field'),
              controller: _amountController,
              focusNode: _amountFocusNode,
              keyboardType: TextInputType.text,
              textInputAction: TextInputAction.next,
              onSubmitted: (_) => _noteFocusNode.requestFocus(),
              style: AppTypography.amountLarge(palette),
              decoration: InputDecoration(
                prefixText: '${_currency.symbol} ',
                prefixStyle: AppTypography.amountLarge(palette).copyWith(
                  color: palette.inkSecondary,
                ),
                hintText: isDecimal
                    ? '15000 or 15000 + 5000'
                    : '15000 or 10000 + 5000',
              ),
            ),
            AnimatedSwitcher(
              duration: badgeDuration,
              switchInCurve: AppMotion.easeOut,
              switchOutCurve: AppMotion.easeOut,
              transitionBuilder: (child, animation) => ScaleTransition(
                scale: Tween<double>(begin: 0.92, end: 1.0).animate(animation),
                child: FadeTransition(opacity: animation, child: child),
              ),
              child: showPreview
                  ? Align(
                      key: ValueKey('preview_${previewMinor ?? 'invalid'}'),
                      alignment: Alignment.centerLeft,
                      child: Padding(
                        padding: const EdgeInsets.only(top: AppSpacing.sm),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.sm + 2,
                            vertical: AppSpacing.xs,
                          ),
                          decoration: BoxDecoration(
                            color: previewMinor != null && previewMinor >= 0
                                ? palette.accentSubtle
                                : palette.surfaceRaised,
                            borderRadius: AppRadii.pillBorder,
                          ),
                          child: Text(
                            previewMinor != null && previewMinor >= 0
                                ? '= ${Money(previewMinor, widget.space.currencyCode).format(trimZeroDecimals: widget.trimZeroDecimals)}'
                                : 'Incomplete expression',
                            style: AppTypography.amountSmall(palette).copyWith(
                              color: previewMinor != null && previewMinor >= 0
                                  ? palette.accent
                                  : palette.inkMuted,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    )
                  : const SizedBox.shrink(key: ValueKey('preview_empty')),
            ),
            const SizedBox(height: AppSpacing.lg),
            Text(
              'Status',
              style: theme.textTheme.labelLarge?.copyWith(
                color: palette.inkSecondary,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: [
                for (final status in PlanItemStatus.values)
                  Builder(
                    builder: (context) {
                      final (fg, bg) = _statusColors(palette, status);
                      final selected = _status == status;
                      return ChoiceChip(
                        label: Text(planItemStatusLabel(status)),
                        selected: selected,
                        selectedColor: bg,
                        backgroundColor: palette.surface,
                        side: BorderSide(
                          color: selected ? fg : palette.hairline,
                        ),
                        labelStyle: theme.textTheme.labelLarge?.copyWith(
                          color: selected ? fg : palette.inkSecondary,
                          fontWeight:
                              selected ? FontWeight.w600 : FontWeight.w500,
                        ),
                        onSelected: (_) {
                          unawaited(AppHaptics.selection());
                          setState(() => _status = status);
                        },
                      );
                    },
                  ),
              ],
            ),
            if (categories.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.lg),
              Text(
                'Category',
                style: theme.textTheme.labelLarge?.copyWith(
                  color: palette.inkSecondary,
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.sm,
                children: [
                  ChoiceChip(
                    label: const Text('None'),
                    selected: _selectedCategoryId == null,
                    onSelected: (_) =>
                        setState(() => _selectedCategoryId = null),
                  ),
                  for (final category in categories)
                    ChoiceChip(
                      label: Text(category.name),
                      avatar: Icon(
                        AppIcons.forKey(category.iconKey),
                        size: 16,
                        color: _selectedCategoryId == category.id
                            ? palette.accent
                            : palette.tintFor(category.colorKey).foreground,
                      ),
                      selected: _selectedCategoryId == category.id,
                      onSelected: (_) =>
                          setState(() => _selectedCategoryId = category.id),
                    ),
                ],
              ),
            ],
            if (widget.members.isNotEmpty || _selectedOwnerId != null) ...[
              const SizedBox(height: AppSpacing.lg),
              Text(
                'Owner',
                style: theme.textTheme.labelLarge?.copyWith(
                  color: palette.inkSecondary,
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.sm,
                children: [
                  ChoiceChip(
                    label: const Text('Unassigned'),
                    selected: _selectedOwnerId == null,
                    onSelected: (_) => setState(() => _selectedOwnerId = null),
                  ),
                  for (final member in widget.members)
                    ChoiceChip(
                      label: Text(member.name),
                      avatar: PersonAvatar(
                        name: member.name,
                        colorKey: member.avatarColorKey,
                        isSelf: member.isSelf,
                        size: 18,
                      ),
                      selected: _selectedOwnerId == member.id,
                      onSelected: (_) =>
                          setState(() => _selectedOwnerId = member.id),
                    ),
                  if (orphanedOwnerId != null)
                    ChoiceChip(
                      label: Text(orphanedOwner?.name ?? 'Former member'),
                      avatar: PersonAvatar(
                        name: orphanedOwner?.name ?? 'Former member',
                        colorKey: orphanedOwner?.avatarColorKey ?? 'slate',
                        isSelf: orphanedOwner?.isSelf ?? false,
                        size: 18,
                      ),
                      selected: true,
                      onSelected: (_) =>
                          setState(() => _selectedOwnerId = orphanedOwnerId),
                    ),
                ],
              ),
            ],
            const SizedBox(height: AppSpacing.lg),
            Text(
              'Due date',
              style: theme.textTheme.labelLarge?.copyWith(
                color: palette.inkSecondary,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            DecoratedBox(
              decoration: BoxDecoration(
                color: palette.surface,
                borderRadius: AppRadii.mdBorder,
                border: Border.all(color: palette.hairline),
              ),
              child: InkWell(
                borderRadius: AppRadii.mdBorder,
                onTap: _pickDueDate,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.md,
                    vertical: AppSpacing.sm + 2,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.event_outlined,
                        size: 20,
                        color: _dueAtMs == null
                            ? palette.inkMuted
                            : palette.accent,
                      ),
                      const SizedBox(width: AppSpacing.sm + 2),
                      Expanded(
                        child: Text(
                          _dueAtMs == null
                              ? 'No due date'
                              : formatShortDate(_dueAtMs!),
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: _dueAtMs == null
                                ? palette.inkMuted
                                : palette.inkPrimary,
                          ),
                        ),
                      ),
                      if (_dueAtMs != null)
                        IconButton(
                          tooltip: 'Clear due date',
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 32,
                            minHeight: 32,
                          ),
                          icon: Icon(
                            Icons.close_rounded,
                            size: 18,
                            color: palette.inkSecondary,
                          ),
                          onPressed: () => setState(() => _dueAtMs = null),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            Text(
              'Note',
              style: theme.textTheme.labelLarge?.copyWith(
                color: palette.inkSecondary,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            TextField(
              key: const ValueKey('plan_item_note_field'),
              controller: _noteController,
              focusNode: _noteFocusNode,
              textCapitalization: TextCapitalization.sentences,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) {
                _noteFocusNode.unfocus();
                FocusManager.instance.primaryFocus?.unfocus();
              },
              minLines: 1,
              maxLines: 3,
              decoration: const InputDecoration(
                hintText: 'Optional details or booking reference',
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: AppSpacing.md),
              Text(
                _error!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: palette.outflow,
                ),
              ),
            ],
            const SizedBox(height: AppSpacing.xl),
            FilledButton(
              onPressed: (_saving || widget.space.isLocked) ? null : _save,
              child: Text(_saving ? 'Saving...' : 'Save item'),
            ),
          ],
        ),
      ),
    ),
    );
  }
}
