import 'dart:async';

import 'package:collections/core/database/database.dart';
import 'package:collections/core/database/drift_device_identity_provider.dart';
import 'package:collections/core/database/drift_sync_outbox_writer.dart';
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/repositories/drift/drift_person_repository.dart';
import 'package:collections/core/repositories/drift/drift_sheet_repository.dart';
import 'package:collections/core/repositories/drift/drift_space_repository.dart';
import 'package:collections/core/repositories/drift/drift_transaction_repository.dart';
import 'package:collections/core/repositories/sheet_repository.dart';
import 'package:collections/core/sync/sync_types.dart';
import 'package:collections/features/space_detail/sheet/sheet_cubit.dart';
import 'package:collections/features/space_detail/sheet/sheet_summary_formatter.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/sqlite_test_helper.dart';

class _CountingSheetRepository implements SheetRepository {
  final SheetRepository _inner;
  int upsertCellCalls = 0;

  _CountingSheetRepository(this._inner);

  @override
  Stream<SheetData> watchSheet(String spaceId) => _inner.watchSheet(spaceId);

  @override
  Stream<SheetTotals> watchSheetTotals(String spaceId) =>
      _inner.watchSheetTotals(spaceId);

  @override
  Future<SheetTotals> getSheetTotals(String spaceId) =>
      _inner.getSheetTotals(spaceId);

  @override
  Future<void> createDefaultColumnsAndRows(
    String spaceId, {
    int rowCount = 5,
  }) => _inner.createDefaultColumnsAndRows(spaceId, rowCount: rowCount);

  @override
  Future<SheetColumn> addColumn(SheetColumn column) => _inner.addColumn(column);

  @override
  Future<SheetColumn> updateColumn(SheetColumn column) =>
      _inner.updateColumn(column);

  @override
  Future<void> deleteColumn(String columnId) => _inner.deleteColumn(columnId);

  @override
  Future<void> reorderColumns(String spaceId, List<String> columnIds) =>
      _inner.reorderColumns(spaceId, columnIds);

  @override
  Future<SheetRow> addRow(
    String spaceId, {
    int? atPosition,
    String? personId,
  }) => _inner.addRow(spaceId, atPosition: atPosition, personId: personId);

  @override
  Future<void> deleteRow(String rowId) => _inner.deleteRow(rowId);

  @override
  Future<void> reorderRows(String spaceId, List<String> rowIds) =>
      _inner.reorderRows(spaceId, rowIds);

  @override
  Future<void> setRowPaymentStatus(String rowId, RowPaymentStatus status) =>
      _inner.setRowPaymentStatus(rowId, status);

  @override
  Future<void> recalculatePaymentStatuses(
    String spaceId, {
    int? perMemberTargetMinor,
  }) => _inner.recalculatePaymentStatuses(
    spaceId,
    perMemberTargetMinor: perMemberTargetMinor,
  );

  @override
  Future<void> linkRowPerson(String rowId, String? personId) =>
      _inner.linkRowPerson(rowId, personId);

  @override
  Future<SheetCell> upsertCell({
    required String rowId,
    required String columnId,
    String? valueText,
    double? valueNumber,
    int? valueMinor,
    bool? valueBool,
  }) {
    upsertCellCalls++;
    return _inner.upsertCell(
      rowId: rowId,
      columnId: columnId,
      valueText: valueText,
      valueNumber: valueNumber,
      valueMinor: valueMinor,
      valueBool: valueBool,
    );
  }
}

class _ControlledStreamSheetRepo extends _CountingSheetRepository {
  final StreamController<SheetData> sheetController =
      StreamController<SheetData>.broadcast();
  final StreamController<SheetTotals> totalsController =
      StreamController<SheetTotals>.broadcast();

  _ControlledStreamSheetRepo(super.inner);

  @override
  Stream<SheetData> watchSheet(String spaceId) => sheetController.stream;

  @override
  Stream<SheetTotals> watchSheetTotals(String spaceId) =>
      totalsController.stream;

  Future<void> dispose() async {
    await sheetController.close();
    await totalsController.close();
  }
}

