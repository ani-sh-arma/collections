import 'package:equatable/equatable.dart';

import 'exceptions.dart';

/// Supported expense-splitting strategies.
enum SplitMode {
  none,
  equal,
  exact,
  percent,
  shares,
  adjustment;

  static SplitMode fromName(
    String? value, {
    SplitMode fallback = SplitMode.equal,
  }) {
    if (value == null) {
      return fallback;
    }
    final normalized = value.trim().toLowerCase();
    for (final mode in SplitMode.values) {
      if (mode.name == normalized) {
        return mode;
      }
    }
    return fallback;
  }
}

/// Participant input parameters for [SplitEngine.allocate].
class SplitParticipantInput extends Equatable {
  final String personId;
  final int? exactMinor;
  final int? percentBps;
  final int? shares;
  final int? adjustmentMinor;

  const SplitParticipantInput({
    required this.personId,
    this.exactMinor,
    this.percentBps,
    this.shares,
    this.adjustmentMinor,
  });

  @override
  List<Object?> get props => [
    personId,
    exactMinor,
    percentBps,
    shares,
    adjustmentMinor,
  ];
}

/// Computed share allocation for a single participant.
class SplitAllocation extends Equatable {
  final String personId;
  final int shareMinor;
  final int? inputValue;

  const SplitAllocation({
    required this.personId,
    required this.shareMinor,
    this.inputValue,
  });

  @override
  List<Object?> get props => [personId, shareMinor, inputValue];
}

/// Outcome of splitting a total amount across participants.
class SplitResult extends Equatable {
  final List<SplitAllocation> allocations;
  final int remainingMinor;
  final bool isValid;
  final String? error;

  const SplitResult({
    required this.allocations,
    required this.remainingMinor,
    required this.isValid,
    this.error,
  });

  @override
  List<Object?> get props => [allocations, remainingMinor, isValid, error];
}

/// Deterministic, integer-exact expense splitting engine.
class SplitEngine {
  const SplitEngine._();

  static const int totalPercentBps = 10000;
  static final BigInt _minInt64 = BigInt.parse('-9223372036854775808');
  static final BigInt _maxInt64 = BigInt.parse('9223372036854775807');

  static int _toSafeInt(BigInt value, String label) {
    if (value < _minInt64 || value > _maxInt64) {
      throw DomainValidationException(
        '$label overflows 64-bit integer range.',
      );
    }
    return value.toInt();
  }

  /// Distributes [totalMinor] proportionally across [weights] using the
  /// largest-remainder (Hamilton) method with exact [BigInt] arithmetic and
  /// deterministic tie-breaking by earliest index.
  static List<int> distributeByWeights(int totalMinor, List<int> weights) {
    if (totalMinor < 0) {
      throw const DomainValidationException(
        'totalMinor must be non-negative.',
      );
    }
    if (weights.isEmpty) {
      throw const DomainValidationException('weights must not be empty.');
    }

    var sumWeights = BigInt.zero;
    for (final w in weights) {
      if (w < 0) {
        throw const DomainValidationException('weights must be non-negative.');
      }
      sumWeights += BigInt.from(w);
    }
    if (sumWeights <= BigInt.zero) {
      throw const DomainValidationException(
        'Sum of weights must be positive.',
      );
    }

    final total = BigInt.from(totalMinor);
    final result = List<int>.filled(weights.length, 0);
    final remainders = <({int index, BigInt remainder})>[];
    var distributed = 0;

    for (var i = 0; i < weights.length; i++) {
      final numerator = total * BigInt.from(weights[i]);
      final quotient = (numerator ~/ sumWeights).toInt();
      final remainder = numerator % sumWeights;
      result[i] = quotient;
      distributed += quotient;
      remainders.add((index: i, remainder: remainder));
    }

    final leftover = totalMinor - distributed;
    if (leftover > 0) {
      remainders.sort((a, b) {
        final cmp = b.remainder.compareTo(a.remainder);
        return cmp != 0 ? cmp : a.index.compareTo(b.index);
      });
      for (var i = 0; i < leftover; i++) {
        result[remainders[i].index] += 1;
      }
    }

    return result;
  }

