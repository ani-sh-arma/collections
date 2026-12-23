import 'dart:convert';

import 'package:collections/core/database/database.dart';
import 'package:collections/core/database/drift_device_identity_provider.dart';
import 'package:collections/core/database/drift_sync_outbox_writer.dart';
import 'package:collections/core/database/seed.dart'
    show defaultPersonalSpaceId, selfPersonId;
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/repositories/drift/drift_backup_repository.dart';
import 'package:collections/core/repositories/drift/drift_budget_repository.dart';
import 'package:collections/core/repositories/drift/drift_category_repository.dart';
import 'package:collections/core/repositories/drift/drift_person_repository.dart';
import 'package:collections/core/repositories/drift/drift_plan_repository.dart';
import 'package:collections/core/repositories/drift/drift_settlement_repository.dart';
import 'package:collections/core/repositories/drift/drift_sheet_repository.dart';
import 'package:collections/core/repositories/drift/drift_space_repository.dart';
import 'package:collections/core/repositories/drift/drift_transaction_repository.dart';
import 'package:collections/core/repositories/preferences_repository.dart';
import 'package:collections/core/sync/sync_types.dart';
import 'package:collections/design/design.dart';
import 'package:collections/features/common/date_labels.dart';
import 'package:collections/features/space_detail/space_detail.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/sqlite_test_helper.dart';

