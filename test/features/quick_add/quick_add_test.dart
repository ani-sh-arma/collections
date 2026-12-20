import 'package:collections/core/database/database.dart';
import 'package:collections/core/database/drift_device_identity_provider.dart';
import 'package:collections/core/database/drift_sync_outbox_writer.dart';
import 'package:collections/core/database/seed.dart';
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/repositories/drift/drift_category_repository.dart';
import 'package:collections/core/repositories/drift/drift_person_repository.dart';
import 'package:collections/core/repositories/drift/drift_plan_repository.dart';
import 'package:collections/core/repositories/drift/drift_space_repository.dart';
import 'package:collections/core/repositories/drift/drift_transaction_repository.dart';
import 'package:collections/core/repositories/preferences_repository.dart';
import 'package:collections/core/sync/sync_types.dart';
import 'package:collections/design/design.dart';
import 'package:collections/features/quick_add/quick_add.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/sqlite_test_helper.dart';

void main() {
  ensureTestSqliteLoaded();

  late AppDatabase db;
  late DriftSpaceRepository spaceRepo;
  late DriftPersonRepository personRepo;
  late DriftCategoryRepository categoryRepo;
  late DriftPlanRepository planRepo;
  late DriftTransactionRepository txRepo;
  late InMemoryPreferencesRepository prefsRepo;
  bool dbClosed = false;

  final dummySync = SyncMetadata.initial(nowMs: 1700000000000);

  setUp(() async {
    dbClosed = false;
    db = AppDatabase(NativeDatabase.memory());
    final outbox = DriftSyncOutboxWriter(db);
    final deviceIdentity = DriftDeviceIdentityProvider(db);

    spaceRepo = DriftSpaceRepository(db, outbox, deviceIdentity);
    personRepo = DriftPersonRepository(db, outbox, deviceIdentity);
    categoryRepo = DriftCategoryRepository(db, outbox, deviceIdentity);
    planRepo = DriftPlanRepository(db, outbox, deviceIdentity);
    txRepo = DriftTransactionRepository(db, outbox, deviceIdentity);
    prefsRepo = InMemoryPreferencesRepository();

    // Ensure onCreate + seedInitialData complete before pumping widgets.
    await personRepo.getSelf();
  });

  tearDown(() async {
    if (!dbClosed) {
      await db.close();
      dbClosed = true;
    }
  });

  Future<void> drainAsync(WidgetTester tester, [int ms = 80]) async {
    await tester.runAsync(() => Future<void>.delayed(Duration(milliseconds: ms)));
    await tester.pumpAndSettle();
  }

  Future<void> disposeTreeAndTimers(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 50));
    await tester.runAsync(() async {
      await db.close();
      dbClosed = true;
    });
    await tester.pump(const Duration(milliseconds: 50));
  }

  Future<void> pumpSheetHost(
    WidgetTester tester, {
    String? initialSpaceId,
    TransactionWithDetails? existing,
    TransactionType? initialType,
    String? initialPlanItemId,
    String? initialPlanItemTitle,
    String? initialTitle,
    int? initialAmountMinor,
    String? initialCategoryId,
    String? initialNote,
  }) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: ElevatedButton(
                key: const Key('open_sheet_button'),
                onPressed: () {
                  showModalBottomSheet<bool>(
                    context: context,
                    isScrollControlled: true,
                    useSafeArea: true,
                    showDragHandle: false,
                    backgroundColor: Colors.transparent,
                    builder: (_) => QuickAddExpenseSheet(
                      initialSpaceId: initialSpaceId,
                      existing: existing,
                      initialType: initialType,
                      initialPlanItemId: initialPlanItemId,
                      initialPlanItemTitle: initialPlanItemTitle,
                      initialTitle: initialTitle,
                      initialAmountMinor: initialAmountMinor,
                      initialCategoryId: initialCategoryId,
                      initialNote: initialNote,
                      spaceRepository: spaceRepo,
                      personRepository: personRepo,
                      categoryRepository: categoryRepo,
                      transactionRepository: txRepo,
                      preferencesRepository: prefsRepo,
                    ),
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('open_sheet_button')));
    await tester.pump();
    await drainAsync(tester);
  }

  Future<Space> seedThreeMemberSplitSpace() async {
    await personRepo.createPerson(
      Person(id: 'person_alice', name: 'Alice', sync: dummySync),
    );
    await personRepo.createPerson(
      Person(id: 'person_bob', name: 'Bob', sync: dummySync),
    );
    return spaceRepo.createSpace(
      Space(
        id: 'space_trip',
        title: 'Goa trip',
        kind: SpaceKind.split,
        currencyCode: 'INR',
        dateMs: 1700000000000,
        sync: dummySync,
      ),
      memberPersonIds: const ['person_alice', 'person_bob'],
    );
  }

  testWidgets(
    'inline math expression shows preview pill and saves evaluated minor units',
    (tester) async {
      await pumpSheetHost(tester, initialSpaceId: defaultPersonalSpaceId);

      await tester.enterText(
        find.byKey(const Key('quick_add_amount_field')),
        '120+45',
      );
      await tester.pumpAndSettle();

      expect(find.text('= ₹165'), findsOneWidget);

      await tester.enterText(
        find.byKey(const Key('quick_add_title_field')),
        'Lunch combo',
      );
      await tester.pumpAndSettle();

      final saveButton = tester.widget<FilledButton>(
        find.byKey(const Key('quick_add_save_button')),
      );
      expect(saveButton.onPressed, isNotNull);

      await tester.tap(find.byKey(const Key('quick_add_save_button')));
      await tester.pump();
      await drainAsync(tester);

      final saved = await tester.runAsync(
        () => txRepo.watchSpaceTransactions(defaultPersonalSpaceId).first,
      );
      expect(saved, isNotNull);
      expect(saved!, hasLength(1));
      expect(saved.first.transaction.title, 'Lunch combo');
      expect(saved.first.transaction.amountMinor, 16500);
      expect(saved.first.transaction.splitMode, SplitMode.none);
      expect(saved.first.payments, isEmpty);
      expect(saved.first.splits, isEmpty);
      expect(prefsRepo.getLastUsedSpaceId(), defaultPersonalSpaceId);

      await disposeTreeAndTimers(tester);
    },
  );

  testWidgets(
    'equal split across 3 members saves 10000 as 3334, 3333, 3333',
    (tester) async {
      final space = await tester.runAsync(seedThreeMemberSplitSpace);
      expect(space, isNotNull);

      await pumpSheetHost(tester, initialSpaceId: space!.id);

      await tester.enterText(
        find.byKey(const Key('quick_add_amount_field')),
        '100',
      );
      await tester.enterText(
        find.byKey(const Key('quick_add_title_field')),
        'Cab ride',
      );
      await tester.pumpAndSettle();

      expect(find.byType(SplitAllocatorBar), findsOneWidget);
      expect(find.text('100% allocated'), findsOneWidget);

      await tester.tap(find.byKey(const Key('quick_add_save_button')));
      await tester.pump();
      await drainAsync(tester);

      final saved = await tester.runAsync(
        () => txRepo.watchSpaceTransactions(space.id).first,
      );
      expect(saved, isNotNull);
      expect(saved!, hasLength(1));
      final details = saved.first;
      expect(details.transaction.amountMinor, 10000);
      expect(details.transaction.splitMode, SplitMode.equal);
      expect(details.payments, hasLength(1));
      expect(details.payments.first.personId, selfPersonId);
      expect(details.payments.first.amountMinor, 10000);

      final sharesByPerson = {
        for (final s in details.splits) s.personId: s.shareMinor,
      };
      expect(sharesByPerson, {
        selfPersonId: 3334,
        'person_alice': 3333,
        'person_bob': 3333,
      });

      await disposeTreeAndTimers(tester);
    },
  );

  testWidgets(
    'exact split over-allocation disables save and shows allocator over state',
    (tester) async {
      final space = await tester.runAsync(seedThreeMemberSplitSpace);
      expect(space, isNotNull);

      await pumpSheetHost(tester, initialSpaceId: space!.id);

      await tester.enterText(
        find.byKey(const Key('quick_add_amount_field')),
        '100',
      );
      await tester.enterText(
        find.byKey(const Key('quick_add_title_field')),
        'Dinner bill',
      );
      await tester.pumpAndSettle();

      // Switch to Exact split mode.
      await tester.tap(find.text('Exact'));
      await tester.pumpAndSettle();

      final aliceField = find.byKey(const Key('quick_add_split_input_person_alice'));
      final bobField = find.byKey(const Key('quick_add_split_input_person_bob'));

      await tester.ensureVisible(aliceField);
      await tester.enterText(aliceField, '80');
      await tester.ensureVisible(bobField);
      await tester.enterText(bobField, '50');
      await tester.pumpAndSettle();

      final bar = tester.widget<SplitAllocatorBar>(
        find.byType(SplitAllocatorBar),
      );
      expect(bar.allocatedMinor, 13000);
      expect(bar.targetMinor, 10000);
      expect(find.text('Over by ₹30'), findsOneWidget);

      final saveButton = tester.widget<FilledButton>(
        find.byKey(const Key('quick_add_save_button')),
      );
      expect(saveButton.onPressed, isNull);

      await disposeTreeAndTimers(tester);
    },
  );

  testWidgets(
    'editing existing transaction pre-fills fields and bumps sync version',
    (tester) async {
      final initial = await tester.runAsync(
        () => txRepo.saveTransaction(
          transaction: LedgerTransaction(
            id: 'tx_existing_1',
            spaceId: defaultPersonalSpaceId,
            title: 'Old coffee',
            note: 'Morning run',
            type: TransactionType.expense,
            amountMinor: 25000,
            currencyCode: 'INR',
            paymentMethod: PaymentMethod.card,
            splitMode: SplitMode.none,
            occurredAtMs: 1700000000000,
            sync: dummySync,
          ),
        ),
      );
      expect(initial, isNotNull);
      expect(initial!.transaction.sync.version, 1);

      await pumpSheetHost(tester, existing: initial);

      expect(find.text('Edit entry'), findsOneWidget);
      expect(find.text('Save changes'), findsOneWidget);

      final amountField = tester.widget<TextField>(
        find.byKey(const Key('quick_add_amount_field')),
      );
      final titleField = tester.widget<TextField>(
        find.byKey(const Key('quick_add_title_field')),
      );
      expect(amountField.controller?.text, '250');
      expect(titleField.controller?.text, 'Old coffee');

      await tester.enterText(
        find.byKey(const Key('quick_add_title_field')),
        'Specialty coffee',
      );
      await tester.enterText(
        find.byKey(const Key('quick_add_amount_field')),
        '320',
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('quick_add_save_button')));
      await tester.pump();
      await drainAsync(tester);

      final updated = await tester.runAsync(
        () => txRepo.getTransactionById('tx_existing_1'),
      );
      expect(updated, isNotNull);
      expect(updated!.transaction.title, 'Specialty coffee');
      expect(updated.transaction.amountMinor, 32000);
      expect(updated.transaction.sync.version, 2);

      await disposeTreeAndTimers(tester);
    },
  );

  testWidgets(
    'prefilling from a PlanItem displays badge and saves transaction linked to planItemId',
    (tester) async {
      final planSpace = await tester.runAsync(
        () => spaceRepo.createSpace(
          Space(
            id: 'space_wedding_plan',
            title: 'Wedding Plan',
            kind: SpaceKind.plan,
            currencyCode: 'INR',
            dateMs: 1700000000000,
            sync: dummySync,
          ),
        ),
      );
      expect(planSpace, isNotNull);

      await tester.runAsync(
        () => planRepo.savePlanItem(
          PlanItem(
            id: 'plan_venue_1',
            spaceId: planSpace!.id,
            title: 'Venue booking',
            estimatedMinor: 5000000,
            categoryId: 'cat_food',
            position: 0,
            sync: dummySync,
          ),
        ),
      );

      await pumpSheetHost(
        tester,
        initialSpaceId: planSpace!.id,
        initialPlanItemId: 'plan_venue_1',
        initialPlanItemTitle: 'Venue booking',
        initialTitle: 'Grand Hall Deposit',
        initialAmountMinor: 5000000,
        initialCategoryId: 'cat_food',
        initialNote: 'Advance payment',
      );

      expect(find.text('Linked to plan: Venue booking'), findsOneWidget);
      final amountField = tester.widget<TextField>(
        find.byKey(const Key('quick_add_amount_field')),
      );
      final titleField = tester.widget<TextField>(
        find.byKey(const Key('quick_add_title_field')),
      );
      final noteField = tester.widget<TextField>(
        find.byKey(const Key('quick_add_note_field')),
      );
      expect(amountField.controller?.text, '50000');
      expect(titleField.controller?.text, 'Grand Hall Deposit');
      expect(noteField.controller?.text, 'Advance payment');

      await tester.tap(find.byKey(const Key('quick_add_save_button')));
      await tester.pump();
      await drainAsync(tester);

      final saved = await tester.runAsync(
        () => txRepo.watchSpaceTransactions(planSpace.id).first,
      );
      expect(saved, isNotNull);
      expect(saved!, hasLength(1));
      expect(saved.first.transaction.planItemId, 'plan_venue_1');
      expect(saved.first.transaction.title, 'Grand Hall Deposit');
      expect(saved.first.transaction.amountMinor, 5000000);
      expect(saved.first.transaction.categoryId, 'cat_food');
      expect(saved.first.transaction.note, 'Advance payment');

      await disposeTreeAndTimers(tester);
    },
  );

  testWidgets(
    'recording poolIn and poolOut entries saves unsplit transactions with correct type and single payment',
    (tester) async {
      final space = await tester.runAsync(seedThreeMemberSplitSpace);
      expect(space, isNotNull);

      await pumpSheetHost(
        tester,
        initialSpaceId: space!.id,
        initialType: TransactionType.poolIn,
      );

      expect(find.text('Add pool fund'), findsOneWidget);
      expect(find.text('Add to pool'), findsOneWidget);
      expect(find.byType(SplitAllocatorBar), findsNothing);
      expect(find.byKey(const Key('quick_add_pool_payer_chip')), findsOneWidget);

      await tester.enterText(
        find.byKey(const Key('quick_add_amount_field')),
        '500',
      );
      await tester.enterText(
        find.byKey(const Key('quick_add_title_field')),
        'Pool contribution',
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('quick_add_save_button')));
      await tester.pump();
      await drainAsync(tester);

      // Now record a poolOut entry by re-hosting directly with initialType: poolOut.
      await pumpSheetHost(
        tester,
        initialSpaceId: space.id,
        initialType: TransactionType.poolOut,
      );

      expect(find.text('Add pool expense'), findsOneWidget);
      expect(find.text('Spend from pool'), findsOneWidget);
      expect(find.byType(SplitAllocatorBar), findsNothing);

      await tester.enterText(
        find.byKey(const Key('quick_add_amount_field')),
        '200',
      );
      await tester.enterText(
        find.byKey(const Key('quick_add_title_field')),
        'Pool groceries',
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('quick_add_save_button')));
      await tester.pump();
      await drainAsync(tester);

      final saved = await tester.runAsync(
        () => txRepo.watchSpaceTransactions(space.id).first,
      );
      expect(saved, isNotNull);
      expect(saved!, hasLength(2));

      final poolIn =
          saved.singleWhere((t) => t.transaction.type == TransactionType.poolIn);
      expect(poolIn.transaction.splitMode, SplitMode.none);
      expect(poolIn.splits, isEmpty);
      expect(poolIn.payments, hasLength(1));
      expect(poolIn.payments.first.personId, selfPersonId);
      expect(poolIn.payments.first.amountMinor, 50000);

      final poolOut =
          saved.singleWhere((t) => t.transaction.type == TransactionType.poolOut);
      expect(poolOut.transaction.splitMode, SplitMode.none);
      expect(poolOut.splits, isEmpty);
      expect(poolOut.payments, hasLength(1));
      expect(poolOut.payments.first.personId, selfPersonId);
      expect(poolOut.payments.first.amountMinor, 20000);

      await disposeTreeAndTimers(tester);
    },
  );

  testWidgets(
    'editing existing split after removing a member still shows participant and preserves split on save',
    (tester) async {
      final space = await tester.runAsync(seedThreeMemberSplitSpace);
      expect(space, isNotNull);

      final initial = await tester.runAsync(
        () => txRepo.saveTransaction(
          transaction: LedgerTransaction(
            id: 'tx_split_removed_member',
            spaceId: space!.id,
            title: 'Old dinner',
            type: TransactionType.expense,
            amountMinor: 10000,
            currencyCode: 'INR',
            paymentMethod: PaymentMethod.upi,
            splitMode: SplitMode.exact,
            occurredAtMs: 1700000000000,
            sync: dummySync,
          ),
          payments: [
            TransactionPayment(
              id: 'pay_self_1',
              transactionId: 'tx_split_removed_member',
              personId: selfPersonId,
              amountMinor: 10000,
              sync: dummySync,
            ),
          ],
          splits: [
            TransactionSplit(
              id: 'split_self_1',
              transactionId: 'tx_split_removed_member',
              personId: selfPersonId,
              shareMinor: 3000,
              inputValue: 3000,
              sync: dummySync,
            ),
            TransactionSplit(
              id: 'split_alice_1',
              transactionId: 'tx_split_removed_member',
              personId: 'person_alice',
              shareMinor: 3000,
              inputValue: 3000,
              sync: dummySync,
            ),
            TransactionSplit(
              id: 'split_bob_1',
              transactionId: 'tx_split_removed_member',
              personId: 'person_bob',
              shareMinor: 4000,
              inputValue: 4000,
              sync: dummySync,
            ),
          ],
        ),
      );
      expect(initial, isNotNull);

      // Remove Bob from the space after the transaction was created.
      await tester.runAsync(() => spaceRepo.removeMember(space!.id, 'person_bob'));

      await pumpSheetHost(tester, existing: initial);

      // Bob should still be displayed and his exact split input restored.
      expect(find.text('Bob'), findsOneWidget);
      expect(find.text('Former member'), findsOneWidget);
      final bobSplitField = tester.widget<TextField>(
        find.byKey(const Key('quick_add_split_input_person_bob')),
      );
      expect(bobSplitField.controller?.text, '40');

      await tester.enterText(
        find.byKey(const Key('quick_add_title_field')),
        'Updated dinner',
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('quick_add_save_button')));
      await tester.pump();
      await drainAsync(tester);

      final updated = await tester.runAsync(
        () => txRepo.getTransactionById('tx_split_removed_member'),
      );
      expect(updated, isNotNull);
      expect(updated!.transaction.title, 'Updated dinner');
      expect(updated.splits, hasLength(3));
      final sharesByPerson = {
        for (final s in updated.splits) s.personId: s.shareMinor,
      };
      expect(sharesByPerson, {
        selfPersonId: 3000,
        'person_alice': 3000,
        'person_bob': 4000,
      });

      await disposeTreeAndTimers(tester);
    },
  );

  testWidgets(
    'switching spaces in create mode hides plan badge and clears planItemId on save',
    (tester) async {
      final planSpace = await tester.runAsync(
        () => spaceRepo.createSpace(
          Space(
            id: 'space_plan_cross',
            title: 'Wedding Plan',
            kind: SpaceKind.plan,
            currencyCode: 'INR',
            dateMs: 1700000000000,
            sync: dummySync,
          ),
        ),
      );
      await tester.runAsync(
        () => planRepo.savePlanItem(
          PlanItem(
            id: 'plan_item_cross',
            spaceId: planSpace!.id,
            title: 'Catering',
            estimatedMinor: 250000,
            position: 0,
            sync: dummySync,
          ),
        ),
      );

      await pumpSheetHost(
        tester,
        initialSpaceId: planSpace!.id,
        initialPlanItemId: 'plan_item_cross',
        initialPlanItemTitle: 'Catering',
        initialTitle: 'Caterer deposit',
        initialAmountMinor: 250000,
      );

      expect(find.byKey(const Key('quick_add_plan_link_badge')), findsOneWidget);

      await tester.tap(find.byKey(const Key('quick_add_space_chip')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Personal').first);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('quick_add_plan_link_badge')), findsNothing);

      await tester.tap(find.byKey(const Key('quick_add_save_button')));
      await tester.pump();
      await drainAsync(tester);

      final saved = await tester.runAsync(
        () => txRepo.watchSpaceTransactions(defaultPersonalSpaceId).first,
      );
      expect(saved, isNotNull);
      expect(saved!, hasLength(1));
      expect(saved.first.transaction.planItemId, isNull);

      await disposeTreeAndTimers(tester);
    },
  );

  testWidgets(
    'switching split modes clears stale inputs and huge percent expression does not crash',
    (tester) async {
      final space = await tester.runAsync(seedThreeMemberSplitSpace);
      expect(space, isNotNull);

      await pumpSheetHost(tester, initialSpaceId: space!.id);

      await tester.enterText(
        find.byKey(const Key('quick_add_amount_field')),
        '100',
      );
      await tester.enterText(
        find.byKey(const Key('quick_add_title_field')),
        'Team lunch',
      );
      await tester.pumpAndSettle();

      // Switch to Exact and enter a value.
      await tester.tap(find.text('Exact'));
      await tester.pumpAndSettle();

      final aliceInput =
          find.byKey(const Key('quick_add_split_input_person_alice'));
      await tester.ensureVisible(aliceInput);
      await tester.enterText(aliceInput, '55');
      await tester.pumpAndSettle();

      // Switch to Shares -> stale '55' should be cleared and replaced with '1'.
      await tester.tap(find.text('Shares'));
      await tester.pumpAndSettle();
      final aliceShares = tester.widget<TextField>(aliceInput);
      expect(aliceShares.controller?.text, '1');

      // Switch to % and enter a huge expression '1e307' -> must not crash or throw.
      await tester.tap(find.text('%'));
      await tester.pumpAndSettle();
      final alicePercent = tester.widget<TextField>(aliceInput);
      expect(alicePercent.controller?.text, isEmpty);

      await tester.ensureVisible(aliceInput);
      await tester.enterText(aliceInput, '1e307');
      await tester.pumpAndSettle();

      final saveButton = tester.widget<FilledButton>(
        find.byKey(const Key('quick_add_save_button')),
      );
      expect(saveButton.onPressed, isNull);

      // Enable multi-payer, switch to Personal space, verify multi-payer resets cleanly.
      final multiPayerToggle = find.byKey(const Key('quick_add_multi_payer_toggle'));
      await tester.ensureVisible(multiPayerToggle);
      await tester.tap(multiPayerToggle);
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('quick_add_space_chip')));
      await tester.tap(find.byKey(const Key('quick_add_space_chip')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Personal').first);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('quick_add_multi_payer_toggle')), findsNothing);
      expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('quick_add_save_button')))
            .onPressed,
        isNotNull,
      );

      await disposeTreeAndTimers(tester);
    },
  );

  testWidgets(
    'resets split mode to equal on space switch and re-restores split on edit round-trip',
    (tester) async {
      final alice = await personRepo.createPerson(
        Person(
          id: 'p_alice_rr',
          name: 'Alice',
          avatarColorKey: 'coral',
          sync: dummySync,
        ),
      );
      final tripSpace = await spaceRepo.createSpace(
        Space(
          id: 's_trip_rr',
          title: 'Trip RR',
          kind: SpaceKind.split,
          dateMs: 1700000000000,
          sync: dummySync,
        ),
        memberPersonIds: [selfPersonId, alice.id],
      );
      final flatSpace = await spaceRepo.createSpace(
        Space(
          id: 's_flat_rr',
          title: 'Flat RR',
          kind: SpaceKind.split,
          dateMs: 1700000000000,
          sync: dummySync,
        ),
        memberPersonIds: [selfPersonId, alice.id],
      );
      final tx = LedgerTransaction(
        id: 'tx_exact_rr',
        spaceId: tripSpace.id,
        type: TransactionType.expense,
        title: 'Cab',
        amountMinor: 10000,
        currencyCode: 'INR',
        occurredAtMs: 1700000000000,
        splitMode: SplitMode.exact,
        sync: dummySync,
      );
      final payments = [
        TransactionPayment(
          id: 'pay_rr',
          transactionId: 'tx_exact_rr',
          personId: selfPersonId,
          amountMinor: 10000,
          sync: dummySync,
        ),
      ];
      final splits = [
        TransactionSplit(
          id: 'spl_rr_1',
          transactionId: 'tx_exact_rr',
          personId: selfPersonId,
          shareMinor: 4000,
          sync: dummySync,
        ),
        TransactionSplit(
          id: 'spl_rr_2',
          transactionId: 'tx_exact_rr',
          personId: alice.id,
          shareMinor: 6000,
          sync: dummySync,
        ),
      ];
      await txRepo.saveTransaction(
        transaction: tx,
        payments: payments,
        splits: splits,
      );
      final created = TransactionWithDetails(
        transaction: tx,
        payments: payments,
        splits: splits,
      );

      await pumpSheetHost(tester, existing: created);
      await drainAsync(tester, 120);

      // Original exact split restored.
      final aliceExactFinder =
          find.byKey(Key('quick_add_split_input_${alice.id}'));
      await tester.ensureVisible(aliceExactFinder);
      expect(
        tester.widget<TextField>(aliceExactFinder).controller?.text,
        '60',
      );

      // Switch to Flat RR -> split resets to equal (no exact input field).
      await tester.ensureVisible(find.byKey(const Key('quick_add_space_chip')));
      await tester.tap(find.byKey(const Key('quick_add_space_chip')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(flatSpace.title).first);
      await drainAsync(tester, 120);
      expect(
        find.byKey(Key('quick_add_split_input_${alice.id}')),
        findsNothing,
      );

      // Switch back to Trip RR -> original exact split is re-restored.
      await tester.ensureVisible(find.byKey(const Key('quick_add_space_chip')));
      await tester.tap(find.byKey(const Key('quick_add_space_chip')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(tripSpace.title).first);
      await drainAsync(tester, 120);

      final restoredFinder =
          find.byKey(Key('quick_add_split_input_${alice.id}'));
      await tester.ensureVisible(restoredFinder);
      expect(
        tester.widget<TextField>(restoredFinder).controller?.text,
        '60',
      );

      await disposeTreeAndTimers(tester);
    },
  );

  testWidgets(
    'focus moves from amount to title on next and unfocuses cleanly on done without bouncing back',
    (tester) async {
      final space = await tester.runAsync(seedThreeMemberSplitSpace);
      expect(space, isNotNull);

      tester.view.viewInsets = const FakeViewPadding(bottom: 600);
      addTearDown(tester.view.resetViewInsets);

      await pumpSheetHost(tester, initialSpaceId: space!.id);

      final amountFinder = find.byKey(const Key('quick_add_amount_field'));
      final titleFinder = find.byKey(const Key('quick_add_title_field'));

      final amountFocus = tester.widget<TextField>(amountFinder).focusNode!;
      final titleFocus = tester.widget<TextField>(titleFinder).focusNode!;

      // 1. Opening QuickAddExpenseSheet for a new expense focuses amount initially.
      expect(amountFocus.hasFocus, isTrue);
      expect(titleFocus.hasFocus, isFalse);

      // 2. Enter amount and trigger TextInputAction.next -> moves directly to title.
      await tester.enterText(amountFinder, '450');
      await tester.testTextInput.receiveAction(TextInputAction.next);
      await tester.pumpAndSettle();

      expect(amountFocus.hasFocus, isFalse);
      expect(titleFocus.hasFocus, isTrue);

      // 3. Enter title and trigger TextInputAction.done + simulate keyboard closing.
      await tester.enterText(titleFinder, 'Boat ticket');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      tester.view.viewInsets = FakeViewPadding.zero;
      await tester.pumpAndSettle();

      expect(titleFocus.hasFocus, isFalse);
      expect(amountFocus.hasFocus, isFalse);
      expect(FocusManager.instance.primaryFocus, isNot(same(amountFocus)));

      // 4. Explicit tap on title and done again still does not bounce back to amount.
      tester.view.viewInsets = const FakeViewPadding(bottom: 600);
      await tester.tap(titleFinder);
      await tester.pumpAndSettle();
      expect(titleFocus.hasFocus, isTrue);

      await tester.testTextInput.receiveAction(TextInputAction.done);
      tester.view.viewInsets = FakeViewPadding.zero;
      await tester.pumpAndSettle();

      expect(titleFocus.hasFocus, isFalse);
      expect(amountFocus.hasFocus, isFalse);
      expect(FocusManager.instance.primaryFocus, isNot(same(amountFocus)));

      await disposeTreeAndTimers(tester);
    },
  );
}
