import 'dart:async';
import 'dart:math' as math;

import 'package:collections/core/models/enums.dart';
import 'package:collections/core/models/person.dart';
import 'package:collections/core/models/sheet_models.dart';
import 'package:collections/core/models/space.dart';
import 'package:collections/design/design.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Sentence-case UI label for a [RowPaymentStatus].
String rowPaymentStatusLabel(RowPaymentStatus status) => switch (status) {
      RowPaymentStatus.paid => 'Paid',
      RowPaymentStatus.partial => 'Partial',
      RowPaymentStatus.unpaid => 'Unpaid',
    };

/// Outcome returned from [showAddSheetRowSheet].
class AddSheetRowResult {
  /// One-based insertion position (`1..N+1`), or `null` to append at the end.
  final int? atPosition;

  /// Optional linked [Person.id] for the newly added row.
  final String? personId;

  const AddSheetRowResult({this.atPosition, this.personId});
}

/// Outcome returned from [showEditSheetRowSheet].
class EditSheetRowResult {
  final RowPaymentStatus paymentStatus;
  final String? personId;
  final bool deleteRequested;

  const EditSheetRowResult({
    required this.paymentStatus,
    this.personId,
    this.deleteRequested = false,
  });
}

enum _RowInsertMode { end, top, atRow }

/// Opens a modal bottom sheet to choose where to insert a new row and
/// optionally link it to a known [Person].
Future<AddSheetRowResult?> showAddSheetRowSheet(
  BuildContext context, {
  required Space space,
  required int currentRowCount,
  required List<Person> people,
}) {
  return showModalBottomSheet<AddSheetRowResult>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (sheetContext) => _AddSheetRowSheet(
      space: space,
      currentRowCount: currentRowCount,
      people: people,
    ),
  );
}

/// Opens a modal bottom sheet to update a row's payment status, linked
/// [Person], or request deletion.
Future<EditSheetRowResult?> showEditSheetRowSheet(
  BuildContext context, {
  required Space space,
  required SheetRow row,
  required List<Person> people,
}) {
  return showModalBottomSheet<EditSheetRowResult>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (sheetContext) => _EditSheetRowSheet(
      space: space,
      row: row,
      people: people,
    ),
  );
}

class _AddSheetRowSheet extends StatefulWidget {
  final Space space;
  final int currentRowCount;
  final List<Person> people;

  const _AddSheetRowSheet({
    required this.space,
    required this.currentRowCount,
    required this.people,
  });

  @override
  State<_AddSheetRowSheet> createState() => _AddSheetRowSheetState();
}

class _AddSheetRowSheetState extends State<_AddSheetRowSheet> {
  late final TextEditingController _rowNumberController;
  _RowInsertMode _insertMode = _RowInsertMode.end;
  String? _selectedPersonId;

  bool get _isLocked => widget.space.isLocked;
  int get _maxRowNumber => widget.currentRowCount + 1;

  int? get _parsedRowNumber {
    final raw = _rowNumberController.text.trim();
    final value = int.tryParse(raw);
    if (value == null || value < 1 || value > _maxRowNumber) {
      return null;
    }
    return value;
  }

  String? get _rowNumberError {
    if (_insertMode != _RowInsertMode.atRow) return null;
    final raw = _rowNumberController.text.trim();
    if (raw.isEmpty) return null;
    if (_parsedRowNumber == null) {
      return 'Enter a row number from 1 to $_maxRowNumber.';
    }
    return null;
  }

  bool get _canSubmit {
    if (_isLocked) return false;
    if (_insertMode == _RowInsertMode.atRow && _parsedRowNumber == null) {
      return false;
    }
    return true;
  }

  @override
  void initState() {
    super.initState();
    _rowNumberController = TextEditingController(text: '$_maxRowNumber');
    _rowNumberController.addListener(_onRowNumberChanged);
  }

  @override
  void dispose() {
    _rowNumberController.removeListener(_onRowNumberChanged);
    _rowNumberController.dispose();
    super.dispose();
  }

  void _onRowNumberChanged() {
    setState(() {});
  }

  void _onModeChanged(_RowInsertMode? mode) {
    if (_isLocked || mode == null || mode == _insertMode) return;
    unawaited(AppHaptics.selection());
    setState(() => _insertMode = mode);
  }

