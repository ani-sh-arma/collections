import 'package:collections/core/database/database.dart';
import 'package:collections/core/database/drift_device_identity_provider.dart';
import 'package:collections/core/database/drift_sync_outbox_writer.dart';
import 'package:collections/core/database/seed.dart';
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/repositories/drift/drift_category_repository.dart';
import 'package:collections/core/repositories/drift/drift_person_repository.dart';
import 'package:collections/core/repositories/drift/drift_settlement_repository.dart';
import 'package:collections/core/repositories/drift/drift_space_repository.dart';
import 'package:collections/core/repositories/drift/drift_transaction_repository.dart';
import 'package:collections/core/repositories/preferences_repository.dart';
import 'package:collections/core/sync/sync_types.dart';
import 'package:collections/design/design.dart';
import 'package:collections/features/common/space_summary_tile.dart';
import 'package:collections/features/overview/overview.dart';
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
  late DriftCategoryRepository categoryRepo;
  late DriftPersonRepository personRepo;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    await seedInitialData(db, nowMs: DateTime.now().millisecondsSinceEpoch);
    final outbox = DriftSyncOutboxWriter(db);
    final deviceId = DriftDeviceIdentityProvider(db);

    spaceRepo = DriftSpaceRepository(db, outbox, deviceId);
    txRepo = DriftTransactionRepository(db, outbox, deviceId);
    settlementRepo = DriftSettlementRepository(db, outbox, deviceId);
    categoryRepo = DriftCategoryRepository(db, outbox, deviceId);
    personRepo = DriftPersonRepository(db, outbox, deviceId);
  });

  tearDown(() async {
    await db.close();
  });

  Future<void> drainAndDispose(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 10));
  }

  Widget buildOverview({
    PreferencesRepository? preferencesRepository,
    VoidCallback? onSeeAllSpaces,
    VoidCallback? onOpenPeople,
    ValueChanged<String>? onOpenSpace,
  }) {
    return MaterialApp(
      theme: AppTheme.light,
      home: MediaQuery(
        data: const MediaQueryData(
          size: Size(430, 932),
          disableAnimations: true,
        ),
        child: Scaffold(
          body: OverviewTab(
            spaceRepository: spaceRepo,
            transactionRepository: txRepo,
            settlementRepository: settlementRepo,
            categoryRepository: categoryRepo,
            personRepository: personRepo,
            preferencesRepository: preferencesRepository,
            onSeeAllSpaces: onSeeAllSpaces,
            onOpenPeople: onOpenPeople,
            onOpenSpace: onOpenSpace,
          ),
        ),
      ),
    );
  }

  Future<Person> addPerson(String id, String name, {String color = 'cobalt'}) {
    final now = DateTime.now().millisecondsSinceEpoch;
    return personRepo.createPerson(
      Person(
        id: id,
        name: name,
        avatarColorKey: color,
        sync: SyncMetadata.initial(nowMs: now),
      ),
    );
  }

  Future<Space> addSpace({
    required String id,
    required String title,
    SpaceKind kind = SpaceKind.split,
    bool isPinned = false,
    bool isArchived = false,
    List<String> memberPersonIds = const [],
  }) {
    final now = DateTime.now().millisecondsSinceEpoch;
    return spaceRepo.createSpace(
      Space(
        id: id,
        title: title,
        kind: kind,
        iconKey: kind == SpaceKind.split ? 'group' : 'person',
        colorKey: 'cobalt',
        dateMs: now,
        isPinned: isPinned,
        isArchived: isArchived,
        sync: SyncMetadata.initial(nowMs: now),
      ),
      memberPersonIds: memberPersonIds,
    );
  }

  testWidgets('renders calm empty state when there are no transactions',
      (tester) async {
    await tester.pumpWidget(buildOverview());
    await tester.pumpAndSettle();

    expect(find.text('This month'), findsOneWidget);
    expect(find.text("You're owed"), findsOneWidget);
    expect(find.text('You owe'), findsOneWidget);
    expect(find.text('Pinned spaces'), findsOneWidget);
    expect(find.text('Personal'), findsOneWidget);
    expect(find.text('Recent'), findsOneWidget);
    expect(find.text('No activity yet'), findsOneWidget);
    expect(
      find.text('Record an expense, income, or group split to start tracking.'),
      findsOneWidget,
    );
    expect(find.text('Add expense'), findsOneWidget);
    // This month, You're owed, You owe, and Personal space trailing total.
    expect(find.text('₹0'), findsNWidgets(4));

    await drainAndDispose(tester);
  });

  testWidgets(
      'calculates this month personal spend excluding income, prior month, and other spaces',
      (tester) async {
    final now = DateTime.now();
    final thisMonthMs = DateTime(now.year, now.month, 10).millisecondsSinceEpoch;
    final prevMonthMs =
        DateTime(now.year, now.month - 1, 15).millisecondsSinceEpoch;
    final meta = SyncMetadata.initial(nowMs: now.millisecondsSinceEpoch);

    // Current-month personal expenses: 1,500 + 2,000 = 3,500
    await txRepo.saveTransaction(
      transaction: LedgerTransaction(
        id: 'tx_food',
        spaceId: defaultPersonalSpaceId,
        title: 'Groceries',
        type: TransactionType.expense,
        amountMinor: 150000,
        splitMode: SplitMode.none,
        categoryId: 'cat_groceries',
        occurredAtMs: thisMonthMs,
        sync: meta,
      ),
    );
    await txRepo.saveTransaction(
      transaction: LedgerTransaction(
        id: 'tx_bills',
        spaceId: defaultPersonalSpaceId,
        title: 'Electricity bill',
        type: TransactionType.expense,
        amountMinor: 200000,
        splitMode: SplitMode.none,
        categoryId: 'cat_bills',
        occurredAtMs: thisMonthMs + 1000,
        sync: meta,
      ),
    );

    // Current-month income: excluded from spend
    await txRepo.saveTransaction(
      transaction: LedgerTransaction(
        id: 'tx_salary',
        spaceId: defaultPersonalSpaceId,
        title: 'Salary',
        type: TransactionType.income,
        amountMinor: 5000000,
        splitMode: SplitMode.none,
        categoryId: 'cat_salary',
        occurredAtMs: thisMonthMs + 2000,
        sync: meta,
      ),
    );

    // Prior-month personal expense: excluded from This month
    await txRepo.saveTransaction(
      transaction: LedgerTransaction(
        id: 'tx_old',
        spaceId: defaultPersonalSpaceId,
        title: 'Last month rent',
        type: TransactionType.expense,
        amountMinor: 900000,
        splitMode: SplitMode.none,
        occurredAtMs: prevMonthMs,
        sync: meta,
      ),
    );

    // Non-personal space expense: excluded from personal This month total
    await addSpace(id: 'space_trip', title: 'Goa trip', isPinned: true);
    await txRepo.saveTransaction(
      transaction: LedgerTransaction(
        id: 'tx_trip',
        spaceId: 'space_trip',
        title: 'Ferry tickets',
        type: TransactionType.expense,
        amountMinor: 400000,
        splitMode: SplitMode.none,
        occurredAtMs: thisMonthMs + 3000,
        sync: meta,
      ),
    );

    await tester.pumpWidget(buildOverview());
    await tester.pumpAndSettle();

    expect(find.text('₹3,500'), findsOneWidget);
    expect(find.text('No activity yet'), findsNothing);
    expect(find.text('Groceries'), findsOneWidget);
    expect(find.text('Electricity bill'), findsOneWidget);
    expect(find.text('Salary'), findsOneWidget);
    expect(find.text('Ferry tickets'), findsOneWidget);

    await drainAndDispose(tester);
  });

  testWidgets('aggregates cross-space owed to you and you owe balances',
      (tester) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final meta = SyncMetadata.initial(nowMs: now);

    await addPerson('p_alice', 'Alice');
    await addPerson('p_bob', 'Bob', color: 'jade');
    await addSpace(
      id: 'space_flat',
      title: 'Flat 4B',
      memberPersonIds: ['p_alice', 'p_bob'],
    );
    await addSpace(
      id: 'space_trip',
      title: 'Manali trip',
      memberPersonIds: ['p_alice'],
    );

    // In Flat 4B: self pays 1000, split equally with Alice -> Alice owes self 500
    await txRepo.saveTransaction(
      transaction: LedgerTransaction(
        id: 'tx_flat_1',
        spaceId: 'space_flat',
        title: 'WiFi bill',
        type: TransactionType.expense,
        amountMinor: 100000,
        splitMode: SplitMode.equal,
        occurredAtMs: now,
        sync: meta,
      ),
      payments: [
        TransactionPayment(
          id: 'pay_1',
          transactionId: 'tx_flat_1',
          personId: selfPersonId,
          amountMinor: 100000,
          sync: meta,
        ),
      ],
      splits: [
        TransactionSplit(
          id: 'spl_1a',
          transactionId: 'tx_flat_1',
          personId: selfPersonId,
          shareMinor: 50000,
          sync: meta,
        ),
        TransactionSplit(
          id: 'spl_1b',
          transactionId: 'tx_flat_1',
          personId: 'p_alice',
          shareMinor: 50000,
          sync: meta,
        ),
      ],
    );

    // In Manali trip: self pays 600, split equally with Alice -> Alice owes self 300
    // Total owed to you by Alice = 800
    await txRepo.saveTransaction(
      transaction: LedgerTransaction(
        id: 'tx_trip_1',
        spaceId: 'space_trip',
        title: 'Tea and snacks',
        type: TransactionType.expense,
        amountMinor: 60000,
        splitMode: SplitMode.equal,
        occurredAtMs: now + 1000,
        sync: meta,
      ),
      payments: [
        TransactionPayment(
          id: 'pay_2',
          transactionId: 'tx_trip_1',
          personId: selfPersonId,
          amountMinor: 60000,
          sync: meta,
        ),
      ],
      splits: [
        TransactionSplit(
          id: 'spl_2a',
          transactionId: 'tx_trip_1',
          personId: selfPersonId,
          shareMinor: 30000,
          sync: meta,
        ),
        TransactionSplit(
          id: 'spl_2b',
          transactionId: 'tx_trip_1',
          personId: 'p_alice',
          shareMinor: 30000,
          sync: meta,
        ),
      ],
    );

    // In Flat 4B: Bob pays 400, split equally with self -> self owes Bob 200
    await txRepo.saveTransaction(
      transaction: LedgerTransaction(
        id: 'tx_flat_2',
        spaceId: 'space_flat',
        title: 'Milk and bread',
        type: TransactionType.expense,
        amountMinor: 40000,
        splitMode: SplitMode.equal,
        occurredAtMs: now + 2000,
        sync: meta,
      ),
      payments: [
        TransactionPayment(
          id: 'pay_3',
          transactionId: 'tx_flat_2',
          personId: 'p_bob',
          amountMinor: 40000,
          sync: meta,
        ),
      ],
      splits: [
        TransactionSplit(
          id: 'spl_3a',
          transactionId: 'tx_flat_2',
          personId: selfPersonId,
          shareMinor: 20000,
          sync: meta,
        ),
        TransactionSplit(
          id: 'spl_3b',
          transactionId: 'tx_flat_2',
          personId: 'p_bob',
          shareMinor: 20000,
          sync: meta,
        ),
      ],
    );

    await tester.pumpWidget(buildOverview());
    await tester.pumpAndSettle();

    expect(find.text('₹800'), findsOneWidget);
    expect(find.text('₹200'), findsOneWidget);
    expect(find.text('Manali trip, Paid by You, Equal (2)'), findsOneWidget);
    expect(find.text('Flat 4B, Paid by Bob, Equal (2)'), findsOneWidget);

    await drainAndDispose(tester);
  });

  testWidgets('invokes See all, onOpenPeople, and onOpenSpace callbacks',
      (tester) async {
    var seeAllCalls = 0;
    var openPeopleCalls = 0;
    final openedSpaceIds = <String>[];

    await addSpace(id: 'space_goa', title: 'Goa trip', isPinned: true);

    await tester.pumpWidget(
      buildOverview(
        onSeeAllSpaces: () => seeAllCalls++,
        onOpenPeople: () => openPeopleCalls++,
        onOpenSpace: openedSpaceIds.add,
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('See all'));
    await tester.pumpAndSettle();
    expect(seeAllCalls, 1);

    await tester.tap(find.text("You're owed"));
    await tester.pumpAndSettle();
    expect(openPeopleCalls, 1);

    await tester.tap(find.text('This month'));
    await tester.pumpAndSettle();
    expect(openedSpaceIds, [defaultPersonalSpaceId]);

    await tester.tap(find.text('Goa trip'));
    await tester.pumpAndSettle();
    expect(openedSpaceIds, [defaultPersonalSpaceId, 'space_goa']);

    await drainAndDispose(tester);
  });

  testWidgets('falls back to first 4 non-archived spaces when none are pinned',
      (tester) async {
    await spaceRepo.setPinned(defaultPersonalSpaceId, false);
    await addSpace(id: 's1', title: 'Alpha');
    await addSpace(id: 's2', title: 'Beta');
    await addSpace(id: 's3', title: 'Gamma');
    await addSpace(id: 's4', title: 'Delta');
    await addSpace(id: 's5', title: 'Epsilon');

    await tester.pumpWidget(buildOverview());
    await tester.pumpAndSettle();

    expect(find.byType(SpaceSummaryTile), findsNWidgets(4));

    await drainAndDispose(tester);
  });

  testWidgets('keeps multi-currency net position separate per currency',
      (tester) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final meta = SyncMetadata.initial(nowMs: now);

    await addPerson('p_alice', 'Alice');
    await addSpace(
      id: 'space_inr',
      title: 'Mumbai dinner',
      memberPersonIds: ['p_alice'],
    );
    await spaceRepo.createSpace(
      Space(
        id: 'space_usd',
        title: 'NYC trip',
        kind: SpaceKind.split,
        currencyCode: 'USD',
        iconKey: 'flight',
        colorKey: 'jade',
        dateMs: now,
        sync: meta,
      ),
      memberPersonIds: ['p_alice'],
    );

    // INR: self pays 1000, split equally -> Alice owes ₹500
    await txRepo.saveTransaction(
      transaction: LedgerTransaction(
        id: 'tx_inr',
        spaceId: 'space_inr',
        title: 'Dinner',
        type: TransactionType.expense,
        amountMinor: 100000,
        currencyCode: 'INR',
        splitMode: SplitMode.equal,
        occurredAtMs: now,
        sync: meta,
      ),
      payments: [
        TransactionPayment(
          id: 'pay_inr',
          transactionId: 'tx_inr',
          personId: selfPersonId,
          amountMinor: 100000,
          sync: meta,
        ),
      ],
      splits: [
        TransactionSplit(
          id: 'spl_inr_a',
          transactionId: 'tx_inr',
          personId: selfPersonId,
          shareMinor: 50000,
          sync: meta,
        ),
        TransactionSplit(
          id: 'spl_inr_b',
          transactionId: 'tx_inr',
          personId: 'p_alice',
          shareMinor: 50000,
          sync: meta,
        ),
      ],
    );

    // USD: self pays $20, split equally -> Alice owes $10
    await txRepo.saveTransaction(
      transaction: LedgerTransaction(
        id: 'tx_usd',
        spaceId: 'space_usd',
        title: 'Coffee',
        type: TransactionType.expense,
        amountMinor: 2000,
        currencyCode: 'USD',
        splitMode: SplitMode.equal,
        occurredAtMs: now + 1000,
        sync: meta,
      ),
      payments: [
        TransactionPayment(
          id: 'pay_usd',
          transactionId: 'tx_usd',
          personId: selfPersonId,
          amountMinor: 2000,
          sync: meta,
        ),
      ],
      splits: [
        TransactionSplit(
          id: 'spl_usd_a',
          transactionId: 'tx_usd',
          personId: selfPersonId,
          shareMinor: 1000,
          sync: meta,
        ),
        TransactionSplit(
          id: 'spl_usd_b',
          transactionId: 'tx_usd',
          personId: 'p_alice',
          shareMinor: 1000,
          sync: meta,
        ),
      ],
    );

    await tester.pumpWidget(buildOverview());
    await tester.pumpAndSettle();

    expect(find.text('₹500'), findsOneWidget);
    expect(find.text(r'+ $10'), findsOneWidget);
    // Must not sum raw minor units into ₹510.
    expect(find.text('₹510'), findsNothing);

    await drainAndDispose(tester);
  });

  testWidgets(
      'keeps Personal monthly spend in INR when default currency changes to USD',
      (tester) async {
    final prefs = InMemoryPreferencesRepository(defaultCurrencyCode: 'INR');
    final now = DateTime.now().millisecondsSinceEpoch;
    final meta = SyncMetadata.initial(nowMs: now);

    await txRepo.saveTransaction(
      transaction: LedgerTransaction(
        id: 'tx_personal_inr',
        spaceId: defaultPersonalSpaceId,
        type: TransactionType.expense,
        title: 'Groceries',
        amountMinor: 50000, // ₹500
        currencyCode: 'INR',
        occurredAtMs: now,
        splitMode: SplitMode.none,
        sync: meta,
      ),
      payments: const [],
      splits: const [],
    );

    await tester.pumpWidget(buildOverview(preferencesRepository: prefs));
    await tester.pumpAndSettle();
    expect(find.text('₹500'), findsWidgets);

    await prefs.setDefaultCurrencyCode('USD');
    await tester.pumpAndSettle();

    // Personal space spend stays formatted in INR (not mislabeled as $500).
    expect(find.text('₹500'), findsWidgets);
    expect(find.text(r'$500'), findsNothing);

    await drainAndDispose(tester);
  });

  testWidgets('uses custom self person name in balance summary labels',
      (tester) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final meta = SyncMetadata.initial(nowMs: now);
    final self = await personRepo.getSelf();
    await personRepo.updatePerson(self.copyWith(name: 'Anish'));

    await addPerson('p_alice', 'Alice');
    await addSpace(
      id: 'space_goa',
      title: 'Goa',
      memberPersonIds: ['p_alice'],
    );
    await txRepo.saveTransaction(
      transaction: LedgerTransaction(
        id: 'tx_goa',
        spaceId: 'space_goa',
        title: 'Dinner',
        type: TransactionType.expense,
        amountMinor: 100000,
        currencyCode: 'INR',
        splitMode: SplitMode.equal,
        occurredAtMs: now,
        sync: meta,
      ),
      payments: [
        TransactionPayment(
          id: 'pay_goa',
          transactionId: 'tx_goa',
          personId: selfPersonId,
          amountMinor: 100000,
          sync: meta,
        ),
      ],
      splits: [
        TransactionSplit(
          id: 'spl_self',
          transactionId: 'tx_goa',
          personId: selfPersonId,
          shareMinor: 50000,
          sync: meta,
        ),
        TransactionSplit(
          id: 'spl_alice',
          transactionId: 'tx_goa',
          personId: 'p_alice',
          shareMinor: 50000,
          sync: meta,
        ),
      ],
    );

    await tester.pumpWidget(buildOverview());
    await tester.pumpAndSettle();

    expect(find.text('Owed to Anish'), findsOneWidget);
    expect(find.text('Anish owes'), findsOneWidget);
    expect(find.text("You're owed"), findsNothing);
    expect(find.text('You owe'), findsNothing);

    await drainAndDispose(tester);
  });
}