  /// Computes participant allocations for [totalMinor] under [mode].
  static SplitResult allocate({
    required int totalMinor,
    required SplitMode mode,
    required List<SplitParticipantInput> participants,
    Map<String, int>? paymentsByPerson,
  }) {
    if (totalMinor < 0) {
      return SplitResult(
        allocations: const [],
        remainingMinor: totalMinor,
        isValid: false,
        error: 'Total amount cannot be negative.',
      );
    }

    final seenIds = <String>{};
    for (final p in participants) {
      if (!seenIds.add(p.personId)) {
        return SplitResult(
          allocations: const [],
          remainingMinor: totalMinor,
          isValid: false,
          error: 'Duplicate participant ID: ${p.personId}.',
        );
      }
    }

    if (paymentsByPerson != null) {
      if (paymentsByPerson.isEmpty) {
        return SplitResult(
          allocations: const [],
          remainingMinor: totalMinor,
          isValid: false,
          error: 'At least one payer is required.',
        );
      }
      var paymentSum = BigInt.zero;
      for (final amount in paymentsByPerson.values) {
        if (amount < 0) {
          return SplitResult(
            allocations: const [],
            remainingMinor: totalMinor,
            isValid: false,
            error: 'Payment amounts cannot be negative.',
          );
        }
        paymentSum += BigInt.from(amount);
      }
      if (paymentSum != BigInt.from(totalMinor)) {
        return SplitResult(
          allocations: const [],
          remainingMinor: totalMinor,
          isValid: false,
          error: 'Payments ($paymentSum) must equal total ($totalMinor).',
        );
      }
    }

    switch (mode) {
      case SplitMode.none:
        return const SplitResult(
          allocations: [],
          remainingMinor: 0,
          isValid: true,
        );

      case SplitMode.equal:
        return _allocateEqual(totalMinor, participants);

      case SplitMode.exact:
        return _allocateExact(totalMinor, participants);

      case SplitMode.percent:
        return _allocatePercent(totalMinor, participants);

      case SplitMode.shares:
        return _allocateShares(totalMinor, participants);

      case SplitMode.adjustment:
        return _allocateAdjustment(totalMinor, participants);
    }
  }

  static SplitResult _allocateEqual(
    int totalMinor,
    List<SplitParticipantInput> participants,
  ) {
    if (participants.isEmpty) {
      return SplitResult(
        allocations: const [],
        remainingMinor: totalMinor,
        isValid: false,
        error: 'At least one participant is required.',
      );
    }
    final distributed = distributeByWeights(
      totalMinor,
      List<int>.filled(participants.length, 1),
    );
    return SplitResult(
      allocations: [
        for (var i = 0; i < participants.length; i++)
          SplitAllocation(
            personId: participants[i].personId,
            shareMinor: distributed[i],
          ),
      ],
      remainingMinor: 0,
      isValid: true,
    );
  }

  static SplitResult _allocateExact(
    int totalMinor,
    List<SplitParticipantInput> participants,
  ) {
    if (participants.isEmpty) {
      return SplitResult(
        allocations: const [],
        remainingMinor: totalMinor,
        isValid: false,
        error: 'At least one participant is required.',
      );
    }

    var sum = BigInt.zero;
    var hasNegative = false;
    final allocations = <SplitAllocation>[];

    for (final p in participants) {
      final value = p.exactMinor ?? 0;
      if (value < 0) {
        hasNegative = true;
      }
      sum += BigInt.from(value);
      allocations.add(
        SplitAllocation(
          personId: p.personId,
          shareMinor: value,
          inputValue: p.exactMinor,
        ),
      );
    }

    final remaining = _toSafeInt(
      BigInt.from(totalMinor) - sum,
      'Remaining exact amount',
    );
    if (hasNegative) {
      return SplitResult(
        allocations: allocations,
        remainingMinor: remaining,
        isValid: false,
        error: 'Exact amounts cannot be negative.',
      );
    }
    if (remaining != 0) {
      return SplitResult(
        allocations: allocations,
        remainingMinor: remaining,
        isValid: false,
        error: 'Exact amounts must sum to total.',
      );
    }
    return SplitResult(
      allocations: allocations,
      remainingMinor: 0,
      isValid: true,
    );
  }

  static SplitResult _allocatePercent(
    int totalMinor,
    List<SplitParticipantInput> participants,
  ) {
    if (participants.isEmpty) {
      return SplitResult(
        allocations: const [],
        remainingMinor: totalMinor,
        isValid: false,
        error: 'At least one participant is required.',
      );
    }

    final bpsList = participants.map((p) => p.percentBps ?? 0).toList();
    final hasNegative = bpsList.any((b) => b < 0);
    final sumBps = bpsList.fold<BigInt>(
      BigInt.zero,
      (a, b) => a + BigInt.from(b),
    );

    if (hasNegative) {
      return SplitResult(
        allocations: [
          for (final p in participants)
            SplitAllocation(
              personId: p.personId,
              shareMinor: 0,
              inputValue: p.percentBps,
            ),
        ],
        remainingMinor: totalMinor,
        isValid: false,
        error: 'Percentages cannot be negative.',
      );
    }

    if (sumBps == BigInt.from(totalPercentBps)) {
      final distributed = distributeByWeights(totalMinor, bpsList);
      return SplitResult(
        allocations: [
          for (var i = 0; i < participants.length; i++)
            SplitAllocation(
              personId: participants[i].personId,
              shareMinor: distributed[i],
              inputValue: participants[i].percentBps,
            ),
        ],
        remainingMinor: 0,
        isValid: true,
      );
    }

    if (sumBps == BigInt.zero) {
      return SplitResult(
        allocations: [
          for (final p in participants)
            SplitAllocation(
              personId: p.personId,
              shareMinor: 0,
              inputValue: p.percentBps,
            ),
        ],
        remainingMinor: totalMinor,
        isValid: false,
        error: 'Percentages must sum to 100%.',
      );
    }

    // Compute proportional allocations for the entered percentage total so UI
    // previews remain accurate while flagging remainingMinor != 0.
    final targetAllocated = _toSafeInt(
      (BigInt.from(totalMinor) * sumBps) ~/ BigInt.from(totalPercentBps),
      'Percent allocation',
    );
    final distributed = distributeByWeights(targetAllocated, bpsList);
    final allocatedSum = distributed.fold<BigInt>(
      BigInt.zero,
      (a, b) => a + BigInt.from(b),
    );
    final remaining = _toSafeInt(
      BigInt.from(totalMinor) - allocatedSum,
      'Remaining percent amount',
    );

    return SplitResult(
      allocations: [
        for (var i = 0; i < participants.length; i++)
          SplitAllocation(
            personId: participants[i].personId,
            shareMinor: distributed[i],
            inputValue: participants[i].percentBps,
          ),
      ],
      remainingMinor: remaining,
      isValid: false,
      error: 'Percentages must sum to 100%.',
    );
  }

