import 'package:collections/core/domain/domain.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('SettlementEngine.computeNetBalances', () {
    test('aggregates entries and settlements sorted deterministically', () {
      final balances = SettlementEngine.computeNetBalances(
        const [
          SettlementLedgerEntry(
            paidMinor: {'alice': 3000},
            owedMinor: {'alice': 1000, 'bob': 1000, 'charlie': 1000},
          ),
        ],
        const [
          SettlementRecordInput(
            fromPersonId: 'bob',
            toPersonId: 'alice',
            amountMinor: 400,
          ),
        ],
      );

      expect(
        balances,
        const [
          PersonBalance(personId: 'alice', netMinor: 1600),
          PersonBalance(personId: 'bob', netMinor: -600),
          PersonBalance(personId: 'charlie', netMinor: -1000),
        ],
      );
    });

    test('tie-breaks equal netMinor ascending by personId', () {
      final balances = SettlementEngine.computeNetBalances(const [
        SettlementLedgerEntry(
          paidMinor: {'zoe': 500, 'amy': 500},
          owedMinor: {'dan': 500, 'ben': 500},
        ),
      ]);

      expect(
        balances,
        const [
          PersonBalance(personId: 'amy', netMinor: 500),
          PersonBalance(personId: 'zoe', netMinor: 500),
          PersonBalance(personId: 'ben', netMinor: -500),
          PersonBalance(personId: 'dan', netMinor: -500),
        ],
      );
    });
  });

  group('SettlementEngine.simplify', () {
    test('throws when non-zero balances do not sum to zero', () {
      expect(
        () => SettlementEngine.simplify(const {'a': 100, 'b': -50}),
        throwsA(isA<DomainValidationException>()),
      );
    });

    test('cancels closed-loop debts A->B->C->A completely', () {
      final entries = const [
        SettlementLedgerEntry(paidMinor: {'a': 500}, owedMinor: {'b': 500}),
        SettlementLedgerEntry(paidMinor: {'b': 500}, owedMinor: {'c': 500}),
        SettlementLedgerEntry(paidMinor: {'c': 500}, owedMinor: {'a': 500}),
      ];
      final balances = {
        for (final b in SettlementEngine.computeNetBalances(entries))
          b.personId: b.netMinor,
      };
      expect(SettlementEngine.simplify(balances), isEmpty);
    });

    test('bitmask DP beats pure greedy by maximizing zero-sum subsets', () {
      // Pure greedy pairs A(+55) with C(-45) => 4 transfers.
      // Optimal subsets: {B(+45), C(-45)} and {A(+55), D(-40), E(-15)} => 3.
      final transfers = SettlementEngine.simplify(const {
        'a': 55,
        'b': 45,
        'c': -45,
        'd': -40,
        'e': -15,
      });

      expect(transfers.length, 3);
      expect(
        transfers,
        unorderedEquals(const [
          DebtTransfer(fromPersonId: 'c', toPersonId: 'b', amountMinor: 45),
          DebtTransfer(fromPersonId: 'd', toPersonId: 'a', amountMinor: 40),
          DebtTransfer(fromPersonId: 'e', toPersonId: 'a', amountMinor: 15),
        ]),
      );
    });

    test('falls back cleanly to greedy when N > 14', () {
      // 15 non-zero participants: 1 creditor owed 1400, 14 debtors owing 100 each.
      final balances = <String, int>{'p00': 1400};
      for (var i = 1; i <= 14; i++) {
        balances['p${i.toString().padLeft(2, '0')}'] = -100;
      }

      final transfers = SettlementEngine.simplify(balances);
      expect(transfers.length, 14);
      final totalPaid = transfers.fold<int>(0, (s, t) => s + t.amountMinor);
      expect(totalPaid, 1400);
      expect(transfers.first.fromPersonId, 'p01');
      expect(transfers.last.fromPersonId, 'p14');
    });
  });

  group('SettlementEngine.directPairwise vs simplified', () {
    test('directPairwise preserves transitive edges while simplify collapses them', () {
      // A paid 1000 for B; B paid 1000 for C.
      final entries = const [
        SettlementLedgerEntry(paidMinor: {'a': 1000}, owedMinor: {'b': 1000}),
        SettlementLedgerEntry(paidMinor: {'b': 1000}, owedMinor: {'c': 1000}),
      ];

      final direct = SettlementEngine.directPairwise(entries);
      expect(
        direct,
        const [
          DebtTransfer(fromPersonId: 'b', toPersonId: 'a', amountMinor: 1000),
          DebtTransfer(fromPersonId: 'c', toPersonId: 'b', amountMinor: 1000),
        ],
      );

      final balances = {
        for (final b in SettlementEngine.computeNetBalances(entries))
          b.personId: b.netMinor,
      };
      final simplified = SettlementEngine.simplify(balances);
      expect(
        simplified,
        const [
          DebtTransfer(fromPersonId: 'c', toPersonId: 'a', amountMinor: 1000),
        ],
      );
    });

    test('attributes multi-payer entries proportionally and applies settlements', () {
      final entries = const [
        SettlementLedgerEntry(
          paidMinor: {'b': 400, 'a': 600},
          owedMinor: {'a': 500, 'b': 200, 'c': 300},
        ),
      ];

      // Without settlements:
      // Payers sorted: a(600), b(400) => weights [600, 400] (3:2)
      // a owes 500 => a->a 300 (ignored), a->b 200
      // b owes 200 => b->a 120, b->b 80 (ignored)
      // c owes 300 => c->a 180, c->b 120
      // Pair {a, b}: a->b 200 and b->a 120 => net a->b 80.
      final beforeSettlement = SettlementEngine.directPairwise(entries);
      expect(
        beforeSettlement,
        const [
          DebtTransfer(fromPersonId: 'a', toPersonId: 'b', amountMinor: 80),
          DebtTransfer(fromPersonId: 'c', toPersonId: 'a', amountMinor: 180),
          DebtTransfer(fromPersonId: 'c', toPersonId: 'b', amountMinor: 120),
        ],
      );

      // Partial & full settlements:
      final afterSettlement = SettlementEngine.directPairwise(
        entries,
        const [
          SettlementRecordInput(
            fromPersonId: 'c',
            toPersonId: 'a',
            amountMinor: 100,
          ),
          SettlementRecordInput(
            fromPersonId: 'c',
            toPersonId: 'b',
            amountMinor: 120,
          ),
        ],
      );
      expect(
        afterSettlement,
        const [
          DebtTransfer(fromPersonId: 'a', toPersonId: 'b', amountMinor: 80),
          DebtTransfer(fromPersonId: 'c', toPersonId: 'a', amountMinor: 80),
        ],
      );
    });

    test('conserves both debtor owedMinor and payer paidMinor across non-divisible multi-payer entries', () {
      // Naive row-by-row Hamilton rounding gives each debtor [1, 0, 0] or similar
      // and violates column (payer) conservation! 2D controlled rounding must
      // conserve EVERY participant's exact net balance.
      final entries = const [
        SettlementLedgerEntry(
          paidMinor: {'p1': 10, 'p2': 10, 'p3': 10},
          owedMinor: {'d1': 10, 'd2': 10, 'd3': 10},
        ),
        SettlementLedgerEntry(
          paidMinor: {'a': 1, 'b': 1, 'c': 1},
          owedMinor: {'d': 1, 'e': 1, 'f': 1},
        ),
        SettlementLedgerEntry(
          paidMinor: {'x': 100, 'y': 200, 'z': 300},
          owedMinor: {'u': 150, 'v': 170, 'w': 280},
        ),
      ];

      for (final entry in entries) {
        final direct = SettlementEngine.directPairwise([entry]);
        final impliedNet = <String, int>{};
        for (final t in direct) {
          impliedNet[t.fromPersonId] =
              (impliedNet[t.fromPersonId] ?? 0) - t.amountMinor;
          impliedNet[t.toPersonId] =
              (impliedNet[t.toPersonId] ?? 0) + t.amountMinor;
        }
        final expectedBalances = {
          for (final b in SettlementEngine.computeNetBalances([entry]))
            b.personId: b.netMinor,
        };
        for (final e in expectedBalances.entries) {
          expect(
            impliedNet[e.key] ?? 0,
            e.value,
            reason: 'Net balance mismatch for ${e.key} in entry $entry',
          );
        }
      }
    });

    test('rejects unbalanced entries and handles zero-total entries', () {
      expect(
        () => SettlementEngine.directPairwise(const [
          SettlementLedgerEntry(
            paidMinor: {'a': 100},
            owedMinor: {'b': 90},
          ),
        ]),
        throwsA(isA<DomainValidationException>()),
      );

      expect(
        SettlementEngine.directPairwise(const [
          SettlementLedgerEntry(
            paidMinor: {'a': 0},
            owedMinor: {'b': 0},
          ),
        ]),
        isEmpty,
      );
    });
  });

  group('SettlementEngine.attributeEntry', () {
    test('handles single payer and excludes self-edges and zero shares', () {
      final obligations = SettlementEngine.attributeEntry(
        const SettlementLedgerEntry(
          paidMinor: {'alice': 3000},
          owedMinor: {'charlie': 1000, 'alice': 1000, 'bob': 1000, 'dan': 0},
        ),
      );

      expect(
        obligations,
        const [
          PaymentObligation(
            fromPersonId: 'bob',
            toPersonId: 'alice',
            amountMinor: 1000,
          ),
          PaymentObligation(
            fromPersonId: 'charlie',
            toPersonId: 'alice',
            amountMinor: 1000,
          ),
        ],
      );
    });

    test('handles single debtor across multiple payers sorted deterministically', () {
      final obligations = SettlementEngine.attributeEntry(
        const SettlementLedgerEntry(
          paidMinor: {'zoe': 400, 'amy': 600, 'bob': 0},
          owedMinor: {'dan': 1000},
        ),
      );

      expect(
        obligations,
        const [
          PaymentObligation(
            fromPersonId: 'dan',
            toPersonId: 'amy',
            amountMinor: 600,
          ),
          PaymentObligation(
            fromPersonId: 'dan',
            toPersonId: 'zoe',
            amountMinor: 400,
          ),
        ],
      );
    });

    test('conserves multi-payer controlled rounding and excludes self-paid', () {
      final entry = const SettlementLedgerEntry(
        paidMinor: {'p1': 10, 'p2': 10, 'p3': 10},
        owedMinor: {'d1': 10, 'd2': 10, 'd3': 10},
      );
      final obligations = SettlementEngine.attributeEntry(entry);

      final impliedNet = <String, int>{};
      for (final ob in obligations) {
        expect(ob.fromPersonId, isNot(ob.toPersonId));
        expect(ob.amountMinor, greaterThan(0));
        impliedNet[ob.fromPersonId] =
            (impliedNet[ob.fromPersonId] ?? 0) - ob.amountMinor;
        impliedNet[ob.toPersonId] =
            (impliedNet[ob.toPersonId] ?? 0) + ob.amountMinor;
      }
      for (final b in SettlementEngine.computeNetBalances([entry])) {
        expect(impliedNet[b.personId] ?? 0, b.netMinor);
      }

      // Self-paid expense produces zero obligations.
      expect(
        SettlementEngine.attributeEntry(
          const SettlementLedgerEntry(
            paidMinor: {'alice': 500},
            owedMinor: {'alice': 500},
          ),
        ),
        isEmpty,
      );
    });

    test('rejects negative amounts and unbalanced entries', () {
      expect(
        () => SettlementEngine.attributeEntry(
          const SettlementLedgerEntry(
            paidMinor: {'a': -10},
            owedMinor: {'b': -10},
          ),
        ),
        throwsA(isA<DomainValidationException>()),
      );
      expect(
        () => SettlementEngine.attributeEntry(
          const SettlementLedgerEntry(
            paidMinor: {'a': 100},
            owedMinor: {'b': -10, 'c': 110},
          ),
        ),
        throwsA(isA<DomainValidationException>()),
      );
      expect(
        () => SettlementEngine.attributeEntry(
          const SettlementLedgerEntry(
            paidMinor: {'a': 100},
            owedMinor: {'b': 90},
          ),
        ),
        throwsA(isA<DomainValidationException>()),
      );
      expect(
        SettlementEngine.attributeEntry(
          const SettlementLedgerEntry(
            paidMinor: {'a': 0},
            owedMinor: {'b': 0},
          ),
        ),
        isEmpty,
      );
    });
  });

  group('SettlementEngine.traceTransactions', () {
    test('returns traces sorted newest-first with tie-break on transactionId ASC', () {
      final entries = const [
        DetailedLedgerEntry(
          transactionId: 'tx_old',
          title: 'Breakfast',
          occurredAtMs: 1000,
          totalAmountMinor: 500,
          paidMinor: {'alice': 500},
          owedMinor: {'alice': 500},
        ),
        DetailedLedgerEntry(
          transactionId: 'tx_b',
          title: 'Hotel',
          occurredAtMs: 2000,
          totalAmountMinor: 1000,
          paidMinor: {'a': 600, 'b': 400},
          owedMinor: {'a': 500, 'b': 200, 'c': 300},
        ),
        DetailedLedgerEntry(
          transactionId: 'tx_a',
          title: 'Cab',
          occurredAtMs: 2000,
          totalAmountMinor: 600,
          paidMinor: {'alice': 600},
          owedMinor: {'bob': 600},
        ),
      ];

      final traces = SettlementEngine.traceTransactions(entries);
      expect(
        traces.map((t) => t.transactionId).toList(),
        const ['tx_a', 'tx_b', 'tx_old'],
      );

      // Multi-payer allocations match attributeEntry exactly.
      expect(
        traces[1].obligations,
        const [
          PaymentObligation(
            fromPersonId: 'a',
            toPersonId: 'b',
            amountMinor: 200,
          ),
          PaymentObligation(
            fromPersonId: 'b',
            toPersonId: 'a',
            amountMinor: 120,
          ),
          PaymentObligation(
            fromPersonId: 'c',
            toPersonId: 'a',
            amountMinor: 180,
          ),
          PaymentObligation(
            fromPersonId: 'c',
            toPersonId: 'b',
            amountMinor: 120,
          ),
        ],
      );

      // Self-paid expense has empty obligations.
      expect(traces[2].obligations, isEmpty);
      expect(traces[2].totalAmountMinor, 500);
    });
  });

  group('SettlementEngine.directPairwiseBreakdown', () {
    test('includes all four contribution kinds, preserves invariants, orders chronologically, and matches directPairwise', () {
      // Final direction for pair (a, b): b owes a!
      // - tx_1 (t=100): a pays 1000 for b -> b->a +1000 (expenseOwed)
      // - tx_2 (t=200): b pays 400 for a  -> a->b -400  (expenseOffset)
      // - set_1 (t=300): b pays a 300     -> b->a -300  (settlementPaid)
      // - set_2 (t=400): a pays b 100     -> a->b +100  (settlementReceived)
      // Net: b owes a 1000 - 400 - 300 + 100 = 400.
      //
      // Pair (b, c) nets to 0 and must be omitted:
      // - tx_3 (t=150): c pays 500 for b  -> b->c 500
      // - set_3 (t=350): b pays c 500     -> cancels to 0
      final entries = const [
        DetailedLedgerEntry(
          transactionId: 'tx_2',
          title: 'Snacks',
          occurredAtMs: 200,
          totalAmountMinor: 400,
          paidMinor: {'b': 400},
          owedMinor: {'a': 400},
        ),
        DetailedLedgerEntry(
          transactionId: 'tx_1',
          title: 'Dinner',
          occurredAtMs: 100,
          totalAmountMinor: 1000,
          paidMinor: {'a': 1000},
          owedMinor: {'b': 1000},
        ),
        DetailedLedgerEntry(
          transactionId: 'tx_3',
          title: 'Tickets',
          occurredAtMs: 150,
          totalAmountMinor: 500,
          paidMinor: {'c': 500},
          owedMinor: {'b': 500},
        ),
      ];
      final settlements = const [
        DetailedSettlementInput(
          settlementId: 'set_2',
          fromPersonId: 'a',
          toPersonId: 'b',
          amountMinor: 100,
          settledAtMs: 400,
          note: 'Refund',
        ),
        DetailedSettlementInput(
          settlementId: 'set_1',
          fromPersonId: 'b',
          toPersonId: 'a',
          amountMinor: 300,
          settledAtMs: 300,
          note: 'UPI partial',
        ),
        DetailedSettlementInput(
          settlementId: 'set_3',
          fromPersonId: 'b',
          toPersonId: 'c',
          amountMinor: 500,
          settledAtMs: 350,
        ),
        DetailedSettlementInput(
          settlementId: 'set_self',
          fromPersonId: 'a',
          toPersonId: 'a',
          amountMinor: 250,
          settledAtMs: 500,
        ),
        DetailedSettlementInput(
          settlementId: 'set_zero',
          fromPersonId: 'a',
          toPersonId: 'c',
          amountMinor: 0,
          settledAtMs: 600,
        ),
      ];

      final breakdowns = SettlementEngine.directPairwiseBreakdown(
        entries,
        settlements,
      );
      final direct = SettlementEngine.directPairwise(
        [for (final e in entries) e.toLedgerEntry()],
        [
          for (final s in settlements)
            SettlementRecordInput(
              fromPersonId: s.fromPersonId,
              toPersonId: s.toPersonId,
              amountMinor: s.amountMinor,
            ),
        ],
      );

      expect(
        breakdowns.map((b) => b.transfer).toList(),
        direct,
      );
      expect(breakdowns, hasLength(1));

      final bd = breakdowns.single;
      expect(
        bd.transfer,
        const DebtTransfer(fromPersonId: 'b', toPersonId: 'a', amountMinor: 400),
      );
      expect(bd.grossOwedMinor, 1000);
      expect(bd.grossOffsetMinor, 400);
      expect(bd.settlementsPaidByFromMinor, 300);
      expect(bd.settlementsPaidByToMinor, 100);
      expect(
        bd.grossOwedMinor -
            bd.grossOffsetMinor -
            bd.settlementsPaidByFromMinor +
            bd.settlementsPaidByToMinor,
        bd.transfer.amountMinor,
      );
      expect(
        bd.items.fold<int>(0, (acc, item) => acc + item.signedDeltaMinor),
        bd.transfer.amountMinor,
      );
      expect(
        bd.items,
        const [
          DirectContributionItem(
            sourceId: 'tx_1',
            title: 'Dinner',
            timestampMs: 100,
            kind: DirectContributionKind.expenseOwed,
            signedDeltaMinor: 1000,
            sourceTotalMinor: 1000,
          ),
          DirectContributionItem(
            sourceId: 'tx_2',
            title: 'Snacks',
            timestampMs: 200,
            kind: DirectContributionKind.expenseOffset,
            signedDeltaMinor: -400,
            sourceTotalMinor: 400,
          ),
          DirectContributionItem(
            sourceId: 'set_1',
            title: 'Settlement',
            timestampMs: 300,
            kind: DirectContributionKind.settlementPaid,
            signedDeltaMinor: -300,
            sourceTotalMinor: 300,
            note: 'UPI partial',
          ),
          DirectContributionItem(
            sourceId: 'set_2',
            title: 'Settlement',
            timestampMs: 400,
            kind: DirectContributionKind.settlementReceived,
            signedDeltaMinor: 100,
            sourceTotalMinor: 100,
            note: 'Refund',
          ),
        ],
      );
    });

    test('matches directPairwise across multi-payer entries with bidirectional obligations', () {
      final entries = const [
        DetailedLedgerEntry(
          transactionId: 'tx_multi',
          title: 'Stay',
          occurredAtMs: 500,
          totalAmountMinor: 1000,
          paidMinor: {'b': 400, 'a': 600},
          owedMinor: {'a': 500, 'b': 200, 'c': 300},
        ),
        DetailedLedgerEntry(
          transactionId: 'tx_a',
          title: 'Coffee',
          occurredAtMs: 500,
          totalAmountMinor: 300,
          paidMinor: {'b': 300},
          owedMinor: {'a': 300},
        ),
      ];

      final breakdowns = SettlementEngine.directPairwiseBreakdown(entries);
      final direct = SettlementEngine.directPairwise(
        [for (final e in entries) e.toLedgerEntry()],
      );

      expect(breakdowns.map((b) => b.transfer).toList(), direct);
      for (final bd in breakdowns) {
        expect(
          bd.grossOwedMinor -
              bd.grossOffsetMinor -
              bd.settlementsPaidByFromMinor +
              bd.settlementsPaidByToMinor,
          bd.transfer.amountMinor,
        );
        expect(
          bd.items.fold<int>(0, (acc, item) => acc + item.signedDeltaMinor),
          bd.transfer.amountMinor,
        );
      }

      // Pair (a, b) has tie timestamp 500: tx_a comes before tx_multi.
      final ab = breakdowns.singleWhere(
        (b) => b.transfer.fromPersonId == 'a' && b.transfer.toPersonId == 'b',
      );
      expect(ab.items.map((i) => i.sourceId).toList(), [
        'tx_a',
        'tx_multi',
        'tx_multi',
      ]);
      expect(ab.grossOwedMinor, 500);
      expect(ab.grossOffsetMinor, 120);
      expect(ab.transfer.amountMinor, 380);
    });

    test('rejects negative settlement amounts', () {
      expect(
        () => SettlementEngine.directPairwiseBreakdown(
          const [],
          const [
            DetailedSettlementInput(
              settlementId: 's_bad',
              fromPersonId: 'a',
              toPersonId: 'b',
              amountMinor: -50,
              settledAtMs: 100,
            ),
          ],
        ),
        throwsA(isA<DomainValidationException>()),
      );
    });
  });
}
