import 'dart:async';
import 'dart:math' as math;

import 'package:collections/core/domain/money.dart';
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/design/design.dart';
import 'package:collections/features/common/date_labels.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'sheet_cubit.dart';
import 'sheet_summary_formatter.dart';

/// Unified spreadsheet-style table for a collection space.
///
/// Renders header and body inside a single horizontal [SingleChildScrollView]
/// so column widths remain pixel-aligned at every viewport width (including
/// 320px). Each cell subscribes independently via [BlocSelector] so typing in
/// one cell never rebuilds sibling cells.
class SheetTable extends StatefulWidget {
  final Space space;
  final List<SheetColumn> columns;
  final List<SheetRow> rows;
  final Map<String, Person> peopleById;
  final bool isFilteredOrSorted;
  final String? sortColumnId;
  final bool sortAscending;
  final bool trimZeroDecimals;
  final VoidCallback? onAddColumn;
  final ValueChanged<SheetColumn>? onEditColumn;
  final ValueChanged<SheetRow>? onEditRow;
  final bool shrinkWrap;
  final ScrollPhysics? physics;

  const SheetTable({
    super.key,
    required this.space,
    required this.columns,
    required this.rows,
    required this.peopleById,
    this.isFilteredOrSorted = false,
    this.sortColumnId,
    this.sortAscending = true,
    this.trimZeroDecimals = true,
    this.onAddColumn,
    this.onEditColumn,
    this.onEditRow,
    this.shrinkWrap = false,
    this.physics,
  });

  @override
  State<SheetTable> createState() => _SheetTableState();
}

class _SheetTableState extends State<SheetTable> {
  static const double _dragHandleWidth = 36.0;
  static const double _statusColumnWidth = 124.0;
  static const double _minRowHeight = 48.0;

  final ScrollController _horizontalScrollController = ScrollController();
  final Map<String, FocusNode> _focusNodes = {};
  final List<FocusNode> _deferredDisposeNodes = <FocusNode>[];
  bool _disposeCallbackScheduled = false;

  bool get _isReadOnly => widget.space.isLocked || widget.space.isArchived;

  bool get _canReorder =>
      !_isReadOnly &&
      !widget.isFilteredOrSorted &&
      widget.rows.length > 1;

  List<SheetColumn> get _editableColumns => [
    for (final column in widget.columns)
      if (_isTextEditableType(column.type)) column,
  ];

  static bool _isTextEditableType(SheetColumnType type) => switch (type) {
    SheetColumnType.text ||
    SheetColumnType.number ||
    SheetColumnType.currency => true,
    SheetColumnType.serial ||
    SheetColumnType.boolean ||
    SheetColumnType.date ||
    SheetColumnType.select => false,
  };

  static double _baseWidthFor(SheetColumnType type) => switch (type) {
    SheetColumnType.serial => 56.0,
    SheetColumnType.boolean => 76.0,
    SheetColumnType.number => 96.0,
    SheetColumnType.date => 112.0,
    SheetColumnType.currency => 116.0,
    SheetColumnType.select => 120.0,
    SheetColumnType.text => 136.0,
  };

  @override
  void didUpdateWidget(covariant SheetTable oldWidget) {
    super.didUpdateWidget(oldWidget);
    _pruneStaleFocusNodes();
  }

  @override
  void dispose() {
    for (final node in _focusNodes.values) {
      node.dispose();
    }
    _focusNodes.clear();
    for (final node in _deferredDisposeNodes) {
      node.dispose();
    }
    _deferredDisposeNodes.clear();
    _horizontalScrollController.dispose();
    super.dispose();
  }

