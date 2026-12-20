import 'dart:async';

import 'package:collections/core/domain/exceptions.dart';
import 'package:collections/core/domain/expression_parser.dart';
import 'package:collections/core/domain/money.dart';
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/repositories/sheet_repository.dart';
import 'package:collections/core/repositories/transaction_repository.dart';
import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

/// Builds the canonical O(1) lookup key for a cell in [SheetState.cellsByKey].
String sheetCellKey(String rowId, String columnId) => '$rowId::$columnId';

/// Formats a [DateTime] as a human-readable, lexicographically sortable
/// `YYYY-MM-DD` string for [SheetColumnType.date] cells.
String formatSheetDateIso(DateTime date) {
  final year = date.year.toString().padLeft(4, '0');
  final month = date.month.toString().padLeft(2, '0');
  final day = date.day.toString().padLeft(2, '0');
  return '$year-$month-$day';
}

/// Parses a `YYYY-MM-DD` string stored in a [SheetColumnType.date] cell,
/// returning `null` if [raw] is empty or not a valid calendar date.
DateTime? parseSheetDateIso(String? raw) {
  if (raw == null) return null;
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(trimmed);
  if (match == null) return null;
  final year = int.tryParse(match.group(1)!);
  final month = int.tryParse(match.group(2)!);
  final day = int.tryParse(match.group(3)!);
  if (year == null || month == null || day == null) return null;
  if (month < 1 || month > 12 || day < 1 || day > 31) return null;
  final parsed = DateTime(year, month, day);
  if (parsed.year != year || parsed.month != month || parsed.day != day) {
    return null;
  }
  return parsed;
}

/// Loading lifecycle for [SheetCubit].
enum SheetLoadStatus { initial, loading, ready, failure }

const Object _unset = Object();

/// Immutable UI state for a space's collection sheet.
class SheetState extends Equatable {
  final SheetLoadStatus status;
  final SheetData data;
  final SheetTotals totals;
  final Map<String, SheetCell> cellsByKey;
  final int poolSpentMinor;
  final int poolAddedMinor;
  final String searchQuery;
  final RowPaymentStatus? statusFilter;
  final String? sortColumnId;
  final bool sortAscending;
  final Set<String> pulsingRowIds;
  final int pendingWriteCount;
  final String? errorMessage;
  final int effectVersion;
  final String? effectMessage;

  const SheetState({
    this.status = SheetLoadStatus.initial,
    this.data = const SheetData(),
    this.totals = SheetTotals.empty,
    this.cellsByKey = const {},
    this.poolSpentMinor = 0,
    this.poolAddedMinor = 0,
    this.searchQuery = '',
    this.statusFilter,
    this.sortColumnId,
    this.sortAscending = true,
    this.pulsingRowIds = const {},
    this.pendingWriteCount = 0,
    this.errorMessage,
    this.effectVersion = 0,
    this.effectMessage,
  });

  /// Returns `true` when any search query, status filter, or sort is active.
  bool get isFilteredOrSorted =>
      searchQuery.trim().isNotEmpty ||
      statusFilter != null ||
      sortColumnId != null;

  /// O(1) lookup for the cell at ([rowId], [columnId]).
  SheetCell? cellFor(String rowId, String columnId) =>
      cellsByKey[sheetCellKey(rowId, columnId)];

  /// Returns [data.rows] filtered by [statusFilter] and [searchQuery], and
  /// sorted by [sortColumnId] when set (null values always sort last).
  List<SheetRow> visibleRows({
    required Map<String, Person> peopleById,
    String currencyCode = 'INR',
  }) {
    final query = searchQuery.trim().toLowerCase();
    final filtered = <SheetRow>[];

    for (final row in data.rows) {
      if (statusFilter != null && row.paymentStatus != statusFilter) {
        continue;
      }
      if (query.isNotEmpty &&
          !_rowMatchesQuery(
            row: row,
            query: query,
            peopleById: peopleById,
            currencyCode: currencyCode,
          )) {
        continue;
      }
      filtered.add(row);
    }

    final sortId = sortColumnId;
    if (sortId == null) {
      return filtered;
    }

    SheetColumn? sortColumn;
    for (final column in data.columns) {
      if (column.id == sortId) {
        sortColumn = column;
        break;
      }
    }
    if (sortColumn == null) {
      return filtered;
    }

    final activeColumn = sortColumn;
    filtered.sort((a, b) {
      final comparison = _compareRowsByColumn(a, b, activeColumn);
      if (comparison != 0) {
        return comparison;
      }
      return a.position.compareTo(b.position);
    });
    return filtered;
  }

