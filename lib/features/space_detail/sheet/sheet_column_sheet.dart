import 'dart:async';
import 'dart:math' as math;

import 'package:collections/core/models/enums.dart';
import 'package:collections/core/models/sheet_models.dart';
import 'package:collections/core/models/space.dart';
import 'package:collections/core/sync/sync_types.dart';
import 'package:collections/design/design.dart';
import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

/// Sentence-case UI label for a [SheetColumnType].
String sheetColumnTypeLabel(SheetColumnType type) => switch (type) {
      SheetColumnType.serial => 'Serial',
      SheetColumnType.text => 'Text',
      SheetColumnType.number => 'Number',
      SheetColumnType.currency => 'Currency',
      SheetColumnType.boolean => 'Checkbox',
      SheetColumnType.date => 'Date',
      SheetColumnType.select => 'Select',
    };

/// Outcome returned from [showSheetColumnSheet].
class SheetColumnFormResult {
  final SheetColumn? savedColumn;
  final bool deleted;

  const SheetColumnFormResult.saved(SheetColumn column)
      : savedColumn = column,
        deleted = false;

  const SheetColumnFormResult.deleted()
      : savedColumn = null,
        deleted = true;
}

/// Opens a modal bottom sheet to create or edit a [SheetColumn].
///
/// Persistence is intentionally delegated to the caller via the returned
/// [SheetColumnFormResult].
Future<SheetColumnFormResult?> showSheetColumnSheet(
  BuildContext context, {
  required Space space,
  SheetColumn? existing,
  required List<SheetColumn> existingColumns,
  required int nextPosition,
}) {
  return showModalBottomSheet<SheetColumnFormResult>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (sheetContext) => _SheetColumnSheet(
      space: space,
      existing: existing,
      existingColumns: existingColumns,
      nextPosition: nextPosition,
    ),
  );
}

class _SheetColumnSheet extends StatefulWidget {
  final Space space;
  final SheetColumn? existing;
  final List<SheetColumn> existingColumns;
  final int nextPosition;

  const _SheetColumnSheet({
    required this.space,
    this.existing,
    required this.existingColumns,
    required this.nextPosition,
  });

  @override
  State<_SheetColumnSheet> createState() => _SheetColumnSheetState();
}

class _SheetColumnSheetState extends State<_SheetColumnSheet> {
  static const _uuid = Uuid();
  static const List<SheetColumnType> _customTypes = [
    SheetColumnType.text,
    SheetColumnType.number,
    SheetColumnType.currency,
    SheetColumnType.boolean,
    SheetColumnType.date,
    SheetColumnType.select,
  ];

  late final TextEditingController _labelController;
  late final TextEditingController _optionController;
  final FocusNode _labelFocusNode = FocusNode();
  bool _didRequestInitialFocus = false;

  late SheetColumnType _type;
  late bool _isSummed;
  late List<String> _options;
  String? _optionError;

  bool get _isEditing => widget.existing != null;
  bool get _isLocked => widget.space.isLocked;
  bool get _isSerialColumn => widget.existing?.type == SheetColumnType.serial;
  bool get _isTypeLocked => _isSerialColumn || (widget.existing?.isFixed ?? false);
  bool get _isSummedLocked =>
      _isLocked ||
      ((widget.existing?.isFixed ?? false) &&
          widget.existing?.type == SheetColumnType.currency);
  bool get _canDelete =>
      _isEditing && !(widget.existing?.isFixed ?? true) && !_isLocked;

  bool get _isFormValid {
    if (_isLocked) return false;
    if (_labelController.text.trim().isEmpty) return false;
    if (_type == SheetColumnType.select && _options.isEmpty) return false;
    return true;
  }

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _labelController = TextEditingController(text: existing?.label ?? '');
    _optionController = TextEditingController();
    _type = existing?.type ?? SheetColumnType.text;
    _isSummed = existing != null
        ? (existing.type == SheetColumnType.currency && existing.isSummed)
        : false;
    _options = List<String>.from(existing?.options ?? const []);

    _labelController.addListener(_onLabelChanged);
    _optionController.addListener(_clearOptionError);

