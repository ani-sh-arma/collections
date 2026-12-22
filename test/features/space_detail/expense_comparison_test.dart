import 'package:collections/core/database/seed.dart' show selfPersonId;
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/sync/sync_types.dart';
import 'package:collections/features/common/date_labels.dart';
import 'package:collections/features/space_detail/balances/expense_comparison.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const baseMs = 1766100000000;
  final sync = SyncMetadata.initial(nowMs: baseMs);

  Person makePerson(String id, String name, {String avatarColorKey = 'coral'}) {
    return Person(
      id: id,
      name: name,
      avatarColorKey: avatarColorKey,
      sync: sync,
    );
  }

  final self = makePerson(selfPersonId, 'Zoya');
  final alice = makePerson('p_alice', 'Alice');
  final bob = makePerson('p_bob', 'bob');
  final charlie = makePerson('p_charlie', 'Charlie');

  final peopleById = {
    self.id: self,
    alice.id: alice,
    bob.id: bob,
    charlie.id: charlie,
  };

  final tripSpace = Space(
    id: 'space_trip',
    title: 'Goa Trip',
    kind: SpaceKind.split,
    currencyCode: 'INR',
    dateMs: baseMs,
    enabledModules: const {SpaceModule.activity, SpaceModule.balances},
    sync: sync,
  );

  TransactionWithDetails makeTx({
    required String id,
    required String title,
    required int amountMinor,
    TransactionType type = TransactionType.expense,
    SplitMode splitMode = SplitMode.exact,
    Map<String, int> paid = const {},
    Map<String, int> shares = const {},
    int? occurredAtMs,
  }) {
    final ts = occurredAtMs ?? baseMs;
    final txSync = SyncMetadata.initial(nowMs: ts);
    return TransactionWithDetails(
      transaction: LedgerTransaction(
        id: id,
        spaceId: tripSpace.id,
        title: title,
        type: type,
        amountMinor: amountMinor,
        currencyCode: 'INR',
        paymentMethod: PaymentMethod.upi,
        splitMode: splitMode,
        occurredAtMs: ts,
        sync: txSync,
      ),
      payments: [
        for (final entry in paid.entries)
          TransactionPayment(
            id: '${id}_pay_${entry.key}',
            transactionId: id,
            personId: entry.key,
            amountMinor: entry.value,
            sync: txSync,
          ),
      ],
      splits: [
        for (final entry in shares.entries)
          TransactionSplit(
            id: '${id}_split_${entry.key}',
            transactionId: id,
            personId: entry.key,
            shareMinor: entry.value,
            sync: txSync,
          ),
      ],
    );
  }

  group('computeExpenseComparison', () {
    test('4-person trip separates common, subset-equal, and unequal expenses', () {
      final txs = [
        // Common 1 (all 4 equal, 4000 each = 16000)
        makeTx(
          id: 'tx_hotel',
          title: 'Hotel',
          amountMinor: 1600000,
          occurredAtMs: baseMs + 1000,
          paid: {self.id: 1600000},
          shares: {
            self.id: 400000,
            alice.id: 400000,
            bob.id: 400000,
            charlie.id: 400000,
          },
        ),
        // Common 2 (same timestamp as tx_dinner to check tx.id ASC tie-break)
        makeTx(
          id: 'tx_cab_b',
          title: 'Airport cab B',
          amountMinor: 200000,
          occurredAtMs: baseMs + 2000,
          paid: {alice.id: 200000},
          shares: {
            self.id: 50000,
            alice.id: 50000,
            bob.id: 50000,
            charlie.id: 50000,
          },
        ),
        // Common 3 (earlier id at same timestamp -> appears before tx_cab_b)
        makeTx(
          id: 'tx_cab_a',
          title: 'Airport cab A',
          amountMinor: 200000,
          occurredAtMs: baseMs + 2000,
          paid: {bob.id: 200000},
          shares: {
            self.id: 50000,
            alice.id: 50000,
            bob.id: 50000,
            charlie.id: 50000,
          },
        ),
        // Subset equal 2 of 4 (Bob & Charlie, 1000 each = 2000)
        makeTx(
          id: 'tx_kayak',
          title: 'Kayaking',
          amountMinor: 200000,
          occurredAtMs: baseMs + 3000,
          paid: {bob.id: 200000},
          shares: {bob.id: 100000, charlie.id: 100000},
        ),
        // Subset equal 3 of 4 with 1-paisa remainder (Self, Alice, Bob)
        makeTx(
          id: 'tx_scuba',
          title: 'Scuba photos',
          amountMinor: 10000,
          occurredAtMs: baseMs + 4000,
          paid: {alice.id: 10000},
          shares: {self.id: 3334, alice.id: 3333, bob.id: 3333},
        ),
        // Subset equal 1 of 4 (Bob solo snack)
        makeTx(
          id: 'tx_snack',
          title: 'Solo snack',
          amountMinor: 50000,
          occurredAtMs: baseMs + 5000,
          paid: {bob.id: 50000},
          shares: {bob.id: 50000},
        ),
        // Unequal all 4
        makeTx(
          id: 'tx_dinner',
          title: 'Fancy dinner',
          amountMinor: 500000,
          occurredAtMs: baseMs + 6000,
          paid: {charlie.id: 500000},
          shares: {
            self.id: 100000,
            alice.id: 150000,
            bob.id: 150000,
            charlie.id: 100000,
          },
        ),
      ];

      final result = computeExpenseComparison(
        txs,
        peopleById: peopleById,
        spaceMembers: [charlie, bob, alice, self],
      );

      // Participant order: self first (even though named Zoya), then case-insensitive name.
      expect(result.participantIds, [self.id, alice.id, bob.id, charlie.id]);

      // Common expenses sorted newest-first, tie-break id ASC.
      expect(
        result.commonExpenses.map((e) => e.transaction.id).toList(),
        ['tx_cab_a', 'tx_cab_b', 'tx_hotel'],
      );
      expect(result.commonTotalMinor, 2000000);
      expect(result.commonPerPersonMinor, 500000);

      // Varying expenses sorted newest-first.
      expect(
        result.varyingExpenses.map((e) => e.transaction.id).toList(),
        ['tx_dinner', 'tx_snack', 'tx_scuba', 'tx_kayak'],
      );
      expect(result.varyingTotalMinor, 760000);
      expect(result.grandTotalMinor, 2760000);
      expect(result.hasDifference, isTrue);

      // Check unequal all-4 item.
      final dinner = result.varyingExpenses[0];
      expect(dinner.isSubsetEqual, isFalse);
      expect(dinner.excludedPersonIds, isEmpty);
      expect(dinner.includedPersonIds, [alice.id, bob.id, charlie.id, self.id]);
      expect(dinner.sharesByPerson, {
        self.id: 100000,
        alice.id: 150000,
        bob.id: 150000,
        charlie.id: 100000,
      });

      // Check 1-of-4 item.
      final snack = result.varyingExpenses[1];
      expect(snack.isSubsetEqual, isTrue);
      expect(snack.includedPersonIds, [bob.id]);
      expect(snack.excludedPersonIds, [self.id, alice.id, charlie.id]);
      expect(snack.sharesByPerson[self.id], 0);
      expect(snack.sharesByPerson[bob.id], 50000);

      // Check 3-of-4 subset-equal with 1-paisa remainder.
      final scuba = result.varyingExpenses[2];
      expect(scuba.isSubsetEqual, isTrue);
      expect(scuba.includedPersonIds, [self.id, alice.id, bob.id]);
      expect(scuba.excludedPersonIds, [charlie.id]);

      // Check 2-of-4 subset-equal.
      final kayak = result.varyingExpenses[3];
      expect(kayak.isSubsetEqual, isTrue);
      expect(kayak.includedPersonIds, [bob.id, charlie.id]);
      expect(kayak.excludedPersonIds, [self.id, alice.id]);

      // Per-person totals:
      // Common each = 500000
      // Bob:     ind = 100000 + 3333 + 50000 + 150000 = 303333 -> total = 803333, count = 4, paid = 450000
      // Charlie: ind = 100000 + 100000 = 200000              -> total = 700000, count = 2, paid = 500000
      // Alice:   ind = 3333 + 150000 = 153333                -> total = 653333, count = 2, paid = 210000
      // Self:    ind = 3334 + 100000 = 103334                -> total = 603334, count = 2, paid = 1600000
      expect(
        result.personComparisons.map((p) => p.personId).toList(),
        [bob.id, charlie.id, alice.id, self.id],
      );
      expect(result.maxPersonTotalMinor, 803333);
      expect(result.minPersonTotalMinor, 603334);

      final byPerson = {for (final p in result.personComparisons) p.personId: p};
      expect(byPerson[bob.id]!.commonMinor, 500000);
      expect(byPerson[bob.id]!.individualMinor, 303333);
      expect(byPerson[bob.id]!.totalMinor, 803333);
      expect(byPerson[bob.id]!.paidMinor, 450000);
      expect(byPerson[bob.id]!.individualExpenseCount, 4);
      expect(byPerson[bob.id]!.deltaFromMinMinor, 199999);

      expect(byPerson[charlie.id]!.individualMinor, 200000);
      expect(byPerson[charlie.id]!.individualExpenseCount, 2);
      expect(byPerson[charlie.id]!.deltaFromMinMinor, 96666);

      expect(byPerson[alice.id]!.individualMinor, 153333);
      expect(byPerson[alice.id]!.individualExpenseCount, 2);
      expect(byPerson[alice.id]!.deltaFromMinMinor, 49999);

      expect(byPerson[self.id]!.individualMinor, 103334);
      expect(byPerson[self.id]!.individualExpenseCount, 2);
      expect(byPerson[self.id]!.deltaFromMinMinor, 0);

      // Invariants.
      for (final p in result.personComparisons) {
        expect(p.commonMinor + p.individualMinor, p.totalMinor);
      }
      final sumTotals = result.personComparisons.fold<int>(
        0,
        (sum, p) => sum + p.totalMinor,
      );
      expect(sumTotals, result.grandTotalMinor);
    });

    test('3-person ₹100 split with 1-paisa remainder is classified as Common', () {
      final txs = [
        makeTx(
          id: 'tx_tea',
          title: 'Tea & snacks',
          amountMinor: 10000,
          splitMode: SplitMode.equal,
          paid: {alice.id: 10000},
          shares: {self.id: 3334, alice.id: 3333, bob.id: 3333},
        ),
      ];

      final result = computeExpenseComparison(
        txs,
        peopleById: peopleById,
        spaceMembers: [self, alice, bob],
      );

      expect(result.commonExpenses, hasLength(1));
      expect(result.commonExpenses.single.isPerPersonExact, isFalse);
      expect(result.hasCommonRoundingDifference, isTrue);
      expect(result.varyingExpenses, isEmpty);
      expect(result.commonTotalMinor, 10000);
      expect(result.commonPerPersonMinor, 3333);
      expect(result.varyingTotalMinor, 0);
      expect(result.grandTotalMinor, 10000);

      for (final p in result.personComparisons) {
        expect(p.individualMinor, 0);
        expect(p.individualExpenseCount, 0);
        expect(p.commonMinor + p.individualMinor, p.totalMinor);
      }

      final sumTotals = result.personComparisons.fold<int>(
        0,
        (sum, p) => sum + p.totalMinor,
      );
      expect(sumTotals, 10000);

      final byPerson = {for (final p in result.personComparisons) p.personId: p};
      expect(byPerson[self.id]!.commonMinor, 3334);
      expect(byPerson[alice.id]!.commonMinor, 3333);
      expect(byPerson[bob.id]!.commonMinor, 3333);
      expect(result.maxPersonTotalMinor, 3334);
      expect(result.minPersonTotalMinor, 3333);
    });

    test('3-person exact split with 1-paisa difference is classified as Varying', () {
      final txs = [
        makeTx(
          id: 'tx_exact_diff',
          title: 'Manual split snacks',
          amountMinor: 10000,
          splitMode: SplitMode.exact,
          paid: {alice.id: 10000},
          shares: {self.id: 3334, alice.id: 3333, bob.id: 3333},
        ),
      ];

      final result = computeExpenseComparison(
        txs,
        peopleById: peopleById,
        spaceMembers: [self, alice, bob],
      );

      expect(result.commonExpenses, isEmpty);
      expect(result.varyingExpenses, hasLength(1));
      expect(result.varyingExpenses.single.transaction.id, 'tx_exact_diff');
      expect(result.hasCommonRoundingDifference, isFalse);
      expect(result.hasDifference, isTrue);

      final summary = formatExpenseComparisonSummary(
        space: tripSpace,
        comparison: result,
        peopleById: peopleById,
      );
      expect(
        summary,
        isNot(
          contains(
            'All expenses are equally split (minor rounding differences only).',
          ),
        ),
      );
      expect(summary, contains('Expenses creating differences'));
      expect(summary, contains('Manual split snacks'));
    });

    test('3-person exact split with identical shares is classified as Common', () {
      final txs = [
        makeTx(
          id: 'tx_exact_equal',
          title: 'Exact equal dinner',
          amountMinor: 15000,
          splitMode: SplitMode.exact,
          paid: {self.id: 15000},
          shares: {self.id: 5000, alice.id: 5000, bob.id: 5000},
        ),
      ];

      final result = computeExpenseComparison(
        txs,
        peopleById: peopleById,
        spaceMembers: [self, alice, bob],
      );

      expect(result.commonExpenses, hasLength(1));
      expect(result.commonExpenses.single.isPerPersonExact, isTrue);
      expect(result.hasCommonRoundingDifference, isFalse);
      expect(result.varyingExpenses, isEmpty);
      expect(result.hasDifference, isFalse);
    });

    test('all-equal trip has empty varyingExpenses and hasDifference is false', () {
      final txs = [
        makeTx(
          id: 'tx_1',
          title: 'Stay',
          amountMinor: 1200000,
          paid: {self.id: 1200000},
          shares: {self.id: 400000, alice.id: 400000, bob.id: 400000},
        ),
        makeTx(
          id: 'tx_2',
          title: 'Fuel',
          amountMinor: 300000,
          paid: {alice.id: 300000},
          shares: {self.id: 100000, alice.id: 100000, bob.id: 100000},
        ),
      ];

      final result = computeExpenseComparison(
        txs,
        peopleById: peopleById,
        spaceMembers: [self, alice, bob],
      );

      expect(result.commonExpenses, hasLength(2));
      expect(result.hasCommonRoundingDifference, isFalse);
      expect(
        result.commonExpenses.every((item) => item.isPerPersonExact),
        isTrue,
      );
      expect(result.varyingExpenses, isEmpty);
      expect(result.hasDifference, isFalse);
      expect(result.commonTotalMinor, 1500000);
      expect(result.commonPerPersonMinor, 500000);
      expect(result.maxPersonTotalMinor, 500000);
      expect(result.minPersonTotalMinor, 500000);
      for (final p in result.personComparisons) {
        expect(p.deltaFromMinMinor, 0);
      }
    });

    test('unsplit personal expense in 4-person space is Varying (1 of 4)', () {
      final txs = [
        makeTx(
          id: 'tx_personal',
          title: 'Sunglasses',
          amountMinor: 120000,
          paid: {alice.id: 120000},
          shares: const {},
        ),
      ];

      final result = computeExpenseComparison(
        txs,
        peopleById: peopleById,
        spaceMembers: [self, alice, bob, charlie],
      );

      expect(result.commonExpenses, isEmpty);
      expect(result.varyingExpenses, hasLength(1));

      final item = result.varyingExpenses.single;
      expect(item.totalMinor, 120000);
      expect(item.isSubsetEqual, isTrue);
      expect(item.includedPersonIds, [alice.id]);
      expect(item.excludedPersonIds, [self.id, bob.id, charlie.id]);
      expect(item.sharesByPerson, {
        self.id: 0,
        alice.id: 120000,
        bob.id: 0,
        charlie.id: 0,
      });
    });

    test('skips income, poolIn, poolOut and keeps IOU and zero-split paid amounts', () {
      final txs = [
        makeTx(
          id: 'tx_income',
          title: 'Refund',
          type: TransactionType.income,
          amountMinor: 50000,
          paid: {self.id: 50000},
          shares: {self.id: 25000, alice.id: 25000},
        ),
        makeTx(
          id: 'tx_pool_in',
          title: 'Pool deposit',
          type: TransactionType.poolIn,
          amountMinor: 100000,
          paid: {alice.id: 100000},
          shares: {alice.id: 100000},
        ),
        makeTx(
          id: 'tx_pool_out',
          title: 'Pool spend',
          type: TransactionType.poolOut,
          amountMinor: 80000,
          paid: {bob.id: 80000},
          shares: {self.id: 40000, alice.id: 40000},
        ),
        makeTx(
          id: 'tx_iou_zero_splits',
          title: 'Zero split IOU',
          type: TransactionType.iou,
          amountMinor: 30000,
          paid: {bob.id: 30000},
          shares: const {},
        ),
        makeTx(
          id: 'tx_iou_real',
          title: 'Coffee IOU',
          type: TransactionType.iou,
          amountMinor: 40000,
          paid: {self.id: 40000},
          shares: {alice.id: 40000},
        ),
      ];

      final result = computeExpenseComparison(
        txs,
        peopleById: peopleById,
        spaceMembers: [self, alice, bob],
      );

      expect(result.commonExpenses, isEmpty);
      expect(result.varyingExpenses, hasLength(1));
      expect(result.varyingExpenses.single.transaction.id, 'tx_iou_real');
      expect(result.grandTotalMinor, 40000);

      final byPerson = {for (final p in result.personComparisons) p.personId: p};
      expect(byPerson[self.id]!.paidMinor, 40000);
      expect(byPerson[alice.id]!.paidMinor, 0);
      expect(byPerson[bob.id]!.paidMinor, 30000);
      expect(byPerson[alice.id]!.individualMinor, 40000);
      expect(byPerson[bob.id]!.totalMinor, 0);
    });

    test('falls back to positive payers when spaceMembers and shares are empty', () {
      final txs = [
        makeTx(
          id: 'tx_iou_only_payer',
          title: 'Unassigned IOU',
          type: TransactionType.iou,
          amountMinor: 20000,
          paid: {bob.id: 20000},
          shares: const {},
        ),
      ];

      final result = computeExpenseComparison(
        txs,
        peopleById: peopleById,
      );

      expect(result.participantIds, [bob.id]);
      expect(result.personComparisons.single.paidMinor, 20000);
      expect(result.personComparisons.single.totalMinor, 0);
      expect(result.hasDifference, isFalse);
    });

    test('empty transaction list returns empty summary state', () {
      final result = computeExpenseComparison(
        const [],
        peopleById: peopleById,
      );

      expect(result.participantIds, isEmpty);
      expect(result.commonExpenses, isEmpty);
      expect(result.varyingExpenses, isEmpty);
      expect(result.personComparisons, isEmpty);
      expect(result.commonTotalMinor, 0);
      expect(result.commonPerPersonMinor, 0);
      expect(result.varyingTotalMinor, 0);
      expect(result.grandTotalMinor, 0);
      expect(result.maxPersonTotalMinor, 0);
      expect(result.minPersonTotalMinor, 0);
      expect(result.hasDifference, isFalse);
    });
  });

  group('formatExpenseComparisonSummary', () {
    test('formats common summary, per-person breakdown, and differences list', () {
      final txs = [
        makeTx(
          id: 'tx_hotel',
          title: 'Hotel',
          amountMinor: 900000,
          occurredAtMs: baseMs,
          paid: {self.id: 900000},
          shares: {self.id: 450000, bob.id: 450000},
        ),
        makeTx(
          id: 'tx_bike',
          title: 'Scooter',
          amountMinor: 250000,
          occurredAtMs: baseMs + 1000,
          paid: {bob.id: 250000},
          shares: {bob.id: 250000},
        ),
      ];

      final comparison = computeExpenseComparison(
        txs,
        peopleById: peopleById,
        spaceMembers: [self, bob],
      );

      final text = formatExpenseComparisonSummary(
        space: tripSpace,
        comparison: comparison,
        peopleById: peopleById,
      );

      final dateLabel = formatShortDate(baseMs + 1000);
      expect(text, contains('Goa Trip'));
      expect(text, contains('Expense comparison'));
      expect(
        text,
        contains(
          'Equally shared by everyone: ₹4,500/person (Total ₹9,000 across 1 expense)',
        ),
      );
      expect(text, contains('- bob: Common ₹4,500 + Individual ₹2,500 = ₹7,000'));
      expect(text, contains('- Zoya: Common ₹4,500 + Individual ₹0 = ₹4,500'));
      expect(text, contains('Expenses creating differences'));
      expect(
        text,
        contains('- Scooter ($dateLabel) — ₹2,500: bob ₹2,500 (excluded: Zoya)'),
      );
    });

    test('formats all-equal and empty comparisons cleanly', () {
      final equalComparison = computeExpenseComparison(
        [
          makeTx(
            id: 'tx_stay',
            title: 'Stay',
            amountMinor: 400000,
            paid: {self.id: 400000},
            shares: {self.id: 200000, alice.id: 200000},
          ),
        ],
        peopleById: peopleById,
        spaceMembers: [self, alice],
      );

      final equalText = formatExpenseComparisonSummary(
        space: tripSpace,
        comparison: equalComparison,
        peopleById: peopleById,
      );
      expect(equalText, contains('All expenses are equally shared.'));

      final emptyComparison = computeExpenseComparison(
        const [],
        peopleById: peopleById,
      );
      final emptyText = formatExpenseComparisonSummary(
        space: tripSpace,
        comparison: emptyComparison,
        peopleById: peopleById,
      );
      expect(emptyText, contains('Goa Trip'));
      expect(emptyText, contains('No expenses yet.'));
    });

    test('marks rounded per-person average and explains rounding-only differences', () {
      final roundingComparison = computeExpenseComparison(
        [
          makeTx(
            id: 'tx_tea',
            title: 'Tea & snacks',
            amountMinor: 10000,
            splitMode: SplitMode.equal,
            paid: {alice.id: 10000},
            shares: {self.id: 3334, alice.id: 3333, bob.id: 3333},
          ),
        ],
        peopleById: peopleById,
        spaceMembers: [self, alice, bob],
      );

      final text = formatExpenseComparisonSummary(
        space: tripSpace,
        comparison: roundingComparison,
        peopleById: peopleById,
      );

      expect(
        text,
        contains(
          'Equally shared by everyone: ~₹33.33/person (Total ₹100 across 1 expense)',
        ),
      );
      expect(
        text,
        contains(
          'All expenses are equally split (minor rounding differences only).',
        ),
      );
    });
  });
}
