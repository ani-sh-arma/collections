import 'package:collections/core/database/database.dart';
import 'package:collections/core/database/drift_device_identity_provider.dart';
import 'package:collections/core/database/drift_sync_outbox_writer.dart';
import 'package:collections/core/database/seed.dart';
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/repositories/drift/drift_category_repository.dart';
import 'package:collections/core/repositories/drift/drift_person_repository.dart';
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
}