  void _pruneStaleFocusNodes() {
    final activeKeys = <String>{};
    final editableCols = _editableColumns;
    for (final row in widget.rows) {
      for (final col in editableCols) {
        activeKeys.add(sheetCellKey(row.id, col.id));
      }
    }
    final staleKeys = _focusNodes.keys
        .where((key) => !activeKeys.contains(key))
        .toList(growable: false);
    if (staleKeys.isEmpty) return;

    for (final key in staleKeys) {
      final removed = _focusNodes.remove(key);
      if (removed != null) {
        _deferredDisposeNodes.add(removed);
      }
    }
    if (!_disposeCallbackScheduled) {
      _disposeCallbackScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _disposeCallbackScheduled = false;
        final nodes = List<FocusNode>.of(_deferredDisposeNodes);
        _deferredDisposeNodes.clear();
        for (final node in nodes) {
          node.dispose();
        }
      });
    }
  }

  FocusNode _focusNodeFor(String rowId, String columnId) {
    final key = sheetCellKey(rowId, columnId);
    return _focusNodes.putIfAbsent(
      key,
      () => FocusNode(debugLabel: 'sheet_cell_$key'),
    );
  }

  void _handleCellSubmitted({
    required BuildContext context,
    required SheetRow row,
    required int rowIndex,
    required SheetColumn column,
    required List<SheetColumn> editableColumns,
  }) {
    final colIndex = editableColumns.indexWhere((c) => c.id == column.id);
    if (colIndex != -1 && colIndex + 1 < editableColumns.length) {
      final nextCol = editableColumns[colIndex + 1];
      final nextNode = _focusNodeFor(row.id, nextCol.id);
      if (nextNode.canRequestFocus) {
        nextNode.requestFocus();
      }
      return;
    }

    if (rowIndex + 1 < widget.rows.length && editableColumns.isNotEmpty) {
      final nextRow = widget.rows[rowIndex + 1];
      final nextNode = _focusNodeFor(nextRow.id, editableColumns.first.id);
      if (nextNode.canRequestFocus) {
        nextNode.requestFocus();
      }
      return;
    }

    _focusNodeFor(row.id, column.id).unfocus();
  }

  Map<String, double> _computeColumnWidths(
    double availableWidth,
    bool showDragHandle,
  ) {
    final widths = <String, double>{
      for (final column in widget.columns)
        column.id: _baseWidthFor(column.type),
    };

    var baseTotal = _statusColumnWidth + (showDragHandle ? _dragHandleWidth : 0);
    for (final w in widths.values) {
      baseTotal += w;
    }

    final extra = availableWidth - baseTotal;
    if (extra > 0 && widget.columns.isNotEmpty) {
      final flexibleColumns = [
        for (final column in widget.columns)
          if (column.type != SheetColumnType.serial &&
              column.type != SheetColumnType.boolean)
            column,
      ];
      final targets =
          flexibleColumns.isNotEmpty ? flexibleColumns : widget.columns;
      final share = extra / targets.length;
      for (final column in targets) {
        widths[column.id] = (widths[column.id] ?? 0) + share;
      }
    }

    return widths;
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final showDragHandle = _canReorder;
    final editableColumns = _editableColumns;

    return LayoutBuilder(
      builder: (context, constraints) {
        final availableWidth =
            constraints.hasBoundedWidth ? constraints.maxWidth : 0.0;
        final columnWidths = _computeColumnWidths(
          availableWidth,
          showDragHandle,
        );
        var contentWidth =
            _statusColumnWidth + (showDragHandle ? _dragHandleWidth : 0);
        for (final w in columnWidths.values) {
          contentWidth += w;
        }
        final totalWidth = math.max(availableWidth, contentWidth);

        final header = _SheetTableHeader(
          columns: widget.columns,
          columnWidths: columnWidths,
          showDragHandle: showDragHandle,
          dragHandleWidth: _dragHandleWidth,
          statusColumnWidth: _statusColumnWidth,
          sortColumnId: widget.sortColumnId,
          sortAscending: widget.sortAscending,
          isLocked: _isReadOnly,
          onAddColumn: widget.onAddColumn,
          onEditColumn: widget.onEditColumn,
        );

        final body = showDragHandle
            ? _buildReorderableBody(
                context: context,
                columnWidths: columnWidths,
                editableColumns: editableColumns,
              )
            : _buildStaticBody(
                context: context,
                columnWidths: columnWidths,
                editableColumns: editableColumns,
              );

        return DecoratedBox(
          decoration: BoxDecoration(
            color: palette.surface,
            borderRadius: AppRadii.mdBorder,
            border: Border.all(color: palette.hairline),
          ),
          child: ClipRRect(
            borderRadius: AppRadii.mdBorder,
            child: SingleChildScrollView(
              controller: _horizontalScrollController,
              scrollDirection: Axis.horizontal,
              child: SizedBox(
                width: totalWidth,
                child: Column(
                  mainAxisSize:
                      widget.shrinkWrap ? MainAxisSize.min : MainAxisSize.max,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    header,
                    if (widget.shrinkWrap) body else Expanded(child: body),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildReorderableBody({
    required BuildContext context,
    required Map<String, double> columnWidths,
    required List<SheetColumn> editableColumns,
  }) {
    final palette = context.palette;
    final cubit = context.read<SheetCubit>();

    return ReorderableListView.builder(
      shrinkWrap: widget.shrinkWrap,
      physics: widget.physics,
      buildDefaultDragHandles: false,
      itemCount: widget.rows.length,
      onReorderStart: (_) => unawaited(AppHaptics.selection()),
      onReorderItem: (oldIndex, newIndex) {
        unawaited(AppHaptics.light());
        unawaited(cubit.reorderRows(oldIndex, newIndex));
      },
      proxyDecorator: (child, index, animation) {
        if (AppMotion.isReduced(context)) {
          return Material(
            color: palette.surfaceRaised,
            elevation: 6,
            shape: RoundedRectangleBorder(
              borderRadius: AppRadii.smBorder,
              side: BorderSide(color: palette.hairline),
            ),
            child: child,
          );
        }
        return AnimatedBuilder(
          animation: animation,
          builder: (context, innerChild) {
            final t = AppMotion.easeOut.transform(animation.value);
            return Material(
              color: Color.lerp(palette.surface, palette.surfaceRaised, t),
              elevation: 6 * t,
              shape: RoundedRectangleBorder(
                borderRadius: AppRadii.smBorder,
                side: BorderSide(
                  color: palette.hairline.withValues(alpha: 0.4 + (0.6 * t)),
                ),
              ),
              child: innerChild,
            );
          },
          child: child,
        );
      },
      itemBuilder: (context, index) => _buildRow(
        context: context,
        index: index,
        showDragHandle: true,
        columnWidths: columnWidths,
        editableColumns: editableColumns,
      ),
    );
  }

  Widget _buildStaticBody({
    required BuildContext context,
    required Map<String, double> columnWidths,
    required List<SheetColumn> editableColumns,
  }) {
    return ListView.builder(
      shrinkWrap: widget.shrinkWrap,
      physics: widget.physics,
      itemCount: widget.rows.length,
      itemBuilder: (context, index) => _buildRow(
        context: context,
        index: index,
        showDragHandle: false,
        columnWidths: columnWidths,
        editableColumns: editableColumns,
      ),
    );
  }

  Widget _buildRow({
    required BuildContext context,
    required int index,
    required bool showDragHandle,
    required Map<String, double> columnWidths,
    required List<SheetColumn> editableColumns,
  }) {
    final row = widget.rows[index];
    final isLastRow = index == widget.rows.length - 1;
    final lastEditableColId =
        editableColumns.isEmpty ? null : editableColumns.last.id;

    return _SheetTableRow(
      key: ValueKey('sheet_row_${row.id}'),
      index: index,
      row: row,
      columns: widget.columns,
      columnWidths: columnWidths,
      currencyCode: widget.space.currencyCode,
      isLocked: _isReadOnly,
      showDragHandle: showDragHandle,
      dragHandleWidth: _dragHandleWidth,
      statusColumnWidth: _statusColumnWidth,
      minRowHeight: _minRowHeight,
      isLastRow: isLastRow,
      lastEditableColumnId: lastEditableColId,
      person: row.personId == null ? null : widget.peopleById[row.personId],
      focusNodeFor: (colId) => _focusNodeFor(row.id, colId),
      onCellSubmitted: (col) => _handleCellSubmitted(
        context: context,
        row: row,
        rowIndex: index,
        column: col,
        editableColumns: editableColumns,
      ),
      onEditRow: widget.onEditRow == null ? null : () => widget.onEditRow!(row),
    );
  }
}

class _SheetTableHeader extends StatelessWidget {
  final List<SheetColumn> columns;
  final Map<String, double> columnWidths;
  final bool showDragHandle;
  final double dragHandleWidth;
  final double statusColumnWidth;
  final String? sortColumnId;
  final bool sortAscending;
  final bool isLocked;
  final VoidCallback? onAddColumn;
  final ValueChanged<SheetColumn>? onEditColumn;

  const _SheetTableHeader({
    required this.columns,
    required this.columnWidths,
    required this.showDragHandle,
    required this.dragHandleWidth,
    required this.statusColumnWidth,
    required this.sortColumnId,
    required this.sortAscending,
    required this.isLocked,
    required this.onAddColumn,
    required this.onEditColumn,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final cubit = context.read<SheetCubit>();
    final animDuration = AppMotion.effective(context, AppMotion.fast);

    return DecoratedBox(
      decoration: BoxDecoration(
        color: palette.surfaceRaised,
        border: Border(bottom: BorderSide(color: palette.hairline)),
      ),
      child: SizedBox(
        height: 44,
        child: Row(
          children: [
            if (showDragHandle) SizedBox(width: dragHandleWidth),
            for (final column in columns)
              SizedBox(
                width: columnWidths[column.id] ?? 100,
                child: _HeaderColumnCell(
                  column: column,
                  isSorted: sortColumnId == column.id,
                  sortAscending: sortAscending,
                  animDuration: animDuration,
                  canEdit: !isLocked && onEditColumn != null,
                  onTap: () {
                    unawaited(AppHaptics.selection());
                    cubit.toggleSortColumn(column.id);
                  },
                  onEdit: (!isLocked && onEditColumn != null)
                      ? () => onEditColumn!(column)
                      : null,
                ),
              ),
            SizedBox(
              width: statusColumnWidth,
              child: Padding(
                padding: const EdgeInsets.only(left: AppSpacing.sm, right: 2),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Status',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: palette.inkSecondary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (!isLocked && onAddColumn != null)
                      IconButton(
                        key: const ValueKey('sheet_add_column_button'),
                        tooltip: 'Add column',
                        onPressed: onAddColumn,
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                          minWidth: 32,
                          minHeight: 32,
                        ),
                        icon: Icon(
                          Icons.add_rounded,
                          size: 18,
                          color: palette.accent,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _HeaderColumnCell extends StatelessWidget {
  final SheetColumn column;
  final bool isSorted;
  final bool sortAscending;
  final Duration animDuration;
  final bool canEdit;
  final VoidCallback onTap;
  final VoidCallback? onEdit;

  const _HeaderColumnCell({
    required this.column,
    required this.isSorted,
    required this.sortAscending,
    required this.animDuration,
    required this.canEdit,
    required this.onTap,
    required this.onEdit,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final alignEnd = column.type == SheetColumnType.currency ||
        column.type == SheetColumnType.number;
    final alignCenter = column.type == SheetColumnType.boolean;

    return InkWell(
      key: ValueKey('sheet_header_${column.id}'),
      onTap: onTap,
      onLongPress: onEdit,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: Row(
          mainAxisAlignment: alignCenter
              ? MainAxisAlignment.center
              : alignEnd
                  ? MainAxisAlignment.end
                  : MainAxisAlignment.start,
          children: [
            Flexible(
              child: Text(
                column.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: isSorted ? palette.accent : palette.inkSecondary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            AnimatedSwitcher(
              duration: animDuration,
              child: isSorted
                  ? Padding(
                      key: ValueKey('sort_${sortAscending ? 'asc' : 'desc'}'),
                      padding: const EdgeInsets.only(left: 2),
                      child: Icon(
                        sortAscending
                            ? Icons.arrow_upward_rounded
                            : Icons.arrow_downward_rounded,
                        size: 13,
                        color: palette.accent,
                      ),
                    )
                  : const SizedBox.shrink(key: ValueKey('sort_none')),
            ),
            if (canEdit && column.type != SheetColumnType.serial)
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onEdit,
                child: Padding(
                  padding: const EdgeInsets.only(left: 2, top: 2, bottom: 2),
                  child: Icon(
                    Icons.tune_rounded,
                    size: 12,
                    color: palette.inkMuted,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _SheetTableRow extends StatelessWidget {
  final int index;
  final SheetRow row;
  final List<SheetColumn> columns;
  final Map<String, double> columnWidths;
  final String currencyCode;
  final bool isLocked;
  final bool showDragHandle;
  final double dragHandleWidth;
  final double statusColumnWidth;
  final double minRowHeight;
  final bool isLastRow;
  final String? lastEditableColumnId;
  final Person? person;
  final FocusNode Function(String columnId) focusNodeFor;
  final ValueChanged<SheetColumn> onCellSubmitted;
  final VoidCallback? onEditRow;

  const _SheetTableRow({
    super.key,
    required this.index,
    required this.row,
    required this.columns,
    required this.columnWidths,
    required this.currencyCode,
    required this.isLocked,
    required this.showDragHandle,
    required this.dragHandleWidth,
    required this.statusColumnWidth,
    required this.minRowHeight,
    required this.isLastRow,
    required this.lastEditableColumnId,
    required this.person,
    required this.focusNodeFor,
    required this.onCellSubmitted,
    required this.onEditRow,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final animDuration = AppMotion.effective(context, AppMotion.standard);
    final baseColor = index.isEven
        ? palette.surface
        : palette.surfaceRaised.withValues(alpha: 0.45);

    return BlocSelector<SheetCubit, SheetState, bool>(
      selector: (state) => state.pulsingRowIds.contains(row.id),
      builder: (context, isPulsing) {
        return AnimatedContainer(
          duration: animDuration,
          curve: AppMotion.easeOut,
          constraints: BoxConstraints(minHeight: minRowHeight),
          decoration: BoxDecoration(
            color: isPulsing ? palette.inflowSubtle : baseColor,
            border: isLastRow
                ? null
                : Border(bottom: BorderSide(color: palette.hairline)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              if (showDragHandle)
                SizedBox(
                  width: dragHandleWidth,
                  height: minRowHeight,
                  child: ReorderableDragStartListener(
                    index: index,
                    child: Center(
                      child: Icon(
                        Icons.drag_indicator_rounded,
                        key: ValueKey('sheet_drag_handle_${row.id}'),
                        size: 18,
                        color: palette.inkMuted,
                      ),
                    ),
                  ),
                ),
              for (final column in columns)
                SizedBox(
                  width: columnWidths[column.id] ?? 100,
                  child: _buildCell(context, column),
                ),
              SizedBox(
                width: statusColumnWidth,
                child: _StatusAndPersonCell(
                  row: row,
                  person: person,
                  isLocked: isLocked,
                  onTap: onEditRow,
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildCell(BuildContext context, SheetColumn column) {
    switch (column.type) {
      case SheetColumnType.serial:
        return _SerialCell(position: row.position, person: person);
      case SheetColumnType.text:
      case SheetColumnType.number:
      case SheetColumnType.currency:
        final isVeryLast = isLastRow && column.id == lastEditableColumnId;
        return _EditableTextCell(
          key: ValueKey(
            'sheet_cell_widget_${row.id}_${column.id}_${column.type.name}',
          ),
          rowId: row.id,
          column: column,
          currencyCode: currencyCode,
          isLocked: isLocked,
          focusNode: focusNodeFor(column.id),
          textInputAction:
              isVeryLast ? TextInputAction.done : TextInputAction.next,
          onSubmitted: () => onCellSubmitted(column),
        );
      case SheetColumnType.boolean:
        return _BooleanCell(
          rowId: row.id,
          rowPosition: row.position,
          column: column,
          isLocked: isLocked,
        );
      case SheetColumnType.date:
        return _DateCell(
          rowId: row.id,
          column: column,
          isLocked: isLocked,
        );
      case SheetColumnType.select:
        return _SelectCell(
          rowId: row.id,
          column: column,
          isLocked: isLocked,
        );
    }
  }
}

class _SerialCell extends StatelessWidget {
  final int position;
  final Person? person;

  const _SerialCell({required this.position, required this.person});

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                '$position',
                style: AppTypography.amountSmall(palette).copyWith(
                  color: palette.inkSecondary,
                ),
              ),
            ),
          ),
          if (person != null) ...[
            const SizedBox(width: 4),
            PersonAvatar(
              name: person!.name,
              colorKey: person!.avatarColorKey,
              isSelf: person!.isSelf,
              size: 18,
            ),
          ],
        ],
      ),
    );
  }
}

class _EditableTextCell extends StatefulWidget {
  final String rowId;
  final SheetColumn column;
  final String currencyCode;
  final bool isLocked;
  final FocusNode focusNode;
  final TextInputAction textInputAction;
  final VoidCallback onSubmitted;

  const _EditableTextCell({
    super.key,
    required this.rowId,
    required this.column,
    required this.currencyCode,
    required this.isLocked,
    required this.focusNode,
    required this.textInputAction,
    required this.onSubmitted,
  });

  @override
  State<_EditableTextCell> createState() => _EditableTextCellState();
}

class _EditableTextCellState extends State<_EditableTextCell> {
  late final TextEditingController _controller;
  SheetCell? _lastSyncedCell;
  bool _dirty = false;
  bool _hasDeferredServerSync = false;
  bool _pendingSyncScheduled = false;
  String? _queuedSyncText;

  @override
  void initState() {
    super.initState();
    final initialCell = context.read<SheetCubit>().state.cellFor(
          widget.rowId,
          widget.column.id,
        );
    _lastSyncedCell = initialCell;
    _controller = TextEditingController(text: _formatCell(initialCell));
    widget.focusNode.addListener(_onFocusChanged);
  }

  @override
  void didUpdateWidget(covariant _EditableTextCell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusNode != widget.focusNode) {
      oldWidget.focusNode.removeListener(_onFocusChanged);
      widget.focusNode.addListener(_onFocusChanged);
    }
    final typeChanged = oldWidget.column.type != widget.column.type;
    final currencyChanged = oldWidget.currencyCode != widget.currencyCode &&
        widget.column.type == SheetColumnType.currency;
    if ((typeChanged || currencyChanged) && !widget.focusNode.hasFocus) {
      _dirty = false;
      final latest = context.read<SheetCubit>().state.cellFor(
            widget.rowId,
            widget.column.id,
          );
      _lastSyncedCell = latest;
      _scheduleControllerSync(_formatCell(latest));
    }
  }

  @override
  void dispose() {
    widget.focusNode.removeListener(_onFocusChanged);
    _controller.dispose();
    super.dispose();
  }

  void _onFocusChanged() {
    if (!mounted) return;
    if (!widget.focusNode.hasFocus) {
      unawaited(_flushAndSyncOnBlur());
    }
  }

  Future<void> _flushAndSyncOnBlur() async {
    final hadLocalEdit = _dirty;
    _dirty = false;
    final cubit = context.read<SheetCubit>();
    final ok = await cubit.flushCell(widget.rowId, widget.column.id);
    if (!mounted || widget.focusNode.hasFocus) return;
    if (!ok || !hadLocalEdit || _hasDeferredServerSync) {
      final latest = cubit.state.cellFor(widget.rowId, widget.column.id);
      _lastSyncedCell = latest;
      final formatted = _formatCell(latest);
      if (_controller.text != formatted) {
        _scheduleControllerSync(formatted);
      } else {
        _hasDeferredServerSync = false;
      }
    }
  }

  String _formatCell(SheetCell? cell) {
    if (cell == null) return '';
    switch (widget.column.type) {
      case SheetColumnType.currency:
        final minor = cell.valueMinor;
        if (minor == null) return '';
        final digits = CurrencyInfo.of(widget.currencyCode).decimalDigits;
        if (digits <= 0) return minor.toString();
        var scale = 1;
        for (var i = 0; i < digits; i++) {
          scale *= 10;
        }
        if (minor % scale == 0) {
          return (minor ~/ scale).toString();
        }
        return (minor / scale).toStringAsFixed(digits);
      case SheetColumnType.number:
        final number = cell.valueNumber;
        if (number == null) return '';
        if (number == number.truncateToDouble()) {
          return number.toInt().toString();
        }
        return number.toString();
      case SheetColumnType.text:
        return cell.valueText ?? '';
      case SheetColumnType.serial:
      case SheetColumnType.boolean:
      case SheetColumnType.date:
      case SheetColumnType.select:
        return '';
    }
  }

  void _scheduleControllerSync(String nextText) {
    _hasDeferredServerSync = false;
    if (_controller.text == nextText) return;
    _queuedSyncText = nextText;
    if (_pendingSyncScheduled) return;
    _pendingSyncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _pendingSyncScheduled = false;
      final textToApply = _queuedSyncText;
      _queuedSyncText = null;
      if (!mounted || textToApply == null || widget.focusNode.hasFocus) return;
      if (_controller.text != textToApply) {
        _controller.value = TextEditingValue(
          text: textToApply,
          selection: TextSelection.collapsed(offset: textToApply.length),
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final isCurrency = widget.column.type == SheetColumnType.currency;
    final isNumeric = isCurrency || widget.column.type == SheetColumnType.number;
    final currencySymbol =
        isCurrency ? CurrencyInfo.of(widget.currencyCode).symbol : null;

    return BlocSelector<SheetCubit, SheetState, SheetCell?>(
      selector: (state) => state.cellFor(widget.rowId, widget.column.id),
      builder: (context, cell) {
        if (cell != _lastSyncedCell) {
          _lastSyncedCell = cell;
          if (!widget.focusNode.hasFocus) {
            _scheduleControllerSync(_formatCell(cell));
          } else {
            _hasDeferredServerSync = true;
          }
        }

        final textStyle = isNumeric
            ? AppTypography.amountSmall(palette).copyWith(
                color: widget.isLocked
                    ? palette.inkSecondary
                    : palette.inkPrimary,
              )
            : theme.textTheme.bodySmall?.copyWith(
                color: widget.isLocked
                    ? palette.inkSecondary
                    : palette.inkPrimary,
              );

        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
          child: TextField(
            key: ValueKey('sheet_cell_${widget.rowId}_${widget.column.id}'),
            controller: _controller,
            focusNode: widget.focusNode,
            enabled: !widget.isLocked,
            readOnly: widget.isLocked,
            textInputAction: widget.textInputAction,
            keyboardType: TextInputType.text,
            textAlign: isNumeric ? TextAlign.end : TextAlign.start,
            style: textStyle,
            onChanged: widget.isLocked
                ? null
                : (value) {
                    _dirty = true;
                    context.read<SheetCubit>().scheduleTextCellEdit(
                          rowId: widget.rowId,
                          columnId: widget.column.id,
                          column: widget.column,
                          rawValue: value,
                        );
                  },
            onEditingComplete: () {},
            onSubmitted: widget.isLocked ? null : (_) => widget.onSubmitted(),
            decoration: InputDecoration(
              isDense: true,
              filled: false,
              hintText: isCurrency
                  ? '0'
                  : isNumeric
                      ? '-'
                      : null,
              hintStyle: textStyle?.copyWith(
                color: palette.inkMuted,
                fontWeight: FontWeight.w400,
              ),
              prefixIcon: currencySymbol == null
                  ? null
                  : Padding(
                      padding: const EdgeInsets.only(left: 6, right: 2),
                      child: Text(
                        currencySymbol,
                        style: AppTypography.amountSmall(palette).copyWith(
                          color: palette.inkMuted,
                        ),
                      ),
                    ),
              prefixIconConstraints: currencySymbol == null
                  ? null
                  : const BoxConstraints(minWidth: 16, minHeight: 0),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 6,
                vertical: 8,
              ),
              border: OutlineInputBorder(
                borderRadius: AppRadii.smBorder,
                borderSide: BorderSide.none,
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: AppRadii.smBorder,
                borderSide: const BorderSide(color: Colors.transparent),
              ),
              disabledBorder: OutlineInputBorder(
                borderRadius: AppRadii.smBorder,
                borderSide: const BorderSide(color: Colors.transparent),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: AppRadii.smBorder,
                borderSide: BorderSide(color: palette.accent, width: 1.5),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _BooleanCell extends StatelessWidget {
  final String rowId;
  final int rowPosition;
  final SheetColumn column;
  final bool isLocked;

  const _BooleanCell({
    required this.rowId,
    required this.rowPosition,
    required this.column,
    required this.isLocked,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final animDuration = AppMotion.effective(context, AppMotion.fast);

    return BlocSelector<SheetCubit, SheetState, SheetCell?>(
      selector: (state) => state.cellFor(rowId, column.id),
      builder: (context, cell) {
        final checked = cell?.valueBool ?? false;

        return Center(
          child: Semantics(
            label: '${column.label}, row $rowPosition',
            checked: checked,
            button: true,
            enabled: !isLocked,
            child: InkWell(
              key: ValueKey('sheet_bool_${rowId}_${column.id}'),
              borderRadius: AppRadii.smBorder,
              onTap: isLocked
                  ? null
                  : () {
                      unawaited(AppHaptics.selection());
                      unawaited(
                        context.read<SheetCubit>().toggleBooleanCell(
                              rowId: rowId,
                              columnId: column.id,
                              value: !checked,
                            ),
                      );
                    },
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                child: AnimatedContainer(
                  duration: animDuration,
                  curve: AppMotion.easeOut,
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(
                    color: checked
                        ? (isLocked
                            ? palette.inflow.withValues(alpha: 0.65)
                            : palette.inflow)
                        : Colors.transparent,
                    borderRadius: const BorderRadius.all(Radius.circular(6)),
                    border: Border.all(
                      color: checked
                          ? (isLocked
                              ? palette.inflow.withValues(alpha: 0.65)
                              : palette.inflow)
                          : palette.inkMuted,
                      width: 1.5,
                    ),
                  ),
                  child: AnimatedSwitcher(
                    duration: animDuration,
                    child: checked
                        ? Icon(
                            Icons.check_rounded,
                            key: const ValueKey('checked'),
                            size: 15,
                            color: palette.onAccent,
                          )
                        : const SizedBox.shrink(key: ValueKey('unchecked')),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _DateCell extends StatelessWidget {
  final String rowId;
  final SheetColumn column;
  final bool isLocked;

  const _DateCell({
    required this.rowId,
    required this.column,
    required this.isLocked,
  });

  Future<void> _pickDate(BuildContext context, DateTime? current) async {
    final firstDate = DateTime(2000);
    final lastDate = DateTime(2100);
    final rawInitial = current ?? DateTime.now();
    final initialDate = rawInitial.isBefore(firstDate)
        ? firstDate
        : rawInitial.isAfter(lastDate)
            ? lastDate
            : rawInitial;
    final picked = await showDatePicker(
      context: context,
      initialDate: initialDate,
      firstDate: firstDate,
      lastDate: lastDate,
      helpText: column.label,
    );
    if (picked == null || !context.mounted) return;
    unawaited(AppHaptics.selection());
    await context.read<SheetCubit>().setDateCell(
          rowId: rowId,
          columnId: column.id,
          epochMs: picked.millisecondsSinceEpoch,
        );
  }

  Future<void> _clearDate(BuildContext context) async {
    unawaited(AppHaptics.light());
    await context.read<SheetCubit>().setDateCell(
          rowId: rowId,
          columnId: column.id,
          epochMs: null,
        );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);

    return BlocSelector<SheetCubit, SheetState, SheetCell?>(
      selector: (state) => state.cellFor(rowId, column.id),
      builder: (context, cell) {
        final parsed = parseSheetDateIso(cell?.valueText);
        final label = parsed == null
            ? 'Set date'
            : formatShortDate(parsed.millisecondsSinceEpoch);

        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
          child: InkWell(
            key: ValueKey('sheet_date_${rowId}_${column.id}'),
            borderRadius: AppRadii.smBorder,
            onTap: isLocked ? null : () => unawaited(_pickDate(context, parsed)),
            onLongPress: (isLocked || parsed == null)
                ? null
                : () => unawaited(_clearDate(context)),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              decoration: BoxDecoration(
                color: parsed == null
                    ? Colors.transparent
                    : palette.surfaceRaised,
                borderRadius: AppRadii.smBorder,
                border: Border.all(
                  color: parsed == null ? palette.hairline : Colors.transparent,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: parsed == null
                            ? palette.inkMuted
                            : palette.inkPrimary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _SelectCell extends StatelessWidget {
  final String rowId;
  final SheetColumn column;
  final bool isLocked;

  const _SelectCell({
    required this.rowId,
    required this.column,
    required this.isLocked,
  });

  Future<void> _pickOption(BuildContext context, String? current) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      builder: (sheetContext) {
        final palette = sheetContext.palette;
        final theme = Theme.of(sheetContext);
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  AppSpacing.sm,
                  AppSpacing.lg,
                  AppSpacing.sm,
                ),
                child: Text(
                  column.label,
                  style: theme.textTheme.titleMedium,
                ),
              ),
              Divider(height: 1, color: palette.hairline),
              if (column.options.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(AppSpacing.lg),
                  child: Text(
                    'No options configured.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: palette.inkSecondary,
                    ),
                  ),
                )
              else
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final option in column.options)
                        ListTile(
                          key: ValueKey('sheet_select_option_$option'),
                          title: Text(option),
                          trailing: current == option
                              ? Icon(
                                  Icons.check_rounded,
                                  color: palette.accent,
                                )
                              : null,
                          onTap: () => Navigator.of(sheetContext).pop(option),
                        ),
                    ],
                  ),
                ),
              if (current != null && current.isNotEmpty) ...[
                Divider(height: 1, color: palette.hairline),
                ListTile(
                  key: const ValueKey('sheet_select_option_clear'),
                  leading: Icon(
                    Icons.clear_rounded,
                    color: palette.inkSecondary,
                  ),
                  title: const Text('Clear'),
                  onTap: () => Navigator.of(sheetContext).pop(''),
                ),
              ],
            ],
          ),
        );
      },
    );

    if (choice == null || !context.mounted) return;
    unawaited(AppHaptics.selection());
    await context.read<SheetCubit>().setSelectCell(
          rowId: rowId,
          columnId: column.id,
          option: choice.isEmpty ? null : choice,
        );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);

    return BlocSelector<SheetCubit, SheetState, SheetCell?>(
      selector: (state) => state.cellFor(rowId, column.id),
      builder: (context, cell) {
        final value = cell?.valueText;
        final hasValue = value != null && value.isNotEmpty;

        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
          child: InkWell(
            key: ValueKey('sheet_select_${rowId}_${column.id}'),
            borderRadius: AppRadii.smBorder,
            onTap: isLocked
                ? null
                : () => unawaited(_pickOption(context, value)),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              decoration: BoxDecoration(
                color: hasValue ? palette.accentSubtle : Colors.transparent,
                borderRadius: AppRadii.smBorder,
                border: Border.all(
                  color: hasValue ? Colors.transparent : palette.hairline,
                ),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      hasValue ? value : 'Select',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: hasValue ? palette.accent : palette.inkMuted,
                        fontWeight:
                            hasValue ? FontWeight.w600 : FontWeight.w400,
                      ),
                    ),
                  ),
                  if (!isLocked)
                    Icon(
                      Icons.expand_more_rounded,
                      size: 14,
                      color: hasValue ? palette.accent : palette.inkMuted,
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _StatusAndPersonCell extends StatelessWidget {
  final SheetRow row;
  final Person? person;
  final bool isLocked;
  final VoidCallback? onTap;

  const _StatusAndPersonCell({
    required this.row,
    required this.person,
    required this.isLocked,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);

    final (fg, bg) = switch (row.paymentStatus) {
      RowPaymentStatus.paid => (palette.inflow, palette.inflowSubtle),
      RowPaymentStatus.partial => (palette.planned, palette.plannedSubtle),
      RowPaymentStatus.unpaid => (palette.inkSecondary, palette.surfaceRaised),
    };

    return InkWell(
      key: ValueKey('sheet_row_status_button_${row.id}'),
      onTap: isLocked ? null : onTap,
      borderRadius: AppRadii.smBorder,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: bg,
                borderRadius: AppRadii.pillBorder,
              ),
              child: Text(
                rowPaymentStatusLabel(row.paymentStatus),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: fg,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            if (person != null) ...[
              const SizedBox(height: 2),
              Text(
                person!.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: palette.inkSecondary,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