  void _submit() {
    if (!_canSubmit) return;

    final int? atPosition = switch (_insertMode) {
      _RowInsertMode.end => null,
      _RowInsertMode.top => 1,
      _RowInsertMode.atRow => _parsedRowNumber!,
    };

    unawaited(AppHaptics.medium());
    Navigator.of(context).pop(
      AddSheetRowResult(
        atPosition: atPosition,
        personId: _selectedPersonId,
      ),
    );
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
                    'Add row',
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
              const _LockNoticeBanner(
                message: 'This space is locked. Unlock it to add rows.',
              ),
            ],
            const SizedBox(height: AppSpacing.md),
            Text(
              'Insert position',
              style: theme.textTheme.labelLarge?.copyWith(
                color: palette.inkSecondary,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            Material(
              color: palette.surface,
              clipBehavior: Clip.antiAlias,
              shape: RoundedRectangleBorder(
                borderRadius: AppRadii.mdBorder,
                side: BorderSide(color: palette.hairline),
              ),
              child: RadioGroup<_RowInsertMode>(
                groupValue: _insertMode,
                onChanged: _onModeChanged,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    RadioListTile<_RowInsertMode>(
                      key: const ValueKey('sheet_row_mode_end'),
                      value: _RowInsertMode.end,
                      enabled: !_isLocked,
                      title: const Text('End of sheet'),
                      subtitle: Text('Appends as row $_maxRowNumber'),
                      dense: true,
                    ),
                    Divider(height: 1, color: palette.hairline),
                    RadioListTile<_RowInsertMode>(
                      key: const ValueKey('sheet_row_mode_top'),
                      value: _RowInsertMode.top,
                      enabled: !_isLocked,
                      title: const Text('Top of sheet'),
                      subtitle: const Text('Inserts as row 1'),
                      dense: true,
                    ),
                    Divider(height: 1, color: palette.hairline),
                    RadioListTile<_RowInsertMode>(
                      key: const ValueKey('sheet_row_mode_at_row'),
                      value: _RowInsertMode.atRow,
                      enabled: !_isLocked,
                      title: const Text('At row number'),
                      subtitle: Text('Choose from 1 to $_maxRowNumber'),
                      dense: true,
                    ),
                  ],
                ),
              ),
            ),
            AnimatedSize(
              duration: animDuration,
              curve: AppMotion.easeOut,
              alignment: Alignment.topCenter,
              child: _insertMode == _RowInsertMode.atRow
                  ? Padding(
                      padding: const EdgeInsets.only(top: AppSpacing.md),
                      child: TextField(
                        key: const ValueKey('sheet_row_number_field'),
                        controller: _rowNumberController,
                        enabled: !_isLocked,
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                        ],
                        textInputAction: TextInputAction.done,
                        decoration: InputDecoration(
                          labelText: 'Row number',
                          hintText: '1 to $_maxRowNumber',
                          errorText: _rowNumberError,
                        ),
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
            if (widget.people.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.lg),
              Text(
                'Link person',
                style: theme.textTheme.labelLarge?.copyWith(
                  color: palette.inkSecondary,
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              _PersonChipPicker(
                people: widget.people,
                selectedPersonId: _selectedPersonId,
                enabled: !_isLocked,
                onSelected: (personId) =>
                    setState(() => _selectedPersonId = personId),
              ),
            ],
            const SizedBox(height: AppSpacing.xl),
            FilledButton(
              key: const ValueKey('sheet_row_add_button'),
              onPressed: _canSubmit ? _submit : null,
              child: const Text('Add row'),
            ),
          ],
        ),
      ),
    );
  }
}

class _EditSheetRowSheet extends StatefulWidget {
  final Space space;
  final SheetRow row;
  final List<Person> people;

  const _EditSheetRowSheet({
    required this.space,
    required this.row,
    required this.people,
  });

  @override
  State<_EditSheetRowSheet> createState() => _EditSheetRowSheetState();
}

class _EditSheetRowSheetState extends State<_EditSheetRowSheet> {
  late RowPaymentStatus _status;
  late String? _selectedPersonId;

  bool get _isLocked => widget.space.isLocked;

  @override
  void initState() {
    super.initState();
    _status = widget.row.paymentStatus;
    _selectedPersonId = widget.row.personId;
  }

  (Color fg, Color bg) _statusColors(
    AppPalette palette,
    RowPaymentStatus status,
  ) =>
      switch (status) {
        RowPaymentStatus.paid => (palette.inflow, palette.inflowSubtle),
        RowPaymentStatus.partial => (palette.planned, palette.plannedSubtle),
        RowPaymentStatus.unpaid => (palette.inkSecondary, palette.surfaceRaised),
      };

  void _save() {
    if (_isLocked) return;
    unawaited(AppHaptics.medium());
    Navigator.of(context).pop(
      EditSheetRowResult(
        paymentStatus: _status,
        personId: _selectedPersonId,
      ),
    );
  }

