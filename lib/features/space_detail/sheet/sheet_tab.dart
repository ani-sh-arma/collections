import 'dart:async';

import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/repositories/sheet_repository.dart';
import 'package:collections/core/repositories/transaction_repository.dart';
import 'package:collections/design/design.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'sheet_column_sheet.dart';
import 'sheet_cubit.dart';
import 'sheet_row_sheet.dart' hide rowPaymentStatusLabel;
import 'sheet_summary_card.dart';
import 'sheet_summary_formatter.dart';
import 'sheet_table.dart';

/// Imperative handle allowing a host page (such as `SpaceDetailPage`) to
/// trigger sheet actions and flush debounced writes on navigation changes.
class SheetTabController {
  Object? _owner;
  Future<void> Function()? _openAddRow;
  Future<void> Function()? _openAddColumn;
  Future<void> Function()? _flushPendingWrites;

  Future<void> openAddRow() async {
    await _openAddRow?.call();
  }

  Future<void> openAddColumn() async {
    await _openAddColumn?.call();
  }

  Future<void> flushPendingWrites() async {
    await _flushPendingWrites?.call();
  }

  void _attach({
    required Object owner,
    required Future<void> Function() openAddRow,
    required Future<void> Function() openAddColumn,
    required Future<void> Function() flushPendingWrites,
  }) {
    _owner = owner;
    _openAddRow = openAddRow;
    _openAddColumn = openAddColumn;
    _flushPendingWrites = flushPendingWrites;
  }

  void _detach(Object owner) {
    if (!identical(_owner, owner)) return;
    _owner = null;
    _openAddRow = null;
    _openAddColumn = null;
    _flushPendingWrites = null;
  }
}

/// Collection sheet tab uniting [SheetSummaryCard], search and status filters,
/// and the reactive [SheetTable].
class SheetTab extends StatefulWidget {
  final Space space;
  final Map<String, Person> peopleById;
  final List<Person> people;
  final SheetRepository sheetRepo;
  final TransactionRepository transactionRepo;
  final bool trimZeroDecimals;
  final SheetTabController? controller;
  final VoidCallback? onAddPoolExpense;

  const SheetTab({
    super.key,
    required this.space,
    required this.peopleById,
    required this.people,
    required this.sheetRepo,
    required this.transactionRepo,
    this.trimZeroDecimals = true,
    this.controller,
    this.onAddPoolExpense,
  });

  @override
  State<SheetTab> createState() => _SheetTabState();
}

class _SheetTabState extends State<SheetTab> with WidgetsBindingObserver {
  final TextEditingController _searchController = TextEditingController();
  late SheetCubit _cubit;
  bool _isPoppingAfterFlush = false;

  SheetCubit _createCubit() => SheetCubit(
    spaceId: widget.space.id,
    currencyCode: widget.space.currencyCode,
    perMemberTargetMinor: widget.space.perMemberTargetMinor,
    sheetRepo: widget.sheetRepo,
    transactionRepo: widget.transactionRepo,
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _cubit = _createCubit();
    _searchController.addListener(_onSearchChanged);
    _attachController(widget.controller);
  }

