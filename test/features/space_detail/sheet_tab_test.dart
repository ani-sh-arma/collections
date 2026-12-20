import 'package:collections/core/database/database.dart';
import 'package:collections/core/database/drift_device_identity_provider.dart';
import 'package:collections/core/database/drift_sync_outbox_writer.dart';
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/repositories/drift/drift_person_repository.dart';
import 'package:collections/core/repositories/drift/drift_sheet_repository.dart';
import 'package:collections/core/repositories/drift/drift_space_repository.dart';
import 'package:collections/core/repositories/drift/drift_transaction_repository.dart';
import 'package:collections/core/sync/sync_types.dart';
import 'package:collections/design/design.dart';
import 'package:collections/features/space_detail/sheet/sheet.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/sqlite_test_helper.dart';

void main() {
  ensureTestSqliteLoaded();

  late AppDatabase db;
  late DriftSpaceRepository spaceRepo;
  late DriftSheetRepository sheetRepo;
  late DriftTransactionRepository txRepo;
  late DriftPersonRepository personRepo;
  late Space collectionSpace;
  late Person alice;
  late Person bob;
  late int nowMs;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    final outbox = DriftSyncOutboxWriter(db);
    final deviceId = DriftDeviceIdentityProvider(db);
    spaceRepo = DriftSpaceRepository(db, outbox, deviceId);
    sheetRepo = DriftSheetRepository(db, outbox, deviceId);
    txRepo = DriftTransactionRepository(db, outbox, deviceId);
    personRepo = DriftPersonRepository(db, outbox, deviceId);

    nowMs = DateTime.now().millisecondsSinceEpoch;
    alice = await personRepo.createPerson(
      Person(
        id: 'person_alice',
        name: 'Alice Sen',
        avatarColorKey: 'coral',
        sync: SyncMetadata.initial(nowMs: nowMs),
      ),
    );
    bob = await personRepo.createPerson(
      Person(
        id: 'person_bob',
        name: 'Bob Roy',
        avatarColorKey: 'jade',
        sync: SyncMetadata.initial(nowMs: nowMs),
      ),
    );
    collectionSpace = await spaceRepo.createSpace(
      Space(
        id: 'space_chanda',
        title: 'Puja chanda',
        kind: SpaceKind.collection,
        currencyCode: 'INR',
        perMemberTargetMinor: 50000,
        targetMinor: 150000,
        dateMs: nowMs,
        enabledModules: {SpaceModule.sheet, SpaceModule.activity},
        sync: SyncMetadata.initial(nowMs: nowMs),
      ),
    );
    await sheetRepo.createDefaultColumnsAndRows(
      collectionSpace.id,
      rowCount: 3,
    );
  });

  tearDown(() async {
    await db.close();
  });

  Widget buildHarness({
    Space? space,
    SheetTabController? controller,
    Size viewportSize = const Size(480, 900),
  }) {
    final activeSpace = space ?? collectionSpace;
    final people = [alice, bob];
    final peopleById = {for (final p in people) p.id: p};

    return MaterialApp(
      theme: AppTheme.light,
      home: MediaQuery(
        data: MediaQueryData(size: viewportSize),
        child: Scaffold(
          body: SheetTab(
            space: activeSpace,
            peopleById: peopleById,
            people: people,
            sheetRepo: sheetRepo,
            transactionRepo: txRepo,
            controller: controller,
          ),
        ),
      ),
    );
  }

  Future<void> pumpUntil(
    WidgetTester tester,
    bool Function() condition, {
    int maxIterations = 60,
  }) async {
    for (var i = 0; i < maxIterations; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      if (condition()) return;
    }
    fail('Timed out waiting for widget condition.');
  }

  Future<void> disposeTree(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 50));
  }

  int summaryAmountCount(WidgetTester tester, String formatted) {
    final amounts = tester.widgetList<AnimatedAmount>(
      find.descendant(
        of: find.byType(SheetSummaryCard),
        matching: find.byType(AnimatedAmount),
      ),
    );
    return amounts.where((w) => w.money?.format() == formatted).length;
  }

  Future<SheetData> loadSheetData() =>
      sheetRepo.watchSheet(collectionSpace.id).first;

  testWidgets(
    'renders default sheet, edits currency inline, updates total, and clears to null',
    (tester) async {
      final controller = SheetTabController();
      await tester.pumpWidget(buildHarness(controller: controller));
      await pumpUntil(
        tester,
        () => find.byType(SheetTable).evaluate().isNotEmpty,
      );

      final data = await tester.runAsync(loadSheetData);
      expect(data, isNotNull);
      final serialCol = data!.columns.firstWhere((c) => c.key == 'serial');
      final roomCol = data.columns.firstWhere((c) => c.key == 'room');
      final amountCol = data.columns.firstWhere((c) => c.key == 'amount');
      final onlineCol = data.columns.firstWhere((c) => c.key == 'online');
      final row1 = data.rows.first;

      // Default column headers rendered.
      expect(find.text(serialCol.label), findsOneWidget);
      expect(find.text(roomCol.label), findsOneWidget);
      expect(find.text(amountCol.label), findsOneWidget);
      expect(find.text(onlineCol.label), findsOneWidget);

      // Edit inline currency cell to '500' and flush.
      final amountFieldFinder = find.byKey(
        ValueKey('sheet_cell_${row1.id}_${amountCol.id}'),
      );
      await tester.tap(amountFieldFinder);
      await tester.pump();
      await tester.enterText(amountFieldFinder, '500');
      await tester.runAsync(() => controller.flushPendingWrites());
      await pumpUntil(
        tester,
        () => summaryAmountCount(tester, '₹500') >= 1,
      );

      // Verify persisted minor value is 50000 (₹500).
      final afterEdit = await tester.runAsync(loadSheetData);
      expect(afterEdit!.cellAt(row1.id, amountCol.id)?.valueMinor, 50000);
      expect(
        afterEdit.rows.firstWhere((r) => r.id == row1.id).paymentStatus,
        RowPaymentStatus.paid,
      );

      // Clear currency cell -> persists null (not 0) and resets total to ₹0.
      await tester.enterText(amountFieldFinder, '');
      await tester.runAsync(() => controller.flushPendingWrites());
      await pumpUntil(
        tester,
        () => summaryAmountCount(tester, '₹0') >= 1,
      );

      final afterClear = await tester.runAsync(loadSheetData);
      expect(afterClear!.cellAt(row1.id, amountCol.id)?.valueMinor, isNull);

      await disposeTree(tester);
    },
  );

  testWidgets(
    'toggling boolean Online checkbox updates Online vs Cash / offline totals',
    (tester) async {
      final controller = SheetTabController();
      await tester.pumpWidget(buildHarness(controller: controller));
      await pumpUntil(
        tester,
        () => find.byType(SheetTable).evaluate().isNotEmpty,
      );

      final data = await tester.runAsync(loadSheetData);
      final amountCol = data!.columns.firstWhere((c) => c.key == 'amount');
      final onlineCol = data.columns.firstWhere((c) => c.key == 'online');
      final row1 = data.rows.first;

      await tester.runAsync(
        () => sheetRepo.upsertCell(
          rowId: row1.id,
          columnId: amountCol.id,
          valueMinor: 35000,
        ),
      );
      await pumpUntil(
        tester,
        () => find.text('Cash / offline').evaluate().isNotEmpty,
      );
      // Let AnimatedAmount finish counting up to ₹350.
      await tester.pump(const Duration(milliseconds: 400));

      // Initially offline = ₹350, online = ₹0.
      expect(
        summaryAmountCount(tester, '₹350'),
        3, // Collected + Cash / offline + Pool remaining
      );

      // Toggle Online checkbox ON.
      final boolFinder = find.byKey(
        ValueKey('sheet_bool_${row1.id}_${onlineCol.id}'),
      );
      await tester.tap(boolFinder);
      await pumpUntil(
        tester,
        () => summaryAmountCount(tester, '₹0') >= 1,
      );
      await tester.pump(const Duration(milliseconds: 500));

      final afterToggle = await tester.runAsync(loadSheetData);
      expect(afterToggle!.cellAt(row1.id, onlineCol.id)?.valueBool, isTrue);

      final totals = await tester.runAsync(
        () => sheetRepo.getSheetTotals(collectionSpace.id),
      );
      expect(totals!.onlineTotalMinor, 35000);
      expect(totals.offlineTotalMinor, 0);

      await disposeTree(tester);
    },
  );

  testWidgets(
    'adds custom Select column and picks an option in a cell',
    (tester) async {
      await tester.pumpWidget(buildHarness());
      await pumpUntil(
        tester,
        () => find.byType(SheetTable).evaluate().isNotEmpty,
      );

      // Open Add column sheet via toolbar chip.
      await tester.tap(find.byKey(const ValueKey('sheet_add_column_chip')));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const ValueKey('sheet_column_label_field')),
        'Shirt size',
      );
      await tester.tap(find.byKey(const ValueKey('sheet_column_type_select')));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const ValueKey('sheet_column_option_field')),
        'Medium',
      );
      await tester.tap(
        find.byKey(const ValueKey('sheet_column_add_option_button')),
      );
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const ValueKey('sheet_column_option_field')),
        'Large',
      );
      await tester.tap(
        find.byKey(const ValueKey('sheet_column_add_option_button')),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('sheet_column_save_button')));
      await tester.pumpAndSettle();
      await pumpUntil(
        tester,
        () => find.text('Shirt size').evaluate().isNotEmpty,
      );

      final data = await tester.runAsync(loadSheetData);
      final selectCol = data!.columns.firstWhere((c) => c.label == 'Shirt size');
      final row1 = data.rows.first;

      // Tap Select cell and choose 'Large'.
      final selectCellFinder = find.byKey(
        ValueKey('sheet_select_${row1.id}_${selectCol.id}'),
      );
      await tester.ensureVisible(selectCellFinder);
      await tester.tap(selectCellFinder);
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('sheet_select_option_Large')));
      await tester.pumpAndSettle();
      await pumpUntil(
        tester,
        () => find.descendant(
          of: selectCellFinder,
          matching: find.text('Large'),
        ).evaluate().isNotEmpty,
      );

      final afterSelect = await tester.runAsync(loadSheetData);
      expect(afterSelect!.cellAt(row1.id, selectCol.id)?.valueText, 'Large');

      await disposeTree(tester);
    },
  );

  testWidgets(
    'adds row linked to person and filters by search and status chips',
    (tester) async {
      await tester.pumpWidget(buildHarness());
      await pumpUntil(
        tester,
        () => find.byType(SheetTable).evaluate().isNotEmpty,
      );

      // Add a row linked to Alice Sen.
      await tester.tap(find.byKey(const ValueKey('sheet_add_row_chip')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('sheet_row_person_${alice.id}')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('sheet_row_add_button')));
      await tester.pumpAndSettle();

      await pumpUntil(
        tester,
        () => find.text('Alice Sen').evaluate().isNotEmpty,
      );

      final data = await tester.runAsync(loadSheetData);
      final aliceRow = data!.rows.firstWhere((r) => r.personId == alice.id);
      await tester.runAsync(
        () => sheetRepo.setRowPaymentStatus(aliceRow.id, RowPaymentStatus.paid),
      );
      await pumpUntil(
        tester,
        () => find.text('Paid').evaluate().length >= 2, // filter chip + pill
      );

      // Filter by Paid -> only Alice's row visible.
      await tester.tap(find.byKey(const ValueKey('sheet_filter_paid')));
      await tester.pumpAndSettle();
      expect(find.byKey(ValueKey('sheet_row_${aliceRow.id}')), findsOneWidget);
      expect(find.text('Unpaid'), findsOneWidget); // only the filter chip

      // Filter by Unpaid -> Alice's row hidden.
      await tester.tap(find.byKey(const ValueKey('sheet_filter_unpaid')));
      await tester.pumpAndSettle();
      expect(find.byKey(ValueKey('sheet_row_${aliceRow.id}')), findsNothing);

      // Clear filter and search by person name.
      await tester.tap(find.byKey(const ValueKey('sheet_filter_clear')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('sheet_search_field')),
        'Alice',
      );
      await tester.pumpAndSettle();
      expect(find.byKey(ValueKey('sheet_row_${aliceRow.id}')), findsOneWidget);
      expect(data.rows.length, 4);
      final otherRow = data.rows.firstWhere((r) => r.id != aliceRow.id);
      expect(find.byKey(ValueKey('sheet_row_${otherRow.id}')), findsNothing);

      await disposeTree(tester);
    },
  );

  testWidgets(
    'reflects poolOut expenses reactively in SheetSummaryCard',
    (tester) async {
      final data = await tester.runAsync(loadSheetData);
      final amountCol = data!.columns.firstWhere((c) => c.key == 'amount');
      await tester.runAsync(
        () => sheetRepo.upsertCell(
          rowId: data.rows.first.id,
          columnId: amountCol.id,
          valueMinor: 100000, // ₹1,000 collected
        ),
      );

      await tester.pumpWidget(buildHarness());
      await pumpUntil(
        tester,
        () => find.text('Pool remaining').evaluate().isNotEmpty,
      );
      await tester.pump(const Duration(milliseconds: 400));

      expect(
        summaryAmountCount(tester, '₹1,000'),
        3, // Collected + Cash / offline + Pool remaining
      );

      // Log a ₹350 poolOut expense.
      await tester.runAsync(
        () => txRepo.saveTransaction(
          transaction: LedgerTransaction(
            id: 'tx_pool_out_1',
            spaceId: collectionSpace.id,
            type: TransactionType.poolOut,
            title: 'Prasad flowers',
            amountMinor: 35000,
            currencyCode: 'INR',
            splitMode: SplitMode.none,
            occurredAtMs: nowMs,
            sync: SyncMetadata.initial(nowMs: nowMs),
          ),
        ),
      );

      await pumpUntil(
        tester,
        () => summaryAmountCount(tester, '₹650') == 1,
      );
      expect(summaryAmountCount(tester, '₹350'), 1);

      await disposeTree(tester);
    },
  );

  testWidgets(
    'locked space disables editing, hides drag handles, and hides add controls',
    (tester) async {
      final lockedSpace = collectionSpace.copyWith(isLocked: true);
      await tester.runAsync(() => spaceRepo.updateSpace(lockedSpace));

      await tester.pumpWidget(buildHarness(space: lockedSpace));
      await pumpUntil(
        tester,
        () => find.byType(SheetTable).evaluate().isNotEmpty,
      );

      // Add controls hidden.
      expect(find.byKey(const ValueKey('sheet_add_row_chip')), findsNothing);
      expect(find.byKey(const ValueKey('sheet_add_column_chip')), findsNothing);
      expect(find.byKey(const ValueKey('sheet_add_column_button')), findsNothing);

      // Drag handles hidden.
      final data = await tester.runAsync(loadSheetData);
      for (final row in data!.rows) {
        expect(
          find.byKey(ValueKey('sheet_drag_handle_${row.id}')),
          findsNothing,
        );
      }

      // Inline cell TextFields are disabled and readOnly.
      final amountCol = data.columns.firstWhere((c) => c.key == 'amount');
      final textField = tester.widget<TextField>(
        find.byKey(ValueKey('sheet_cell_${data.rows.first.id}_${amountCol.id}')),
      );
      expect(textField.enabled, isFalse);
      expect(textField.readOnly, isTrue);

      await disposeTree(tester);
    },
  );

  testWidgets(
    'renders cleanly at narrow 320px width without overflow exceptions',
    (tester) async {
      final errors = <FlutterErrorDetails>[];
      final oldHandler = FlutterError.onError;
      FlutterError.onError = errors.add;
      addTearDown(() => FlutterError.onError = oldHandler);

      await tester.binding.setSurfaceSize(const Size(320, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        buildHarness(viewportSize: const Size(320, 720)),
      );
      await pumpUntil(
        tester,
        () => find.byType(SheetTable).evaluate().isNotEmpty,
      );
      await tester.pump(const Duration(milliseconds: 250));

      expect(
        errors.where((e) => e.toString().contains('overflow')),
        isEmpty,
        reason: 'Unexpected overflow errors: $errors',
      );

      await disposeTree(tester);
    },
  );

  testWidgets(
    'blur after typing a valid amount does not revert text to stale value',
    (tester) async {
      await tester.pumpWidget(buildHarness());
      await pumpUntil(
        tester,
        () => find.byType(SheetTable).evaluate().isNotEmpty,
      );

      final data = await tester.runAsync(loadSheetData);
      final amountCol = data!.columns.firstWhere((c) => c.key == 'amount');
      final roomCol = data.columns.firstWhere((c) => c.key == 'room');
      final row1 = data.rows.first;

      final amountFinder = find.byKey(
        ValueKey('sheet_cell_${row1.id}_${amountCol.id}'),
      );
      final roomFinder = find.byKey(
        ValueKey('sheet_cell_${row1.id}_${roomCol.id}'),
      );

      await tester.tap(amountFinder);
      await tester.pump();
      await tester.enterText(amountFinder, '450');
      await tester.pump();

      // Blur immediately to another cell before the stream emits back.
      await tester.tap(roomFinder);
      await tester.pump();

      final amountField = tester.widget<TextField>(amountFinder);
      expect(amountField.controller?.text, '450');

      await pumpUntil(
        tester,
        () => summaryAmountCount(tester, '₹450') >= 1,
      );
      expect(tester.widget<TextField>(amountFinder).controller?.text, '450');

      await disposeTree(tester);
    },
  );

  testWidgets(
    'out-of-range date cell clamps initialDate cleanly when opening date picker',
    (tester) async {
      final dateCol = await tester.runAsync(
        () => sheetRepo.addColumn(
          SheetColumn(
            id: 'col_old_date',
            spaceId: collectionSpace.id,
            key: 'old_date',
            label: 'Old date',
            type: SheetColumnType.date,
            position: 4,
            sync: SyncMetadata.initial(nowMs: nowMs),
          ),
        ),
      );
      final data = await tester.runAsync(loadSheetData);
      final row1 = data!.rows.first;
      await tester.runAsync(
        () => sheetRepo.upsertCell(
          rowId: row1.id,
          columnId: dateCol!.id,
          valueText: '1995-05-10',
        ),
      );

      await tester.pumpWidget(buildHarness());
      await pumpUntil(
        tester,
        () => find
            .byKey(ValueKey('sheet_date_${row1.id}_${dateCol!.id}'))
            .evaluate()
            .isNotEmpty,
      );

      final dateCellFinder = find.byKey(
        ValueKey('sheet_date_${row1.id}_${dateCol!.id}'),
      );
      await tester.ensureVisible(dateCellFinder);
      await tester.tap(dateCellFinder);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byType(DatePickerDialog), findsOneWidget);

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      await disposeTree(tester);
    },
  );

  testWidgets(
    'invalid currency cell reverts on Done submit and valid expression formats after debounce blur',
    (tester) async {
      final data = await tester.runAsync(loadSheetData);
      final row1 = data!.rows.first;
      final amountCol = data.columns.firstWhere(
        (c) => c.type == SheetColumnType.currency,
      );
      await tester.runAsync(
        () => sheetRepo.upsertCell(
          rowId: row1.id,
          columnId: amountCol.id,
          valueMinor: 25000, // 250
        ),
      );

      await tester.pumpWidget(buildHarness());
      final cellFinder = find.byKey(
        ValueKey('sheet_cell_${row1.id}_${amountCol.id}'),
      );
      await pumpUntil(tester, () => cellFinder.evaluate().isNotEmpty);

      // 1) Invalid input followed by keyboard submit (Next/Done) reverts.
      await tester.ensureVisible(cellFinder);
      await tester.tap(cellFinder);
      await tester.pump();
      await tester.enterText(cellFinder, 'abc');
      await tester.pump();
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();

      expect(
        tester.widget<TextField>(cellFinder).controller?.text,
        '250',
      );

      // 2) Valid expression evaluated after >250ms debounce formats on blur.
      await tester.tap(cellFinder);
      await tester.pump();
      await tester.enterText(cellFinder, '50 + 50');
      await tester.pump(const Duration(milliseconds: 450));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 80)),
      );
      await tester.pump();

      // Unfocus triggers _flushAndSyncOnBlur with _hasDeferredServerSync = true.
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpAndSettle();

      expect(
        tester.widget<TextField>(cellFinder).controller?.text,
        '100',
      );

      await disposeTree(tester);
    },
  );
}