  Future<void> _confirmDelete() async {
    if (_isLocked) return;
    final palette = context.palette;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete row?'),
        content: Text(
          'Remove row ${widget.row.position} and all of its entries?',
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
            child: const Text('Delete row'),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
      unawaited(AppHaptics.light());
      Navigator.of(context).pop(
        EditSheetRowResult(
          paymentStatus: _status,
          personId: _selectedPersonId,
          deleteRequested: true,
        ),
      );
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
                    'Edit row ${widget.row.position}',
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
              const _LockNoticeBanner(
                message: 'This space is locked. Unlock it to edit rows.',
              ),
            ],
            const SizedBox(height: AppSpacing.md),
            Text(
              'Payment status',
              style: theme.textTheme.labelLarge?.copyWith(
                color: palette.inkSecondary,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: [
                for (final status in const [
                  RowPaymentStatus.paid,
                  RowPaymentStatus.partial,
                  RowPaymentStatus.unpaid,
                ])
                  Builder(
                    builder: (context) {
                      final (fg, bg) = _statusColors(palette, status);
                      final selected = _status == status;
                      return ChoiceChip(
                        key: ValueKey('sheet_row_status_${status.name}'),
                        label: Text(rowPaymentStatusLabel(status)),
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
                        onSelected: _isLocked
                            ? null
                            : (_) {
                                unawaited(AppHaptics.selection());
                                setState(() => _status = status);
                              },
                      );
                    },
                  ),
              ],
            ),
            if (widget.people.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.lg),
              Text(
                'Link person',
                style: theme.textTheme.labelLarge?.copyWith(
                  color: palette.inkSecondary,
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              _PersonChipPicker(
                people: widget.people,
                selectedPersonId: _selectedPersonId,
                enabled: !_isLocked,
                onSelected: (personId) =>
                    setState(() => _selectedPersonId = personId),
              ),
            ],
            if (!_isLocked) ...[
              const SizedBox(height: AppSpacing.lg),
              OutlinedButton.icon(
                key: const ValueKey('sheet_row_delete_button'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: palette.outflow,
                  side: BorderSide(
                    color: palette.outflow.withValues(alpha: 0.45),
                  ),
                ),
                onPressed: _confirmDelete,
                icon: const Icon(Icons.delete_outline_rounded, size: 18),
                label: const Text('Delete row'),
              ),
            ],
            const SizedBox(height: AppSpacing.xl),
            FilledButton(
              key: const ValueKey('sheet_row_save_button'),
              onPressed: _isLocked ? null : _save,
              child: const Text('Save row'),
            ),
          ],
        ),
      ),
    );
  }
}

class _PersonChipPicker extends StatelessWidget {
  final List<Person> people;
  final String? selectedPersonId;
  final bool enabled;
  final ValueChanged<String?> onSelected;

  const _PersonChipPicker({
    required this.people,
    required this.selectedPersonId,
    required this.enabled,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);

    return Wrap(
      spacing: AppSpacing.sm,
      runSpacing: AppSpacing.sm,
      children: [
        ChoiceChip(
          key: const ValueKey('sheet_row_person_none'),
          label: const Text('None'),
          selected: selectedPersonId == null,
          selectedColor: palette.accentSubtle,
          backgroundColor: palette.surface,
          side: BorderSide(
            color:
                selectedPersonId == null ? palette.accent : palette.hairline,
          ),
          labelStyle: theme.textTheme.labelLarge?.copyWith(
            color: selectedPersonId == null
                ? palette.accent
                : palette.inkSecondary,
            fontWeight:
                selectedPersonId == null ? FontWeight.w600 : FontWeight.w500,
          ),
          onSelected: enabled
              ? (_) {
                  unawaited(AppHaptics.selection());
                  onSelected(null);
                }
              : null,
        ),
        for (final person in people)
          ChoiceChip(
            key: ValueKey('sheet_row_person_${person.id}'),
            label: Text(
              person.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            avatar: PersonAvatar(
              name: person.name,
              colorKey: person.avatarColorKey,
              isSelf: person.isSelf,
              size: 18,
            ),
            selected: selectedPersonId == person.id,
            selectedColor: palette.accentSubtle,
            backgroundColor: palette.surface,
            side: BorderSide(
              color: selectedPersonId == person.id
                  ? palette.accent
                  : palette.hairline,
            ),
            labelStyle: theme.textTheme.labelLarge?.copyWith(
              color: selectedPersonId == person.id
                  ? palette.accent
                  : palette.inkSecondary,
              fontWeight: selectedPersonId == person.id
                  ? FontWeight.w600
                  : FontWeight.w500,
            ),
            onSelected: enabled
                ? (_) {
                    unawaited(AppHaptics.selection());
                    onSelected(person.id);
                  }
                : null,
          ),
      ],
    );
  }
}

class _LockNoticeBanner extends StatelessWidget {
  final String message;

  const _LockNoticeBanner({required this.message});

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