  @override
  void didUpdateWidget(covariant SheetTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller?._detach(this);
      _attachController(widget.controller);
    }
    if (oldWidget.space.id != widget.space.id ||
        oldWidget.sheetRepo != widget.sheetRepo ||
        oldWidget.transactionRepo != widget.transactionRepo) {
      final previous = _cubit;
      _cubit = _createCubit();
      _attachController(widget.controller);
      _searchController.clear();
      unawaited(previous.close());
    } else if (oldWidget.space.currencyCode != widget.space.currencyCode ||
        oldWidget.space.perMemberTargetMinor !=
            widget.space.perMemberTargetMinor) {
      _cubit.updateSpaceConfig(
        currencyCode: widget.space.currencyCode,
        perMemberTargetMinor: widget.space.perMemberTargetMinor,
      );
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden) {
      unawaited(_cubit.flushPendingWrites());
    }
  }

  @override
  void dispose() {
    widget.controller?._detach(this);
    WidgetsBinding.instance.removeObserver(this);
    _searchController.removeListener(_onSearchChanged);
    _searchController.dispose();
    unawaited(_cubit.close());
    super.dispose();
  }

  void _attachController(SheetTabController? controller) {
    controller?._attach(
      owner: this,
      openAddRow: _openAddRow,
      openAddColumn: _openAddColumn,
      flushPendingWrites: _cubit.flushPendingWrites,
    );
  }

  void _onSearchChanged() {
    _cubit.setSearchQuery(_searchController.text);
  }

  void _clearFilters() {
    if (_searchController.text.isNotEmpty) {
      _searchController.clear();
    }
    _cubit.clearFilters();
  }

  void _showSnackBar(String message) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  Future<void> _copySummary(SheetState state) async {
    final text = formatSheetSummary(
      space: widget.space,
      data: state.data,
      totals: state.totals,
      peopleById: widget.peopleById,
      poolSpentMinor: state.poolSpentMinor,
      poolAddedMinor: state.poolAddedMinor,
      trimZeroDecimals: widget.trimZeroDecimals,
    );
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    unawaited(AppHaptics.selection());
    _showSnackBar('Summary copied.');
  }

  bool get _isReadOnly => widget.space.isLocked || widget.space.isArchived;

  Future<void> _openAddRow() async {
    if (_isReadOnly || !mounted) return;
    final result = await showAddSheetRowSheet(
      context,
      space: widget.space,
      currentRowCount: _cubit.state.data.rows.length,
      people: widget.people,
    );
    if (result == null || !mounted) return;
    await _cubit.addRow(
      atPosition: result.atPosition,
      personId: result.personId,
    );
  }

  Future<void> _openEditRow(SheetRow row) async {
    if (_isReadOnly || !mounted) return;
    await _cubit.flushPendingWrites();
    if (!mounted) return;
    SheetRow latestRow = row;
    for (final candidate in _cubit.state.data.rows) {
      if (candidate.id == row.id) {
        latestRow = candidate;
        break;
      }
    }
    final result = await showEditSheetRowSheet(
      context,
      space: widget.space,
      row: latestRow,
      people: widget.people,
    );
    if (result == null || !mounted) return;

    if (result.deleteRequested) {
      await _cubit.deleteRow(latestRow.id);
      return;
    }
    if (result.paymentStatus != latestRow.paymentStatus) {
      await _cubit.setRowPaymentStatus(latestRow.id, result.paymentStatus);
    }
    if (result.personId != latestRow.personId) {
      await _cubit.linkRowPerson(latestRow.id, result.personId);
    }
  }

  int _nextColumnPosition(List<SheetColumn> columns) {
    if (columns.isEmpty) return 0;
    var maxPos = columns.first.position;
    for (final col in columns) {
      if (col.position > maxPos) {
        maxPos = col.position;
      }
    }
    return maxPos + 1;
  }

  Future<void> _openAddColumn() async {
    if (_isReadOnly || !mounted) return;
    final columns = _cubit.state.data.columns;
    final result = await showSheetColumnSheet(
      context,
      space: widget.space,
      existingColumns: columns,
      nextPosition: _nextColumnPosition(columns),
    );
    if (result?.savedColumn == null || !mounted) return;
    await _cubit.addColumn(result!.savedColumn!);
  }

  Future<void> _openEditColumn(SheetColumn column) async {
    if (_isReadOnly || !mounted) return;
    final columns = _cubit.state.data.columns;
    final result = await showSheetColumnSheet(
      context,
      space: widget.space,
      existing: column,
      existingColumns: columns,
      nextPosition: _nextColumnPosition(columns),
    );
    if (result == null || !mounted) return;
    if (result.deleted) {
      await _cubit.deleteColumn(column.id);
    } else if (result.savedColumn != null) {
      await _cubit.updateColumn(result.savedColumn!);
    }
  }

  @override
  Widget build(BuildContext context) {
    return BlocProvider<SheetCubit>.value(
      value: _cubit,
      child: BlocSelector<SheetCubit, SheetState, int>(
        selector: (state) => state.pendingWriteCount,
        builder: (context, pendingWriteCount) => PopScope(
          canPop: pendingWriteCount == 0 || _isPoppingAfterFlush,
          onPopInvokedWithResult: (didPop, _) {
            if (didPop || _isPoppingAfterFlush) return;
            _isPoppingAfterFlush = true;
            unawaited(() async {
              await _cubit.flushPendingWrites();
              if (!context.mounted) return;
              Navigator.of(context).pop();
            }());
          },
          child: BlocListener<SheetCubit, SheetState>(
          listenWhen: (previous, current) =>
              previous.effectVersion != current.effectVersion &&
              current.effectMessage != null,
          listener: (context, state) {
            final message = state.effectMessage;
            if (message != null) {
              _showSnackBar(message);
            }
          },
          child: BlocBuilder<SheetCubit, SheetState>(
            buildWhen: (previous, current) =>
                previous.status != current.status ||
                previous.data != current.data ||
                previous.totals != current.totals ||
                previous.poolSpentMinor != current.poolSpentMinor ||
                previous.poolAddedMinor != current.poolAddedMinor ||
                previous.searchQuery != current.searchQuery ||
                previous.statusFilter != current.statusFilter ||
                previous.sortColumnId != current.sortColumnId ||
                previous.sortAscending != current.sortAscending ||
                previous.errorMessage != current.errorMessage,
            builder: (context, state) {
              if (state.status == SheetLoadStatus.initial ||
                  state.status == SheetLoadStatus.loading) {
                return const Center(child: CircularProgressIndicator());
              }

              final hasSheetContent =
                  state.data.columns.isNotEmpty || state.data.rows.isNotEmpty;

              if (state.status == SheetLoadStatus.failure && !hasSheetContent) {
                return ErrorRecoveryView(
                  title: 'Could not load sheet',
                  message: state.errorMessage,
                  onRetry: () => unawaited(_cubit.retry()),
                );
              }

              final visibleRows = state.visibleRows(
                peopleById: widget.peopleById,
                currencyCode: widget.space.currencyCode,
              );

              return ListView(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  AppSpacing.md,
                  AppSpacing.lg,
                  96,
                ),
                children: [
                  SheetSummaryCard(
                    space: widget.space,
                    totals: state.totals,
                    poolSpentMinor: state.poolSpentMinor,
                    poolAddedMinor: state.poolAddedMinor,
                    trimZeroDecimals: widget.trimZeroDecimals,
                    onCopySummary: () => unawaited(_copySummary(state)),
                    onAddPoolExpense: widget.onAddPoolExpense,
                  ),
                  if (state.status == SheetLoadStatus.failure &&
                      state.errorMessage != null) ...[
                    const SizedBox(height: AppSpacing.md),
                    _InlineErrorBanner(
                      message: state.errorMessage!,
                      onRetry: () => unawaited(_cubit.retry()),
                    ),
                  ],
                  if (hasSheetContent) ...[
                    const SizedBox(height: AppSpacing.md),
                    _SheetToolbar(
                      searchController: _searchController,
                      state: state,
                      isLocked: _isReadOnly,
                      onSelectStatus: (status) {
                        unawaited(AppHaptics.selection());
                        _cubit.setStatusFilter(status);
                      },
                      onClearFilters: _clearFilters,
                      onAddRow: () => unawaited(_openAddRow()),
                      onAddColumn: () => unawaited(_openAddColumn()),
                    ),
                  ],
                  const SizedBox(height: AppSpacing.md),
                  if (!hasSheetContent)
                    EmptyStateView(
                      icon: Icons.table_chart_outlined,
                      title: 'No sheet yet',
                      message: _isReadOnly
                          ? (widget.space.isArchived
                              ? 'This space is archived and has no sheet rows.'
                              : 'This space is locked and has no sheet rows.')
                          : 'Track Chanda or upfront group pool contributions in a custom table. Collected totals sync automatically to this space\'s Pool fund.',
                      actionLabel: _isReadOnly
                          ? null
                          : 'Create default sheet',
                      onAction: _isReadOnly
                          ? null
                          : () => unawaited(_cubit.ensureDefaultSheet()),
                    )
                  else if (visibleRows.isEmpty)
                    EmptyStateView(
                      icon: state.isFilteredOrSorted
                          ? Icons.filter_list_off_rounded
                          : Icons.table_rows_outlined,
                      title: state.isFilteredOrSorted
                          ? 'No matching rows'
                          : 'No rows yet',
                      message: state.isFilteredOrSorted
                          ? 'Try clearing your search or status filter.'
                          : 'Add a row to start recording amounts.',
                      actionLabel: state.isFilteredOrSorted
                          ? 'Clear filters'
                          : (_isReadOnly ? null : 'Add row'),
                      onAction: state.isFilteredOrSorted
                          ? _clearFilters
                          : (_isReadOnly
                              ? null
                              : () => unawaited(_openAddRow())),
                    )
                  else
                    SheetTable(
                      space: widget.space,
                      columns: state.data.columns,
                      rows: visibleRows,
                      peopleById: widget.peopleById,
                      isFilteredOrSorted: state.isFilteredOrSorted,
                      sortColumnId: state.sortColumnId,
                      sortAscending: state.sortAscending,
                      trimZeroDecimals: widget.trimZeroDecimals,
                      onAddColumn: _isReadOnly
                          ? null
                          : () => unawaited(_openAddColumn()),
                      onEditColumn: _isReadOnly
                          ? null
                          : (column) => unawaited(_openEditColumn(column)),
                      onEditRow: _isReadOnly
                          ? null
                          : (row) => unawaited(_openEditRow(row)),
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    ),
  );
}
}

class _SheetToolbar extends StatelessWidget {
  final TextEditingController searchController;
  final SheetState state;
  final bool isLocked;
  final ValueChanged<RowPaymentStatus?> onSelectStatus;
  final VoidCallback onClearFilters;
  final VoidCallback onAddRow;
  final VoidCallback onAddColumn;

  const _SheetToolbar({
    required this.searchController,
    required this.state,
    required this.isLocked,
    required this.onSelectStatus,
    required this.onClearFilters,
    required this.onAddRow,
    required this.onAddColumn,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          key: const ValueKey('sheet_search_field'),
          controller: searchController,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            isDense: true,
            hintText: 'Search rows, names, amounts',
            prefixIcon: Icon(
              Icons.search_rounded,
              size: 18,
              color: palette.inkMuted,
            ),
            suffixIcon: searchController.text.isNotEmpty
                ? IconButton(
                    tooltip: 'Clear search',
                    onPressed: () {
                      searchController.clear();
                    },
                    icon: const Icon(Icons.close_rounded, size: 18),
                  )
                : null,
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.sm,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _FilterChip(
              chipKey: const ValueKey('sheet_filter_all'),
              label: 'All',
              selected: state.statusFilter == null,
              onTap: () => onSelectStatus(null),
            ),
            for (final status in const [
              RowPaymentStatus.paid,
              RowPaymentStatus.partial,
              RowPaymentStatus.unpaid,
            ])
              _FilterChip(
                chipKey: ValueKey('sheet_filter_${status.name}'),
                label: rowPaymentStatusLabel(status),
                selected: state.statusFilter == status,
                onTap: () => onSelectStatus(status),
              ),
            if (state.isFilteredOrSorted)
              ActionChip(
                key: const ValueKey('sheet_filter_clear'),
                avatar: Icon(
                  Icons.close_rounded,
                  size: 14,
                  color: palette.inkSecondary,
                ),
                label: Text(
                  'Clear',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: palette.inkSecondary,
                  ),
                ),
                visualDensity: VisualDensity.compact,
                onPressed: onClearFilters,
              ),
            if (!isLocked) ...[
              ActionChip(
                key: const ValueKey('sheet_add_row_chip'),
                avatar: Icon(
                  Icons.add_rounded,
                  size: 15,
                  color: palette.accent,
                ),
                label: Text(
                  'Add row',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: palette.accent,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                backgroundColor: palette.accentSubtle,
                side: BorderSide(color: palette.accent.withValues(alpha: 0.3)),
                visualDensity: VisualDensity.compact,
                onPressed: onAddRow,
              ),
              ActionChip(
                key: const ValueKey('sheet_add_column_chip'),
                avatar: Icon(
                  Icons.view_column_outlined,
                  size: 15,
                  color: palette.inkSecondary,
                ),
                label: Text(
                  'Add column',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: palette.inkSecondary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                visualDensity: VisualDensity.compact,
                onPressed: onAddColumn,
              ),
            ],
          ],
        ),
      ],
    );
  }
}

class _FilterChip extends StatelessWidget {
  final Key chipKey;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _FilterChip({
    required this.chipKey,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);

    return ChoiceChip(
      key: chipKey,
      label: Text(label),
      selected: selected,
      selectedColor: palette.accentSubtle,
      backgroundColor: palette.surface,
      side: BorderSide(color: selected ? palette.accent : palette.hairline),
      labelStyle: theme.textTheme.labelMedium?.copyWith(
        color: selected ? palette.accent : palette.inkSecondary,
        fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
      ),
      visualDensity: VisualDensity.compact,
      onSelected: (_) => onTap(),
    );
  }
}

class _InlineErrorBanner extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;

  const _InlineErrorBanner({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);

    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: palette.outflowSubtle,
        borderRadius: AppRadii.smBorder,
        border: Border.all(color: palette.outflow.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          Icon(
            Icons.error_outline_rounded,
            size: 16,
            color: palette.outflow,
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
          TextButton(
            onPressed: onRetry,
            child: const Text('Retry'),
          ),
        ],
      ),
    );
  }
}