  bool _rowMatchesQuery({
    required SheetRow row,
    required String query,
    required Map<String, Person> peopleById,
    required String currencyCode,
  }) {
    if (row.position.toString().contains(query)) {
      return true;
    }

    final personName = row.personId == null
        ? null
        : peopleById[row.personId]?.name;
    if (personName != null && personName.toLowerCase().contains(query)) {
      return true;
    }

    for (final column in data.columns) {
      final cell = cellFor(row.id, column.id);
      if (cell == null) continue;

      switch (column.type) {
        case SheetColumnType.text:
        case SheetColumnType.select:
        case SheetColumnType.date:
          final text = cell.valueText;
          if (text != null && text.toLowerCase().contains(query)) {
            return true;
          }
        case SheetColumnType.currency:
          final minor = cell.valueMinor;
          if (minor != null) {
            final formatted = Money(minor, currencyCode)
                .format(trimZeroDecimals: true)
                .toLowerCase();
            if (formatted.contains(query)) {
              return true;
            }
            final digits = CurrencyInfo.of(currencyCode).decimalDigits;
            final majorString = _formatMajorForSearch(minor, digits);
            if (majorString.contains(query)) {
              return true;
            }
          }
        case SheetColumnType.number:
          final number = cell.valueNumber;
          if (number != null) {
            final formatted = number == number.truncateToDouble()
                ? number.toInt().toString()
                : number.toString();
            if (formatted.toLowerCase().contains(query)) {
              return true;
            }
          }
        case SheetColumnType.boolean:
          final booleanValue = cell.valueBool;
          if (booleanValue != null) {
            final labels =
                booleanValue ? const ['yes', 'true'] : const ['no', 'false'];
            for (final label in labels) {
              if (label.contains(query)) {
                return true;
              }
            }
          }
        case SheetColumnType.serial:
          break;
      }
    }

    return false;
  }

  int _compareRowsByColumn(SheetRow a, SheetRow b, SheetColumn column) {
    if (column.type == SheetColumnType.serial) {
      final cmp = a.position.compareTo(b.position);
      return sortAscending ? cmp : -cmp;
    }

    final cellA = cellFor(a.id, column.id);
    final cellB = cellFor(b.id, column.id);

    final rawCmp = switch (column.type) {
      SheetColumnType.serial => a.position.compareTo(b.position),
      SheetColumnType.text ||
      SheetColumnType.select =>
        _compareNullable<String>(
          _nonEmptyLower(cellA?.valueText),
          _nonEmptyLower(cellB?.valueText),
          (x, y) => x.compareTo(y),
        ),
      SheetColumnType.date =>
        _compareNullable<String>(
          _nonEmptyTrimmed(cellA?.valueText),
          _nonEmptyTrimmed(cellB?.valueText),
          (x, y) => x.compareTo(y),
        ),
      SheetColumnType.number =>
        _compareNullable<double>(
          cellA?.valueNumber,
          cellB?.valueNumber,
          (x, y) => x.compareTo(y),
        ),
      SheetColumnType.currency =>
        _compareNullable<int>(
          cellA?.valueMinor,
          cellB?.valueMinor,
          (x, y) => x.compareTo(y),
        ),
      SheetColumnType.boolean =>
        _compareNullable<bool>(
          cellA?.valueBool,
          cellB?.valueBool,
          (x, y) => (x ? 1 : 0).compareTo(y ? 1 : 0),
        ),
    };

    if (rawCmp == null) return 0;
    return rawCmp;
  }

  /// Compares two nullable values placing `null` last regardless of sort order.
  int? _compareNullable<T>(
    T? a,
    T? b,
    int Function(T x, T y) compare,
  ) {
    if (a == null && b == null) return null;
    if (a == null) return 1;
    if (b == null) return -1;
    final cmp = compare(a, b);
    return sortAscending ? cmp : -cmp;
  }

