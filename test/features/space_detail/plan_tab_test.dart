import 'package:collections/core/database/database.dart';
import 'package:collections/core/database/drift_device_identity_provider.dart';
import 'package:collections/core/database/drift_sync_outbox_writer.dart';
import 'package:collections/core/database/seed.dart' show selfPersonId;
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/repositories/drift/drift_category_repository.dart';
import 'package:collections/core/repositories/drift/drift_person_repository.dart';
import 'package:collections/core/repositories/drift/drift_plan_repository.dart';
import 'package:collections/core/repositories/drift/drift_space_repository.dart';
import 'package:collections/core/repositories/drift/drift_transaction_repository.dart';
import 'package:collections/core/sync/sync_types.dart';
import 'package:collections/design/design.dart';
import 'package:collections/features/space_detail/plan/plan.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/sqlite_test_helper.dart';

void main() {
  ensureTestSqliteLoaded();

  late AppDatabase db;
  late DriftSpaceRepository spaceRepo;
  late DriftPlanRepository planRepo;
  late DriftTransactionRepository txRepo;
  late DriftCategoryRepository categoryRepo;
  late DriftPersonRepository personRepo;

  late Space planSpace;
  late Person self;
  late Person friend;
  late Map<String, Category> categoriesById;
  late Category stayCategory;
  late Category travelCategory;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    final outbox = DriftSyncOutboxWriter(db);
    final deviceId = DriftDeviceIdentityProvider(db);
    spaceRepo = DriftSpaceRepository(db, outbox, deviceId);
    planRepo = DriftPlanRepository(db, outbox, deviceId);
    txRepo = DriftTransactionRepository(db, outbox, deviceId);
    categoryRepo = DriftCategoryRepository(db, outbox, deviceId);
    personRepo = DriftPersonRepository(db, outbox, deviceId);

    self = await personRepo.getSelf();
    final now = DateTime.now().millisecondsSinceEpoch;
    friend = await personRepo.createPerson(
      Person(
        id: 'person_maya',
        name: 'Maya',
        avatarColorKey: 'jade',
        sync: SyncMetadata.initial(nowMs: now),
      ),
    );

    planSpace = await spaceRepo.createSpace(
      Space(
        id: 'space_goa',
        title: 'Goa Trip',
        kind: SpaceKind.plan,
        iconKey: 'flight',
        colorKey: 'cobalt',
        currencyCode: 'INR',
        dateMs: now,
        enabledModules: SpaceKind.plan.defaultModules,
        sync: SyncMetadata.initial(nowMs: now),
      ),
      memberPersonIds: [friend.id],
    );

    final cats = await categoryRepo.watchCategories().first;
    categoriesById = {for (final c in cats) c.id: c};
    stayCategory = cats.firstWhere(
      (c) => c.kind != CategoryKind.income,
    );
    travelCategory = cats.lastWhere(
      (c) => c.kind != CategoryKind.income && c.id != stayCategory.id,
      orElse: () => stayCategory,
    );
  });

  tearDown(() async {
    await db.close();
  });

  Widget wrap(Widget child) {
    return MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(body: child),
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

  Future<PlanItem> seedPlanItem({
    required String id,
    required String title,
    required int estimatedMinor,
    PlanItemStatus status = PlanItemStatus.planned,
    String? ownerPersonId,
    String? categoryId,
    int position = 0,
    String? note,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    return planRepo.savePlanItem(
      PlanItem(
        id: id,
        spaceId: planSpace.id,
        title: title,
        note: note,
        categoryId: categoryId ?? stayCategory.id,
        ownerPersonId: ownerPersonId,
        estimatedMinor: estimatedMinor,
        status: status,
        position: position,
        sync: SyncMetadata.initial(nowMs: now),
      ),
    );
  }

  Future<void> linkExpense({
    required String id,
    required String planItemId,
    required String title,
    required int amountMinor,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final sync = SyncMetadata.initial(nowMs: now);
    await txRepo.saveTransaction(
      transaction: LedgerTransaction(
        id: id,
        spaceId: planSpace.id,
        title: title,
        type: TransactionType.expense,
        amountMinor: amountMinor,
        currencyCode: 'INR',
        paymentMethod: PaymentMethod.upi,
        splitMode: SplitMode.none,
        categoryId: stayCategory.id,
        planItemId: planItemId,
        occurredAtMs: now,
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

  group('formatSpacePlanSummary', () {
    test('excludes cancelled items from totals and lists every item', () {
      final now = DateTime.now().millisecondsSinceEpoch;
      final sync = SyncMetadata.initial(nowMs: now);
      final space = Space(
        id: 's1',
        title: 'Goa Trip',
        kind: SpaceKind.plan,
        currencyCode: 'INR',
        dateMs: now,
        enabledModules: SpaceKind.plan.defaultModules,
        sync: sync,
      );
      final peopleById = {
        'p1': Person(id: 'p1', name: 'Aarav', sync: sync),
        'p2': Person(id: 'p2', name: 'Maya', sync: sync),
      };
      final items = [
        PlanItemWithActual(
          item: PlanItem(
            id: 'i1',
            spaceId: 's1',
            title: 'Flights',
            ownerPersonId: 'p1',
            estimatedMinor: 2000000,
            status: PlanItemStatus.booked,
            sync: sync,
          ),
          actualMinor: 1850000,
        ),
        PlanItemWithActual(
          item: PlanItem(
            id: 'i2',
            spaceId: 's1',
            title: 'Resort',
            estimatedMinor: 3000000,
            status: PlanItemStatus.planned,
            sync: sync,
          ),
          actualMinor: 0,
        ),
        PlanItemWithActual(
          item: PlanItem(
            id: 'i3',
            spaceId: 's1',
            title: 'Yacht',
            ownerPersonId: 'p2',
            estimatedMinor: 1500000,
            status: PlanItemStatus.cancelled,
            sync: sync,
          ),
          actualMinor: 0,
        ),
      ];

      final summary = formatSpacePlanSummary(
        space: space,
        items: items,
        peopleById: peopleById,
      );

      expect(summary, contains('Goa Trip plan'));
      expect(summary, contains('Estimated: ₹50,000'));
      expect(summary, contains('Actual: ₹18,500'));
      expect(summary, contains('Variance: ₹31,500 under'));
      expect(summary, contains('Cancelled excluded: 1 item'));
      expect(summary, contains('- Flights [Booked] (Aarav)'));
      expect(summary, contains('Est ₹20,000, Actual ₹18,500'));
      expect(summary, contains('- Resort [Planned] — Est ₹30,000, Actual ₹0'));
      expect(summary, contains('- Yacht [Cancelled] (Maya)'));
      expect(summary.contains('·'), isFalse);
    });

    test('formats over-budget variance and empty list cleanly', () {
      final now = DateTime.now().millisecondsSinceEpoch;
      final sync = SyncMetadata.initial(nowMs: now);
      final space = Space(
        id: 's2',
        title: 'Wedding',
        kind: SpaceKind.plan,
        currencyCode: 'INR',
        dateMs: now,
        enabledModules: SpaceKind.plan.defaultModules,
        sync: sync,
      );

      final overSummary = formatSpacePlanSummary(
        space: space,
        items: [
          PlanItemWithActual(
            item: PlanItem(
              id: 'i1',
              spaceId: 's2',
              title: 'Decor',
              estimatedMinor: 1000000,
              status: PlanItemStatus.paid,
              sync: sync,
            ),
            actualMinor: 1250000,
          ),
        ],
        peopleById: const {},
      );
      expect(overSummary, contains('Variance: ₹2,500 over'));

      final emptySummary = formatSpacePlanSummary(
        space: space,
        items: const [],
        peopleById: const {},
      );
      expect(emptySummary, contains('No plan items yet.'));
    });
  });

  group('PlanTab & showPlanItemSheet', () {
    testWidgets(
      'creates a plan item with inline expression, category, and owner and updates summary card',
      (tester) async {
        await tester.pumpWidget(
          wrap(
            PlanTab(
              space: planSpace,
              categoriesById: categoriesById,
              peopleById: {self.id: self, friend.id: friend},
              members: [self, friend],
              planRepo: planRepo,
            ),
          ),
        );

        await pumpUntilFound(tester, find.text('Add plan item'));
        await tester.tap(find.text('Add plan item'));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const ValueKey('plan_item_title_field')),
          'Beach resort',
        );
        await tester.enterText(
          find.byKey(const ValueKey('plan_item_amount_field')),
          '15000 + 5000',
        );
        await tester.pumpAndSettle();

        expect(find.text('= ₹20,000'), findsOneWidget);

        await tester.ensureVisible(find.text(stayCategory.name));
        await tester.tap(find.text(stayCategory.name));
        await tester.pump();

        await tester.ensureVisible(find.text('Maya'));
        await tester.tap(find.text('Maya'));
        await tester.pump();

        await tester.ensureVisible(find.text('Save item'));
        await tester.tap(find.text('Save item'));
        await tester.pumpAndSettle();

        await pumpUntilFound(tester, find.text('Beach resort'));
        expect(find.text('Beach resort'), findsOneWidget);
        expect(find.text('Maya'), findsOneWidget);
        expect(find.bySemanticsLabel('₹20,000'), findsWidgets);

        await disposeWidgetTree(tester);
      },
    );

    testWidgets(
      'reactively updates actual spend and under/over variance when transactions link to planItemId',
      (tester) async {
        final resort = await seedPlanItem(
          id: 'item_resort',
          title: 'Resort',
          estimatedMinor: 1000000, // ₹10,000
          status: PlanItemStatus.booked,
          ownerPersonId: friend.id,
          position: 0,
        );
        await seedPlanItem(
          id: 'item_cab',
          title: 'Cab',
          estimatedMinor: 200000, // ₹2,000
          status: PlanItemStatus.planned,
          categoryId: travelCategory.id,
          position: 1,
        );

        await tester.pumpWidget(
          wrap(
            PlanTab(
              space: planSpace,
              categoriesById: categoriesById,
              peopleById: {self.id: self, friend.id: friend},
              members: [self, friend],
              planRepo: planRepo,
            ),
          ),
        );

        await pumpUntilFound(tester, find.text('Resort'));
        expect(find.text('₹10,000 under'), findsOneWidget);

        // Link an ₹8,500 expense -> ₹1,500 under.
        await linkExpense(
          id: 'tx_resort_1',
          planItemId: resort.id,
          title: 'Resort advance',
          amountMinor: 850000,
        );
        await pumpUntilFound(tester, find.text('₹1,500 under'));
        expect(find.text('₹1,500 under'), findsOneWidget);
        expect(find.bySemanticsLabel('₹8,500'), findsWidgets);

        // Link another ₹2,000 expense -> ₹10,500 actual -> ₹500 over.
        await linkExpense(
          id: 'tx_resort_2',
          planItemId: resort.id,
          title: 'Resort extra bed',
          amountMinor: 200000,
        );
        await pumpUntilFound(tester, find.text('₹500 over'));
        expect(find.text('₹500 over'), findsOneWidget);
        expect(find.bySemanticsLabel('₹10,500'), findsWidgets);

        // Copy summary copies formatted text to clipboard.
        String? copiedText;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            copiedText = (call.arguments as Map)['text'] as String?;
          }
          return null;
        });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(SystemChannels.platform, null);
        });

        await tester.tap(find.text('Copy summary'));
        await tester.pumpAndSettle();
        expect(copiedText, isNotNull);
        expect(copiedText, contains('Goa Trip plan'));
        expect(copiedText, contains('Resort [Booked] (Maya)'));

        await disposeWidgetTree(tester);
      },
    );

    testWidgets('filters by status chips and search query', (tester) async {
      await seedPlanItem(
        id: 'p1',
        title: 'Flights',
        estimatedMinor: 1500000,
        status: PlanItemStatus.booked,
        position: 0,
      );
      await seedPlanItem(
        id: 'p2',
        title: 'Hotel',
        estimatedMinor: 2000000,
        status: PlanItemStatus.planned,
        position: 1,
      );
      await seedPlanItem(
        id: 'p3',
        title: 'Scooter',
        estimatedMinor: 300000,
        status: PlanItemStatus.paid,
        position: 2,
      );

      await tester.pumpWidget(
        wrap(
          PlanTab(
            space: planSpace,
            categoriesById: categoriesById,
            peopleById: {self.id: self, friend.id: friend},
            members: [self, friend],
            planRepo: planRepo,
          ),
        ),
      );

      await pumpUntilFound(tester, find.text('Flights'));
      expect(find.text('Hotel'), findsOneWidget);
      expect(find.text('Scooter'), findsOneWidget);

      await tester.tap(find.text('Booked (1)'));
      await tester.pumpAndSettle();
      expect(find.text('Flights'), findsOneWidget);
      expect(find.text('Hotel'), findsNothing);
      expect(find.text('Scooter'), findsNothing);

      await tester.tap(find.text('All (3)'));
      await tester.pumpAndSettle();
      expect(find.text('Hotel'), findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey('plan_search_field')),
        'scoot',
      );
      await tester.pumpAndSettle();
      expect(find.text('Scooter'), findsOneWidget);
      expect(find.text('Flights'), findsNothing);
      expect(find.text('Hotel'), findsNothing);

      await disposeWidgetTree(tester);
    });

    testWidgets(
      'swipe right advances Planned to Booked with Undo, swipe left deletes with Undo',
      (tester) async {
        await seedPlanItem(
          id: 'swipe_item',
          title: 'Dinner cruise',
          estimatedMinor: 500000,
          status: PlanItemStatus.planned,
        );

        await tester.pumpWidget(
          wrap(
            PlanTab(
              space: planSpace,
              categoriesById: categoriesById,
              peopleById: {self.id: self, friend.id: friend},
              members: [self, friend],
              planRepo: planRepo,
            ),
          ),
        );

        await pumpUntilFound(tester, find.text('Dinner cruise'));

        // Swipe right -> advance Planned -> Booked.
        await tester.drag(
          find.byKey(const ValueKey('plan_dismiss_swipe_item')),
          const Offset(500, 0),
        );
        await tester.pumpAndSettle();

        await pumpUntilFound(tester, find.text('Booked'));
        var items = await planRepo.watchPlanItems(planSpace.id).first;
        expect(items.single.item.status, PlanItemStatus.booked);

        // Undo restores Planned.
        await tester.tap(find.text('Undo'));
        await tester.pumpAndSettle();
        items = await planRepo.watchPlanItems(planSpace.id).first;
        expect(items.single.item.status, PlanItemStatus.planned);

        // Wait for snackbar dismissal before next swipe.
        await tester.pump(const Duration(seconds: 1));

        // Swipe left -> cancel keeps item.
        await tester.drag(
          find.byKey(const ValueKey('plan_dismiss_swipe_item')),
          const Offset(-500, 0),
        );
        await tester.pumpAndSettle();
        expect(find.text('Delete plan item?'), findsOneWidget);
        await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
        await tester.pumpAndSettle();

        items = await planRepo.watchPlanItems(planSpace.id).first;
        expect(items, hasLength(1));

        // Swipe left -> confirm soft delete.
        await tester.drag(
          find.byKey(const ValueKey('plan_dismiss_swipe_item')),
          const Offset(-500, 0),
        );
        await tester.pumpAndSettle();
        expect(find.text('Delete plan item?'), findsOneWidget);
        await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
        await tester.pumpAndSettle();

        items = await planRepo.watchPlanItems(planSpace.id).first;
        expect(items, isEmpty);

        // Undo restores item.
        await tester.tap(find.text('Undo'));
        await tester.pumpAndSettle();
        await pumpUntilFound(tester, find.text('Dinner cruise'));
        items = await planRepo.watchPlanItems(planSpace.id).first;
        expect(items, hasLength(1));

        await disposeWidgetTree(tester);
      },
    );

    testWidgets(
      'Record expense and Fund from pool invoke callback and offer Mark paid SnackBar',
      (tester) async {
        await seedPlanItem(
          id: 'expense_item',
          title: 'Kayaking',
          estimatedMinor: 400000,
          status: PlanItemStatus.planned,
        );

        final calls = <(String, bool)>[];
        await tester.pumpWidget(
          wrap(
            PlanTab(
              space: planSpace,
              categoriesById: categoriesById,
              peopleById: {self.id: self, friend.id: friend},
              members: [self, friend],
              planRepo: planRepo,
              onRecordExpense: (item, {required fromPool}) async {
                calls.add((item.id, fromPool));
                return true;
              },
            ),
          ),
        );

        await pumpUntilFound(tester, find.text('Record expense'));
        await tester.tap(find.text('Fund from pool'));
        await tester.pumpAndSettle();
        expect(calls, [('expense_item', true)]);
        expect(find.text('Expense linked to Kayaking'), findsOneWidget);
        expect(find.text('Mark paid'), findsOneWidget);

        await tester.tap(find.text('Record expense'));
        await tester.pumpAndSettle();
        expect(calls, [('expense_item', true), ('expense_item', false)]);

        await tester.tap(find.text('Mark paid'));
        await tester.pumpAndSettle();

        final items = await planRepo.watchPlanItems(planSpace.id).first;
        expect(items.single.item.status, PlanItemStatus.paid);

        await disposeWidgetTree(tester);
      },
    );

    testWidgets(
      'locked space hides drag handles, swipe actions, and expense buttons',
      (tester) async {
        await seedPlanItem(
          id: 'l1',
          title: 'Flight tickets',
          estimatedMinor: 1000000,
          position: 0,
        );
        await seedPlanItem(
          id: 'l2',
          title: 'Villa deposit',
          estimatedMinor: 1500000,
          position: 1,
        );

        final lockedSpace = planSpace.copyWith(isLocked: true);
        await tester.pumpWidget(
          wrap(
            PlanTab(
              space: lockedSpace,
              categoriesById: categoriesById,
              peopleById: {self.id: self, friend.id: friend},
              members: [self, friend],
              planRepo: planRepo,
              onRecordExpense: (_, {required fromPool}) async => true,
            ),
          ),
        );

        await pumpUntilFound(tester, find.text('Flight tickets'));
        expect(find.byIcon(Icons.drag_handle_rounded), findsNothing);
        expect(find.byType(Dismissible), findsNothing);
        expect(find.text('Record expense'), findsNothing);
        expect(find.text('Fund from pool'), findsNothing);

        await disposeWidgetTree(tester);
      },
    );

    testWidgets(
      'personal space hides Fund from pool and shows No estimate for zero items',
      (tester) async {
        final personalSpace = planSpace.copyWith(kind: SpaceKind.personal);
        await seedPlanItem(
          id: 'p_zero',
          title: 'Airport taxi',
          estimatedMinor: 0,
          status: PlanItemStatus.planned,
        );

        await tester.pumpWidget(
          wrap(
            PlanTab(
              space: personalSpace,
              categoriesById: categoriesById,
              peopleById: {self.id: self, friend.id: friend},
              members: [self, friend],
              planRepo: planRepo,
              onRecordExpense: (_, {required fromPool}) async => true,
            ),
          ),
        );

        await pumpUntilFound(tester, find.text('Airport taxi'));
        await tester.pumpAndSettle();

        expect(find.text('Record expense'), findsOneWidget);
        expect(find.text('Fund from pool'), findsNothing);
        expect(find.text('No estimate'), findsOneWidget);
        expect(find.text('₹0 under'), findsNothing);

        await disposeWidgetTree(tester);
      },
    );

    testWidgets(
      'shows per-person estimate on multi-member space and advances status by tapping status pill',
      (tester) async {
        await seedPlanItem(
          id: 'tap_status_item',
          title: 'Hotel stay',
          estimatedMinor: 1000000, // ₹10,000 -> ₹5,000/person across 2 members
          status: PlanItemStatus.planned,
        );

        await tester.pumpWidget(
          wrap(
            PlanTab(
              space: planSpace,
              categoriesById: categoriesById,
              peopleById: {self.id: self, friend.id: friend},
              members: [self, friend],
              planRepo: planRepo,
            ),
          ),
        );

        await pumpUntilFound(tester, find.text('Hotel stay'));
        await tester.pumpAndSettle();

        expect(find.text('~₹5,000 / person (2 members)'), findsOneWidget);

        await tester.tap(find.text('Planned'));
        await pumpUntilFound(tester, find.text('Booked'));
        await tester.pumpAndSettle();

        final items = await planRepo.watchPlanItems(planSpace.id).first;
        expect(items.single.item.status, PlanItemStatus.booked);

        await disposeWidgetTree(tester);
      },
    );
  });
}
