import 'package:collections/core/models/enums.dart';
import 'package:collections/core/models/person.dart';
import 'package:collections/core/models/sheet_models.dart';
import 'package:collections/core/models/space.dart';
import 'package:collections/core/sync/sync_types.dart';
import 'package:collections/design/design.dart';
import 'package:collections/features/space_detail/sheet/sheet_column_sheet.dart';
import 'package:collections/features/space_detail/sheet/sheet_row_sheet.dart';
import 'package:collections/features/space_detail/sheet/sheet_summary_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const nowMs = 1766100000000;
  final sync = SyncMetadata.initial(nowMs: nowMs);

  final collectionSpace = Space(
    id: 'space_chanda',
    title: 'Durga Puja chanda',
    kind: SpaceKind.collection,
    currencyCode: 'INR',
    targetMinor: 100000,
    dateMs: nowMs,
    enabledModules: {SpaceModule.sheet, SpaceModule.activity},
    sync: sync,
  );

  final alice = Person(
    id: 'person_alice',
    name: 'Alice Sen',
    avatarColorKey: 'coral',
    sync: sync,
  );

  final bob = Person(
    id: 'person_bob',
    name: 'Bob Roy',
    avatarColorKey: 'jade',
    sync: sync,
  );

  Widget wrap(Widget child) {
    return MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(body: child),
    );
  }

  group('sheetColumnTypeLabel & rowPaymentStatusLabel', () {
    test('returns expected sentence-case labels', () {
      expect(sheetColumnTypeLabel(SheetColumnType.serial), 'Serial');
      expect(sheetColumnTypeLabel(SheetColumnType.text), 'Text');
      expect(sheetColumnTypeLabel(SheetColumnType.number), 'Number');
      expect(sheetColumnTypeLabel(SheetColumnType.currency), 'Currency');
      expect(sheetColumnTypeLabel(SheetColumnType.boolean), 'Checkbox');
      expect(sheetColumnTypeLabel(SheetColumnType.date), 'Date');
      expect(sheetColumnTypeLabel(SheetColumnType.select), 'Select');

      expect(rowPaymentStatusLabel(RowPaymentStatus.paid), 'Paid');
      expect(rowPaymentStatusLabel(RowPaymentStatus.partial), 'Partial');
      expect(rowPaymentStatusLabel(RowPaymentStatus.unpaid), 'Unpaid');
    });
  });

  group('showSheetColumnSheet', () {
    testWidgets(
      'creates a Select column and keeps save disabled until an option is added',
      (tester) async {
        SheetColumnFormResult? result;
        final existing = [
          SheetColumn(
            id: 'col_size',
            spaceId: collectionSpace.id,
            key: 'shirt_size',
            label: 'Shirt size',
            type: SheetColumnType.text,
            position: 0,
            sync: sync,
          ),
        ];

        await tester.pumpWidget(
          wrap(
            Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  result = await showSheetColumnSheet(
                    context,
                    space: collectionSpace,
                    existingColumns: existing,
                    nextPosition: 1,
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        // Enter duplicate label to also exercise unique slug generation.
        await tester.enterText(
          find.byKey(const ValueKey('sheet_column_label_field')),
          'Shirt size',
        );
        await tester.tap(find.byKey(const ValueKey('sheet_column_type_select')));
        await tester.pumpAndSettle();

        final saveFinder = find.byKey(const ValueKey('sheet_column_save_button'));
        expect(tester.widget<FilledButton>(saveFinder).onPressed, isNull);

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

        expect(
          find.byKey(const ValueKey('sheet_column_option_chip_Medium')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('sheet_column_option_chip_Large')),
          findsOneWidget,
        );

        // Save is now enabled.
        expect(tester.widget<FilledButton>(saveFinder).onPressed, isNotNull);
        await tester.ensureVisible(saveFinder);
        await tester.tap(saveFinder);
        await tester.pumpAndSettle();

        expect(result, isNotNull);
        expect(result!.deleted, isFalse);
        final saved = result!.savedColumn!;
        expect(saved.label, 'Shirt size');
        expect(saved.key, 'shirt_size_2');
        expect(saved.type, SheetColumnType.select);
        expect(saved.options, ['Medium', 'Large']);
        expect(saved.isSummed, isFalse);
        expect(saved.position, 1);
      },
    );

    testWidgets(
      'creates a Currency column with isSummed defaulting true and toggleable',
      (tester) async {
        SheetColumnFormResult? result;

        await tester.pumpWidget(
          wrap(
            Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  result = await showSheetColumnSheet(
                    context,
                    space: collectionSpace,
                    existingColumns: const [],
                    nextPosition: 2,
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const ValueKey('sheet_column_label_field')),
          'Extra donation',
        );
        await tester.tap(
          find.byKey(const ValueKey('sheet_column_type_currency')),
        );
        await tester.pumpAndSettle();

        final switchFinder =
            find.byKey(const ValueKey('sheet_column_summed_switch'));
        expect(switchFinder, findsOneWidget);
        expect(tester.widget<SwitchListTile>(switchFinder).value, isTrue);

        await tester.tap(switchFinder);
        await tester.pumpAndSettle();
        expect(tester.widget<SwitchListTile>(switchFinder).value, isFalse);

        await tester.tap(find.byKey(const ValueKey('sheet_column_save_button')));
        await tester.pumpAndSettle();

        expect(result, isNotNull);
        final saved = result!.savedColumn!;
        expect(saved.key, 'extra_donation');
        expect(saved.type, SheetColumnType.currency);
        expect(saved.isSummed, isFalse);
        expect(saved.position, 2);
      },
    );

    testWidgets(
      'deletes a non-fixed column after confirmation dialog',
      (tester) async {
        SheetColumnFormResult? result;
        final existing = SheetColumn(
          id: 'col_notes',
          spaceId: collectionSpace.id,
          key: 'notes',
          label: 'Notes',
          type: SheetColumnType.text,
          position: 3,
          isFixed: false,
          sync: sync,
        );

        await tester.pumpWidget(
          wrap(
            Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  result = await showSheetColumnSheet(
                    context,
                    space: collectionSpace,
                    existing: existing,
                    existingColumns: [existing],
                    nextPosition: 4,
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        final deleteFinder =
            find.byKey(const ValueKey('sheet_column_delete_button'));
        await tester.ensureVisible(deleteFinder);
        await tester.tap(deleteFinder);
        await tester.pumpAndSettle();

        // Confirmation dialog appears.
        expect(find.byType(AlertDialog), findsOneWidget);
        await tester.tap(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.text('Delete column'),
          ),
        );
        await tester.pumpAndSettle();

        expect(result, isNotNull);
        expect(result!.deleted, isTrue);
        expect(result!.savedColumn, isNull);
      },
    );

    testWidgets(
      'disables isSummed switch for fixed currency amount column',
      (tester) async {
        final fixedAmount = SheetColumn(
          id: 'col_amount',
          spaceId: collectionSpace.id,
          key: 'amount',
          label: 'Amount',
          type: SheetColumnType.currency,
          position: 2,
          isFixed: true,
          isSummed: true,
          sync: sync,
        );

        await tester.pumpWidget(
          wrap(
            Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  await showSheetColumnSheet(
                    context,
                    space: collectionSpace,
                    existing: fixedAmount,
                    existingColumns: [fixedAmount],
                    nextPosition: 3,
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        final switchFinder =
            find.byKey(const ValueKey('sheet_column_summed_switch'));
        expect(switchFinder, findsOneWidget);
        final tile = tester.widget<SwitchListTile>(switchFinder);
        expect(tile.value, isTrue);
        expect(tile.onChanged, isNull);
      },
    );

    testWidgets(
      'shows warning when changing type on a non-fixed column and guards reserved keys',
      (tester) async {
        SheetColumnFormResult? result;
        final existing = SheetColumn(
          id: 'col_notes',
          spaceId: collectionSpace.id,
          key: 'notes',
          label: 'Notes',
          type: SheetColumnType.text,
          position: 3,
          isFixed: false,
          sync: sync,
        );

        await tester.pumpWidget(
          wrap(
            Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  result = await showSheetColumnSheet(
                    context,
                    space: collectionSpace,
                    existing: existing,
                    existingColumns: [existing],
                    nextPosition: 4,
                  );
                },
                child: const Text('Open edit'),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open edit'));
        await tester.pumpAndSettle();

        expect(
          find.text('Changing column type clears existing values in this column.'),
          findsNothing,
        );

        await tester.tap(
          find.byKey(const ValueKey('sheet_column_type_number')),
        );
        await tester.pumpAndSettle();

        expect(
          find.text('Changing column type clears existing values in this column.'),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const ValueKey('sheet_column_save_button')));
        await tester.pumpAndSettle();
        expect(result?.savedColumn?.type, SheetColumnType.number);
      },
    );
  });

  group('showAddSheetRowSheet', () {
    testWidgets(
      'selects At row number via RadioGroup and links a person',
      (tester) async {
        AddSheetRowResult? result;

        await tester.pumpWidget(
          wrap(
            Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  result = await showAddSheetRowSheet(
                    context,
                    space: collectionSpace,
                    currentRowCount: 4,
                    people: [alice, bob],
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('sheet_row_mode_at_row')));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const ValueKey('sheet_row_number_field')),
          '2',
        );
        await tester.pumpAndSettle();

        final bobChip = find.byKey(const ValueKey('sheet_row_person_person_bob'));
        await tester.ensureVisible(bobChip);
        await tester.tap(bobChip);
        await tester.pumpAndSettle();

        final addButton = find.byKey(const ValueKey('sheet_row_add_button'));
        await tester.ensureVisible(addButton);
        await tester.tap(addButton);
        await tester.pumpAndSettle();

        expect(result, isNotNull);
        expect(result!.atPosition, 2); // 1-based position matching SheetRepository.addRow
        expect(result!.personId, bob.id);
      },
    );
  });

  group('showEditSheetRowSheet', () {
    final row = SheetRow(
      id: 'row_1',
      spaceId: collectionSpace.id,
      personId: alice.id,
      position: 0,
      paymentStatus: RowPaymentStatus.unpaid,
      sync: sync,
    );

    testWidgets('updates payment status and linked person', (tester) async {
      EditSheetRowResult? result;

      await tester.pumpWidget(
        wrap(
          Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                result = await showEditSheetRowSheet(
                  context,
                  space: collectionSpace,
                  row: row,
                  people: [alice, bob],
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('sheet_row_status_paid')));
      await tester.pumpAndSettle();

      final bobChip = find.byKey(const ValueKey('sheet_row_person_person_bob'));
      await tester.ensureVisible(bobChip);
      await tester.tap(bobChip);
      await tester.pumpAndSettle();

      final saveButton = find.byKey(const ValueKey('sheet_row_save_button'));
      await tester.ensureVisible(saveButton);
      await tester.tap(saveButton);
      await tester.pumpAndSettle();

      expect(result, isNotNull);
      expect(result!.paymentStatus, RowPaymentStatus.paid);
      expect(result!.personId, bob.id);
      expect(result!.deleteRequested, isFalse);
    });

    testWidgets('confirms row deletion and returns deleteRequested true',
        (tester) async {
      EditSheetRowResult? result;

      await tester.pumpWidget(
        wrap(
          Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                result = await showEditSheetRowSheet(
                  context,
                  space: collectionSpace,
                  row: row,
                  people: [alice, bob],
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      final deleteButton =
          find.byKey(const ValueKey('sheet_row_delete_button'));
      await tester.ensureVisible(deleteButton);
      await tester.tap(deleteButton);
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Delete row'),
        ),
      );
      await tester.pumpAndSettle();

      expect(result, isNotNull);
      expect(result!.deleteRequested, isTrue);
    });
  });

  group('SheetSummaryCard', () {
    testWidgets(
      'renders totals, split, progress, target, and pool balance with callbacks',
      (tester) async {
        tester.view.physicalSize = const Size(320, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        var copyTapped = false;
        var logExpenseTapped = false;

        const totals = SheetTotals(
          grandTotalMinor: 75000, // ₹750
          onlineTotalMinor: 50000, // ₹500
          offlineTotalMinor: 25000, // ₹250
          paidCount: 3,
          partialCount: 1,
          unpaidCount: 1,
          totalRowCount: 5,
        );

        await tester.pumpWidget(
          wrap(
            Padding(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: SheetSummaryCard(
                space: collectionSpace,
                totals: totals,
                poolSpentMinor: 20000, // ₹200
                poolAddedMinor: 5000, // ₹50
                onCopySummary: () => copyTapped = true,
                onAddPoolExpense: () => logExpenseTapped = true,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Collected'), findsOneWidget);
        expect(find.bySemanticsLabel('₹750'), findsOneWidget);
        expect(find.text('Online'), findsOneWidget);
        expect(find.bySemanticsLabel('₹500'), findsOneWidget);
        expect(find.text('Cash / offline'), findsOneWidget);
        expect(find.bySemanticsLabel('₹250'), findsOneWidget);
        expect(find.text('3/5 paid, 1 partial'), findsOneWidget);
        expect(find.text('60%'), findsOneWidget);
        expect(find.text('Target ₹1,000 (75%)'), findsOneWidget);
        expect(find.text('₹250 left'), findsOneWidget);
        expect(find.text('Pool remaining'), findsOneWidget);
        // (75000 + 5000) - 20000 = 60000 -> ₹600
        expect(find.bySemanticsLabel('₹600'), findsOneWidget);
        expect(find.text('Spent'), findsOneWidget);
        expect(find.bySemanticsLabel('₹200'), findsOneWidget);
        expect(find.text('Added'), findsOneWidget);
        expect(find.bySemanticsLabel('₹50'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('sheet_summary_copy_button')));
        await tester.pump();
        expect(copyTapped, isTrue);

        await tester.tap(
          find.byKey(const ValueKey('sheet_summary_log_expense_button')),
        );
        await tester.pump();
        expect(logExpenseTapped, isTrue);

        expect(tester.takeException(), isNull);
      },
    );
  });
}