  static String? _nonEmptyTrimmed(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  static String? _nonEmptyLower(String? raw) =>
      _nonEmptyTrimmed(raw)?.toLowerCase();

  static String _formatMajorForSearch(int minor, int decimalDigits) {
    if (decimalDigits <= 0) {
      return minor.toString();
    }
    var scale = 1;
    for (var i = 0; i < decimalDigits; i++) {
      scale *= 10;
    }
    if (minor % scale == 0) {
      return (minor ~/ scale).toString();
    }
    return (minor / scale).toStringAsFixed(decimalDigits);
  }

  SheetState copyWith({
    SheetLoadStatus? status,
    SheetData? data,
    SheetTotals? totals,
    Map<String, SheetCell>? cellsByKey,
    int? poolSpentMinor,
    int? poolAddedMinor,
    String? searchQuery,
    Object? statusFilter = _unset,
    Object? sortColumnId = _unset,
    bool? sortAscending,
    Set<String>? pulsingRowIds,
    int? pendingWriteCount,
    Object? errorMessage = _unset,
    int? effectVersion,
    Object? effectMessage = _unset,
  }) {
    return SheetState(
      status: status ?? this.status,
      data: data ?? this.data,
      totals: totals ?? this.totals,
      cellsByKey: cellsByKey ?? this.cellsByKey,
      poolSpentMinor: poolSpentMinor ?? this.poolSpentMinor,
      poolAddedMinor: poolAddedMinor ?? this.poolAddedMinor,
      searchQuery: searchQuery ?? this.searchQuery,
      statusFilter: identical(statusFilter, _unset)
          ? this.statusFilter
          : statusFilter as RowPaymentStatus?,
      sortColumnId: identical(sortColumnId, _unset)
          ? this.sortColumnId
          : sortColumnId as String?,
      sortAscending: sortAscending ?? this.sortAscending,
      pulsingRowIds: pulsingRowIds ?? this.pulsingRowIds,
      pendingWriteCount: pendingWriteCount ?? this.pendingWriteCount,
      errorMessage: identical(errorMessage, _unset)
          ? this.errorMessage
          : errorMessage as String?,
      effectVersion: effectVersion ?? this.effectVersion,
      effectMessage: identical(effectMessage, _unset)
          ? this.effectMessage
          : effectMessage as String?,
    );
  }

  @override
  List<Object?> get props => [
    status,
    data,
    totals,
    cellsByKey,
    poolSpentMinor,
    poolAddedMinor,
    searchQuery,
    statusFilter,
    sortColumnId,
    sortAscending,
    pulsingRowIds,
    pendingWriteCount,
    errorMessage,
    effectVersion,
    effectMessage,
  ];
}

class _PendingCellEdit {
  final String rowId;
  final String columnId;
  final SheetColumn column;
  final String rawValue;

  const _PendingCellEdit({
    required this.rowId,
    required this.columnId,
    required this.column,
    required this.rawValue,
  });
}

/// Reactive controller for a space's spreadsheet-style collection sheet.
///
/// Uses a single-layer per-cell debounce for free-text/number/currency edits,
/// immediate writes for boolean/date/select controls, and flushes all queued
/// edits before structural mutations and on [close].
class SheetCubit extends Cubit<SheetState> {
  static const String _sheetStreamKey = 'sheet';
  static const String _totalsStreamKey = 'totals';
  static const String _transactionsStreamKey = 'transactions';
  static const Duration _pulseDuration = Duration(milliseconds: 450);

  final String spaceId;
  final SheetRepository _sheetRepo;
  final TransactionRepository _transactionRepo;
  final Duration _debounceDuration;

  String _currencyCode;
  int? _perMemberTargetMinor;

  StreamSubscription<SheetData>? _sheetSub;
  StreamSubscription<SheetTotals>? _totalsSub;
  StreamSubscription<List<TransactionWithDetails>>? _txSub;

  final Map<String, String> _streamErrors = {};
  final Map<String, _PendingCellEdit> _pendingEdits = {};
  final Map<String, Timer> _debounceTimers = {};
  final Map<String, Timer> _pulseTimers = {};
  Future<void>? _writeTail;
  final Map<String, int?> _recentMinorOverrides = {};
  final Map<String, RowPaymentStatus> _recentStatusOverrides = {};
  final Set<String> _failedCellKeys = <String>{};
  bool _loadedSheet = false;
  bool _loadedTotals = false;
  bool _loadedTransactions = false;
  bool _creatingDefaultSheet = false;
  bool _closing = false;

  SheetCubit({
    required this.spaceId,
    required String currencyCode,
    int? perMemberTargetMinor,
    required SheetRepository sheetRepo,
    required TransactionRepository transactionRepo,
    Duration debounceDuration = const Duration(milliseconds: 250),
  }) : _currencyCode = currencyCode,
       _perMemberTargetMinor = perMemberTargetMinor,
       _sheetRepo = sheetRepo,
       _transactionRepo = transactionRepo,
       _debounceDuration = debounceDuration,
       super(const SheetState(status: SheetLoadStatus.loading)) {
    _subscribe();
  }

  String get currencyCode => _currencyCode;
  int? get perMemberTargetMinor => _perMemberTargetMinor;

  /// Keeps currency precision and auto-status target in sync when the parent
  /// [Space] changes without recreating the cubit.
  void updateSpaceConfig({
    required String currencyCode,
    int? perMemberTargetMinor,
  }) {
    final targetChanged = _perMemberTargetMinor != perMemberTargetMinor;
    _currencyCode = currencyCode;
    _perMemberTargetMinor = perMemberTargetMinor;
    if (targetChanged && !_closing && !isClosed) {
      _enqueueRecalculatePaymentStatuses();
    }
  }

