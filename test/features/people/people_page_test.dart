import 'package:collections/core/database/database.dart';
import 'package:collections/core/database/drift_device_identity_provider.dart';
import 'package:collections/core/database/drift_sync_outbox_writer.dart';
import 'package:collections/core/database/seed.dart';
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/repositories/drift/drift_person_repository.dart';
import 'package:collections/core/repositories/drift/drift_settlement_repository.dart';
import 'package:collections/core/repositories/drift/drift_space_repository.dart';
import 'package:collections/core/repositories/drift/drift_transaction_repository.dart';
import 'package:collections/core/repositories/preferences_repository.dart';
import 'package:collections/core/repositories/settlement_repository.dart';
import 'package:collections/core/sync/sync_types.dart';
import 'package:collections/design/design.dart';
import 'package:collections/features/people/people.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/sqlite_test_helper.dart';

void main() {
  ensureTestSqliteLoaded();

  late AppDatabase db;
  late DriftPersonRepository personRepo;
  late DriftSpaceRepository spaceRepo;
  late DriftTransactionRepository txRepo;
  late DriftSettlementRepository settlementRepo;
  late InMemoryPreferencesRepository prefs;
  var dbClosed = false;

  setUp(() async {
    dbClosed = false;
    db = AppDatabase(NativeDatabase.memory());
    await seedInitialData(db, nowMs: 1700000000000);
    final outbox = DriftSyncOutboxWriter(db);
    final deviceId = DriftDeviceIdentityProvider(db);

    personRepo = DriftPersonRepository(db, outbox, deviceId);
    spaceRepo = DriftSpaceRepository(db, outbox, deviceId);
    txRepo = DriftTransactionRepository(db, outbox, deviceId);
    settlementRepo = DriftSettlementRepository(db, outbox, deviceId);
    prefs = InMemoryPreferencesRepository(defaultCurrencyCode: 'INR');
  });

  tearDown(() async {
    if (!dbClosed) {
      dbClosed = true;
      await db.close();
    }
  });

  Future<void> drainAndDispose(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 10));
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    });
    await tester.pump();
    if (!dbClosed) {
      dbClosed = true;
      await db.close();
    }
  }

  Widget wrap(Widget child) {
    return MediaQuery(
      data: const MediaQueryData(
        size: Size(430, 932),
        disableAnimations: true,
      ),
      child: MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(body: child),
      ),
    );
  }

  Widget wrapPage(Widget page) {
    return MediaQuery(
      data: const MediaQueryData(
        size: Size(430, 932),
        disableAnimations: true,
      ),
      child: MaterialApp(
        theme: AppTheme.light,
        home: page,
      ),
    );
  }

  Future<Person> createTestPerson({
    required String id,
    required String name,
    String? upiId,
    String colorKey = 'cobalt',
  }) {
    final now = 1700000000000;
    return personRepo.createPerson(
      Person(
        id: id,
        name: name,
        upiId: upiId,
        avatarColorKey: colorKey,
        sync: SyncMetadata.initial(nowMs: now),
      ),
    );
  }

  test('formatPersonBalanceSummary outputs clean WhatsApp-ready breakdown', () {
    final now = 1700000000000;
    final rohan = Person(
      id: 'p_rohan',
      name: 'Rohan',
      sync: SyncMetadata.initial(nowMs: now),
    );

    final settled = PersonCrossSpaceBalance(
      person: rohan,
      totalNetMinor: 0,
      breakdown: const [],
    );
    expect(
      formatPersonBalanceSummary(settled, 'INR'),
      'All settled with Rohan',
    );

    final owedToYou = PersonCrossSpaceBalance(
      person: rohan,
      totalNetMinor: 125000,
      breakdown: const [
        PersonSpaceBalance(
          spaceId: 's_goa',
          spaceTitle: 'Goa trip',
          netMinor: 90000,
        ),
        PersonSpaceBalance(
          spaceId: 's_flat',
          spaceTitle: 'Flat',
          netMinor: 35000,
        ),
      ],
    );
    final owedSummary = formatPersonBalanceSummary(owedToYou, 'INR');
    expect(owedSummary, contains('Rohan owes you ₹1,250'));
    expect(owedSummary, contains('- Goa trip: owes you ₹900'));
    expect(owedSummary, contains('- Flat: owes you ₹350'));
    expect(owedSummary, isNot(contains('·')));

    final youOwe = PersonCrossSpaceBalance(
      person: rohan,
      totalNetMinor: -40000,
      breakdown: const [
        PersonSpaceBalance(
          spaceId: 's_goa',
          spaceTitle: 'Goa trip',
          netMinor: 10000,
        ),
        PersonSpaceBalance(
          spaceId: 's_dinner',
          spaceTitle: 'Dinner',
          netMinor: -50000,
        ),
      ],
    );
    final youOweSummary = formatPersonBalanceSummary(youOwe, 'INR');
    expect(youOweSummary, contains('You owe Rohan ₹400'));
    expect(youOweSummary, contains('- Goa trip: owes you ₹100'));
    expect(youOweSummary, contains('- Dinner: you owe ₹500'));
    expect(youOweSummary, isNot(contains('·')));

    final offsetting = PersonCrossSpaceBalance(
      person: rohan,
      totalNetMinor: 0,
      breakdown: const [
        PersonSpaceBalance(
          spaceId: 's_goa',
          spaceTitle: 'Goa trip',
          netMinor: 50000,
        ),
        PersonSpaceBalance(
          spaceId: 's_flat',
          spaceTitle: 'Flat',
          netMinor: -50000,
        ),
      ],
    );
    final offsettingSummary = formatPersonBalanceSummary(offsetting, 'INR');
    expect(offsettingSummary, contains('Net settled with Rohan'));
    expect(offsettingSummary, contains('- Goa trip: owes you ₹500'));
    expect(offsettingSummary, contains('- Flat: you owe ₹500'));
  });

  testWidgets('adds a person from empty state and shows Settled', (
    tester,
  ) async {
    await tester.pumpWidget(
      wrap(
        PeopleTab(
          personRepository: personRepo,
          settlementRepository: settlementRepo,
          spaceRepository: spaceRepo,
          transactionRepository: txRepo,
          preferencesRepository: prefs,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('No people yet'), findsOneWidget);

    await tester.tap(find.text('Add person'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextField, 'Name'),
      'Ananya Verma',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'UPI ID (optional)'),
      'ananya@upi',
    );
    await tester.tap(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.widgetWithText(FilledButton, 'Add person'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Ananya Verma'), findsOneWidget);
    expect(find.text('Settled'), findsWidgets);

    final people = await tester.runAsync(() => personRepo.watchPeople().first);
    final added = people!.where((p) => !p.isSelf).toList();
    expect(added, hasLength(1));
    expect(added.first.name, 'Ananya Verma');
    expect(added.first.upiId, 'ananya@upi');
    await drainAndDispose(tester);
  });

  testWidgets(
    'records positive and negative Quick IOUs and partial settlement',
    (tester) async {
      final rohan = (await tester.runAsync(
        () => createTestPerson(
          id: 'p_rohan',
          name: 'Rohan',
          upiId: 'rohan@upi',
        ),
      ))!;

      await tester.pumpWidget(
        wrapPage(
          PersonDetailPage(
            personId: rohan.id,
            personRepository: personRepo,
            settlementRepository: settlementRepo,
            spaceRepository: spaceRepo,
            transactionRepository: txRepo,
            preferencesRepository: prefs,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Rohan'), findsOneWidget);
      expect(find.text('All settled'), findsOneWidget);

      // 1. Quick IOU: Rohan owes you ₹500
      await tester.tap(find.text('Quick IOU'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.widgetWithText(TextField, 'Amount'),
        '250 + 250',
      );
      await tester.pump();
      expect(find.text('= ₹500'), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextField, 'What for?'),
        'Lunch',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Save IOU'));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);

      var balances = (await tester.runAsync(
        () => settlementRepo
            .watchCrossSpaceBalances(selfPersonId: selfPersonId)
            .first,
      ))!;
      expect(balances.single.totalNetMinor, 50000);
      expect(find.text('Owes you'), findsWidgets);
      expect(find.text('+₹500'), findsWidgets);

      // 2. Partial settlement: Rohan paid you ₹200 -> remaining +₹300
      await tester.tap(find.text('Settle up'));
      await tester.pumpAndSettle();

      final amountField = find.widgetWithText(TextField, 'Amount');
      await tester.enterText(amountField, '200');
      await tester.tap(find.widgetWithText(FilledButton, 'Record settlement'));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);

      balances = (await tester.runAsync(
        () => settlementRepo
            .watchCrossSpaceBalances(selfPersonId: selfPersonId)
            .first,
      ))!;
      expect(balances.single.totalNetMinor, 30000);
      expect(find.text('+₹300'), findsWidgets);

      // 3. Quick IOU: You owe Rohan ₹500 -> net becomes -₹200
      await tester.tap(find.text('Quick IOU'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('You owe'));
      await tester.pumpAndSettle();

      await tester.enterText(find.widgetWithText(TextField, 'Amount'), '500');
      await tester.enterText(
        find.widgetWithText(TextField, 'What for?'),
        'Cab fare',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Save IOU'));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);

      balances = (await tester.runAsync(
        () => settlementRepo
            .watchCrossSpaceBalances(selfPersonId: selfPersonId)
            .first,
      ))!;
      expect(balances.single.totalNetMinor, -20000);
      expect(find.text('You owe'), findsWidgets);
      expect(find.text('-₹200'), findsWidgets);
      await drainAndDispose(tester);
    },
  );

  testWidgets('PeopleTab displays net summary strip and opens person callback', (
    tester,
  ) async {
    final meera = (await tester.runAsync(() async {
      final m = await createTestPerson(id: 'p_meera', name: 'Meera');
      final k = await createTestPerson(id: 'p_kabir', name: 'Kabir');
      final now = 1700000000000;
      final sync = SyncMetadata.initial(nowMs: now);

      // Meera owes you ₹1,000
      await txRepo.saveTransaction(
        transaction: LedgerTransaction(
          id: 'tx_1',
          spaceId: defaultPersonalSpaceId,
          title: 'Dinner',
          type: TransactionType.iou,
          amountMinor: 100000,
          splitMode: SplitMode.exact,
          occurredAtMs: now,
          sync: sync,
        ),
        payments: [
          TransactionPayment(
            id: 'pay_1',
            transactionId: 'tx_1',
            personId: selfPersonId,
            amountMinor: 100000,
            sync: sync,
          ),
        ],
        splits: [
          TransactionSplit(
            id: 'spl_1',
            transactionId: 'tx_1',
            personId: m.id,
            shareMinor: 100000,
            sync: sync,
          ),
        ],
      );

      // You owe Kabir ₹400
      await txRepo.saveTransaction(
        transaction: LedgerTransaction(
          id: 'tx_2',
          spaceId: defaultPersonalSpaceId,
          title: 'Tickets',
          type: TransactionType.iou,
          amountMinor: 40000,
          splitMode: SplitMode.exact,
          occurredAtMs: now,
          sync: sync,
        ),
        payments: [
          TransactionPayment(
            id: 'pay_2',
            transactionId: 'tx_2',
            personId: k.id,
            amountMinor: 40000,
            sync: sync,
          ),
        ],
        splits: [
          TransactionSplit(
            id: 'spl_2',
            transactionId: 'tx_2',
            personId: selfPersonId,
            shareMinor: 40000,
            sync: sync,
          ),
        ],
      );
      return m;
    }))!;

    String? openedId;
    await tester.pumpWidget(
      wrap(
        PeopleTab(
          personRepository: personRepo,
          settlementRepository: settlementRepo,
          spaceRepository: spaceRepo,
          transactionRepository: txRepo,
          preferencesRepository: prefs,
          onOpenPerson: (id) => openedId = id,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Net across all spaces'), findsOneWidget);
    expect(find.text('+₹600'), findsWidgets);
    expect(find.text("You're owed ₹1,000"), findsOneWidget);
    expect(find.text('You owe ₹400'), findsOneWidget);

    await tester.tap(find.text('Meera'));
    await tester.pumpAndSettle();
    expect(openedId, meera.id);
    await drainAndDispose(tester);
  });

  testWidgets('SettleUpSheet handles SpaceLockedException inline', (
    tester,
  ) async {
    final setup = (await tester.runAsync(() async {
      final arjun = await createTestPerson(id: 'p_arjun', name: 'Arjun');
      final now = 1700000000000;
      final lockedSpace = await spaceRepo.createSpace(
        Space(
          id: 's_locked',
          title: 'Closed trip',
          kind: SpaceKind.split,
          dateMs: now,
          sync: SyncMetadata.initial(nowMs: now),
        ),
        memberPersonIds: [arjun.id],
      );
      await spaceRepo.setLocked(lockedSpace.id, true);
      return (arjun: arjun, lockedSpace: lockedSpace);
    }))!;
    final arjun = setup.arjun;
    final lockedSpace = setup.lockedSpace;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () => showSettleUpSheet(
                  context,
                  person: arjun,
                  breakdown: const [
                    PersonSpaceBalance(
                      spaceId: 's_locked',
                      spaceTitle: 'Closed trip',
                      netMinor: 50000,
                    ),
                  ],
                  initialSpaceId: lockedSpace.id,
                  settlementRepo: settlementRepo,
                  spaceRepo: spaceRepo,
                  prefs: prefs,
                ),
                child: const Text('Open settle'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open settle'));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(FilledButton, 'Record settlement'));
    await tester.pumpAndSettle();

    expect(
      find.textContaining('This space is locked'),
      findsOneWidget,
    );
    await drainAndDispose(tester);
  });

  test(
    'formatPersonBalanceSummary formats multi-currency totals and lines per space currency',
    () {
      final now = 1700000000000;
      final dev = Person(
        id: 'p_dev',
        name: 'Dev',
        sync: SyncMetadata.initial(nowMs: now),
      );
      final entry = PersonCrossSpaceBalance(
        person: dev,
        // Deliberately sums to 0 across USD +1000 and INR -1000!
        totalNetMinor: 0,
        breakdown: const [
          PersonSpaceBalance(
            spaceId: 's_usd',
            spaceTitle: 'US Trip',
            netMinor: 1000,
            currencyCode: 'USD',
          ),
          PersonSpaceBalance(
            spaceId: 's_inr',
            spaceTitle: 'Flat',
            netMinor: -1000,
            currencyCode: 'INR',
          ),
        ],
      );

      final summary = formatPersonBalanceSummary(entry, 'INR');
      expect(summary, isNot(contains('All settled')));
      expect(summary, contains(r'You owe Dev ₹10'));
      expect(summary, contains(r'Dev owes you $10'));
      expect(summary, contains(r'- US Trip: owes you $10'));
      expect(summary, contains(r'- Flat: you owe ₹10'));
    },
  );

  testWidgets(
    'multi-currency balances do not cancel to Settled in PeopleTab or PersonDetailPage',
    (tester) async {
      final dev = (await tester.runAsync(() async {
        final p = await createTestPerson(id: 'p_dev', name: 'Dev');
        final now = 1700000000000;
        final sync = SyncMetadata.initial(nowMs: now);

        final usdSpace = await spaceRepo.createSpace(
          Space(
            id: 's_usd',
            title: 'US Trip',
            kind: SpaceKind.split,
            currencyCode: 'USD',
            dateMs: now,
            sync: sync,
          ),
          memberPersonIds: [p.id],
        );

        // Dev owes you $10.00 (+1000 minor USD)
        await txRepo.saveTransaction(
          transaction: LedgerTransaction(
            id: 'tx_usd',
            spaceId: usdSpace.id,
            title: 'Coffee',
            type: TransactionType.iou,
            amountMinor: 1000,
            currencyCode: 'USD',
            splitMode: SplitMode.exact,
            occurredAtMs: now,
            sync: sync,
          ),
          payments: [
            TransactionPayment(
              id: 'pay_usd',
              transactionId: 'tx_usd',
              personId: selfPersonId,
              amountMinor: 1000,
              sync: sync,
            ),
          ],
          splits: [
            TransactionSplit(
              id: 'spl_usd',
              transactionId: 'tx_usd',
              personId: p.id,
              shareMinor: 1000,
              sync: sync,
            ),
          ],
        );

        // You owe Dev ₹10.00 (-1000 minor INR)
        await txRepo.saveTransaction(
          transaction: LedgerTransaction(
            id: 'tx_inr',
            spaceId: defaultPersonalSpaceId,
            title: 'Snack',
            type: TransactionType.iou,
            amountMinor: 1000,
            currencyCode: 'INR',
            splitMode: SplitMode.exact,
            occurredAtMs: now,
            sync: sync,
          ),
          payments: [
            TransactionPayment(
              id: 'pay_inr',
              transactionId: 'tx_inr',
              personId: p.id,
              amountMinor: 1000,
              sync: sync,
            ),
          ],
          splits: [
            TransactionSplit(
              id: 'spl_inr',
              transactionId: 'tx_inr',
              personId: selfPersonId,
              shareMinor: 1000,
              sync: sync,
            ),
          ],
        );
        return p;
      }))!;

      await tester.pumpWidget(
        wrap(
          PeopleTab(
            personRepository: personRepo,
            settlementRepository: settlementRepo,
            spaceRepository: spaceRepo,
            transactionRepository: txRepo,
            preferencesRepository: prefs,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Dev'), findsOneWidget);
      expect(find.text('Settled'), findsNothing);
      expect(find.text('Settle'), findsOneWidget);
      expect(find.textContaining('₹10'), findsWidgets);
      expect(find.textContaining(r'$10'), findsWidgets);

      await tester.pumpWidget(
        wrapPage(
          PersonDetailPage(
            personId: dev.id,
            personRepository: personRepo,
            settlementRepository: settlementRepo,
            spaceRepository: spaceRepo,
            transactionRepository: txRepo,
            preferencesRepository: prefs,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('All settled'), findsNothing);
      expect(find.text('Multiple currencies'), findsOneWidget);
      expect(find.text('-₹10'), findsWidgets);
      expect(find.text(r'+$10'), findsWidgets);
      await drainAndDispose(tester);
    },
  );

  testWidgets(
    'PersonDetailPage shows inline error card instead of All settled when balance stream fails',
    (tester) async {
      final rohan = (await tester.runAsync(
        () => createTestPerson(id: 'p_rohan_err', name: 'Rohan Err'),
      ))!;

      await tester.pumpWidget(
        wrapPage(
          PersonDetailPage(
            personId: rohan.id,
            personRepository: personRepo,
            settlementRepository: _FailingBalanceSettlementRepository(),
            spaceRepository: spaceRepo,
            transactionRepository: txRepo,
            preferencesRepository: prefs,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Rohan Err'), findsOneWidget);
      expect(find.text('All settled'), findsNothing);
      expect(find.text('Could not load balances.'), findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, 'Retry'), findsOneWidget);
      await drainAndDispose(tester);
    },
  );

  testWidgets('uses custom self person name across summary, detail, and sheets',
      (tester) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final sync = SyncMetadata.initial(nowMs: now);
    final prefs = InMemoryPreferencesRepository();

    final self = await personRepo.getSelf();
    await personRepo.updatePerson(self.copyWith(name: 'Anish'));

    final meera = await tester.runAsync(() async {
      final p = await personRepo.createPerson(
        Person(
          id: 'person_meera_anish',
          name: 'Meera',
          avatarColorKey: 'jade',
          sync: sync,
        ),
      );
      await txRepo.saveTransaction(
        transaction: LedgerTransaction(
          id: 'tx_meera_anish',
          spaceId: defaultPersonalSpaceId,
          title: 'Lunch',
          type: TransactionType.iou,
          amountMinor: 50000,
          currencyCode: 'INR',
          splitMode: SplitMode.exact,
          occurredAtMs: now,
          sync: sync,
        ),
        payments: [
          TransactionPayment(
            id: 'pay_meera_anish',
            transactionId: 'tx_meera_anish',
            personId: selfPersonId,
            amountMinor: 50000,
            sync: sync,
          ),
        ],
        splits: [
          TransactionSplit(
            id: 'spl_meera_anish',
            transactionId: 'tx_meera_anish',
            personId: p.id,
            shareMinor: 50000,
            sync: sync,
          ),
        ],
      );
      return p;
    });

    await tester.pumpWidget(
      wrap(
        PeopleTab(
          personRepository: personRepo,
          settlementRepository: settlementRepo,
          spaceRepository: spaceRepo,
          transactionRepository: txRepo,
          preferencesRepository: prefs,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Owed to Anish ₹500'), findsOneWidget);
    expect(find.text('Anish owes ₹0'), findsOneWidget);
    expect(find.text("You're owed ₹500"), findsNothing);

    await tester.pumpWidget(
      wrap(
        PersonDetailPage(
          personId: meera!.id,
          personRepository: personRepo,
          settlementRepository: settlementRepo,
          spaceRepository: spaceRepo,
          transactionRepository: txRepo,
          preferencesRepository: prefs,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Owes Anish'), findsWidgets);
    expect(find.text('Owes you'), findsNothing);

    await tester.tap(find.widgetWithText(FilledButton, 'Settle up'));
    await tester.pumpAndSettle();
    expect(find.text('Anish paid'), findsOneWidget);
    expect(find.text('Meera owes Anish ₹500 in this space.'), findsOneWidget);
    expect(find.text('You paid'), findsNothing);

    Navigator.of(tester.element(find.text('Record settlement'))).pop();
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(OutlinedButton, 'Quick IOU'));
    await tester.pumpAndSettle();
    expect(find.text('Anish owes'), findsOneWidget);
    expect(find.text('You owe'), findsNothing);

    final summary = formatPersonBalanceSummary(
      PersonCrossSpaceBalance(
        person: meera,
        totalNetMinor: 50000,
        breakdown: const [
          PersonSpaceBalance(
            spaceId: defaultPersonalSpaceId,
            spaceTitle: 'Personal',
            currencyCode: 'INR',
            netMinor: 50000,
          ),
        ],
      ),
      'INR',
      selfName: 'Anish',
    );
    expect(summary, contains('Meera owes Anish ₹500'));
    expect(summary, contains('- Personal: owes Anish ₹500'));

    await drainAndDispose(tester);
  });
}

class _FailingBalanceSettlementRepository implements SettlementRepository {
  @override
  Stream<List<PersonCrossSpaceBalance>> watchCrossSpaceBalances({
    required String selfPersonId,
  }) =>
      Stream<List<PersonCrossSpaceBalance>>.error(
        Exception('db failure'),
      );

  @override
  Stream<SpaceBalanceDetails> watchSpaceBalanceDetails(String spaceId) =>
      Stream<SpaceBalanceDetails>.error(
        Exception('db failure'),
      );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