void main() {
  ensureTestSqliteLoaded();

  late AppDatabase db;
  late DriftSpaceRepository spaceRepo;
  late DriftTransactionRepository txRepo;
  late DriftSettlementRepository settlementRepo;
  late DriftPlanRepository planRepo;
  late DriftBudgetRepository budgetRepo;
  late DriftCategoryRepository categoryRepo;
  late DriftPersonRepository personRepo;
  late DriftSheetRepository sheetRepo;
  late DriftBackupRepository backupRepo;
  late InMemoryPreferencesRepository prefsRepo;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    final outbox = DriftSyncOutboxWriter(db);
    final deviceId = DriftDeviceIdentityProvider(db);
    spaceRepo = DriftSpaceRepository(db, outbox, deviceId);
    txRepo = DriftTransactionRepository(db, outbox, deviceId);
    settlementRepo = DriftSettlementRepository(db, outbox, deviceId);
    planRepo = DriftPlanRepository(db, outbox, deviceId);
    budgetRepo = DriftBudgetRepository(db, outbox, deviceId);
    categoryRepo = DriftCategoryRepository(db, outbox, deviceId);
    personRepo = DriftPersonRepository(db, outbox, deviceId);
    sheetRepo = DriftSheetRepository(db, outbox, deviceId);
    backupRepo = DriftBackupRepository(db, deviceId);
    prefsRepo = InMemoryPreferencesRepository(defaultCurrencyCode: 'INR');

    // Trigger onCreate + initial seed (self, default categories, Personal space).
    await personRepo.getSelf();
  });

  tearDown(() async {
    await db.close();
  });

  Widget wrap(Widget child) {
    return MaterialApp(
      theme: AppTheme.light,
      home: child,
    );
  }

  Future<void> pumpUntilFound(
    WidgetTester tester,
    Finder finder, {
    int maxTicks = 25,
  }) async {
    for (var i = 0; i < maxTicks; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      if (finder.evaluate().isNotEmpty) return;
    }
  }

  Future<void> drainAsync(WidgetTester tester, [int ms = 80]) async {
    await tester.runAsync(
      () => Future<void>.delayed(Duration(milliseconds: ms)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }

  Future<void> disposeWidgetTree(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(Duration.zero);
    await tester.pump(const Duration(milliseconds: 20));
  }

  Future<void> addExpense({
    required String id,
    required String spaceId,
    required String title,
    required int amountMinor,
    required String categoryId,
    required int occurredAtMs,
  }) async {
    final sync = SyncMetadata.initial(nowMs: occurredAtMs);
    await txRepo.saveTransaction(
      transaction: LedgerTransaction(
        id: id,
        spaceId: spaceId,
        title: title,
        type: TransactionType.expense,
        amountMinor: amountMinor,
        currencyCode: 'INR',
        paymentMethod: PaymentMethod.upi,
        splitMode: SplitMode.none,
        categoryId: categoryId,
        occurredAtMs: occurredAtMs,
        sync: sync,
      ),
      payments: [
        TransactionPayment(
          id: '${id}_pay',
          transactionId: id,
          personId: selfPersonId,
          amountMinor: amountMinor,
          sync: sync,
        ),
      ],
    );
  }

  group('SpaceDetailPage', () {
    testWidgets(
      'renders Personal space with Activity, Budgets, Insights tabs and toggles lock banner and FAB',
      (tester) async {
        await tester.pumpWidget(
          wrap(
            SpaceDetailPage(
              spaceId: defaultPersonalSpaceId,
              spaceRepository: spaceRepo,
              transactionRepository: txRepo,
              settlementRepository: settlementRepo,
              planRepository: planRepo,
              budgetRepository: budgetRepo,
              categoryRepository: categoryRepo,
              personRepository: personRepo,
              preferencesRepository: prefsRepo,
              sheetRepository: sheetRepo,
            ),
          ),
        );

        await pumpUntilFound(tester, find.text('Personal'));

        expect(find.text('Personal'), findsOneWidget);
        expect(find.text('Activity'), findsOneWidget);
        expect(find.text('Budgets'), findsOneWidget);
        expect(find.text('Insights'), findsOneWidget);
        expect(find.byType(FloatingActionButton), findsOneWidget);
        expect(
          find.text('Locked. Unlock to add or edit entries.'),
          findsNothing,
        );

        // Switching to Insights hides contextual FAB.
        await tester.tap(find.text('Insights'));
        await tester.pumpAndSettle();
        expect(find.byType(FloatingActionButton), findsNothing);

        // Switching back to Activity restores contextual FAB.
        await tester.tap(find.text('Activity'));
        await tester.pumpAndSettle();
        expect(find.byType(FloatingActionButton), findsOneWidget);

        // Lock the space -> shows banner and hides FAB.
        await tester.tap(find.byTooltip('Lock space'));
        await pumpUntilFound(
          tester,
          find.text('Locked. Unlock to add or edit entries.'),
        );
        await tester.pumpAndSettle();
        expect(
          find.text('Locked. Unlock to add or edit entries.'),
          findsOneWidget,
        );
        expect(find.byType(FloatingActionButton), findsNothing);

        // Unlock again -> hides banner and restores FAB.
        await tester.tap(find.byTooltip('Unlock space'));
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pumpAndSettle();
        expect(find.text('Locked. Unlock to add or edit entries.'), findsNothing);
        expect(find.byType(FloatingActionButton), findsOneWidget);

        await disposeWidgetTree(tester);
      },
    );

    testWidgets(
      'renders archived banner with Unarchive button and disables creation FAB',
      (tester) async {
        final now = DateTime.now().millisecondsSinceEpoch;
        final archivedSpace = await spaceRepo.createSpace(
          Space(
            id: 'space_archived_test',
            title: 'Old Trip',
            kind: SpaceKind.split,
            currencyCode: 'INR',
            dateMs: now,
            enabledModules: {SpaceModule.activity, SpaceModule.balances},
            isArchived: true,
            sync: SyncMetadata.initial(nowMs: now),
          ),
          memberPersonIds: [selfPersonId],
        );

        await tester.pumpWidget(
          wrap(
            SpaceDetailPage(
              spaceId: archivedSpace.id,
              spaceRepository: spaceRepo,
              transactionRepository: txRepo,
              settlementRepository: settlementRepo,
              planRepository: planRepo,
              budgetRepository: budgetRepo,
              categoryRepository: categoryRepo,
              personRepository: personRepo,
              preferencesRepository: prefsRepo,
              sheetRepository: sheetRepo,
            ),
          ),
        );

        await pumpUntilFound(
          tester,
          find.text('This space is archived (read-only)'),
        );
        await tester.pumpAndSettle();

        expect(
          find.text('This space is archived (read-only)'),
          findsOneWidget,
        );
        expect(find.text('Unarchive'), findsOneWidget);
        expect(find.byType(FloatingActionButton), findsNothing);

        await tester.tap(find.text('Unarchive'));
        await tester.pumpAndSettle();

        expect(
          find.text('This space is archived (read-only)'),
          findsNothing,
        );
        expect(find.byType(FloatingActionButton), findsOneWidget);

        await disposeWidgetTree(tester);
      },
    );

    testWidgets(
      'Split space shows Activity split summary, settles transfers in Balances, and updates reactively',
      (tester) async {
        final now = DateTime.now().millisecondsSinceEpoch;
        final sync = SyncMetadata.initial(nowMs: now);

        await personRepo.createPerson(
          Person(
            id: 'person_rohan',
            name: 'Rohan',
            avatarColorKey: 'emerald',
            sync: sync,
          ),
        );
        await personRepo.createPerson(
          Person(
            id: 'person_priya',
            name: 'Priya',
            avatarColorKey: 'amber',
            sync: sync,
          ),
        );

        final splitSpace = await spaceRepo.createSpace(
          Space(
            id: 'space_split_goa',
            title: 'Goa trip',
            description: 'Weekend getaway',
            kind: SpaceKind.split,
            iconKey: 'flight',
            colorKey: 'cobalt',
            dateMs: now,
            currencyCode: 'INR',
            enabledModules: SpaceKind.split.defaultModules,
            sync: sync,
          ),
          memberPersonIds: const ['person_rohan', 'person_priya'],
        );

        await txRepo.saveTransaction(
          transaction: LedgerTransaction(
            id: 'tx_split_dinner',
            spaceId: splitSpace.id,
            title: 'Beach dinner',
            type: TransactionType.expense,
            amountMinor: 300000, // ₹3,000
            currencyCode: 'INR',
            paymentMethod: PaymentMethod.upi,
            splitMode: SplitMode.equal,
            categoryId: 'cat_food',
            occurredAtMs: now,
            sync: sync,
          ),
          payments: [
            TransactionPayment(
              id: 'pay_dinner_self',
              transactionId: 'tx_split_dinner',
              personId: selfPersonId,
              amountMinor: 300000,
              sync: sync,
            ),
          ],
          splits: [
            TransactionSplit(
              id: 'split_dinner_self',
              transactionId: 'tx_split_dinner',
              personId: selfPersonId,
              shareMinor: 100000,
              sync: sync,
            ),
            TransactionSplit(
              id: 'split_dinner_rohan',
              transactionId: 'tx_split_dinner',
              personId: 'person_rohan',
              shareMinor: 100000,
              sync: sync,
            ),
            TransactionSplit(
              id: 'split_dinner_priya',
              transactionId: 'tx_split_dinner',
              personId: 'person_priya',
              shareMinor: 100000,
              sync: sync,
            ),
          ],
        );

        await tester.pumpWidget(
          wrap(
            SpaceDetailPage(
              spaceId: splitSpace.id,
              spaceRepository: spaceRepo,
              transactionRepository: txRepo,
              settlementRepository: settlementRepo,
              planRepository: planRepo,
              budgetRepository: budgetRepo,
              categoryRepository: categoryRepo,
              personRepository: personRepo,
              preferencesRepository: prefsRepo,
              sheetRepository: sheetRepo,
            ),
          ),
        );

        await pumpUntilFound(tester, find.text('Goa trip'));
        await pumpUntilFound(tester, find.text('Beach dinner'));
        await tester.pumpAndSettle();

        expect(find.text('Total spent'), findsOneWidget);
        expect(find.text('Your share'), findsOneWidget);
        expect(find.text('You paid'), findsOneWidget);
        expect(find.bySemanticsLabel('₹1,000'), findsWidgets);
        expect(find.bySemanticsLabel('₹3,000'), findsWidgets);

        // Switch to Balances tab and verify transfers.
        await tester.tap(find.text('Balances'));
        await pumpUntilFound(tester, find.text('Rohan pays You'));
        await tester.pumpAndSettle();

        expect(find.text('Rohan pays You'), findsOneWidget);
        expect(find.text('Priya pays You'), findsOneWidget);
        expect(find.bySemanticsLabel('₹1,000'), findsWidgets);
        expect(find.text('Mark settled'), findsNWidgets(2));

        // Settle the first transfer via SpaceSettleSheet.
        await tester.tap(find.text('Mark settled').first);
        await pumpUntilFound(tester, find.text('Record settlement'));
        await tester.pumpAndSettle();

        final confirmButton = find.descendant(
          of: find.byType(BottomSheet),
          matching: find.widgetWithText(FilledButton, 'Mark settled'),
        );
        await tester.ensureVisible(confirmButton);
        await tester.tap(confirmButton);
        await pumpUntilFound(
          tester,
          find.text('Settlement recorded'),
        );
        for (var i = 0; i < 40; i++) {
          await tester.pump(const Duration(milliseconds: 50));
          if (find.text('Mark settled').evaluate().length == 1 &&
              find.text('Settled').evaluate().isEmpty) {
            break;
          }
        }
        await tester.pumpAndSettle();

        // Only one pending transfer remains and settlement history appears.
        expect(find.text('Mark settled'), findsOneWidget);
        expect(
          find.text('Priya pays You').evaluate().length +
              find.text('Rohan pays You').evaluate().length,
          1,
        );
        await tester.scrollUntilVisible(
          find.text('Settlement history'),
          200,
          scrollable: find
              .descendant(
                of: find.byType(BalancesTab),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        expect(find.text('Settlement history'), findsOneWidget);

        expect(tester.takeException(), isNull);
        await disposeWidgetTree(tester);
      },
    );

    testWidgets(
      'Plan space shows Plan first, creates item, records prefilled expense, and updates Activity',
      (tester) async {
        final now = DateTime.now().millisecondsSinceEpoch;
        final sync = SyncMetadata.initial(nowMs: now);

        final planSpace = await spaceRepo.createSpace(
          Space(
            id: 'space_plan_wedding',
            title: 'Wedding',
            description: 'Event planning budget',
            kind: SpaceKind.plan,
            iconKey: 'celebration',
            colorKey: 'cobalt',
            dateMs: now,
            currencyCode: 'INR',
            enabledModules: SpaceKind.plan.defaultModules,
            sync: sync,
          ),
        );

        await tester.pumpWidget(
          wrap(
            SpaceDetailPage(
              spaceId: planSpace.id,
              spaceRepository: spaceRepo,
              transactionRepository: txRepo,
              settlementRepository: settlementRepo,
              planRepository: planRepo,
              budgetRepository: budgetRepo,
              categoryRepository: categoryRepo,
              personRepository: personRepo,
              preferencesRepository: prefsRepo,
              sheetRepository: sheetRepo,
            ),
          ),
        );

        await pumpUntilFound(tester, find.text('Wedding'));
        await pumpUntilFound(tester, find.byTooltip('Add plan item'));
        await tester.pumpAndSettle();

        // Plan tab appears before Activity tab and is initially active.
        expect(
          tester.getTopLeft(find.text('Plan')).dx,
          lessThan(tester.getTopLeft(find.text('Activity')).dx),
        );
        expect(find.byTooltip('Add plan item'), findsOneWidget);

        // Add "Venue booking" estimated ₹20,000 via FAB.
        await tester.tap(find.byTooltip('Add plan item'));
        await pumpUntilFound(
          tester,
          find.byKey(const ValueKey('plan_item_title_field')),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const ValueKey('plan_item_title_field')),
          'Venue booking',
        );
        await tester.enterText(
          find.byKey(const ValueKey('plan_item_amount_field')),
          '20000',
        );
        final saveItemButton = find.widgetWithText(FilledButton, 'Save item');
        await tester.ensureVisible(saveItemButton);
        await tester.tap(saveItemButton);
        await tester.pump();
        await drainAsync(tester);
        await pumpUntilFound(tester, find.text('Venue booking'));
        await tester.pumpAndSettle();

        expect(find.text('Venue booking'), findsOneWidget);
        expect(find.text('Record expense'), findsOneWidget);

        // Record expense from the plan item -> opens prefilled QuickAdd.
        await tester.tap(find.text('Record expense'));
        await drainAsync(tester);
        await pumpUntilFound(
          tester,
          find.text('Linked to plan: Venue booking'),
        );
        await tester.pumpAndSettle();

        expect(find.text('Linked to plan: Venue booking'), findsOneWidget);

        final submitExpenseButton = find.byKey(
          const Key('quick_add_save_button'),
        );
        await tester.ensureVisible(submitExpenseButton);
        expect(
          tester.widget<FilledButton>(submitExpenseButton).onPressed,
          isNotNull,
        );
        await tester.tap(submitExpenseButton);
        await tester.pump();
        await drainAsync(tester, 150);
        await pumpUntilFound(tester, find.text('Mark paid'));
        await tester.pumpAndSettle();

        // Actual spend updates to ₹20,000 and snackbar offers Mark paid.
        expect(find.text('Mark paid'), findsOneWidget);
        expect(find.bySemanticsLabel('₹20,000'), findsWidgets);

        // Switch to Activity tab and verify linked expense appears in ledger.
        await tester.tap(find.text('Activity'));
        await drainAsync(tester);
        await pumpUntilFound(tester, find.text('Venue booking'));
        await tester.pumpAndSettle();

        expect(find.text('Venue booking'), findsOneWidget);
        expect(find.bySemanticsLabel('₹20,000'), findsWidgets);

        expect(tester.takeException(), isNull);
        await disposeWidgetTree(tester);
      },
    );

    testWidgets(
      'Collection space shows Sheet first, updates totals, logs pool expense, and locks',
      (tester) async {
        final now = DateTime.now().millisecondsSinceEpoch;
        final sync = SyncMetadata.initial(nowMs: now);

        final collectionSpace = await spaceRepo.createSpace(
          Space(
            id: 'space_collection_ganesh',
            title: 'Ganesh Utsav',
            description: 'Community collection',
            kind: SpaceKind.collection,
            iconKey: 'groups',
            colorKey: 'cobalt',
            dateMs: now,
            currencyCode: 'INR',
            perMemberTargetMinor: 50000, // ₹500
            enabledModules: const {SpaceModule.sheet, SpaceModule.activity},
            sync: sync,
          ),
        );
        await sheetRepo.createDefaultColumnsAndRows(
          collectionSpace.id,
          rowCount: 3,
        );

        await tester.pumpWidget(
          wrap(
            SpaceDetailPage(
              spaceId: collectionSpace.id,
              spaceRepository: spaceRepo,
              transactionRepository: txRepo,
              settlementRepository: settlementRepo,
              planRepository: planRepo,
              budgetRepository: budgetRepo,
              categoryRepository: categoryRepo,
              personRepository: personRepo,
              preferencesRepository: prefsRepo,
              sheetRepository: sheetRepo,
            ),
          ),
        );

        await pumpUntilFound(tester, find.text('Ganesh Utsav'));
        await pumpUntilFound(tester, find.byType(SheetTable));
        await tester.pumpAndSettle();

        // Sheet tab appears before Activity tab and Add row FAB is shown.
        expect(
          tester.getTopLeft(find.text('Sheet')).dx,
          lessThan(tester.getTopLeft(find.text('Activity')).dx),
        );
        expect(find.byTooltip('Add row'), findsOneWidget);

        // Enter '500' in the first row's currency cell and let it flush.
        final data = await tester.runAsync(
          () => sheetRepo.watchSheet(collectionSpace.id).first,
        );
        expect(data, isNotNull);
        final amountCol = data!.columns.firstWhere((c) => c.key == 'amount');
        final row1 = data.rows.first;

        final amountCell = find.byKey(
          ValueKey('sheet_cell_${row1.id}_${amountCol.id}'),
        );
        await tester.ensureVisible(amountCell);
        await tester.tap(amountCell);
        await tester.pump();
        await tester.enterText(amountCell, '500');
        await tester.pump(const Duration(milliseconds: 350));
        await drainAsync(tester, 150);
        await pumpUntilFound(tester, find.text('1/3 paid'));
        await tester.pumpAndSettle();

        // Scroll back to top so SheetSummaryCard is visible.
        final sheetList = find
            .descendant(
              of: find.byType(SheetTab),
              matching: find.byType(Scrollable),
            )
            .first;
        await tester.drag(sheetList, const Offset(0, 400));
        await tester.pumpAndSettle();

        int summaryAmountCount(String formatted) {
          final amounts = tester.widgetList<AnimatedAmount>(
            find.descendant(
              of: find.byType(SheetSummaryCard),
              matching: find.byType(AnimatedAmount),
            ),
          );
          return amounts.where((w) => w.money?.format() == formatted).length;
        }

        expect(find.text('1/3 paid'), findsOneWidget);
        expect(summaryAmountCount('₹500'), greaterThanOrEqualTo(1));

        // Tap Log expense -> opens prefilled QuickAddExpenseSheet (Add pool expense).
        final logExpenseButton = find.byKey(
          const ValueKey('sheet_summary_log_expense_button'),
        );
        await tester.ensureVisible(logExpenseButton);
        await tester.tap(logExpenseButton);
        await drainAsync(tester);
        await pumpUntilFound(tester, find.text('Add pool expense'));
        await tester.pumpAndSettle();

        expect(find.text('Add pool expense'), findsOneWidget);

        await tester.enterText(
          find.byKey(const Key('quick_add_amount_field')),
          '200',
        );
        await tester.enterText(
          find.byKey(const Key('quick_add_title_field')),
          'Flowers',
        );
        await tester.pump();

        final saveButton = find.byKey(const Key('quick_add_save_button'));
        await tester.ensureVisible(saveButton);
        await tester.tap(saveButton);
        await tester.pump();
        await drainAsync(tester, 200);
        await pumpUntilFound(tester, find.text('Pool remaining'));
        await tester.pumpAndSettle();

        // Pool remaining reactively updates to ₹300 (₹500 - ₹200).
        expect(summaryAmountCount('₹300'), greaterThanOrEqualTo(1));
        expect(summaryAmountCount('₹200'), greaterThanOrEqualTo(1));

        // Switch to Activity tab and verify Flowers appears.
        await tester.tap(find.text('Activity'));
        await drainAsync(tester);
        await pumpUntilFound(tester, find.text('Flowers'));
        await tester.pumpAndSettle();
        expect(find.text('Flowers'), findsOneWidget);

        // Switch back to Sheet, lock the space -> banner appears and FAB hides.
        await tester.tap(find.text('Sheet'));
        await drainAsync(tester);
        await tester.pumpAndSettle();
        expect(find.byTooltip('Add row'), findsOneWidget);

        await tester.tap(find.byTooltip('Lock space'));
        await pumpUntilFound(
          tester,
          find.text('Locked. Unlock to add or edit entries.'),
        );
        await tester.pumpAndSettle();

        expect(
          find.text('Locked. Unlock to add or edit entries.'),
          findsOneWidget,
        );
        expect(find.byTooltip('Add row'), findsNothing);

        expect(tester.takeException(), isNull);
        await disposeWidgetTree(tester);
      },
    );

    testWidgets(
      'Activity tab Export CSV produces RFC-4180 CSV with recorded transactions',
      (tester) async {
        final now = DateTime.now().millisecondsSinceEpoch;
        await addExpense(
          id: 'tx_export_1',
          spaceId: defaultPersonalSpaceId,
          title: 'Coffee, "Latte"',
          amountMinor: 45000, // ₹450
          categoryId: 'cat_food',
          occurredAtMs: now,
        );

        String? capturedContent;
        String? capturedFileName;
        Rect? capturedOrigin;

        await tester.pumpWidget(
          wrap(
            SpaceDetailPage(
              spaceId: defaultPersonalSpaceId,
              spaceRepository: spaceRepo,
              transactionRepository: txRepo,
              settlementRepository: settlementRepo,
              planRepository: planRepo,
              budgetRepository: budgetRepo,
              categoryRepository: categoryRepo,
              personRepository: personRepo,
              preferencesRepository: prefsRepo,
              sheetRepository: sheetRepo,
              backupRepository: backupRepo,
              shareFile: ({
                required content,
                required fileName,
                text,
                subject,
                sharePositionOrigin,
              }) async {
                capturedContent = content;
                capturedFileName = fileName;
                capturedOrigin = sharePositionOrigin;
              },
            ),
          ),
        );

        await pumpUntilFound(tester, find.text('Personal'));
        await pumpUntilFound(tester, find.text('Coffee, "Latte"'));
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('Space options'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Export CSV'));
        await drainAsync(tester, 200);

        expect(capturedFileName, endsWith('.csv'));
        expect(capturedOrigin, isNotNull);
        expect(capturedContent, isNotNull);
        expect(capturedContent!, contains('Date,Title,Type,Category,Amount'));
        expect(capturedContent!, contains('"Coffee, ""Latte"""'));
        expect(capturedContent!, contains('₹450'));

        expect(tester.takeException(), isNull);
        await disposeWidgetTree(tester);
      },
    );

    testWidgets(
      'all-module space uses scrollable chip strip without truncation and switches tabs on tap',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final now = DateTime.now().millisecondsSinceEpoch;
        final fullSpace = await spaceRepo.createSpace(
          Space(
            id: 'space_six_modules',
            title: 'Everything Space',
            kind: SpaceKind.split,
            currencyCode: 'INR',
            dateMs: now,
            enabledModules: SpaceModule.values.toSet(),
            sync: SyncMetadata.initial(nowMs: now),
          ),
          memberPersonIds: [selfPersonId],
        );

        await tester.pumpWidget(
          wrap(
            SpaceDetailPage(
              spaceId: fullSpace.id,
              spaceRepository: spaceRepo,
              transactionRepository: txRepo,
              settlementRepository: settlementRepo,
              planRepository: planRepo,
              budgetRepository: budgetRepo,
              categoryRepository: categoryRepo,
              personRepository: personRepo,
              preferencesRepository: prefsRepo,
              sheetRepository: sheetRepo,
            ),
          ),
        );

        await pumpUntilFound(tester, find.text('Everything Space'));
        await tester.pumpAndSettle();

        expect(find.byType(SlidingSegmentedControl<SpaceModule>), findsNothing);

        final expectedLabels = [
          'Activity',
          'Balances',
          'Statements',
          'Sheet',
          'Plan',
          'Budgets',
          'Insights',
        ];
        for (final label in expectedLabels) {
          final labelFinder = find.text(label);
          expect(labelFinder, findsOneWidget);
          final textWidget = tester.widget<Text>(labelFinder);
          expect(textWidget.softWrap, isFalse);
          expect(textWidget.maxLines, 1);
          expect(textWidget.overflow, isNot(TextOverflow.ellipsis));
        }

        await tester.ensureVisible(find.text('Insights'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Insights'));
        await tester.pumpAndSettle();
        expect(find.byType(FloatingActionButton), findsNothing);

        await tester.ensureVisible(find.text('Budgets'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Budgets'));
        await tester.pumpAndSettle();
        expect(find.byTooltip('Add budget'), findsOneWidget);

        expect(tester.takeException(), isNull);
        await disposeWidgetTree(tester);
      },
    );

    testWidgets(
      'Split space opens Statements tab with member switcher, hero verdict, waterfall chart, and share CTA',
      (tester) async {
        final now = DateTime.now().millisecondsSinceEpoch;
        final sync = SyncMetadata.initial(nowMs: now);

        await personRepo.createPerson(
          Person(
            id: 'person_rohan_stmt',
            name: 'Rohan',
            avatarColorKey: 'emerald',
            sync: sync,
          ),
        );
        await personRepo.createPerson(
          Person(
            id: 'person_priya_stmt',
            name: 'Priya',
            avatarColorKey: 'amber',
            sync: sync,
          ),
        );

        final splitSpace = await spaceRepo.createSpace(
          Space(
            id: 'space_split_statements',
            title: 'Manali trip',
            kind: SpaceKind.split,
            currencyCode: 'INR',
            dateMs: now,
            enabledModules: SpaceKind.split.defaultModules,
            sync: sync,
          ),
          memberPersonIds: const [
            selfPersonId,
            'person_rohan_stmt',
            'person_priya_stmt',
          ],
        );

        await txRepo.saveTransaction(
          transaction: LedgerTransaction(
            id: 'tx_stmt_hotel',
            spaceId: splitSpace.id,
            title: 'Hotel booking',
            type: TransactionType.expense,
            amountMinor: 300000,
            currencyCode: 'INR',
            paymentMethod: PaymentMethod.upi,
            splitMode: SplitMode.equal,
            categoryId: 'cat_food',
            occurredAtMs: now,
            sync: sync,
          ),
          payments: [
            TransactionPayment(
              id: 'pay_stmt_hotel_self',
              transactionId: 'tx_stmt_hotel',
              personId: selfPersonId,
              amountMinor: 300000,
              sync: sync,
            ),
          ],
          splits: [
            TransactionSplit(
              id: 'split_stmt_hotel_self',
              transactionId: 'tx_stmt_hotel',
              personId: selfPersonId,
              shareMinor: 100000,
              sync: sync,
            ),
            TransactionSplit(
              id: 'split_stmt_hotel_rohan',
              transactionId: 'tx_stmt_hotel',
              personId: 'person_rohan_stmt',
              shareMinor: 100000,
              sync: sync,
            ),
            TransactionSplit(
              id: 'split_stmt_hotel_priya',
              transactionId: 'tx_stmt_hotel',
              personId: 'person_priya_stmt',
              shareMinor: 100000,
              sync: sync,
            ),
          ],
        );

        await tester.pumpWidget(
          wrap(
            SpaceDetailPage(
              spaceId: splitSpace.id,
              spaceRepository: spaceRepo,
              transactionRepository: txRepo,
              settlementRepository: settlementRepo,
              planRepository: planRepo,
              budgetRepository: budgetRepo,
              categoryRepository: categoryRepo,
              personRepository: personRepo,
              preferencesRepository: prefsRepo,
              sheetRepository: sheetRepo,
            ),
          ),
        );

        await pumpUntilFound(tester, find.text('Manali trip'));
        await pumpUntilFound(tester, find.text('Statements'));
        await tester.pumpAndSettle();

        expect(find.text('Activity'), findsOneWidget);
        expect(find.text('Balances'), findsOneWidget);
        expect(find.text('Statements'), findsOneWidget);

        await tester.tap(find.text('Statements'));
        await pumpUntilFound(tester, find.byType(MemberStatementView));
        await pumpUntilFound(tester, find.byType(MemberSettlementHeroCard));
        await tester.pumpAndSettle();

        // Contextual FAB is hidden on Statements tab because of the Share CTA.
        expect(find.byType(FloatingActionButton), findsNothing);
        // Member switcher, hero verdict, waterfall chart, and share CTA render.
        expect(find.text('Rohan'), findsWidgets);
        expect(find.text('Priya'), findsWidgets);
        expect(find.byType(MemberSettlementHeroCard), findsOneWidget);
        expect(find.byType(BalanceWaterfallCard), findsOneWidget);
        expect(
          find.byKey(const Key('statement_primary_share_button')),
          findsOneWidget,
        );

        expect(tester.takeException(), isNull);
        await disposeWidgetTree(tester);
      },
    );

    testWidgets(
      'Activity swipe-to-delete asks for confirmation before removing entry',
      (tester) async {
        final now = DateTime.now().millisecondsSinceEpoch;
        await addExpense(
          id: 'tx_swipe_confirm',
          spaceId: defaultPersonalSpaceId,
          title: 'Metro pass',
          amountMinor: 50000, // ₹500
          categoryId: 'cat_travel',
          occurredAtMs: now,
        );

        await tester.pumpWidget(
          wrap(
            SpaceDetailPage(
              spaceId: defaultPersonalSpaceId,
              spaceRepository: spaceRepo,
              transactionRepository: txRepo,
              settlementRepository: settlementRepo,
              planRepository: planRepo,
              budgetRepository: budgetRepo,
              categoryRepository: categoryRepo,
              personRepository: personRepo,
              preferencesRepository: prefsRepo,
              sheetRepository: sheetRepo,
            ),
          ),
        );

        await pumpUntilFound(tester, find.text('Metro pass'));
        await tester.pumpAndSettle();

        final dismissible = find.byKey(const ValueKey('activity_tx_tx_swipe_confirm'));

        // First swipe -> cancel keeps the entry.
        await tester.drag(dismissible, const Offset(-500, 0));
        await tester.pumpAndSettle();
        expect(find.text('Delete entry?'), findsOneWidget);
        await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
        await tester.pumpAndSettle();
        expect(find.text('Metro pass'), findsOneWidget);

        // Second swipe -> confirm removes the entry.
        await tester.drag(dismissible, const Offset(-500, 0));
        await tester.pumpAndSettle();
        expect(find.text('Delete entry?'), findsOneWidget);
        await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
        await tester.pumpAndSettle();

        final remaining = await tester.runAsync(
          () => txRepo.watchSpaceTransactions(defaultPersonalSpaceId).first,
        );
        expect(remaining, isEmpty);

        await disposeWidgetTree(tester);
      },
    );

    testWidgets(
      'Collection space Sheet tab exports CSV and single-space v2 JSON',
      (tester) async {
        final now = DateTime.now().millisecondsSinceEpoch;
        final sync = SyncMetadata.initial(nowMs: now);

        final otherSpace = await spaceRepo.createSpace(
          Space(
            id: 'space_other_excluded',
            title: 'Excluded space',
            description: '',
            kind: SpaceKind.personal,
            iconKey: 'wallet',
            colorKey: 'slate',
            dateMs: now,
            currencyCode: 'INR',
            enabledModules: SpaceKind.personal.defaultModules,
            sync: sync,
          ),
        );

        final collectionSpace = await spaceRepo.createSpace(
          Space(
            id: 'space_collection_export',
            title: 'Diwali Fund',
            description: 'Building collection',
            kind: SpaceKind.collection,
            iconKey: 'groups',
            colorKey: 'cobalt',
            dateMs: now,
            currencyCode: 'INR',
            enabledModules: const {SpaceModule.sheet, SpaceModule.activity},
            sync: sync,
          ),
        );
        await sheetRepo.createDefaultColumnsAndRows(
          collectionSpace.id,
          rowCount: 2,
        );
        final sheetData = await tester.runAsync(
          () => sheetRepo.watchSheet(collectionSpace.id).first,
        );
        expect(sheetData, isNotNull);
        final roomCol = sheetData!.columns.firstWhere((c) => c.key == 'room');
        final amountCol = sheetData.columns.firstWhere((c) => c.key == 'amount');
        final firstRow = sheetData.rows.first;
        await tester.runAsync(
          () => sheetRepo.upsertCell(
            rowId: firstRow.id,
            columnId: roomCol.id,
            valueText: 'B-204',
          ),
        );
        await tester.runAsync(
          () => sheetRepo.upsertCell(
            rowId: firstRow.id,
            columnId: amountCol.id,
            valueMinor: 75000, // ₹750
          ),
        );

        final shares = <({String fileName, String content})>[];
        await tester.pumpWidget(
          wrap(
            SpaceDetailPage(
              spaceId: collectionSpace.id,
              spaceRepository: spaceRepo,
              transactionRepository: txRepo,
              settlementRepository: settlementRepo,
              planRepository: planRepo,
              budgetRepository: budgetRepo,
              categoryRepository: categoryRepo,
              personRepository: personRepo,
              preferencesRepository: prefsRepo,
              sheetRepository: sheetRepo,
              backupRepository: backupRepo,
              shareFile: ({
                required content,
                required fileName,
                text,
                subject,
                sharePositionOrigin,
              }) async {
                shares.add((fileName: fileName, content: content));
              },
            ),
          ),
        );

        await pumpUntilFound(tester, find.text('Diwali Fund'));
        await pumpUntilFound(tester, find.byType(SheetTable));
        await tester.pumpAndSettle();

        // Export sheet CSV.
        await tester.tap(find.byTooltip('Space options'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Export CSV'));
        await drainAsync(tester, 200);

        expect(shares.length, 1);
        expect(shares[0].fileName, endsWith('.csv'));
        expect(shares[0].content, contains('Room'));
        expect(shares[0].content, contains('B-204'));
        expect(shares[0].content, contains('₹750'));

        // Export single-space JSON.
        await tester.tap(find.byTooltip('Space options'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Export space JSON'));
        for (var i = 0; i < 30 && shares.length < 2; i++) {
          await drainAsync(tester, 50);
        }

        expect(
          find.text('Could not export space JSON.'),
          findsNothing,
        );
        expect(shares.length, 2);
        expect(shares[1].fileName, endsWith('.json'));
        final decoded = jsonDecode(shares[1].content) as Map<String, Object?>;
        expect(decoded['schemaVersion'], 2);
        final exportedSpaces =
            (decoded['spaces'] as List<Object?>).cast<Map<String, Object?>>();
        expect(exportedSpaces.length, 1);
        expect(exportedSpaces.single['id'], collectionSpace.id);
        expect(
          exportedSpaces.any((s) => s['id'] == otherSpace.id),
          isFalse,
        );

        expect(tester.takeException(), isNull);
        await disposeWidgetTree(tester);
      },
    );
  });

  group('BudgetsTab', () {
    testWidgets('saves a budget via form sheet and displays progress row', (
      tester,
    ) async {
      final space = (await spaceRepo.getSpaceById(defaultPersonalSpaceId))!;
      final categories =
          await tester.runAsync(() => categoryRepo.watchCategories().first) ??
          const <Category>[];
      final categoriesById = {for (final c in categories) c.id: c};

      final now = DateTime.now().toUtc();
      await addExpense(
        id: 'tx_food_budget',
        spaceId: space.id,
        title: 'Dinner',
        amountMinor: 200000, // ₹2,000
        categoryId: 'cat_food',
        occurredAtMs: DateTime.utc(now.year, now.month, 10).millisecondsSinceEpoch,
      );

      await tester.pumpWidget(
        wrap(
          Scaffold(
            body: BudgetsTab(
              space: space,
              categoriesById: categoriesById,
              budgetRepo: budgetRepo,
              initialMonthKey: monthKeyOf(now),
            ),
          ),
        ),
      );

      await pumpUntilFound(tester, find.text('No budgets yet'));
      await tester.tap(find.text('Add budget'));
      await tester.pumpAndSettle();

      expect(find.text('Add budget'), findsWidgets);
      await tester.enterText(find.byType(TextField), '3000 + 2000');
      await tester.pump();
      expect(find.text('= ₹5,000'), findsOneWidget);

      await tester.ensureVisible(find.text('Save budget'));
      await tester.tap(find.text('Save budget'));
      await tester.pumpAndSettle();
      await pumpUntilFound(tester, find.text('Overall budget'));
      await tester.pumpAndSettle();

      expect(find.byType(BottomSheet), findsNothing);
      expect(find.text('Overall budget'), findsOneWidget);
      expect(find.text('Monthly'), findsOneWidget);
      expect(find.text('₹2,000 / ₹5,000'), findsOneWidget);
      expect(find.text('₹3,000 left'), findsOneWidget);
      expect(find.text('40%'), findsOneWidget);

      await disposeWidgetTree(tester);
    });

    testWidgets('swipe-to-delete asks for confirmation before deleting budget',
        (tester) async {
      final space = (await spaceRepo.getSpaceById(defaultPersonalSpaceId))!;
      final categories =
          await tester.runAsync(() => categoryRepo.watchCategories().first) ??
          const <Category>[];
      final categoriesById = {for (final c in categories) c.id: c};
      final now = DateTime.now().toUtc();
      final sync = SyncMetadata.initial(nowMs: now.millisecondsSinceEpoch);

      await budgetRepo.saveBudget(
        Budget(
          id: 'budget_confirm_test',
          spaceId: space.id,
          categoryId: 'cat_food',
          limitMinor: 500000,
          period: BudgetPeriod.monthly,
          sync: sync,
        ),
      );

      await tester.pumpWidget(
        wrap(
          Scaffold(
            body: BudgetsTab(
              space: space,
              categoriesById: categoriesById,
              budgetRepo: budgetRepo,
              initialMonthKey: monthKeyOf(now),
            ),
          ),
        ),
      );

      await pumpUntilFound(tester, find.text('Food & Dining'));
      await tester.pumpAndSettle();

      final dismissible = find.byKey(const ValueKey('budget_budget_confirm_test'));

      // Cancel keeps budget.
      await tester.drag(dismissible, const Offset(-500, 0));
      await tester.pumpAndSettle();
      expect(find.text('Delete budget?'), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('Food & Dining'), findsOneWidget);

      // Confirm deletes budget.
      await tester.drag(dismissible, const Offset(-500, 0));
      await tester.pumpAndSettle();
      expect(find.text('Delete budget?'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();

      final remaining = await tester.runAsync(
        () => budgetRepo.watchBudgets(space.id, monthKey: monthKeyOf(now)).first,
      );
      expect(remaining, isEmpty);

      await disposeWidgetTree(tester);
    });
  });

  group('InsightsTab', () {
    testWidgets(
      'renders donut breakdown and 6-month bar trend with interactive selection',
      (tester) async {
        final space = (await spaceRepo.getSpaceById(defaultPersonalSpaceId))!;
        final categories =
            await tester.runAsync(() => categoryRepo.watchCategories().first) ??
            const <Category>[];
        final categoriesById = {for (final c in categories) c.id: c};

        final now = DateTime.now();
        final thisMonthMs = DateTime(now.year, now.month, 5, 12).millisecondsSinceEpoch;
        final lastMonth = DateTime(now.year, now.month - 1, 10, 12);

        await addExpense(
          id: 'tx_ins_food',
          spaceId: space.id,
          title: 'Lunch',
          amountMinor: 300000, // ₹3,000
          categoryId: 'cat_food',
          occurredAtMs: thisMonthMs,
        );
        await addExpense(
          id: 'tx_ins_travel',
          spaceId: space.id,
          title: 'Cab',
          amountMinor: 100000, // ₹1,000
          categoryId: 'cat_travel',
          occurredAtMs: thisMonthMs,
        );
        await addExpense(
          id: 'tx_ins_prev',
          spaceId: space.id,
          title: 'Flight',
          amountMinor: 500000, // ₹5,000
          categoryId: 'cat_travel',
          occurredAtMs: lastMonth.millisecondsSinceEpoch,
        );

        await tester.pumpWidget(
          wrap(
            Scaffold(
              body: InsightsTab(
                space: space,
                categoriesById: categoriesById,
                transactionRepo: txRepo,
              ),
            ),
          ),
        );

        await pumpUntilFound(tester, find.text('Category breakdown'));
        await tester.pumpAndSettle();

        expect(find.text('Category breakdown'), findsOneWidget);
        expect(find.text('Total spent'), findsOneWidget);
        expect(find.text('Food & Dining'), findsOneWidget);
        expect(find.text('Travel'), findsOneWidget);
        expect(find.text('75%'), findsOneWidget);
        expect(find.text('25%'), findsOneWidget);
        expect(find.text('Six-month trend'), findsOneWidget);
        expect(
          find.text('${formatMonthKey(monthKeyOf(now))}: ₹4,000'),
          findsOneWidget,
        );

        // Toggle category legend row -> updates donut center label.
        await tester.tap(find.text('Food & Dining'));
        await tester.pumpAndSettle();
        expect(find.text('Food & Dining'), findsNWidgets(2));
        expect(find.text('Total spent'), findsNothing);

        // Scroll to trend card and tap previous month label -> updates readout.
        final prevShortMonth = formatShortMonth(monthKeyOf(lastMonth));
        await tester.ensureVisible(find.text(prevShortMonth));
        await tester.pumpAndSettle();
        await tester.tap(find.text(prevShortMonth));
        await tester.pumpAndSettle();
        expect(
          find.text('${formatMonthKey(monthKeyOf(lastMonth))}: ₹5,000'),
          findsOneWidget,
        );

        expect(tester.takeException(), isNull);
        await disposeWidgetTree(tester);
      },
    );

    testWidgets(
      'keeps 6-month trend card visible when current month has 0 expenses',
      (tester) async {
        final space = (await spaceRepo.getSpaceById(defaultPersonalSpaceId))!;
        final categories =
            await tester.runAsync(() => categoryRepo.watchCategories().first) ??
            const <Category>[];
        final categoriesById = {for (final c in categories) c.id: c};

        final now = DateTime.now();
        final lastMonth = DateTime(now.year, now.month - 1, 10, 12);

        await addExpense(
          id: 'tx_ins_only_prev',
          spaceId: space.id,
          title: 'Hotel',
          amountMinor: 500000, // ₹5,000
          categoryId: 'cat_travel',
          occurredAtMs: lastMonth.millisecondsSinceEpoch,
        );

        await tester.pumpWidget(
          wrap(
            Scaffold(
              body: InsightsTab(
                space: space,
                categoriesById: categoriesById,
                transactionRepo: txRepo,
              ),
            ),
          ),
        );

        await pumpUntilFound(tester, find.text('Six-month trend'));
        await tester.pumpAndSettle();

        expect(find.text('No expenses this month'), findsOneWidget);
        expect(find.text('Six-month trend'), findsOneWidget);
        expect(find.text('Category breakdown'), findsNothing);

        await disposeWidgetTree(tester);
      },
    );
  });

  group('ActivityTab pool consistency', () {
    testWidgets(
      'includes sheetCollectedMinor in pool remaining when space has sheet module',
      (tester) async {
        final now = DateTime.now().millisecondsSinceEpoch;
        final sheetSpace = await spaceRepo.createSpace(
          Space(
            id: 'space_sheet_pool_check',
            title: 'Hostel Fund',
            kind: SpaceKind.collection,
            currencyCode: 'INR',
            dateMs: now,
            enabledModules: {SpaceModule.sheet, SpaceModule.activity},
            sync: SyncMetadata.initial(nowMs: now),
          ),
          memberPersonIds: [selfPersonId],
        );

        final sync = SyncMetadata.initial(nowMs: now);
        await txRepo.saveTransaction(
          transaction: LedgerTransaction(
            id: 'tx_pool_out_act',
            spaceId: sheetSpace.id,
            title: 'Water cans',
            type: TransactionType.poolOut,
            amountMinor: 75000, // ₹750
            currencyCode: 'INR',
            paymentMethod: PaymentMethod.upi,
            splitMode: SplitMode.none,
            occurredAtMs: now,
            sync: sync,
          ),
        );

        await tester.pumpWidget(
          wrap(
            Scaffold(
              body: ActivityTab(
                space: sheetSpace,
                categoriesById: const {},
                personNames: const {},
                transactionRepo: txRepo,
                sheetCollectedMinor: 200000, // ₹2,000
              ),
            ),
          ),
        );

        await pumpUntilFound(tester, find.text('Pool remaining'));
        await tester.pumpAndSettle();

        expect(find.text('Pool remaining'), findsOneWidget);
        expect(find.bySemanticsLabel('₹1,250'), findsOneWidget);

        await disposeWidgetTree(tester);
      },
    );
  });

  group('BudgetsTab context-aware trip mode', () {
    testWidgets(
      'hides month switcher on split space without monthly budgets and defaults new budget to Total',
      (tester) async {
        final now = DateTime.now().millisecondsSinceEpoch;
        final tripSpace = await spaceRepo.createSpace(
          Space(
            id: 'space_trip_budget_ctx',
            title: 'Spiti Trip',
            kind: SpaceKind.split,
            currencyCode: 'INR',
            dateMs: now,
            enabledModules: {
              SpaceModule.activity,
              SpaceModule.balances,
              SpaceModule.budgets,
            },
            sync: SyncMetadata.initial(nowMs: now),
          ),
          memberPersonIds: [selfPersonId],
        );

        await tester.pumpWidget(
          wrap(
            Scaffold(
              body: BudgetsTab(
                space: tripSpace,
                categoriesById: const {},
                budgetRepo: budgetRepo,
              ),
            ),
          ),
        );

        await pumpUntilFound(tester, find.text('No budgets yet'));
        await tester.pumpAndSettle();

        expect(find.byTooltip('Previous month'), findsNothing);
        expect(find.byTooltip('Next month'), findsNothing);
        expect(
          find.text(
            'Set an overall or per-category spending cap for this space.',
          ),
          findsOneWidget,
        );

        await tester.tap(find.text('Add budget'));
        await pumpUntilFound(tester, find.text('Limit amount'));
        await tester.pumpAndSettle();

        final segmented = tester.widget<SlidingSegmentedControl<BudgetPeriod>>(
          find.byType(SlidingSegmentedControl<BudgetPeriod>),
        );
        expect(segmented.selected, BudgetPeriod.total);

        await disposeWidgetTree(tester);
      },
    );

    testWidgets(
      'keeps month switcher visible when navigating away from a month with a monthly budget',
      (tester) async {
        final now = DateTime.now().millisecondsSinceEpoch;
        final sync = SyncMetadata.initial(nowMs: now);
        final tripSpace = await spaceRepo.createSpace(
          Space(
            id: 'space_trip_monthly_nav',
            title: 'June Trip',
            kind: SpaceKind.split,
            currencyCode: 'INR',
            dateMs: now,
            enabledModules: {
              SpaceModule.activity,
              SpaceModule.balances,
              SpaceModule.budgets,
            },
            sync: sync,
          ),
          memberPersonIds: [selfPersonId],
        );

        await budgetRepo.saveBudget(
          Budget(
            id: 'budget_june_monthly',
            spaceId: tripSpace.id,
            limitMinor: 500000,
            period: BudgetPeriod.monthly,
            monthKey: '2026-06',
            sync: sync,
          ),
        );

        await tester.pumpWidget(
          wrap(
            Scaffold(
              body: BudgetsTab(
                space: tripSpace,
                categoriesById: const {},
                budgetRepo: budgetRepo,
                initialMonthKey: '2026-06',
              ),
            ),
          ),
        );

        await pumpUntilFound(tester, find.text('Overall budget'));
        await tester.pumpAndSettle();

        expect(find.byTooltip('Previous month'), findsOneWidget);
        expect(find.byTooltip('Next month'), findsOneWidget);
        expect(find.text('Overall budget'), findsOneWidget);

        // Advance to July (no monthly budgets in 2026-07).
        await tester.tap(find.byTooltip('Next month'));
        await pumpUntilFound(tester, find.text('No budgets yet'));
        await tester.pumpAndSettle();

        expect(find.byTooltip('Previous month'), findsOneWidget);
        expect(find.byTooltip('Next month'), findsOneWidget);

        // Navigate back to June and verify the budget reappears.
        await tester.tap(find.byTooltip('Previous month'));
        await pumpUntilFound(tester, find.text('Overall budget'));
        await tester.pumpAndSettle();

        expect(find.text('Overall budget'), findsOneWidget);

        await disposeWidgetTree(tester);
      },
    );
  });
}