  void _enqueueRecalculatePaymentStatuses() {
    _recentStatusOverrides.clear();
    unawaited(
      _enqueueSerializedWrite(() async {
        try {
          await _sheetRepo.recalculatePaymentStatuses(
            spaceId,
            perMemberTargetMinor: _perMemberTargetMinor,
          );
        } on SpaceLockedException {
          // Skip silent recalculation for locked spaces.
        } catch (_) {
          // Skip background recalculation errors.
        }
      }),
    );
  }

  void _subscribe() {
    _sheetSub = _sheetRepo.watchSheet(spaceId).listen(
      (data) {
        if (_closing || isClosed) return;
        _loadedSheet = true;
        _streamErrors.remove(_sheetStreamKey);
        final cellsByKey = Map<String, SheetCell>.unmodifiable({
          for (final cell in data.cells)
            sheetCellKey(cell.rowId, cell.columnId): cell,
        });
        _recentMinorOverrides.removeWhere(
          (key, expectedMinor) =>
              !_pendingEdits.containsKey(key) &&
              cellsByKey[key]?.valueMinor == expectedMinor,
        );
        final rowsById = {for (final row in data.rows) row.id: row};
        _recentStatusOverrides.removeWhere(
          (rowId, expectedStatus) =>
              rowsById[rowId]?.paymentStatus == expectedStatus,
        );
        _emitStreamState(
          state.copyWith(data: data, cellsByKey: cellsByKey),
        );
      },
      onError: (Object error, StackTrace _) =>
          _onStreamError(_sheetStreamKey, 'Could not load sheet.'),
    );

    _totalsSub = _sheetRepo.watchSheetTotals(spaceId).listen(
      (totals) {
        if (_closing || isClosed) return;
        _loadedTotals = true;
        _streamErrors.remove(_totalsStreamKey);
        _emitStreamState(state.copyWith(totals: totals));
      },
      onError: (Object error, StackTrace _) =>
          _onStreamError(_totalsStreamKey, 'Could not load sheet totals.'),
    );

    _txSub = _transactionRepo.watchSpaceTransactions(spaceId).listen(
      (transactions) {
        if (_closing || isClosed) return;
        _loadedTransactions = true;
        _streamErrors.remove(_transactionsStreamKey);
        var poolSpent = 0;
        var poolAdded = 0;
        for (final details in transactions) {
          final tx = details.transaction;
          if (tx.type == TransactionType.poolOut) {
            poolSpent += tx.amountMinor;
          } else if (tx.type == TransactionType.poolIn) {
            poolAdded += tx.amountMinor;
          }
        }
        _emitStreamState(
          state.copyWith(
            poolSpentMinor: poolSpent,
            poolAddedMinor: poolAdded,
          ),
        );
      },
      onError: (Object error, StackTrace _) =>
          _onStreamError(
            _transactionsStreamKey,
            'Could not load pool transactions.',
          ),
    );
  }

  /// Whether the sheet, totals, and transactions streams have each emitted at
  /// least once.
  bool get allStreamsLoaded =>
      _loadedSheet && _loadedTotals && _loadedTransactions;

  void _emitStreamState(SheetState next) {
    if (_streamErrors.isNotEmpty) {
      emit(
        next.copyWith(
          status: SheetLoadStatus.failure,
          errorMessage: _streamErrors.values.first,
        ),
      );
    } else if (_loadedSheet) {
      emit(
        next.copyWith(
          status: SheetLoadStatus.ready,
          errorMessage: null,
        ),
      );
    } else {
      emit(
        next.copyWith(
          status: SheetLoadStatus.loading,
          errorMessage: null,
        ),
      );
    }
  }

  void _onStreamError(String streamKey, String message) {
    if (_closing || isClosed) return;
    _streamErrors[streamKey] = message;
    emit(
      state.copyWith(
        status: SheetLoadStatus.failure,
        errorMessage: _streamErrors.values.first,
      ),
    );
  }

  /// Re-subscribes all reactive streams without clearing existing data.
  Future<void> retry() async {
    await _cancelSubscriptions();
    if (_closing || isClosed) return;
    _streamErrors.clear();
    emit(state.copyWith(errorMessage: null));
    _subscribe();
  }

  /// Queues a debounced edit for a text, number, or currency cell.
  ///
  /// Rapid calls for the same cell reset that cell's timer so only the final
  /// value is persisted. Empty or whitespace-only values always persist `null`.
  void scheduleTextCellEdit({
    required String rowId,
    required String columnId,
    required SheetColumn column,
    required String rawValue,
  }) {
    if (_closing || isClosed) return;
    final key = sheetCellKey(rowId, columnId);
    _debounceTimers.remove(key)?.cancel();
    _failedCellKeys.remove(key);
    _pendingEdits[key] = _PendingCellEdit(
      rowId: rowId,
      columnId: columnId,
      column: column,
      rawValue: rawValue,
    );
    _emitPendingCount();
    _debounceTimers[key] = Timer(
      _debounceDuration,
      () => unawaited(_commitPendingKey(key)),
    );
  }

