import 'package:collections/core/database/database.dart';
import 'package:collections/core/database/drift_device_identity_provider.dart';
import 'package:collections/core/database/drift_sync_outbox_writer.dart';
import 'package:collections/core/database/seed.dart' show selfPersonId;
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/repositories/drift/drift_person_repository.dart';
import 'package:collections/core/repositories/drift/drift_settlement_repository.dart';
import 'package:collections/core/repositories/drift/drift_space_repository.dart';
import 'package:collections/core/repositories/drift/drift_transaction_repository.dart';
import 'package:collections/core/sync/sync_types.dart';
import 'package:collections/design/design.dart';
import 'package:collections/features/space_detail/balances/balances.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/sqlite_test_helper.dart';

void main() {
  ensureTestSqliteLoaded();

  late AppDatabase db;
  late DriftSpaceRepository spaceRepo;
  late DriftPersonRepository personRepo;
  late DriftTransactionRepository txRepo;
  late DriftSettlementRepository settlementRepo;

  late Space tripSpace;
  late Person alice;
  late Person bob;
  late Person charlie;
  late Map<String, Person> peopleById;

  const nowMs = 1766100000000;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    final outbox = DriftSyncOutboxWriter(db);
    final deviceId = DriftDeviceIdentityProvider(db);
    spaceRepo = DriftSpaceRepository(db, outbox, deviceId);
    personRepo = DriftPersonRepository(db, outbox, deviceId);
    txRepo = DriftTransactionRepository(db, outbox, deviceId);
    settlementRepo = DriftSettlementRepository(db, outbox, deviceId);

    final self = await personRepo.getSelf();
    final sync = SyncMetadata.initial(nowMs: nowMs);

    alice = await personRepo.createPerson(
      Person(
        id: 'person_alice',
        name: 'Alice',
        avatarColorKey: 'coral',
        sync: sync,
      ),
    );
    bob = await personRepo.createPerson(
      Person(
        id: 'person_bob',
        name: 'Bob',
        avatarColorKey: 'jade',
        sync: sync,
      ),
    );
    charlie = await personRepo.createPerson(
      Person(
        id: 'person_charlie',
        name: 'Charlie',
        avatarColorKey: 'amber',
        sync: sync,
      ),
    );

    tripSpace = await spaceRepo.createSpace(
      Space(
        id: 'space_goa',
        title: 'Goa trip',
        kind: SpaceKind.split,
        currencyCode: 'INR',
        dateMs: nowMs,
        enabledModules: {SpaceModule.activity, SpaceModule.balances},
        sync: sync,
      ),
      memberPersonIds: [self.id, alice.id, bob.id, charlie.id],
    );

    peopleById = {
      self.id: self,
      alice.id: alice,
      bob.id: bob,
      charlie.id: charlie,
    };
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
    int maxTicks = 40,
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

  Future<LedgerTransaction> saveTx({
    required String id,
    required String title,
    required TransactionType type,
    required int amountMinor,
    int occurredAtMs = nowMs,
    SplitMode splitMode = SplitMode.exact,
    List<({String personId, int amountMinor})> payments = const [],
    List<({String personId, int shareMinor})> splits = const [],
  }) async {
    final sync = SyncMetadata.initial(nowMs: occurredAtMs);
    final tx = LedgerTransaction(
      id: id,
      spaceId: tripSpace.id,
      title: title,
      type: type,
      amountMinor: amountMinor,
      currencyCode: 'INR',
      paymentMethod: PaymentMethod.upi,
      splitMode: splitMode,
      occurredAtMs: occurredAtMs,
      sync: sync,
    );
    await txRepo.saveTransaction(
      transaction: tx,
      payments: [
        for (var i = 0; i < payments.length; i++)
          TransactionPayment(
            id: '${id}_pay_$i',
            transactionId: id,
            personId: payments[i].personId,
            amountMinor: payments[i].amountMinor,
            sync: sync,
          ),
      ],
      splits: [
        for (var i = 0; i < splits.length; i++)
          TransactionSplit(
            id: '${id}_split_$i',
            transactionId: id,
            personId: splits[i].personId,
            shareMinor: splits[i].shareMinor,
            inputValue: splits[i].shareMinor,
            sync: sync,
          ),
      ],
    );
    return tx;
  }

  group('formatPersonSpaceExpensesSummary', () {
    test('formats summary header, totals, and itemized shares', () {
      final sync = SyncMetadata.initial(nowMs: nowMs);
      final tx1 = LedgerTransaction(
        id: 'tx_1',
        spaceId: tripSpace.id,
        title: 'Dinner',
        type: TransactionType.expense,
        amountMinor: 100000,
        currencyCode: 'INR',
        paymentMethod: PaymentMethod.upi,
        splitMode: SplitMode.exact,
        occurredAtMs: nowMs,
        sync: sync,
      );
      final tx2 = LedgerTransaction(
        id: 'tx_2',
        spaceId: tripSpace.id,
        title: 'Taxi',
        type: TransactionType.expense,
        amountMinor: 40000,
        currencyCode: 'INR',
        paymentMethod: PaymentMethod.upi,
        splitMode: SplitMode.none,
        occurredAtMs: nowMs,
        sync: sync,
      );

      final summary = formatPersonSpaceExpensesSummary(
        space: tripSpace,
        person: alice,
        items: [
          PersonSpaceExpenseItem(
            transaction: tx1,
            shareMinor: 30000,
            paidMinor: 0,
            paidMinorByPerson: {bob.id: 100000},
          ),
          PersonSpaceExpenseItem(
            transaction: tx2,
            shareMinor: 40000,
            paidMinor: 40000,
            paidMinorByPerson: {alice.id: 40000},
          ),
        ],
        totalShareMinor: 70000,
        totalPaidMinor: 40000,
      );

      expect(summary, contains("Goa trip — Alice's expenses"));
      expect(summary, contains('Total expense: ₹700 (2 expenses)'));
      expect(summary, contains('Total paid: ₹400'));
      expect(summary, contains('Dinner'));
      expect(summary, contains('₹300 share (of ₹1,000)'));
      expect(summary, contains('Taxi'));
      expect(summary, contains('₹400 share (of ₹400)'));

      final emptySummary = formatPersonSpaceExpensesSummary(
        space: tripSpace,
        person: charlie,
        items: const [],
        totalShareMinor: 0,
        totalPaidMinor: 0,
      );
      expect(emptySummary, contains('0 expenses'));
      expect(emptySummary, contains('No expenses yet.'));
    });
  });

  group('computeMemberSpaceExpenses', () {
    test('includes payer with zero share alongside split beneficiary', () {
      final sync = SyncMetadata.initial(nowMs: nowMs);
      final tx = LedgerTransaction(
        id: 'tx_paid_for_bob',
        spaceId: tripSpace.id,
        title: 'Gift for Bob',
        type: TransactionType.expense,
        amountMinor: 50000,
        currencyCode: 'INR',
        paymentMethod: PaymentMethod.upi,
        splitMode: SplitMode.exact,
        occurredAtMs: nowMs,
        sync: sync,
      );

      final summaries = computeMemberSpaceExpenses(
        [
          TransactionWithDetails(
            transaction: tx,
            payments: [
              TransactionPayment(
                id: 'pay_alice',
                transactionId: tx.id,
                personId: alice.id,
                amountMinor: 50000,
                sync: sync,
              ),
            ],
            splits: [
              TransactionSplit(
                id: 'split_bob',
                transactionId: tx.id,
                personId: bob.id,
                shareMinor: 50000,
                inputValue: 50000,
                sync: sync,
              ),
            ],
          ),
        ],
        peopleById: peopleById,
        selfPersonId: selfPersonId,
      );

      expect(summaries, hasLength(2));
      expect(
        summaries,
        containsAllInOrder([
          MemberSpaceExpenseSummary(
            personId: bob.id,
            totalShareMinor: 50000,
            totalPaidMinor: 0,
            expenseCount: 1,
          ),
          MemberSpaceExpenseSummary(
            personId: alice.id,
            totalShareMinor: 0,
            totalPaidMinor: 50000,
            expenseCount: 0,
          ),
        ]),
      );
    });
  });

  group('PersonSpaceExpensesPage', () {
    testWidgets(
      'lists unequal splits, multi-payer, and unsplit expenses, excludes 0-share and pool/income txs',
      (tester) async {
        // 1. Unequal split paid by Bob: Alice share ₹300, Bob share ₹700.
        await saveTx(
          id: 'tx_dinner',
          title: 'Beach dinner',
          type: TransactionType.expense,
          amountMinor: 100000,
          occurredAtMs: nowMs + 2000,
          payments: [(personId: bob.id, amountMinor: 100000)],
          splits: [
            (personId: alice.id, shareMinor: 30000),
            (personId: bob.id, shareMinor: 70000),
          ],
        );

        // 2. Multi-payer expense: Alice paid ₹200, Charlie paid ₹300.
        //    Alice share ₹250, Charlie share ₹250.
        await saveTx(
          id: 'tx_hotel',
          title: 'Hotel booking',
          type: TransactionType.expense,
          amountMinor: 50000,
          occurredAtMs: nowMs + 1000,
          payments: [
            (personId: alice.id, amountMinor: 20000),
            (personId: charlie.id, amountMinor: 30000),
          ],
          splits: [
            (personId: alice.id, shareMinor: 25000),
            (personId: charlie.id, shareMinor: 25000),
          ],
        );

        // 3. Unsplit expense paid by Alice -> full share ₹400 attributed to Alice.
        await saveTx(
          id: 'tx_coffee',
          title: 'Coffee run',
          type: TransactionType.expense,
          amountMinor: 40000,
          occurredAtMs: nowMs,
          splitMode: SplitMode.none,
          payments: [(personId: alice.id, amountMinor: 40000)],
        );

        // 4. Expense where Alice paid ₹150 for Bob (Alice share 0 -> NOT listed,
        //    but Alice's Total paid INCLUDES ₹150!).
        await saveTx(
          id: 'tx_bob_gift',
          title: 'Bob souvenir',
          type: TransactionType.expense,
          amountMinor: 15000,
          occurredAtMs: nowMs - 1000,
          payments: [(personId: alice.id, amountMinor: 15000)],
          splits: [(personId: bob.id, shareMinor: 15000)],
        );

        // 5. Pool & income transactions should be ignored.
        await saveTx(
          id: 'tx_pool',
          title: 'Pool top up',
          type: TransactionType.poolIn,
          amountMinor: 200000,
          occurredAtMs: nowMs - 2000,
          splitMode: SplitMode.none,
        );
        await saveTx(
          id: 'tx_income',
          title: 'Refund',
          type: TransactionType.income,
          amountMinor: 50000,
          occurredAtMs: nowMs - 3000,
          splitMode: SplitMode.none,
        );

        await tester.pumpWidget(
          wrap(
            PersonSpaceExpensesPage(
              space: tripSpace,
              person: alice,
              peopleById: peopleById,
              transactionRepo: txRepo,
              selfPersonId: selfPersonId,
            ),
          ),
        );

        await pumpUntilFound(tester, find.text('Beach dinner'));
        await tester.pumpAndSettle();

        expect(find.text("Alice's expenses"), findsOneWidget);
        expect(find.text('Goa trip'), findsOneWidget);
        expect(find.text('3 expenses'), findsOneWidget);
        expect(find.text('Expenses (3)'), findsOneWidget);

        // Summary header totals:
        // Total expense = 300 + 250 + 400 = ₹950
        // Total paid = 200 + 400 + 150 = ₹750
        expect(find.text('Total expense'), findsOneWidget);
        expect(find.text('Total paid'), findsOneWidget);
        expect(find.bySemanticsLabel('₹950'), findsOneWidget);
        expect(find.bySemanticsLabel('₹750'), findsOneWidget);

        // Included rows
        expect(find.text('Beach dinner'), findsOneWidget);
        expect(find.text('Paid by Bob'), findsOneWidget);
        expect(find.text('Share (30%)'), findsOneWidget);
        expect(find.bySemanticsLabel('₹300'), findsOneWidget);

        expect(find.text('Hotel booking'), findsOneWidget);
        expect(find.text('Paid by Alice, Charlie • Paid ₹200'), findsOneWidget);
        expect(find.text('Share (50%)'), findsOneWidget);
        expect(find.bySemanticsLabel('₹250'), findsOneWidget);

        expect(find.text('Coffee run'), findsOneWidget);
        expect(find.text('Paid by Alice'), findsOneWidget);
        expect(find.text('Full share'), findsOneWidget);
        expect(find.bySemanticsLabel('₹400'), findsOneWidget);

        // Excluded rows
        expect(find.text('Bob souvenir'), findsNothing);
        expect(find.text('Pool top up'), findsNothing);
        expect(find.text('Refund'), findsNothing);

        await disposeWidgetTree(tester);
      },
    );

    testWidgets('updates reactively when a new expense is added', (tester) async {
      await tester.pumpWidget(
        wrap(
          PersonSpaceExpensesPage(
            space: tripSpace,
            person: alice,
            peopleById: peopleById,
            transactionRepo: txRepo,
            selfPersonId: selfPersonId,
          ),
        ),
      );

      await pumpUntilFound(tester, find.text('No expenses yet'));
      await tester.pumpAndSettle();
      expect(find.text('0 expenses'), findsOneWidget);

      await saveTx(
        id: 'tx_live',
        title: 'Scooter rental',
        type: TransactionType.expense,
        amountMinor: 60000,
        payments: [(personId: bob.id, amountMinor: 60000)],
        splits: [
          (personId: alice.id, shareMinor: 20000),
          (personId: bob.id, shareMinor: 40000),
        ],
      );

      await pumpUntilFound(tester, find.text('Scooter rental'));
      await tester.pumpAndSettle();

      expect(find.text('1 expense'), findsOneWidget);
      expect(find.text('Expenses (1)'), findsOneWidget);
      expect(find.bySemanticsLabel('₹200'), findsNWidgets(2)); // summary + row

      await disposeWidgetTree(tester);
    });

    testWidgets(
      'shows statement entry points when settlementRepo is provided and opens MemberStatementPage',
      (tester) async {
        await saveTx(
          id: 'tx_stmt',
          title: 'Breakfast cafe',
          type: TransactionType.expense,
          amountMinor: 60000,
          payments: [(personId: bob.id, amountMinor: 60000)],
          splits: [
            (personId: alice.id, shareMinor: 30000),
            (personId: bob.id, shareMinor: 30000),
          ],
        );

        await tester.pumpWidget(
          wrap(
            PersonSpaceExpensesPage(
              space: tripSpace,
              person: alice,
              peopleById: peopleById,
              members: [alice, bob, charlie],
              transactionRepo: txRepo,
              settlementRepo: settlementRepo,
              selfPersonId: selfPersonId,
            ),
          ),
        );

        await pumpUntilFound(tester, find.text('Breakfast cafe'));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('person_expenses_open_statement_appbar')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('person_expenses_open_statement_cta')),
          findsOneWidget,
        );

        await tester
            .tap(find.byKey(const Key('person_expenses_open_statement_cta')));
        await pumpUntilFound(tester, find.byType(MemberStatementPage));
        await pumpUntilFound(tester, find.byType(MemberSettlementHeroCard));
        await tester.pumpAndSettle();

        expect(find.byType(MemberStatementPage), findsOneWidget);
        expect(find.text("Alice's statement"), findsOneWidget);
        expect(find.byType(MemberSettlementHeroCard), findsOneWidget);

        await disposeWidgetTree(tester);
      },
    );
  });
}