    if (!_isEditing && !_isLocked) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _didRequestInitialFocus) return;
        _didRequestInitialFocus = true;
        _labelFocusNode.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    _labelController.removeListener(_onLabelChanged);
    _optionController.removeListener(_clearOptionError);
    _labelController.dispose();
    _optionController.dispose();
    _labelFocusNode.dispose();
    super.dispose();
  }

  void _onLabelChanged() {
    setState(() {});
  }

  void _clearOptionError() {
    if (_optionError != null) {
      setState(() => _optionError = null);
    }
  }

  void _selectType(SheetColumnType nextType) {
    if (_isLocked || _isTypeLocked || nextType == _type) return;
    unawaited(AppHaptics.selection());
    setState(() {
      _type = nextType;
      if (nextType == SheetColumnType.currency) {
        if (widget.existing?.type == SheetColumnType.currency) {
          _isSummed = widget.existing!.isSummed;
        } else {
          _isSummed = true;
        }
      } else {
        _isSummed = false;
      }
      _optionError = null;
    });
  }

  void _addOption() {
    if (_isLocked) return;
    final trimmed = _optionController.text.trim();
    if (trimmed.isEmpty) return;

    final lower = trimmed.toLowerCase();
    final duplicate = _options.any((opt) => opt.toLowerCase() == lower);
    if (duplicate) {
      setState(() => _optionError = 'Option already added.');
      return;
    }

    unawaited(AppHaptics.selection());
    setState(() {
      _options.add(trimmed);
      _optionController.clear();
      _optionError = null;
    });
  }

  void _removeOption(String option) {
    if (_isLocked) return;
    unawaited(AppHaptics.selection());
    setState(() {
      _options.remove(option);
      _optionError = null;
    });
  }

  String _generateUniqueKey(String label) {
    final normalized = label
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    final baseKey = normalized.isEmpty ? 'column' : normalized;

    const reservedKeys = {'amount', 'online', 'serial'};
    final taken = <String>{
      ...reservedKeys,
      for (final col in widget.existingColumns)
        if (col.id != widget.existing?.id) col.key.toLowerCase(),
    };

    if (!taken.contains(baseKey)) return baseKey;

    var suffix = 2;
    while (taken.contains('${baseKey}_$suffix')) {
      suffix++;
    }
    return '${baseKey}_$suffix';
  }

  void _save() {
    if (!_isFormValid) return;

    final existing = widget.existing;
    final label = _labelController.text.trim();
    final now = DateTime.now().millisecondsSinceEpoch;
    final key = existing?.key ?? _generateUniqueKey(label);
    final isSummed = _type == SheetColumnType.currency ? _isSummed : false;
    final options = _type == SheetColumnType.select
        ? List<String>.unmodifiable(_options)
        : const <String>[];

    final column = SheetColumn(
      id: existing?.id ?? _uuid.v4(),
      spaceId: existing?.spaceId ?? widget.space.id,
      key: key,
      label: label,
      type: _type,
      options: options,
      position: existing?.position ?? widget.nextPosition,
      isFixed: existing?.isFixed ?? false,
      isSummed: isSummed,
      sync: existing?.sync ?? SyncMetadata.initial(nowMs: now),
    );

    unawaited(AppHaptics.medium());
    Navigator.of(context).pop(SheetColumnFormResult.saved(column));
  }

  Future<void> _confirmDelete() async {
    if (!_canDelete) return;
    final existing = widget.existing!;
    final palette = context.palette;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete column?'),
        content: Text(
          'Remove "${existing.label}" and its cell values from this sheet?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: palette.outflow,
              foregroundColor: palette.onAccent,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Delete column'),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
      unawaited(AppHaptics.light());
      Navigator.of(context).pop(const SheetColumnFormResult.deleted());
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final bottomInset = math.max(
      MediaQuery.viewInsetsOf(context).bottom,
      MediaQuery.paddingOf(context).bottom,
    );
    final animDuration = AppMotion.effective(context, AppMotion.fast);

    return Padding(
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
                    _isEditing ? 'Edit column' : 'Add column',
                    style: theme.textTheme.titleLarge,
                  ),
                ),
                IconButton(
                  tooltip: 'Close',
                  onPressed: () => Navigator.of(context).pop(null),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
            if (_isLocked) ...[
              const SizedBox(height: AppSpacing.sm),
              const _SheetLockBanner(
                message: 'This space is locked. Unlock it to edit columns.',
              ),
            ],
            const SizedBox(height: AppSpacing.md),
            Text(
              'Label',
              style: theme.textTheme.labelLarge?.copyWith(
                color: palette.inkSecondary,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            TextField(
              key: const ValueKey('sheet_column_label_field'),
              controller: _labelController,
              focusNode: _labelFocusNode,
              enabled: !_isLocked,
              textCapitalization: TextCapitalization.sentences,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) {
                _labelFocusNode.unfocus();
                FocusManager.instance.primaryFocus?.unfocus();
              },
              decoration: const InputDecoration(
                hintText: 'e.g. Receipt, Shirt size, Paid via',
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            Text(
              'Column type',
              style: theme.textTheme.labelLarge?.copyWith(
                color: palette.inkSecondary,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            if (_isTypeLocked)
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.md,
                  vertical: AppSpacing.sm + 2,
                ),
                decoration: BoxDecoration(
                  color: palette.surfaceRaised,
                  borderRadius: AppRadii.mdBorder,
                  border: Border.all(color: palette.hairline),
                ),
                child: Row(
                  children: [
                    Icon(
                      _isSerialColumn
                          ? Icons.pin_outlined
                          : Icons.lock_outline_rounded,
                      size: 18,
                      color: palette.inkSecondary,
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Text(
                        _isSerialColumn
                            ? '${sheetColumnTypeLabel(SheetColumnType.serial)} (system managed)'
                            : '${sheetColumnTypeLabel(_type)} (fixed column)',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: palette.inkSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
              )
            else
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.sm,
                children: [
                  for (final colType in _customTypes)
                    ChoiceChip(
                      key: ValueKey('sheet_column_type_${colType.name}'),
                      label: Text(sheetColumnTypeLabel(colType)),
                      selected: _type == colType,
                      selectedColor: palette.accentSubtle,
                      backgroundColor: palette.surface,
                      side: BorderSide(
                        color:
                            _type == colType ? palette.accent : palette.hairline,
                      ),
                      labelStyle: theme.textTheme.labelLarge?.copyWith(
                        color: _type == colType
                            ? palette.accent
                            : palette.inkSecondary,
                        fontWeight: _type == colType
                            ? FontWeight.w600
                            : FontWeight.w500,
                      ),
                      onSelected: _isLocked ? null : (_) => _selectType(colType),
                    ),
                ],
              ),
            if (_isEditing &&
                !_isTypeLocked &&
                widget.existing!.type != _type) ...[
              const SizedBox(height: AppSpacing.sm),
              const _SheetLockBanner(
                message:
                    'Changing column type clears existing values in this column.',
              ),
            ],
            AnimatedSize(
              duration: animDuration,
              curve: AppMotion.easeOut,
              alignment: Alignment.topCenter,
              child: _type == SheetColumnType.currency
                  ? Padding(
                      padding: const EdgeInsets.only(top: AppSpacing.lg),
                      child: Material(
                        color: palette.surface,
                        clipBehavior: Clip.antiAlias,
                        shape: RoundedRectangleBorder(
                          borderRadius: AppRadii.mdBorder,
                          side: BorderSide(color: palette.hairline),
                        ),
                        child: SwitchListTile(
                          key: const ValueKey('sheet_column_summed_switch'),
                          title: const Text('Include in total'),
                          subtitle: Text(
                            _isSummedLocked &&
                                    (widget.existing?.isFixed ?? false)
                                ? 'Always included in the collected total.'
                                : 'Add this column into the collected total.',
                          ),
                          value: _isSummed,
                          onChanged: _isSummedLocked
                              ? null
                              : (value) {
                                  unawaited(AppHaptics.selection());
                                  setState(() => _isSummed = value);
                                },
                        ),
                      ),
                    )
                  : _type == SheetColumnType.select
                      ? _buildSelectOptionsEditor(context)
                      : const SizedBox.shrink(),
            ),
            if (_canDelete) ...[
              const SizedBox(height: AppSpacing.lg),
              OutlinedButton.icon(
                key: const ValueKey('sheet_column_delete_button'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: palette.outflow,
                  side: BorderSide(
                    color: palette.outflow.withValues(alpha: 0.45),
                  ),
                ),
                onPressed: _confirmDelete,
                icon: const Icon(Icons.delete_outline_rounded, size: 18),
                label: const Text('Delete column'),
              ),
            ],
            const SizedBox(height: AppSpacing.xl),
            FilledButton(
              key: const ValueKey('sheet_column_save_button'),
              onPressed: _isFormValid ? _save : null,
              child: Text(_isEditing ? 'Save column' : 'Add column'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSelectOptionsEditor(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);

    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Options',
            style: theme.textTheme.labelLarge?.copyWith(
              color: palette.inkSecondary,
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: TextField(
                  key: const ValueKey('sheet_column_option_field'),
                  controller: _optionController,
                  enabled: !_isLocked,
                  textCapitalization: TextCapitalization.sentences,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _addOption(),
                  decoration: InputDecoration(
                    hintText: 'e.g. Small, Medium, Large',
                    errorText: _optionError,
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.xs),
                child: FilledButton.tonal(
                  key: const ValueKey('sheet_column_add_option_button'),
                  onPressed: _isLocked ? null : _addOption,
                  child: const Text('Add'),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          if (_options.isEmpty)
            Text(
              'Add at least one option before saving.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: palette.inkMuted,
              ),
            )
          else
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: [
                for (final option in _options)
                  InputChip(
                    key: ValueKey('sheet_column_option_chip_$option'),
                    label: Text(option),
                    onDeleted: _isLocked ? null : () => _removeOption(option),
                    deleteButtonTooltipMessage: 'Remove $option',
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

class _SheetLockBanner extends StatelessWidget {
  final String message;

  const _SheetLockBanner({required this.message});

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);

    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm + 2,
      ),
      decoration: BoxDecoration(
        color: palette.plannedSubtle,
        borderRadius: AppRadii.smBorder,
        border: Border.all(color: palette.planned.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          Icon(
            Icons.lock_outline_rounded,
            size: 16,
            color: palette.planned,
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              message,
              style: theme.textTheme.bodySmall?.copyWith(
                color: palette.inkPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