  /// Immediately cancels all pending timers and awaits every queued write.
  Future<void> flushPendingWrites() async {
    while (_pendingEdits.isNotEmpty ||
        _debounceTimers.isNotEmpty ||
        _writeTail != null) {
      for (final timer in _debounceTimers.values) {
        timer.cancel();
      }
      _debounceTimers.clear();

      final snapshot = _pendingEdits.values.toList(growable: false);
      _pendingEdits.clear();
      if (snapshot.isNotEmpty) {
        _emitPendingCount();
      }

      for (final edit in snapshot) {
        _enqueueSerializedWrite(() => _runPersistTextEdit(edit));
      }

      final tail = _writeTail;
      if (tail != null) {
        await tail;
      }
    }
  }

  /// Immediately flushes any queued edit for the cell at ([rowId], [columnId]).
  ///
  /// Returns `true` when there was no pending edit or the edit persisted
  /// cleanly, and `false` if validation or persistence failed.
  Future<bool> flushCell(String rowId, String columnId) async {
    final key = sheetCellKey(rowId, columnId);
    _debounceTimers.remove(key)?.cancel();
    _failedCellKeys.remove(key);
    final edit = _pendingEdits.remove(key);
    if (edit == null) {
      final tail = _writeTail;
      if (tail != null) {
        await tail;
      }
      return !_failedCellKeys.contains(key);
    }
    _emitPendingCount();
    return _enqueueSerializedWrite(() => _runPersistTextEdit(edit));
  }

  Future<void> _commitPendingKey(String key) async {
    _debounceTimers.remove(key)?.cancel();
    final edit = _pendingEdits.remove(key);
    if (edit == null) return;
    _emitPendingCount();
    await _enqueueSerializedWrite(() => _runPersistTextEdit(edit));
  }

  Future<T> _enqueueSerializedWrite<T>(Future<T> Function() action) {
    final prev = _writeTail;
    final next = prev == null ? action() : prev.then((_) => action());
    final tracked = next.then<void>(
      (_) {},
      onError: (Object _, StackTrace __) {},
    );
    _writeTail = tracked;
    tracked.whenComplete(() {
      if (identical(_writeTail, tracked)) {
        _writeTail = null;
      }
    });
    return next;
  }

  Future<bool> _runPersistTextEdit(_PendingCellEdit edit) async {
    final key = sheetCellKey(edit.rowId, edit.columnId);
    final trimmed = edit.rawValue.trim();

    try {
      switch (edit.column.type) {
        case SheetColumnType.currency:
          int? valueMinor;
          if (trimmed.isNotEmpty) {
            final digits = CurrencyInfo.of(_currencyCode).decimalDigits;
            valueMinor = ExpressionParser.evaluateToMinor(
              trimmed,
              decimalDigits: digits,
            );
            if (valueMinor == null) {
              _failedCellKeys.add(key);
              _emitEffect('Enter a valid amount.');
              return false;
            }
            if (valueMinor < 0) {
              _failedCellKeys.add(key);
              _emitEffect('Amount cannot be negative.');
              return false;
            }
          }
          await _sheetRepo.upsertCell(
            rowId: edit.rowId,
            columnId: edit.columnId,
            valueMinor: valueMinor,
          );
          _recentMinorOverrides[key] = valueMinor;
          if (edit.column.isSummed) {
            await _autoUpdateRowPaymentStatus(
              rowId: edit.rowId,
              changedColumnId: edit.columnId,
              newMinor: valueMinor,
            );
          }
          _failedCellKeys.remove(key);
          return true;
        case SheetColumnType.number:
          double? valueNumber;
          if (trimmed.isNotEmpty) {
            valueNumber = ExpressionParser.evaluate(trimmed);
            if (valueNumber == null) {
              _failedCellKeys.add(key);
              _emitEffect('Enter a valid number.');
              return false;
            }
          }
          await _sheetRepo.upsertCell(
            rowId: edit.rowId,
            columnId: edit.columnId,
            valueNumber: valueNumber,
          );
          _failedCellKeys.remove(key);
          return true;
        case SheetColumnType.text:
        case SheetColumnType.select:
          await _sheetRepo.upsertCell(
            rowId: edit.rowId,
            columnId: edit.columnId,
            valueText: trimmed.isEmpty ? null : trimmed,
          );
          _failedCellKeys.remove(key);
          return true;
        case SheetColumnType.date:
          if (trimmed.isNotEmpty && parseSheetDateIso(trimmed) == null) {
            _failedCellKeys.add(key);
            _emitEffect('Enter a valid date.');
            return false;
          }
          await _sheetRepo.upsertCell(
            rowId: edit.rowId,
            columnId: edit.columnId,
            valueText: trimmed.isEmpty ? null : trimmed,
          );
          _failedCellKeys.remove(key);
          return true;
        case SheetColumnType.boolean:
        case SheetColumnType.serial:
          _failedCellKeys.remove(key);
          return true;
      }
    } on SpaceLockedException catch (error) {
      _failedCellKeys.add(key);
      _emitEffect(error.message);
      return false;
    } on DomainValidationException catch (error) {
      _failedCellKeys.add(key);
      _emitEffect(error.message);
      return false;
    } catch (_) {
      _failedCellKeys.add(key);
      _emitEffect('Could not save cell.');
      return false;
    }
  }