Future<void> _waitFor(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 2),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('Timed out waiting for expected state.');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  ensureTestSqliteLoaded();

  late AppDatabase db;
  late DriftSpaceRepository spaceRepo;
  late DriftSheetRepository rawSheetRepo;
  late _CountingSheetRepository sheetRepo;
  late DriftTransactionRepository txRepo;
  late DriftPersonRepository personRepo;
  late Space collectionSpace;
  late Person maya;
  late int nowMs;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    final outbox = DriftSyncOutboxWriter(db);
    final deviceId = DriftDeviceIdentityProvider(db);
    spaceRepo = DriftSpaceRepository(db, outbox, deviceId);
    rawSheetRepo = DriftSheetRepository(db, outbox, deviceId);
    sheetRepo = _CountingSheetRepository(rawSheetRepo);
    txRepo = DriftTransactionRepository(db, outbox, deviceId);
    personRepo = DriftPersonRepository(db, outbox, deviceId);

    nowMs = DateTime.now().millisecondsSinceEpoch;
    maya = await personRepo.createPerson(
      Person(
        id: 'person_maya',
        name: 'Maya',
        avatarColorKey: 'jade',
        sync: SyncMetadata.initial(nowMs: nowMs),
      ),
    );

    collectionSpace = await spaceRepo.createSpace(
      Space(
        id: 'space_farewell',
        title: 'Farewell fund',
        kind: SpaceKind.collection,
        currencyCode: 'INR',
        perMemberTargetMinor: 50000,
        targetMinor: 250000,
        dateMs: nowMs,
        enabledModules: SpaceKind.collection.defaultModules,
        sync: SyncMetadata.initial(nowMs: nowMs),
      ),
    );
    await rawSheetRepo.createDefaultColumnsAndRows(
      collectionSpace.id,
      rowCount: 3,
    );
  });

  tearDown(() async {
    await db.close();
  });

  Future<SheetCubit> createReadyCubit({
    int? perMemberTargetMinor = 50000,
    Duration debounceDuration = const Duration(milliseconds: 40),
  }) async {
    final cubit = SheetCubit(
      spaceId: collectionSpace.id,
      currencyCode: collectionSpace.currencyCode,
      perMemberTargetMinor: perMemberTargetMinor,
      sheetRepo: sheetRepo,
      transactionRepo: txRepo,
      debounceDuration: debounceDuration,
    );
    await _waitFor(
      () =>
          cubit.state.status == SheetLoadStatus.ready &&
          cubit.state.data.columns.isNotEmpty &&
          cubit.state.data.rows.isNotEmpty,
    );
    return cubit;
  }

  SheetColumn colByKey(SheetState state, String key) =>
      state.data.columns.firstWhere((c) => c.key == key);

  test('debounced text and currency edits collapse into one write each', () async {
    final cubit = await createReadyCubit(
      debounceDuration: const Duration(milliseconds: 60),
    );
    addTearDown(cubit.close);

    final row = cubit.state.data.rows.first;
    final roomCol = colByKey(cubit.state, 'room');
    final amountCol = colByKey(cubit.state, 'amount');

    cubit.scheduleTextCellEdit(
      rowId: row.id,
      columnId: roomCol.id,
      column: roomCol,
      rawValue: '1',
    );
    cubit.scheduleTextCellEdit(
      rowId: row.id,
      columnId: roomCol.id,
      column: roomCol,
      rawValue: '10',
    );
    cubit.scheduleTextCellEdit(
      rowId: row.id,
      columnId: roomCol.id,
      column: roomCol,
      rawValue: '101',
    );

    cubit.scheduleTextCellEdit(
      rowId: row.id,
      columnId: amountCol.id,
      column: amountCol,
      rawValue: '200',
    );
    cubit.scheduleTextCellEdit(
      rowId: row.id,
      columnId: amountCol.id,
      column: amountCol,
      rawValue: '200+300',
    );

    expect(cubit.state.pendingWriteCount, 2);

    await _waitFor(
      () =>
          cubit.state.pendingWriteCount == 0 &&
          cubit.state.cellFor(row.id, roomCol.id)?.valueText == '101' &&
          cubit.state.cellFor(row.id, amountCol.id)?.valueMinor == 50000,
    );

    expect(sheetRepo.upsertCellCalls, 2);
  });

  test('clearing currency or number cell persists null instead of zero', () async {
    final cubit = await createReadyCubit();
    addTearDown(cubit.close);

    final numberCol = SheetColumn(
      id: 'col_guests',
      spaceId: collectionSpace.id,
      key: 'guests',
      label: 'Guests',
      type: SheetColumnType.number,
      position: 4,
      sync: SyncMetadata.initial(nowMs: nowMs),
    );
    await cubit.addColumn(numberCol);
    await _waitFor(
      () => cubit.state.data.columns.any((c) => c.id == numberCol.id),
    );

    final row = cubit.state.data.rows.first;
    final amountCol = colByKey(cubit.state, 'amount');

    cubit.scheduleTextCellEdit(
      rowId: row.id,
      columnId: amountCol.id,
      column: amountCol,
      rawValue: '250',
    );
    cubit.scheduleTextCellEdit(
      rowId: row.id,
      columnId: numberCol.id,
      column: numberCol,
      rawValue: '2.5',
    );
    await cubit.flushPendingWrites();
    await _waitFor(
      () =>
          cubit.state.cellFor(row.id, amountCol.id)?.valueMinor == 25000 &&
          cubit.state.cellFor(row.id, numberCol.id)?.valueNumber == 2.5,
    );

    cubit.scheduleTextCellEdit(
      rowId: row.id,
      columnId: amountCol.id,
      column: amountCol,
      rawValue: '   ',
    );
    cubit.scheduleTextCellEdit(
      rowId: row.id,
      columnId: numberCol.id,
      column: numberCol,
      rawValue: '',
    );
    await cubit.flushPendingWrites();
    await _waitFor(
      () =>
          cubit.state.cellFor(row.id, amountCol.id)?.valueMinor == null &&
          cubit.state.cellFor(row.id, numberCol.id)?.valueNumber == null,
    );

    final persisted = await rawSheetRepo.watchSheet(collectionSpace.id).first;
    expect(persisted.cellAt(row.id, amountCol.id)?.valueMinor, isNull);
    expect(persisted.cellAt(row.id, numberCol.id)?.valueNumber, isNull);
  });

  test('close flushes queued edits before terminating', () async {
    final cubit = await createReadyCubit(
      debounceDuration: const Duration(seconds: 10),
    );

    final row = cubit.state.data.rows.first;
    final roomCol = colByKey(cubit.state, 'room');

    cubit.scheduleTextCellEdit(
      rowId: row.id,
      columnId: roomCol.id,
      column: roomCol,
      rawValue: 'B-204',
    );
    expect(cubit.state.pendingWriteCount, 1);

    await cubit.close();

    final persisted = await rawSheetRepo.watchSheet(collectionSpace.id).first;
    expect(persisted.cellAt(row.id, roomCol.id)?.valueText, 'B-204');
  });

  test('auto payment status updates with and without per-member target', () async {
    final cubit = await createReadyCubit(perMemberTargetMinor: 50000);
    addTearDown(cubit.close);

    final row = cubit.state.data.rows.first;
    final amountCol = colByKey(cubit.state, 'amount');

    cubit.scheduleTextCellEdit(
      rowId: row.id,
      columnId: amountCol.id,
      column: amountCol,
      rawValue: '200',
    );
    await cubit.flushPendingWrites();
    await _waitFor(
      () =>
          cubit.state.data.rows
              .firstWhere((r) => r.id == row.id)
              .paymentStatus ==
          RowPaymentStatus.partial,
    );

    cubit.scheduleTextCellEdit(
      rowId: row.id,
      columnId: amountCol.id,
      column: amountCol,
      rawValue: '500',
    );
    await cubit.flushPendingWrites();
    await _waitFor(
      () =>
          cubit.state.data.rows
              .firstWhere((r) => r.id == row.id)
              .paymentStatus ==
          RowPaymentStatus.paid,
    );

    cubit.scheduleTextCellEdit(
      rowId: row.id,
      columnId: amountCol.id,
      column: amountCol,
      rawValue: '',
    );
    await cubit.flushPendingWrites();
    await _waitFor(
      () =>
          cubit.state.data.rows
              .firstWhere((r) => r.id == row.id)
              .paymentStatus ==
          RowPaymentStatus.unpaid,
    );

    // Without per-member target: any positive amount marks paid, 0 marks unpaid.
    cubit.updateSpaceConfig(
      currencyCode: 'INR',
      perMemberTargetMinor: null,
    );
    cubit.scheduleTextCellEdit(
      rowId: row.id,
      columnId: amountCol.id,
      column: amountCol,
      rawValue: '100',
    );
    await cubit.flushPendingWrites();
    await _waitFor(
      () =>
          cubit.state.data.rows
              .firstWhere((r) => r.id == row.id)
              .paymentStatus ==
          RowPaymentStatus.paid,
    );

    cubit.scheduleTextCellEdit(
      rowId: row.id,
      columnId: amountCol.id,
      column: amountCol,
      rawValue: '0',
    );
    await cubit.flushPendingWrites();
    await _waitFor(
      () =>
          cubit.state.data.rows
              .firstWhere((r) => r.id == row.id)
              .paymentStatus ==
          RowPaymentStatus.unpaid,
    );
  });

  test('toggleBooleanCell updates online/offline totals and pulses row', () async {
    final cubit = await createReadyCubit();
    addTearDown(cubit.close);

    final row0 = cubit.state.data.rows[0];
    final row1 = cubit.state.data.rows[1];
    final amountCol = colByKey(cubit.state, 'amount');
    final onlineCol = colByKey(cubit.state, 'online');

    cubit.scheduleTextCellEdit(
      rowId: row0.id,
      columnId: amountCol.id,
      column: amountCol,
      rawValue: '300',
    );
    cubit.scheduleTextCellEdit(
      rowId: row1.id,
      columnId: amountCol.id,
      column: amountCol,
      rawValue: '200',
    );
    await cubit.flushPendingWrites();
    await _waitFor(() => cubit.state.totals.offlineTotalMinor == 50000);

    await cubit.toggleBooleanCell(
      rowId: row0.id,
      columnId: onlineCol.id,
      value: true,
    );

    expect(cubit.state.pulsingRowIds, contains(row0.id));
    await _waitFor(
      () =>
          cubit.state.totals.onlineTotalMinor == 30000 &&
          cubit.state.totals.offlineTotalMinor == 20000,
    );
    await _waitFor(() => !cubit.state.pulsingRowIds.contains(row0.id));
  });

  test('date and select cells persist and clear cleanly', () async {
    final cubit = await createReadyCubit();
    addTearDown(cubit.close);

    final dateCol = SheetColumn(
      id: 'col_paid_on',
      spaceId: collectionSpace.id,
      key: 'paid_on',
      label: 'Paid on',
      type: SheetColumnType.date,
      position: 4,
      sync: SyncMetadata.initial(nowMs: nowMs),
    );
    final selectCol = SheetColumn(
      id: 'col_wing',
      spaceId: collectionSpace.id,
      key: 'wing',
      label: 'Wing',
      type: SheetColumnType.select,
      options: const ['North', 'South'],
      position: 5,
      sync: SyncMetadata.initial(nowMs: nowMs),
    );
    expect(await cubit.addColumn(dateCol), isTrue);
    expect(await cubit.addColumn(selectCol), isTrue);
    await _waitFor(
      () =>
          cubit.state.data.columns.any((c) => c.id == dateCol.id) &&
          cubit.state.data.columns.any((c) => c.id == selectCol.id),
    );

    final row = cubit.state.data.rows.first;
    final sampleDate = DateTime(2026, 12, 19);

    await cubit.setDateCell(
      rowId: row.id,
      columnId: dateCol.id,
      epochMs: sampleDate.millisecondsSinceEpoch,
    );
    await cubit.setSelectCell(
      rowId: row.id,
      columnId: selectCol.id,
      option: 'North',
    );
    await _waitFor(
      () =>
          cubit.state.cellFor(row.id, dateCol.id)?.valueText == '2026-12-19' &&
          cubit.state.cellFor(row.id, selectCol.id)?.valueText == 'North',
    );
    expect(parseSheetDateIso('2026-12-19'), DateTime(2026, 12, 19));
    expect(parseSheetDateIso('2026-02-31'), isNull);

    await cubit.setDateCell(
      rowId: row.id,
      columnId: dateCol.id,
      epochMs: null,
    );
    await cubit.setSelectCell(
      rowId: row.id,
      columnId: selectCol.id,
      option: '',
    );
    await _waitFor(
      () =>
          cubit.state.cellFor(row.id, dateCol.id)?.valueText == null &&
          cubit.state.cellFor(row.id, selectCol.id)?.valueText == null,
    );
  });

  test('search, status filter, and sort cycle produce accurate visibleRows', () async {
    final cubit = await createReadyCubit(perMemberTargetMinor: 50000);
    addTearDown(cubit.close);

    final rows = cubit.state.data.rows;
    final roomCol = colByKey(cubit.state, 'room');
    final amountCol = colByKey(cubit.state, 'amount');

    await cubit.linkRowPerson(rows[0].id, maya.id);
    cubit.scheduleTextCellEdit(
      rowId: rows[0].id,
      columnId: roomCol.id,
      column: roomCol,
      rawValue: 'Room B',
    );
    cubit.scheduleTextCellEdit(
      rowId: rows[0].id,
      columnId: amountCol.id,
      column: amountCol,
      rawValue: '500',
    );
    cubit.scheduleTextCellEdit(
      rowId: rows[1].id,
      columnId: roomCol.id,
      column: roomCol,
      rawValue: 'Room A',
    );
    cubit.scheduleTextCellEdit(
      rowId: rows[1].id,
      columnId: amountCol.id,
      column: amountCol,
      rawValue: '200',
    );
    // rows[2] left empty/null to verify nulls sort last in both directions.
    await cubit.flushPendingWrites();
    await _waitFor(
      () =>
          cubit.state.cellFor(rows[1].id, amountCol.id)?.valueMinor == 20000 &&
          cubit.state.data.rows[0].paymentStatus == RowPaymentStatus.paid &&
          cubit.state.data.rows[1].paymentStatus == RowPaymentStatus.partial,
    );

    final peopleById = {maya.id: maya};

    // Filter by status
    cubit.setStatusFilter(RowPaymentStatus.partial);
    expect(cubit.state.visibleRows(peopleById: peopleById).map((r) => r.id), [
      rows[1].id,
    ]);

    // Search by linked person name
    cubit.clearFilters();
    cubit.setSearchQuery('maya');
    expect(cubit.state.visibleRows(peopleById: peopleById).map((r) => r.id), [
      rows[0].id,
    ]);

    // Sort cycle: asc -> desc -> none (nulls last in both asc & desc)
    cubit.clearFilters();
    cubit.toggleSortColumn(amountCol.id);
    expect(cubit.state.sortAscending, isTrue);
    expect(cubit.state.visibleRows(peopleById: peopleById).map((r) => r.id), [
      rows[1].id,
      rows[0].id,
      rows[2].id,
    ]);

    cubit.toggleSortColumn(amountCol.id);
    expect(cubit.state.sortAscending, isFalse);
    expect(cubit.state.visibleRows(peopleById: peopleById).map((r) => r.id), [
      rows[0].id,
      rows[1].id,
      rows[2].id,
    ]);

    cubit.toggleSortColumn(amountCol.id);
    expect(cubit.state.sortColumnId, isNull);
    expect(cubit.state.isFilteredOrSorted, isFalse);
  });

  test('reorderRows persists contiguous positions with onReorderItem indices', () async {
    final cubit = await createReadyCubit();
    addTearDown(cubit.close);

    final initialIds = cubit.state.data.rows.map((r) => r.id).toList();
    // Move index 0 to index 2 (after removeAt(0), insert at 2 => end).
    final ok = await cubit.reorderRows(0, 2);
    expect(ok, isTrue);

    await _waitFor(() {
      final currentIds = cubit.state.data.rows.map((r) => r.id).toList();
      return currentIds.length == 3 &&
          currentIds[0] == initialIds[1] &&
          currentIds[1] == initialIds[2] &&
          currentIds[2] == initialIds[0];
    });

    expect(
      cubit.state.data.rows.map((r) => r.position).toList(),
      [1, 2, 3],
    );
  });

  test('locked space emits effectMessage and returns false without throwing', () async {
    final cubit = await createReadyCubit();
    addTearDown(cubit.close);

    await spaceRepo.setLocked(collectionSpace.id, true);

    final added = await cubit.addRow();
    expect(added, isFalse);
    expect(cubit.state.effectVersion, 1);
    expect(cubit.state.effectMessage, isNotNull);
    expect(cubit.state.effectMessage!.toLowerCase(), contains('locked'));

    final row = cubit.state.data.rows.first;
    final onlineCol = colByKey(cubit.state, 'online');
    await cubit.toggleBooleanCell(
      rowId: row.id,
      columnId: onlineCol.id,
      value: true,
    );
    expect(cubit.state.effectVersion, 2);
  });

  test('poolSpentMinor and poolAddedMinor update reactively', () async {
    final cubit = await createReadyCubit();
    addTearDown(cubit.close);

    await txRepo.saveTransaction(
      transaction: LedgerTransaction(
        id: 'tx_pool_in',
        spaceId: collectionSpace.id,
        title: 'Sponsor contribution',
        type: TransactionType.poolIn,
        amountMinor: 100000,
        currencyCode: 'INR',
        splitMode: SplitMode.none,
        occurredAtMs: nowMs,
        sync: SyncMetadata.initial(nowMs: nowMs),
      ),
    );
    await txRepo.saveTransaction(
      transaction: LedgerTransaction(
        id: 'tx_pool_out',
        spaceId: collectionSpace.id,
        title: 'Cake and decorations',
        type: TransactionType.poolOut,
        amountMinor: 45000,
        currencyCode: 'INR',
        splitMode: SplitMode.none,
        occurredAtMs: nowMs,
        sync: SyncMetadata.initial(nowMs: nowMs),
      ),
    );

    await _waitFor(
      () =>
          cubit.state.poolAddedMinor == 100000 &&
          cubit.state.poolSpentMinor == 45000,
    );
  });

  test('formatSheetSummary includes target, online/offline, and pool fund', () {
    final sync = SyncMetadata.initial(nowMs: nowMs);
    final columns = [
      SheetColumn(
        id: 'c_serial',
        spaceId: collectionSpace.id,
        key: 'serial',
        label: 'No.',
        type: SheetColumnType.serial,
        position: 0,
        isFixed: true,
        sync: sync,
      ),
      SheetColumn(
        id: 'c_room',
        spaceId: collectionSpace.id,
        key: 'room',
        label: 'Room',
        type: SheetColumnType.text,
        position: 1,
        isFixed: true,
        sync: sync,
      ),
      SheetColumn(
        id: 'c_amount',
        spaceId: collectionSpace.id,
        key: 'amount',
        label: 'Amount',
        type: SheetColumnType.currency,
        position: 2,
        isFixed: true,
        isSummed: true,
        sync: sync,
      ),
      SheetColumn(
        id: 'c_online',
        spaceId: collectionSpace.id,
        key: 'online',
        label: 'Online',
        type: SheetColumnType.boolean,
        position: 3,
        isFixed: true,
        sync: sync,
      ),
    ];
    final rows = [
      SheetRow(
        id: 'r1',
        spaceId: collectionSpace.id,
        personId: maya.id,
        position: 1,
        paymentStatus: RowPaymentStatus.paid,
        sync: sync,
      ),
      SheetRow(
        id: 'r2',
        spaceId: collectionSpace.id,
        position: 2,
        paymentStatus: RowPaymentStatus.partial,
        sync: sync,
      ),
    ];
    final cells = [
      SheetCell(
        id: 'cell1',
        rowId: 'r1',
        columnId: 'c_amount',
        valueMinor: 50000,
        sync: sync,
      ),
      SheetCell(
        id: 'cell2',
        rowId: 'r1',
        columnId: 'c_online',
        valueBool: true,
        sync: sync,
      ),
      SheetCell(
        id: 'cell3',
        rowId: 'r2',
        columnId: 'c_room',
        valueText: 'Room 102',
        sync: sync,
      ),
      SheetCell(
        id: 'cell4',
        rowId: 'r2',
        columnId: 'c_amount',
        valueMinor: 25000,
        sync: sync,
      ),
    ];
    final summary = formatSheetSummary(
      space: collectionSpace,
      data: SheetData(columns: columns, rows: rows, cells: cells),
      totals: const SheetTotals(
        summedByColumnMinor: {'c_amount': 75000},
        grandTotalMinor: 75000,
        onlineTotalMinor: 50000,
        offlineTotalMinor: 25000,
        paidCount: 1,
        partialCount: 1,
        unpaidCount: 0,
        totalRowCount: 2,
      ),
      peopleById: {maya.id: maya},
      poolSpentMinor: 30000,
    );

    expect(summary, contains('Farewell fund'));
    expect(summary, contains('Total collected: ₹750'));
    expect(summary, contains('Online: ₹500'));
    expect(summary, contains('Offline: ₹250'));
    expect(summary, contains('Target: ₹2,500 (30%, ₹1,750 left)'));
    expect(summary, contains('Spent: ₹300'));
    expect(summary, contains('Remaining: ₹450'));
    expect(summary, contains('Status: 1 paid, 1 partial, 0 unpaid'));
    expect(summary, contains('Maya'));
    expect(summary, contains('Room 102'));
    expect(summary, isNot(contains('·')));
    expect(summary, isNot(contains('→')));
  });

  test('stays loading until watchSheet emits even if totals emit first', () async {
    final controlledRepo = _ControlledStreamSheetRepo(rawSheetRepo);
    addTearDown(controlledRepo.dispose);

    final cubit = SheetCubit(
      spaceId: collectionSpace.id,
      currencyCode: 'INR',
      perMemberTargetMinor: 50000,
      sheetRepo: controlledRepo,
      transactionRepo: txRepo,
    );
    addTearDown(cubit.close);

    expect(cubit.state.status, SheetLoadStatus.loading);

    controlledRepo.totalsController.add(SheetTotals.empty);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(cubit.state.status, SheetLoadStatus.loading);

    controlledRepo.sheetController.add(const SheetData());
    await _waitFor(() => cubit.state.status == SheetLoadStatus.ready);
  });

  test('negative currency input is rejected with effect message and returns false', () async {
    final cubit = await createReadyCubit();
    addTearDown(cubit.close);

    final row = cubit.state.data.rows.first;
    final amountCol = colByKey(cubit.state, 'amount');

    cubit.scheduleTextCellEdit(
      rowId: row.id,
      columnId: amountCol.id,
      column: amountCol,
      rawValue: '-50',
    );
    final ok = await cubit.flushCell(row.id, amountCol.id);
    expect(ok, isFalse);
    expect(cubit.state.effectMessage, 'Amount cannot be negative.');
    expect(cubit.state.cellFor(row.id, amountCol.id)?.valueMinor, isNull);
    expect(sheetRepo.upsertCellCalls, 0);
  });

  test('rapid back-to-back writes update paymentStatus and updateSpaceConfig recalculates', () async {
    final cubit = await createReadyCubit(perMemberTargetMinor: 50000);
    addTearDown(cubit.close);

    final row = cubit.state.data.rows.first;
    final amountCol = colByKey(cubit.state, 'amount');

    // Fire two writes rapidly before Drift stream catches up.
    cubit.scheduleTextCellEdit(
      rowId: row.id,
      columnId: amountCol.id,
      column: amountCol,
      rawValue: '200',
    );
    await cubit.flushCell(row.id, amountCol.id);
    cubit.scheduleTextCellEdit(
      rowId: row.id,
      columnId: amountCol.id,
      column: amountCol,
      rawValue: '500',
    );
    await cubit.flushCell(row.id, amountCol.id);

    await _waitFor(
      () =>
          cubit.state.data.rows
              .firstWhere((r) => r.id == row.id)
              .paymentStatus ==
          RowPaymentStatus.paid,
    );

    // Raise per-member target above 500 -> should recalculate to partial.
    cubit.updateSpaceConfig(
      currencyCode: 'INR',
      perMemberTargetMinor: 100000,
    );
    await cubit.flushPendingWrites();
    await _waitFor(
      () =>
          cubit.state.data.rows
              .firstWhere((r) => r.id == row.id)
              .paymentStatus ==
          RowPaymentStatus.partial,
    );

    // Lower per-member target to 400 -> should recalculate back to paid.
    cubit.updateSpaceConfig(
      currencyCode: 'INR',
      perMemberTargetMinor: 40000,
    );
    await cubit.flushPendingWrites();
    await _waitFor(
      () =>
          cubit.state.data.rows
              .firstWhere((r) => r.id == row.id)
              .paymentStatus ==
          RowPaymentStatus.paid,
    );
  });
}