  static SplitResult _allocateShares(
    int totalMinor,
    List<SplitParticipantInput> participants,
  ) {
    if (participants.isEmpty) {
      return SplitResult(
        allocations: const [],
        remainingMinor: totalMinor,
        isValid: false,
        error: 'At least one participant is required.',
      );
    }

    final sharesList = participants.map((p) => p.shares ?? 0).toList();
    final hasNegative = sharesList.any((s) => s < 0);
    final sumShares = sharesList.fold<BigInt>(
      BigInt.zero,
      (a, b) => a + BigInt.from(b),
    );

    if (hasNegative) {
      return SplitResult(
        allocations: [
          for (final p in participants)
            SplitAllocation(
              personId: p.personId,
              shareMinor: 0,
              inputValue: p.shares,
            ),
        ],
        remainingMinor: totalMinor,
        isValid: false,
        error: 'Shares cannot be negative.',
      );
    }

    if (sumShares <= BigInt.zero) {
      return SplitResult(
        allocations: [
          for (final p in participants)
            SplitAllocation(
              personId: p.personId,
              shareMinor: 0,
              inputValue: p.shares,
            ),
        ],
        remainingMinor: totalMinor,
        isValid: false,
        error: 'Total shares must be greater than zero.',
      );
    }

    final distributed = distributeByWeights(totalMinor, sharesList);
    return SplitResult(
      allocations: [
        for (var i = 0; i < participants.length; i++)
          SplitAllocation(
            personId: participants[i].personId,
            shareMinor: distributed[i],
            inputValue: participants[i].shares,
          ),
      ],
      remainingMinor: 0,
      isValid: true,
    );
  }

  static SplitResult _allocateAdjustment(
    int totalMinor,
    List<SplitParticipantInput> participants,
  ) {
    if (participants.isEmpty) {
      return SplitResult(
        allocations: const [],
        remainingMinor: totalMinor,
        isValid: false,
        error: 'At least one participant is required.',
      );
    }

    final adjustments = participants
        .map((p) => p.adjustmentMinor ?? 0)
        .toList();
    final adjustmentSum = adjustments.fold<BigInt>(
      BigInt.zero,
      (a, b) => a + BigInt.from(b),
    );
    final baseTotal = _toSafeInt(
      BigInt.from(totalMinor) - adjustmentSum,
      'Adjusted base total',
    );

    if (baseTotal < 0) {
      return SplitResult(
        allocations: [
          for (var i = 0; i < participants.length; i++)
            SplitAllocation(
              personId: participants[i].personId,
              shareMinor: adjustments[i],
              inputValue: participants[i].adjustmentMinor,
            ),
        ],
        remainingMinor: baseTotal,
        isValid: false,
        error: 'Adjustments exceed total amount.',
      );
    }

    final equalParts = distributeByWeights(
      baseTotal,
      List<int>.filled(participants.length, 1),
    );
    final allocations = <SplitAllocation>[];
    var hasNegativeShare = false;

    for (var i = 0; i < participants.length; i++) {
      final finalShare = _toSafeInt(
        BigInt.from(equalParts[i]) + BigInt.from(adjustments[i]),
        'Adjusted share',
      );
      if (finalShare < 0) {
        hasNegativeShare = true;
      }
      allocations.add(
        SplitAllocation(
          personId: participants[i].personId,
          shareMinor: finalShare,
          inputValue: participants[i].adjustmentMinor,
        ),
      );
    }

    if (hasNegativeShare) {
      return SplitResult(
        allocations: allocations,
        remainingMinor: 0,
        isValid: false,
        error: 'Adjusted share cannot be negative.',
      );
    }

    return SplitResult(
      allocations: allocations,
      remainingMinor: 0,
      isValid: true,
    );
  }
}
