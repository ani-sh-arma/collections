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
}