  Future<void> _autoUpdateRowPaymentStatus({
    required String rowId,
    required String changedColumnId,
    required int? newMinor,
  }) async {
    SheetRow? row;
    for (final candidate in state.data.rows) {
      if (candidate.id == rowId) {
        row = candidate;
        break;
      }
    }
    if (row == null) return;

    var summedMinor = 0;
    for (final column in state.data.columns) {
      if (!column.isSummed || column.type != SheetColumnType.currency) {
        continue;
      }
      if (column.id == changedColumnId) {
        summedMinor += newMinor ?? 0;
      } else {
        final key = sheetCellKey(rowId, column.id);
        final minor = _recentMinorOverrides.containsKey(key)
            ? _recentMinorOverrides[key]
            : state.cellFor(rowId, column.id)?.valueMinor;
        summedMinor += minor ?? 0;
      }
    }

    final currentStatus = _recentStatusOverrides[rowId] ?? row.paymentStatus;
    final RowPaymentStatus nextStatus;
    final target = _perMemberTargetMinor;
    if (target != null && target > 0) {
      if (summedMinor <= 0) {
        nextStatus = RowPaymentStatus.unpaid;
      } else if (summedMinor >= target) {
        nextStatus = RowPaymentStatus.paid;
      } else {
        nextStatus = RowPaymentStatus.partial;
      }
    } else {
      if (summedMinor > 0 && currentStatus == RowPaymentStatus.unpaid) {
        nextStatus = RowPaymentStatus.paid;
      } else if (summedMinor <= 0 &&
          currentStatus != RowPaymentStatus.unpaid) {
        nextStatus = RowPaymentStatus.unpaid;
      } else {
        nextStatus = currentStatus;
      }
    }

    if (nextStatus != currentStatus) {
      await _sheetRepo.setRowPaymentStatus(rowId, nextStatus);
      _recentStatusOverrides[rowId] = nextStatus;
    }
  }

  /// Immediately updates a boolean cell and triggers a brief row tint pulse.
  Future<void> toggleBooleanCell({
    required String rowId,
    required String columnId,
    required bool value,
  }) async {
    _cancelPendingForCell(rowId, columnId);
    await _enqueueSerializedWrite(() async {
      try {
        await _sheetRepo.upsertCell(
          rowId: rowId,
          columnId: columnId,
          valueBool: value,
        );
        _pulseRow(rowId);
      } on SpaceLockedException catch (error) {
        _emitEffect(error.message);
      } on DomainValidationException catch (error) {
        _emitEffect(error.message);
      } catch (_) {
        _emitEffect('Could not update cell.');
      }
    });
  }

  /// Immediately persists a date cell as `YYYY-MM-DD` in `valueText`
  /// (or clears it when [epochMs] is `null`).
  Future<void> setDateCell({
    required String rowId,
    required String columnId,
    required int? epochMs,
  }) async {
    _cancelPendingForCell(rowId, columnId);
    final valueText = epochMs == null
        ? null
        : formatSheetDateIso(DateTime.fromMillisecondsSinceEpoch(epochMs));
    await _enqueueSerializedWrite(() async {
      try {
        await _sheetRepo.upsertCell(
          rowId: rowId,
          columnId: columnId,
          valueText: valueText,
        );
      } on SpaceLockedException catch (error) {
        _emitEffect(error.message);
      } on DomainValidationException catch (error) {
        _emitEffect(error.message);
      } catch (_) {
        _emitEffect('Could not update date.');
      }
    });
  }

  /// Immediately persists a select option in `valueText` (clearing on `null`
  /// or empty string).
  Future<void> setSelectCell({
    required String rowId,
    required String columnId,
    required String? option,
  }) async {
    _cancelPendingForCell(rowId, columnId);
    final valueText = (option == null || option.isEmpty) ? null : option;
    await _enqueueSerializedWrite(() async {
      try {
        await _sheetRepo.upsertCell(
          rowId: rowId,
          columnId: columnId,
          valueText: valueText,
        );
      } on SpaceLockedException catch (error) {
        _emitEffect(error.message);
      } on DomainValidationException catch (error) {
        _emitEffect(error.message);
      } catch (_) {
        _emitEffect('Could not update option.');
      }
    });
  }

