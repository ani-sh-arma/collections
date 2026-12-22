import 'package:collections/core/database/database.dart';
import 'package:collections/core/database/drift_device_identity_provider.dart';
import 'package:collections/core/database/drift_sync_outbox_writer.dart';
import 'package:collections/core/database/seed.dart' show selfPersonId;
import 'package:collections/core/domain/domain.dart';
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/repositories/drift/drift_person_repository.dart';
import 'package:collections/core/repositories/drift/drift_settlement_repository.dart';
import 'package:collections/core/repositories/settlement_repository.dart';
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
        upiId: 'alice@upi',
        avatarColorKey: 'coral',
        sync: sync,
      ),
    );
    bob = await personRepo.createPerson(
      Person(
        id: 'person_bob',
        name: 'Bob',
        upiId: 'bob@okaxis',
        avatarColorKey: 'jade',
        sync: sync,
      ),
    );
    charlie = await personRepo.createPerson(
      Person(
        id: 'person_charlie',
        name: 'Charlie',
        upiId: 'charlie@ybl',
        avatarColorKey: 'amber',
        sync: sync,
      ),
    );

    tripSpace = await spaceRepo.createSpace(
      Space(
        id: 'space_goa_trip',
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
      home: Scaffold(body: child),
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

  Future<void> addSplitExpense({
    required String id,
    required String title,
    required int amountMinor,
    required String payerId,
    required String debtorId,
  }) async {
    final sync = SyncMetadata.initial(nowMs: nowMs);
    await txRepo.saveTransaction(
      transaction: LedgerTransaction(
        id: id,
        spaceId: tripSpace.id,
        title: title,
        type: TransactionType.expense,
        amountMinor: amountMinor,
        currencyCode: 'INR',
        paymentMethod: PaymentMethod.upi,
        splitMode: SplitMode.exact,
        occurredAtMs: nowMs,
        sync: sync,
      ),
      payments: [
        TransactionPayment(
          id: '${id}_pay',
          transactionId: id,
          personId: payerId,
          amountMinor: amountMinor,
          sync: sync,
        ),
      ],
      splits: [
        TransactionSplit(
          id: '${id}_split',
          transactionId: id,
          personId: debtorId,
          shareMinor: amountMinor,
          inputValue: amountMinor,
          sync: sync,
        ),
      ],
    );
  }

  Future<void> addPoolTx({
    required String id,
    required String title,
    required TransactionType type,
    required int amountMinor,
  }) async {
    final sync = SyncMetadata.initial(nowMs: nowMs);
    await txRepo.saveTransaction(
      transaction: LedgerTransaction(
        id: id,
        spaceId: tripSpace.id,
        title: title,
        type: type,
        amountMinor: amountMinor,
        currencyCode: 'INR',
        paymentMethod: PaymentMethod.upi,
        splitMode: SplitMode.none,
        occurredAtMs: nowMs,
        sync: sync,
      ),
    );
  }

  group('formatSpaceBalancesSummary', () {
    test('includes pool summary, balances, UPI ID, mode wording, and all-settled case', () {
      final simplifiedSummary = formatSpaceBalancesSummary(
        space: tripSpace,
        balances: [
          PersonBalance(personId: charlie.id, netMinor: 50000),
          PersonBalance(personId: alice.id, netMinor: -50000),
          PersonBalance(personId: bob.id, netMinor: 0),
        ],
        transfers: [
          DebtTransfer(
            fromPersonId: alice.id,
            toPersonId: charlie.id,
            amountMinor: 50000,
          ),
        ],
        peopleById: peopleById,
        simplified: true,
        poolCollectedMinor: 200000,
        poolSpentMinor: 75000,
      );

      expect(simplifiedSummary, contains('Goa trip'));
      expect(simplifiedSummary, contains('Pool fund'));
      expect(simplifiedSummary, contains('- Collected: ₹2,000'));
      expect(simplifiedSummary, contains('- Spent from pool: ₹750'));
      expect(simplifiedSummary, contains('- Remaining: ₹1,250'));
      expect(simplifiedSummary, contains('- Charlie: gets back ₹500'));
      expect(simplifiedSummary, contains('- Alice: owes ₹500'));
      expect(simplifiedSummary, contains('- Bob: settled'));
      expect(simplifiedSummary, contains('Suggested transfers (simplified)'));
      expect(
        simplifiedSummary,
        contains('- Alice pays Charlie ₹500 (charlie@ybl)'),
      );

      final directAllSettled = formatSpaceBalancesSummary(
        space: tripSpace,
        balances: const [],
        transfers: const [],
        peopleById: peopleById,
        simplified: false,
      );

      expect(directAllSettled, contains('Suggested transfers (direct)'));
      expect(directAllSettled, contains('All settled!'));
    });
  });

  group('BalancesTab', () {
    testWidgets(
      'shows only Simplified transfers and opens BalanceDetailsPage with Direct transfers via Full details button',
      (tester) async {
        // Alice owes Bob ₹500; Bob owes Charlie ₹500.
        await addSplitExpense(
          id: 'tx_ab',
          title: 'Cab',
          amountMinor: 50000,
          payerId: bob.id,
          debtorId: alice.id,
        );
        await addSplitExpense(
          id: 'tx_bc',
          title: 'Dinner',
          amountMinor: 50000,
          payerId: charlie.id,
          debtorId: bob.id,
        );

        await tester.pumpWidget(
          wrap(
            BalancesTab(
              space: tripSpace,
              peopleById: peopleById,
              settlementRepo: settlementRepo,
              transactionRepo: txRepo,
              selfPersonId: selfPersonId,
            ),
          ),
        );

        await pumpUntilFound(tester, find.text('Alice pays Charlie'));
        await tester.pumpAndSettle();

        expect(find.text('Simplified'), findsNothing);
        expect(find.text('Direct'), findsNothing);
        expect(find.text('Alice pays Charlie'), findsOneWidget);
        expect(find.text('Alice pays Bob'), findsNothing);
        expect(find.text('Bob pays Charlie'), findsNothing);
        expect(
          find.byKey(const Key('balances_full_details_button')),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const Key('balances_full_details_button')));
        await pumpUntilFound(tester, find.byType(BalanceDetailsPage));
        await pumpUntilFound(tester, find.text('Alice pays Bob'));
        await tester.pumpAndSettle();

        expect(find.text('Balance details'), findsOneWidget);
        expect(find.text('Alice pays Bob'), findsOneWidget);
        expect(find.text('Bob pays Charlie'), findsOneWidget);
        expect(find.text('Alice pays Charlie'), findsNothing);

        await disposeWidgetTree(tester);
      },
    );

    testWidgets(
      'records full settlement via Mark settled sheet and Undo SnackBar restores transfer',
      (tester) async {
        await addSplitExpense(
          id: 'tx_full_settle',
          title: 'Snacks',
          amountMinor: 50000,
          payerId: charlie.id,
          debtorId: alice.id,
        );

        await tester.pumpWidget(
          wrap(
            BalancesTab(
              space: tripSpace,
              peopleById: peopleById,
              settlementRepo: settlementRepo,
              transactionRepo: txRepo,
            ),
          ),
        );

        await pumpUntilFound(tester, find.text('Alice pays Charlie'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Mark settled'));
        await tester.pumpAndSettle();

        expect(find.text('Record settlement'), findsOneWidget);
        expect(find.text('UPI: charlie@ybl'), findsOneWidget);

        // Tap the primary button inside the bottom sheet.
        await tester.ensureVisible(
          find.descendant(
            of: find.byType(BottomSheet),
            matching: find.text('Mark settled'),
          ),
        );
        await tester.tap(
          find.descendant(
            of: find.byType(BottomSheet),
            matching: find.text('Mark settled'),
          ),
        );

        await pumpUntilFound(tester, find.text('All settled'));
        await pumpUntilFound(tester, find.text('Settlement recorded'));
        await tester.pumpAndSettle();

        expect(find.text('All settled'), findsOneWidget);
        expect(find.text('Settlement recorded'), findsOneWidget);

        await tester.scrollUntilVisible(find.text('Settlement history'), 200);
        await tester.pumpAndSettle();
        expect(find.text('Settlement history'), findsOneWidget);
        expect(find.text('Alice paid Charlie'), findsOneWidget);

        // Undo soft-deletes the settlement and restores the pending transfer.
        await tester.tap(find.text('Undo'));
        await pumpUntilFound(tester, find.text('Alice pays Charlie'));
        await tester.pumpAndSettle();

        expect(find.text('Alice pays Charlie'), findsOneWidget);
        expect(find.text('All settled'), findsNothing);
        expect(find.text('Settlement history'), findsNothing);

        await disposeWidgetTree(tester);
      },
    );

    testWidgets(
      'records partial settlement using expression input and updates remaining transfer',
      (tester) async {
        await addSplitExpense(
          id: 'tx_partial',
          title: 'Hotel',
          amountMinor: 50000, // ₹500
          payerId: bob.id,
          debtorId: alice.id,
        );

        await tester.pumpWidget(
          wrap(
            BalancesTab(
              space: tripSpace,
              peopleById: peopleById,
              settlementRepo: settlementRepo,
              transactionRepo: txRepo,
            ),
          ),
        );

        await pumpUntilFound(tester, find.text('Alice pays Bob'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Mark settled'));
        await tester.pumpAndSettle();

        final amountField = find.descendant(
          of: find.byType(BottomSheet),
          matching: find.byType(TextField),
        ).first;
        await tester.enterText(amountField, '200 + 100');
        await tester.pump();
        expect(find.text('= ₹300'), findsOneWidget);

        await tester.tap(
          find.descendant(
            of: find.byType(BottomSheet),
            matching: find.text('Mark settled'),
          ),
        );

        await pumpUntilFound(tester, find.text('Settlement recorded'));
        await tester.pumpAndSettle();
        // Wait for the 350ms confirmation check animation to revert to action button.
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pumpAndSettle();

        expect(find.text('Alice pays Bob'), findsOneWidget);
        expect(find.bySemanticsLabel('₹200'), findsOneWidget);
        await tester.scrollUntilVisible(find.text('Alice paid Bob'), 200);
        await tester.pumpAndSettle();
        expect(find.text('Alice paid Bob'), findsOneWidget);
        final amounts = tester
            .widgetList<AnimatedAmount>(find.byType(AnimatedAmount))
            .map((a) => '${a.money?.format(showSign: a.showSign)}')
            .toList();
        expect(amounts, contains('₹300'), reason: 'Found amounts: $amounts');

        await disposeWidgetTree(tester);
      },
    );

    testWidgets(
      'displays pool fund metrics and triggers pool action callbacks when unlocked',
      (tester) async {
        await addPoolTx(
          id: 'tx_pool_in',
          title: 'Pool collection',
          type: TransactionType.poolIn,
          amountMinor: 200000, // ₹2,000
        );
        await addPoolTx(
          id: 'tx_pool_out',
          title: 'Boat tickets',
          type: TransactionType.poolOut,
          amountMinor: 75000, // ₹750
        );

        final tappedTypes = <TransactionType>[];
        await tester.pumpWidget(
          wrap(
            BalancesTab(
              space: tripSpace,
              peopleById: peopleById,
              settlementRepo: settlementRepo,
              transactionRepo: txRepo,
              onAddPoolTransaction: (type) async {
                tappedTypes.add(type);
              },
            ),
          ),
        );

        await pumpUntilFound(tester, find.text('Pool fund'));
        await tester.pumpAndSettle();

        expect(find.text('Collected'), findsOneWidget);
        expect(find.text('Spent from pool'), findsOneWidget);
        expect(find.text('Remaining'), findsOneWidget);
        expect(find.bySemanticsLabel('₹2,000'), findsOneWidget);
        expect(find.bySemanticsLabel('₹750'), findsOneWidget);
        expect(find.bySemanticsLabel('₹1,250'), findsOneWidget);

        await tester.tap(find.text('Add to pool'));
        await tester.tap(find.text('Spend from pool'));
        await tester.pump();

        expect(tappedTypes, [TransactionType.poolIn, TransactionType.poolOut]);

        await disposeWidgetTree(tester);
      },
    );

    testWidgets('hides Mark settled and pool actions when space is locked', (
      tester,
    ) async {
      await addSplitExpense(
        id: 'tx_locked',
        title: 'Lunch',
        amountMinor: 40000,
        payerId: bob.id,
        debtorId: alice.id,
      );
      await addPoolTx(
        id: 'tx_locked_pool',
        title: 'Pool',
        type: TransactionType.poolIn,
        amountMinor: 100000,
      );

      final lockedSpace = tripSpace.copyWith(isLocked: true);
      await tester.pumpWidget(
        wrap(
          BalancesTab(
            space: lockedSpace,
            peopleById: peopleById,
            settlementRepo: settlementRepo,
            transactionRepo: txRepo,
            onAddPoolTransaction: (_) async {},
          ),
        ),
      );

      await pumpUntilFound(tester, find.text('Alice pays Bob'));
      await tester.pumpAndSettle();

      expect(find.text('Pool fund'), findsOneWidget);
      expect(find.text('Alice pays Bob'), findsOneWidget);
      expect(find.text('Mark settled'), findsNothing);
      expect(find.text('Add to pool'), findsNothing);
      expect(find.text('Spend from pool'), findsNothing);

      await disposeWidgetTree(tester);
    });

    testWidgets(
      'isolates simplified stream error and opens BalanceDetailsPage from View full details',
      (tester) async {
        await addSplitExpense(
          id: 'tx_unbal',
          title: 'Dinner',
          amountMinor: 50000,
          payerId: bob.id,
          debtorId: alice.id,
        );

        final errorRepo = _SimplifiedErrorSettlementRepo(settlementRepo);
        await tester.pumpWidget(
          wrap(
            BalancesTab(
              space: tripSpace,
              peopleById: peopleById,
              settlementRepo: errorRepo,
              transactionRepo: txRepo,
            ),
          ),
        );

        await pumpUntilFound(
          tester,
          find.text('Could not simplify transfers'),
        );
        await tester.pumpAndSettle();

        expect(find.text('Could not simplify transfers'), findsOneWidget);
        expect(find.text('View full details'), findsOneWidget);
        expect(
          find.byKey(const Key('balances_full_details_button')),
          findsOneWidget,
        );
        expect(find.text('Member balances'), findsOneWidget);
        expect(find.text('Could not load balances'), findsNothing);

        await tester.tap(find.text('View full details'));
        await pumpUntilFound(tester, find.byType(BalanceDetailsPage));
        await pumpUntilFound(tester, find.text('Alice pays Bob'));
        await tester.pumpAndSettle();

        expect(find.text('Balance details'), findsOneWidget);
        expect(find.text('Alice pays Bob'), findsOneWidget);

        await disposeWidgetTree(tester);
      },
    );

    testWidgets(
      'swipe-to-delete on settlement history asks confirmation and Undo restores it',
      (tester) async {
        final settlement = await settlementRepo.recordSettlement(
          Settlement(
            id: 'settle_confirm_del',
            spaceId: tripSpace.id,
            fromPersonId: alice.id,
            toPersonId: bob.id,
            amountMinor: 25000, // ₹250
            paymentMethod: PaymentMethod.upi,
            settledAtMs: nowMs,
            sync: SyncMetadata.initial(nowMs: nowMs),
          ),
        );

        await tester.pumpWidget(
          wrap(
            BalancesTab(
              space: tripSpace,
              peopleById: peopleById,
              settlementRepo: settlementRepo,
              transactionRepo: txRepo,
            ),
          ),
        );

        await pumpUntilFound(tester, find.text('Settlement history'));
        await tester.pumpAndSettle();

        final dismissible = find.byKey(ValueKey('settlement_${settlement.id}'));
        await tester.ensureVisible(dismissible);
        await tester.pumpAndSettle();

        // Cancel keeps the settlement.
        await tester.drag(dismissible, const Offset(-500, 0));
        await tester.pumpAndSettle();
        expect(find.text('Delete settlement?'), findsOneWidget);
        await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
        await tester.pumpAndSettle();
        expect(find.text('Alice paid Bob'), findsOneWidget);

        // Confirm deletes the settlement and shows Undo SnackBar.
        await tester.drag(dismissible, const Offset(-500, 0));
        await tester.pumpAndSettle();
        expect(find.text('Delete settlement?'), findsOneWidget);
        await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
        await pumpUntilFound(tester, find.text('Settlement deleted'));
        await tester.pumpAndSettle();

        expect(find.text('Alice paid Bob'), findsNothing);
        expect(find.text('Undo'), findsOneWidget);

        // Undo restores the settlement.
        await tester.tap(find.text('Undo'));
        await pumpUntilFound(tester, find.text('Alice paid Bob'));
        await tester.pumpAndSettle();

        expect(find.text('Alice paid Bob'), findsOneWidget);

        await disposeWidgetTree(tester);
      },
    );

    testWidgets(
      'includes sheetCollectedMinor in pool collected when space has sheet module',
      (tester) async {
        final sheetSpace = tripSpace.copyWith(
          enabledModules: {
            SpaceModule.sheet,
            SpaceModule.activity,
            SpaceModule.balances,
          },
        );
        await addPoolTx(
          id: 'tx_sheet_pool_out',
          title: 'Bus deposit',
          type: TransactionType.poolOut,
          amountMinor: 75000, // ₹750
        );

        await tester.pumpWidget(
          wrap(
            BalancesTab(
              space: sheetSpace,
              peopleById: peopleById,
              settlementRepo: settlementRepo,
              transactionRepo: txRepo,
              sheetCollectedMinor: 200000, // ₹2,000
            ),
          ),
        );

        await pumpUntilFound(tester, find.text('Pool fund'));
        await tester.pumpAndSettle();

        expect(find.bySemanticsLabel('₹2,000'), findsOneWidget);
        expect(find.bySemanticsLabel('₹750'), findsOneWidget);
        expect(find.bySemanticsLabel('₹1,250'), findsOneWidget);

        await disposeWidgetTree(tester);
      },
    );

    testWidgets(
      'shows Member expenses section and navigates to PersonSpaceExpensesPage on tap',
      (tester) async {
        // Alice share ₹300, Bob share ₹700, paid by Bob (₹1,000 total).
        final sync = SyncMetadata.initial(nowMs: nowMs);
        await txRepo.saveTransaction(
          transaction: LedgerTransaction(
            id: 'tx_member_exp_1',
            spaceId: tripSpace.id,
            title: 'Beach shack dinner',
            type: TransactionType.expense,
            amountMinor: 100000,
            currencyCode: 'INR',
            paymentMethod: PaymentMethod.upi,
            splitMode: SplitMode.exact,
            occurredAtMs: nowMs,
            sync: sync,
          ),
          payments: [
            TransactionPayment(
              id: 'tx_member_exp_1_pay',
              transactionId: 'tx_member_exp_1',
              personId: bob.id,
              amountMinor: 100000,
              sync: sync,
            ),
          ],
          splits: [
            TransactionSplit(
              id: 'tx_member_exp_1_split_a',
              transactionId: 'tx_member_exp_1',
              personId: alice.id,
              shareMinor: 30000,
              inputValue: 30000,
              sync: sync,
            ),
            TransactionSplit(
              id: 'tx_member_exp_1_split_b',
              transactionId: 'tx_member_exp_1',
              personId: bob.id,
              shareMinor: 70000,
              inputValue: 70000,
              sync: sync,
            ),
          ],
        );

        await tester.pumpWidget(
          wrap(
            BalancesTab(
              space: tripSpace,
              peopleById: peopleById,
              settlementRepo: settlementRepo,
              transactionRepo: txRepo,
              selfPersonId: selfPersonId,
            ),
          ),
        );

        await pumpUntilFound(tester, find.text('Member expenses'));
        await tester.pumpAndSettle();

        final aliceTile = find.byKey(Key('member_expense_tile_${alice.id}'));
        final bobTile = find.byKey(Key('member_expense_tile_${bob.id}'));
        await tester.ensureVisible(aliceTile);
        await tester.pumpAndSettle();

        expect(aliceTile, findsOneWidget);
        expect(bobTile, findsOneWidget);
        expect(find.text('1 expense • Paid ₹1,000'), findsOneWidget);
        expect(find.text('1 expense'), findsOneWidget);

        await tester.tap(aliceTile);
        await pumpUntilFound(tester, find.byType(PersonSpaceExpensesPage));
        await pumpUntilFound(tester, find.text('Beach shack dinner'));
        await tester.pumpAndSettle();

        expect(find.text("Alice's expenses"), findsOneWidget);
        expect(find.text('Beach shack dinner'), findsOneWidget);
        expect(find.text('Share (30%)'), findsOneWidget);
        expect(find.text('Paid by Bob'), findsOneWidget);

        await disposeWidgetTree(tester);
      },
    );

    testWidgets(
      'shows Compare expenses button when multiple members have expenses and opens CompareExpensesPage on tap',
      (tester) async {
        final sync = SyncMetadata.initial(nowMs: nowMs);
        await txRepo.saveTransaction(
          transaction: LedgerTransaction(
            id: 'tx_compare_1',
            spaceId: tripSpace.id,
            title: 'Beach villa',
            type: TransactionType.expense,
            amountMinor: 100000,
            currencyCode: 'INR',
            paymentMethod: PaymentMethod.upi,
            splitMode: SplitMode.equal,
            occurredAtMs: nowMs,
            sync: sync,
          ),
          payments: [
            TransactionPayment(
              id: 'tx_compare_1_pay',
              transactionId: 'tx_compare_1',
              personId: alice.id,
              amountMinor: 100000,
              sync: sync,
            ),
          ],
          splits: [
            TransactionSplit(
              id: 'tx_compare_1_split_a',
              transactionId: 'tx_compare_1',
              personId: alice.id,
              shareMinor: 50000,
              inputValue: 50000,
              sync: sync,
            ),
            TransactionSplit(
              id: 'tx_compare_1_split_b',
              transactionId: 'tx_compare_1',
              personId: bob.id,
              shareMinor: 50000,
              inputValue: 50000,
              sync: sync,
            ),
          ],
        );

        await tester.pumpWidget(
          wrap(
            BalancesTab(
              space: tripSpace,
              peopleById: peopleById,
              members: peopleById.values.toList(),
              settlementRepo: settlementRepo,
              transactionRepo: txRepo,
              selfPersonId: selfPersonId,
            ),
          ),
        );

        final compareButton =
            find.byKey(const Key('balances_compare_expenses_button'));
        await pumpUntilFound(tester, compareButton);
        await tester.ensureVisible(compareButton);
        await tester.pumpAndSettle();

        expect(compareButton, findsOneWidget);
        expect(find.text('Compare expenses'), findsOneWidget);

        await tester.tap(compareButton);
        await pumpUntilFound(tester, find.byType(CompareExpensesPage));
        await tester.pumpAndSettle();

        expect(find.byType(CompareExpensesPage), findsOneWidget);
        expect(find.text('Equally shared by everyone'), findsOneWidget);

        await disposeWidgetTree(tester);
      },
    );
  });
}

class _SimplifiedErrorSettlementRepo implements SettlementRepository {
  final SettlementRepository _delegate;

  _SimplifiedErrorSettlementRepo(this._delegate);

  @override
  Stream<List<DebtTransfer>> watchSimplifiedTransfers(String spaceId) =>
      Stream.error(StateError('Unbalanced ledger'));

  @override
  Stream<List<DebtTransfer>> watchDirectTransfers(String spaceId) =>
      _delegate.watchDirectTransfers(spaceId);

  @override
  Stream<SpaceBalanceDetails> watchSpaceBalanceDetails(String spaceId) =>
      _delegate.watchSpaceBalanceDetails(spaceId);

  @override
  Stream<List<PersonBalance>> watchSpaceBalances(String spaceId) =>
      _delegate.watchSpaceBalances(spaceId);

  @override
  Stream<List<Settlement>> watchSpaceSettlements(String spaceId) =>
      _delegate.watchSpaceSettlements(spaceId);

  @override
  Stream<List<PersonCrossSpaceBalance>> watchCrossSpaceBalances({
    required String selfPersonId,
  }) =>
      _delegate.watchCrossSpaceBalances(selfPersonId: selfPersonId);

  @override
  Future<Settlement> recordSettlement(Settlement settlement) =>
      _delegate.recordSettlement(settlement);

  @override
  Future<void> softDeleteSettlement(String settlementId) =>
      _delegate.softDeleteSettlement(settlementId);

  @override
  Future<void> restoreSettlement(String settlementId) =>
      _delegate.restoreSettlement(settlementId);
}
