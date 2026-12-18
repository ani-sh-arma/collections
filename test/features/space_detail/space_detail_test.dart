import 'package:collections/core/database/database.dart';
import 'package:collections/core/database/drift_device_identity_provider.dart';
import 'package:collections/core/database/drift_sync_outbox_writer.dart';
import 'package:collections/core/database/seed.dart'
    show defaultPersonalSpaceId, selfPersonId;
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/repositories/drift/drift_budget_repository.dart';
import 'package:collections/core/repositories/drift/drift_category_repository.dart';
import 'package:collections/core/repositories/drift/drift_person_repository.dart';
import 'package:collections/core/repositories/drift/drift_space_repository.dart';
import 'package:collections/core/repositories/drift/drift_transaction_repository.dart';
import 'package:collections/core/repositories/drift_event_repository.dart';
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
  late DriftBudgetRepository budgetRepo;
  late DriftCategoryRepository categoryRepo;
  late DriftPersonRepository personRepo;
  late DriftEventRepository eventRepo;
  late InMemoryPreferencesRepository prefsRepo;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    final outbox = DriftSyncOutboxWriter(db);
    final deviceId = DriftDeviceIdentityProvider(db);
    spaceRepo = DriftSpaceRepository(db, outbox, deviceId);
    txRepo = DriftTransactionRepository(db, outbox, deviceId);
    budgetRepo = DriftBudgetRepository(db, outbox, deviceId);
    categoryRepo = DriftCategoryRepository(db, outbox, deviceId);
    personRepo = DriftPersonRepository(db, outbox, deviceId);
    eventRepo = DriftEventRepository(db, outbox: outbox, deviceId: deviceId);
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
              budgetRepository: budgetRepo,
              categoryRepository: categoryRepo,
              personRepository: personRepo,
              preferencesRepository: prefsRepo,
              eventRepository: eventRepo,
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
        expect(
          find.text('Locked. Unlock to add or edit entries.'),
          findsNothing,
        );
        expect(find.byType(FloatingActionButton), findsOneWidget);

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
  });
}