  /// Adds a row after flushing pending edits.
  Future<bool> addRow({int? atPosition, String? personId}) async {
    await flushPendingWrites();
    return _runMutation(
      () => _sheetRepo.addRow(
        spaceId,
        atPosition: atPosition,
        personId: personId,
      ),
      fallbackMessage: 'Could not add row.',
    );
  }

  /// Deletes [rowId], discarding queued edits targeting that row and flushing
  /// all other queued edits first.
  Future<bool> deleteRow(String rowId) async {
    _cancelPendingMatching((edit) => edit.rowId == rowId);
    await flushPendingWrites();
    _recentMinorOverrides.removeWhere((key, _) => key.startsWith('$rowId::'));
    _failedCellKeys.removeWhere((key) => key.startsWith('$rowId::'));
    _recentStatusOverrides.remove(rowId);
    return _runMutation(
      () => _sheetRepo.deleteRow(rowId),
      fallbackMessage: 'Could not delete row.',
    );
  }

  /// Reorders rows using `onReorderItem` semantics (`removeAt(oldIndex)` then
  /// `insert(newIndex, moved)`) after flushing pending edits.
  Future<bool> reorderRows(int oldIndex, int newIndex) async {
    if (oldIndex == newIndex) return true;
    await flushPendingWrites();
    final orderedIds = [for (final row in state.data.rows) row.id];
    if (oldIndex < 0 || oldIndex >= orderedIds.length) {
      return false;
    }
    final moved = orderedIds.removeAt(oldIndex);
    final targetIndex = newIndex.clamp(0, orderedIds.length);
    orderedIds.insert(targetIndex, moved);
    return _runMutation(
      () => _sheetRepo.reorderRows(spaceId, orderedIds),
      fallbackMessage: 'Could not reorder rows.',
    );
  }

  /// Updates a row's payment status and triggers a brief row tint pulse.
  Future<bool> setRowPaymentStatus(
    String rowId,
    RowPaymentStatus status,
  ) async {
    final succeeded = await _runMutation(
      () => _sheetRepo.setRowPaymentStatus(rowId, status),
      fallbackMessage: 'Could not update payment status.',
    );
    if (succeeded) {
      _recentStatusOverrides[rowId] = status;
      _pulseRow(rowId);
    }
    return succeeded;
  }

  /// Links or unlinks a person from [rowId].
  Future<bool> linkRowPerson(String rowId, String? personId) {
    return _runMutation(
      () => _sheetRepo.linkRowPerson(rowId, personId),
      fallbackMessage: 'Could not update linked person.',
    );
  }

  /// Adds a column after flushing pending edits.
  Future<bool> addColumn(SheetColumn column) async {
    await flushPendingWrites();
    return _runMutation(
      () => _sheetRepo.addColumn(column),
      fallbackMessage: 'Could not add column.',
    );
  }

  /// Updates an existing column after flushing pending edits.
  Future<bool> updateColumn(SheetColumn column) async {
    await flushPendingWrites();
    SheetColumn? previous;
    for (final candidate in state.data.columns) {
      if (candidate.id == column.id) {
        previous = candidate;
        break;
      }
    }
    final succeeded = await _runMutation(
      () => _sheetRepo.updateColumn(column),
      fallbackMessage: 'Could not update column.',
    );
    if (succeeded && previous != null && previous.type != column.type) {
      _recentMinorOverrides
          .removeWhere((k, _) => k.endsWith('::${column.id}'));
      _failedCellKeys.removeWhere((k) => k.endsWith('::${column.id}'));
    }
    if (succeeded &&
        previous != null &&
        (previous.isSummed != column.isSummed ||
            previous.type != column.type)) {
      _enqueueRecalculatePaymentStatuses();
    }
    return succeeded;
  }

  /// Deletes [columnId], discarding queued edits targeting that column and
  /// flushing remaining edits first.
  Future<bool> deleteColumn(String columnId) async {
    _cancelPendingMatching((edit) => edit.columnId == columnId);
    await flushPendingWrites();
    SheetColumn? deletedColumn;
    for (final candidate in state.data.columns) {
      if (candidate.id == columnId) {
        deletedColumn = candidate;
        break;
      }
    }
    _recentMinorOverrides.removeWhere((key, _) => key.endsWith('::$columnId'));
    _failedCellKeys.removeWhere((key) => key.endsWith('::$columnId'));
    final succeeded = await _runMutation(
      () => _sheetRepo.deleteColumn(columnId),
      fallbackMessage: 'Could not delete column.',
    );
    if (succeeded &&
        deletedColumn != null &&
        deletedColumn.type == SheetColumnType.currency &&
        deletedColumn.isSummed) {
      _enqueueRecalculatePaymentStatuses();
    }
    return succeeded;
  }

