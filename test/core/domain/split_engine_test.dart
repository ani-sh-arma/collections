import 'package:collections/core/domain/domain.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('SplitMode.fromName', () {
    test('parses valid names and uses fallback otherwise', () {
      expect(SplitMode.fromName('equal'), SplitMode.equal);
      expect(SplitMode.fromName(' PERCENT '), SplitMode.percent);
      expect(SplitMode.fromName('adjustment'), SplitMode.adjustment);
      expect(SplitMode.fromName(null), SplitMode.equal);
      expect(
        SplitMode.fromName('unknown', fallback: SplitMode.exact),
        SplitMode.exact,
      );
    });
  });

  group('SplitEngine.distributeByWeights', () {
    test('distributes ₹100 across 3 people deterministically', () {
      expect(
        SplitEngine.distributeByWeights(10000, [1, 1, 1]),
        [3334, 3333, 3333],
      );
    });

    test('uses Hamilton largest remainder with earliest-index tie-break', () {
      // 10 * [1, 2, 1] / 4 => [2.5, 5.0, 2.5] -> [3, 5, 2]
      expect(SplitEngine.distributeByWeights(10, [1, 2, 1]), [3, 5, 2]);
      expect(SplitEngine.distributeByWeights(0, [1, 2, 3]), [0, 0, 0]);
    });

    test('rejects invalid totals or weights', () {
      expect(
        () => SplitEngine.distributeByWeights(-1, [1]),
        throwsA(isA<DomainValidationException>()),
      );
      expect(
        () => SplitEngine.distributeByWeights(100, []),
        throwsA(isA<DomainValidationException>()),
      );
      expect(
        () => SplitEngine.distributeByWeights(100, [1, -1]),
        throwsA(isA<DomainValidationException>()),
      );
      expect(
        () => SplitEngine.distributeByWeights(100, [0, 0]),
        throwsA(isA<DomainValidationException>()),
      );
    });
  });

  group('SplitEngine.allocate', () {
    test('validates totalMinor, duplicate IDs, and paymentsByPerson', () {
      final negTotal = SplitEngine.allocate(
        totalMinor: -100,
        mode: SplitMode.equal,
        participants: const [SplitParticipantInput(personId: 'a')],
      );
      expect(negTotal.isValid, isFalse);

      final dupIds = SplitEngine.allocate(
        totalMinor: 100,
        mode: SplitMode.equal,
        participants: const [
          SplitParticipantInput(personId: 'a'),
          SplitParticipantInput(personId: 'a'),
        ],
      );
      expect(dupIds.isValid, isFalse);

      final badPaySum = SplitEngine.allocate(
        totalMinor: 100,
        mode: SplitMode.equal,
        participants: const [
          SplitParticipantInput(personId: 'a'),
          SplitParticipantInput(personId: 'b'),
        ],
        paymentsByPerson: const {'a': 60},
      );
      expect(badPaySum.isValid, isFalse);

      final emptyPay = SplitEngine.allocate(
        totalMinor: 0,
        mode: SplitMode.equal,
        participants: const [SplitParticipantInput(personId: 'a')],
        paymentsByPerson: const {},
      );
      expect(emptyPay.isValid, isFalse);

      final negPay = SplitEngine.allocate(
        totalMinor: 100,
        mode: SplitMode.equal,
        participants: const [SplitParticipantInput(personId: 'a')],
        paymentsByPerson: const {'a': 150, 'b': -50},
      );
      expect(negPay.isValid, isFalse);
    });

    test('handles none and equal modes', () {
      final noneResult = SplitEngine.allocate(
        totalMinor: 5000,
        mode: SplitMode.none,
        participants: const [],
      );
      expect(noneResult.isValid, isTrue);
      expect(noneResult.allocations, isEmpty);
      expect(noneResult.remainingMinor, 0);

      final emptyEqual = SplitEngine.allocate(
        totalMinor: 5000,
        mode: SplitMode.equal,
        participants: const [],
      );
      expect(emptyEqual.isValid, isFalse);

      final equal = SplitEngine.allocate(
        totalMinor: 10000,
        mode: SplitMode.equal,
        participants: const [
          SplitParticipantInput(personId: 'a'),
          SplitParticipantInput(personId: 'b'),
          SplitParticipantInput(personId: 'c'),
        ],
        paymentsByPerson: const {'a': 10000},
      );
      expect(equal.isValid, isTrue);
      expect(equal.remainingMinor, 0);
      expect(
        equal.allocations,
        const [
          SplitAllocation(personId: 'a', shareMinor: 3334),
          SplitAllocation(personId: 'b', shareMinor: 3333),
          SplitAllocation(personId: 'c', shareMinor: 3333),
        ],
      );
    });

    test('handles exact mode including remainingMinor and negatives', () {
      final valid = SplitEngine.allocate(
        totalMinor: 1000,
        mode: SplitMode.exact,
        participants: const [
          SplitParticipantInput(personId: 'a', exactMinor: 700),
          SplitParticipantInput(personId: 'b', exactMinor: 300),
        ],
      );
      expect(valid.isValid, isTrue);
      expect(valid.remainingMinor, 0);
      expect(valid.allocations[0].inputValue, 700);
      expect(valid.allocations[1].inputValue, 300);

      final under = SplitEngine.allocate(
        totalMinor: 1000,
        mode: SplitMode.exact,
        participants: const [
          SplitParticipantInput(personId: 'a', exactMinor: 400),
          SplitParticipantInput(personId: 'b', exactMinor: 300),
        ],
      );
      expect(under.isValid, isFalse);
      expect(under.remainingMinor, 300);

      final neg = SplitEngine.allocate(
        totalMinor: 1000,
        mode: SplitMode.exact,
        participants: const [
          SplitParticipantInput(personId: 'a', exactMinor: 1100),
          SplitParticipantInput(personId: 'b', exactMinor: -100),
        ],
      );
      expect(neg.isValid, isFalse);
    });

    test('handles percent mode using basis points (10000 == 100%)', () {
      final valid = SplitEngine.allocate(
        totalMinor: 10000,
        mode: SplitMode.percent,
        participants: const [
          SplitParticipantInput(personId: 'a', percentBps: 3334),
          SplitParticipantInput(personId: 'b', percentBps: 3333),
          SplitParticipantInput(personId: 'c', percentBps: 3333),
        ],
      );
      expect(valid.isValid, isTrue);
      expect(valid.remainingMinor, 0);
      expect(valid.allocations.map((e) => e.shareMinor).toList(), [
        3334,
        3333,
        3333,
      ]);
      expect(valid.allocations.map((e) => e.inputValue).toList(), [
        3334,
        3333,
        3333,
      ]);

      final partial = SplitEngine.allocate(
        totalMinor: 10000,
        mode: SplitMode.percent,
        participants: const [
          SplitParticipantInput(personId: 'a', percentBps: 3000),
          SplitParticipantInput(personId: 'b', percentBps: 2000),
        ],
      );
      expect(partial.isValid, isFalse);
      expect(partial.remainingMinor, 5000);
      expect(partial.allocations[0].shareMinor, 3000);
      expect(partial.allocations[1].shareMinor, 2000);
    });

    test('handles shares mode', () {
      final valid = SplitEngine.allocate(
        totalMinor: 1000,
        mode: SplitMode.shares,
        participants: const [
          SplitParticipantInput(personId: 'a', shares: 2),
          SplitParticipantInput(personId: 'b', shares: 1),
          SplitParticipantInput(personId: 'c', shares: 0),
        ],
      );
      expect(valid.isValid, isTrue);
      expect(valid.allocations[0].shareMinor, 667);
      expect(valid.allocations[1].shareMinor, 333);
      expect(valid.allocations[2].shareMinor, 0);
      expect(valid.allocations[2].inputValue, 0);

      final zeroSum = SplitEngine.allocate(
        totalMinor: 1000,
        mode: SplitMode.shares,
        participants: const [
          SplitParticipantInput(personId: 'a', shares: 0),
          SplitParticipantInput(personId: 'b', shares: 0),
        ],
      );
      expect(zeroSum.isValid, isFalse);
    });

    test('handles adjustment mode including overflow and underflow', () {
      final valid = SplitEngine.allocate(
        totalMinor: 1000,
        mode: SplitMode.adjustment,
        participants: const [
          SplitParticipantInput(personId: 'a', adjustmentMinor: 200),
          SplitParticipantInput(personId: 'b', adjustmentMinor: -100),
          SplitParticipantInput(personId: 'c', adjustmentMinor: 0),
        ],
      );
      // baseTotal = 1000 - 100 = 900 -> 300 each + adj => [500, 200, 300]
      expect(valid.isValid, isTrue);
      expect(valid.remainingMinor, 0);
      expect(valid.allocations.map((e) => e.shareMinor).toList(), [
        500,
        200,
        300,
      ]);
      expect(valid.allocations.map((e) => e.inputValue).toList(), [
        200,
        -100,
        0,
      ]);

      final overflow = SplitEngine.allocate(
        totalMinor: 1000,
        mode: SplitMode.adjustment,
        participants: const [
          SplitParticipantInput(personId: 'a', adjustmentMinor: 1200),
          SplitParticipantInput(personId: 'b', adjustmentMinor: 0),
        ],
      );
      expect(overflow.isValid, isFalse);
      expect(overflow.remainingMinor, -200);

      final negativeShare = SplitEngine.allocate(
        totalMinor: 1000,
        mode: SplitMode.adjustment,
        participants: const [
          SplitParticipantInput(personId: 'a', adjustmentMinor: 0),
          SplitParticipantInput(personId: 'b', adjustmentMinor: -1500),
        ],
      );
      // baseTotal = 2500 -> 1250 each -> b gets 1250 - 1500 = -250 < 0
      expect(negativeShare.isValid, isFalse);
      expect(negativeShare.allocations[1].shareMinor, -250);
    });

    test('uses BigInt accumulation to prevent silent int64 wraparound', () {
      const halfMaxPlus = 5000000000000000000;

      // Exact amounts summing past int64 max throw instead of wrapping.
      expect(
        () => SplitEngine.allocate(
          totalMinor: 100,
          mode: SplitMode.exact,
          participants: const [
            SplitParticipantInput(personId: 'a', exactMinor: halfMaxPlus),
            SplitParticipantInput(personId: 'b', exactMinor: halfMaxPlus),
          ],
        ),
        throwsA(isA<DomainValidationException>()),
      );

      // Payments summing past int64 max do NOT wrap around to equal totalMinor.
      final badLargePayments = SplitEngine.allocate(
        totalMinor: 100,
        mode: SplitMode.equal,
        participants: const [SplitParticipantInput(personId: 'a')],
        paymentsByPerson: const {'a': halfMaxPlus, 'b': halfMaxPlus},
      );
      expect(badLargePayments.isValid, isFalse);

      // Large shares do not wrap negative.
      final largeShares = SplitEngine.allocate(
        totalMinor: 1000,
        mode: SplitMode.shares,
        participants: const [
          SplitParticipantInput(personId: 'a', shares: halfMaxPlus),
          SplitParticipantInput(personId: 'b', shares: halfMaxPlus),
        ],
      );
      expect(largeShares.isValid, isTrue);
      expect(largeShares.allocations.map((a) => a.shareMinor), [500, 500]);

      // Large adjustments overflow cleanly instead of wrapping.
      expect(
        () => SplitEngine.allocate(
          totalMinor: 100,
          mode: SplitMode.adjustment,
          participants: const [
            SplitParticipantInput(personId: 'a', adjustmentMinor: halfMaxPlus),
            SplitParticipantInput(personId: 'b', adjustmentMinor: halfMaxPlus),
          ],
        ),
        throwsA(isA<DomainValidationException>()),
      );

      // Large percent bps overflow target allocation cleanly instead of wrapping.
      expect(
        () => SplitEngine.allocate(
          totalMinor: 100000,
          mode: SplitMode.percent,
          participants: const [
            SplitParticipantInput(personId: 'a', percentBps: halfMaxPlus),
            SplitParticipantInput(personId: 'b', percentBps: halfMaxPlus),
          ],
        ),
        throwsA(isA<DomainValidationException>()),
      );
    });
  });
}