  /// Reorders columns after flushing pending edits.
  Future<bool> reorderColumns(List<String> columnIds) async {
    await flushPendingWrites();
    return _runMutation(
      () => _sheetRepo.reorderColumns(spaceId, columnIds),
      fallbackMessage: 'Could not reorder columns.',
    );
  }

  /// Creates default columns and [rowCount] rows when the sheet is empty.
  Future<void> ensureDefaultSheet({int rowCount = 5}) async {
    if (_creatingDefaultSheet) return;
    if (state.data.columns.isNotEmpty || state.data.rows.isNotEmpty) {
      return;
    }
    _creatingDefaultSheet = true;
    try {
      await _runMutation(
        () =>
            _sheetRepo.createDefaultColumnsAndRows(spaceId, rowCount: rowCount),
        fallbackMessage: 'Could not initialize sheet.',
      );
    } finally {
      _creatingDefaultSheet = false;
    }
  }

  void setSearchQuery(String query) {
    if (state.searchQuery == query) return;
    emit(state.copyWith(searchQuery: query));
  }

  void setStatusFilter(RowPaymentStatus? status) {
    if (state.statusFilter == status) return;
    emit(state.copyWith(statusFilter: status));
  }

  /// Cycles sort order for [columnId]: ascending -> descending -> unsorted.
  void toggleSortColumn(String columnId) {
    if (state.sortColumnId != columnId) {
      emit(state.copyWith(sortColumnId: columnId, sortAscending: true));
    } else if (state.sortAscending) {
      emit(state.copyWith(sortColumnId: columnId, sortAscending: false));
    } else {
      emit(state.copyWith(sortColumnId: null, sortAscending: true));
    }
  }

  void clearFilters() {
    if (!state.isFilteredOrSorted) return;
    emit(
      state.copyWith(
        searchQuery: '',
        statusFilter: null,
        sortColumnId: null,
        sortAscending: true,
      ),
    );
  }

  Future<bool> _runMutation(
    Future<Object?> Function() action, {
    required String fallbackMessage,
  }) async {
    try {
      await action();
      return true;
    } on SpaceLockedException catch (error) {
      _emitEffect(error.message);
      return false;
    } on DomainValidationException catch (error) {
      _emitEffect(error.message);
      return false;
    } catch (_) {
      _emitEffect(fallbackMessage);
      return false;
    }
  }

  void _pulseRow(String rowId) {
    if (_closing || isClosed) return;
    _pulseTimers.remove(rowId)?.cancel();
    final nextPulsing = {...state.pulsingRowIds, rowId};
    emit(state.copyWith(pulsingRowIds: Set.unmodifiable(nextPulsing)));
    _pulseTimers[rowId] = Timer(_pulseDuration, () {
      _pulseTimers.remove(rowId);
      if (_closing || isClosed) return;
      final remaining = {...state.pulsingRowIds}..remove(rowId);
      emit(state.copyWith(pulsingRowIds: Set.unmodifiable(remaining)));
    });
  }

  void _cancelPendingForCell(String rowId, String columnId) {
    final key = sheetCellKey(rowId, columnId);
    _debounceTimers.remove(key)?.cancel();
    _failedCellKeys.remove(key);
    if (_pendingEdits.remove(key) != null) {
      _emitPendingCount();
    }
  }

  void _cancelPendingMatching(bool Function(_PendingCellEdit edit) predicate) {
    final keysToRemove = <String>[];
    _pendingEdits.forEach((key, edit) {
      if (predicate(edit)) {
        keysToRemove.add(key);
      }
    });
    if (keysToRemove.isEmpty) return;
    for (final key in keysToRemove) {
      _debounceTimers.remove(key)?.cancel();
      _pendingEdits.remove(key);
    }
    _emitPendingCount();
  }

  void _emitPendingCount() {
    if (_closing || isClosed) return;
    final count = _pendingEdits.length;
    if (state.pendingWriteCount != count) {
      emit(state.copyWith(pendingWriteCount: count));
    }
  }

  void _emitEffect(String message) {
    if (_closing || isClosed) return;
    emit(
      state.copyWith(
        effectVersion: state.effectVersion + 1,
        effectMessage: message,
      ),
    );
  }

  Future<void> _cancelSubscriptions() async {
    final futures = <Future<void>>[
      if (_sheetSub != null) _sheetSub!.cancel(),
      if (_totalsSub != null) _totalsSub!.cancel(),
      if (_txSub != null) _txSub!.cancel(),
    ];
    _sheetSub = null;
    _totalsSub = null;
    _txSub = null;
    await Future.wait(futures);
  }

  @override
  Future<void> close() async {
    _closing = true;
    for (final timer in _pulseTimers.values) {
      timer.cancel();
    }
    _pulseTimers.clear();
    await flushPendingWrites();
    await _cancelSubscriptions();
    return super.close();
  }
}
