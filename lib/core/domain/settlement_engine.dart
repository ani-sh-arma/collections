import 'dart:math' as math;

import 'package:equatable/equatable.dart';

import 'exceptions.dart';
import 'split_engine.dart';

/// A directed debt transfer from [fromPersonId] to [toPersonId].
class DebtTransfer extends Equatable {
  final String fromPersonId;
  final String toPersonId;
  final int amountMinor;

  const DebtTransfer({
    required this.fromPersonId,
    required this.toPersonId,
    required this.amountMinor,
  });

  @override
  List<Object?> get props => [fromPersonId, toPersonId, amountMinor];
}

/// Net balance for a person across a ledger (`> 0` = owed to them, `< 0` = owes).
class PersonBalance extends Equatable {
  final String personId;
  final int netMinor;

  const PersonBalance({
    required this.personId,
    required this.netMinor,
  });

  @override
  List<Object?> get props => [personId, netMinor];
}

/// An expense entry containing who paid and who owed.
class SettlementLedgerEntry extends Equatable {
  final Map<String, int> paidMinor;
  final Map<String, int> owedMinor;

  const SettlementLedgerEntry({
    required this.paidMinor,
    required this.owedMinor,
  });

  @override
  List<Object?> get props => [paidMinor, owedMinor];
}

/// A recorded direct settlement payment from [fromPersonId] to [toPersonId].
class SettlementRecordInput extends Equatable {
  final String fromPersonId;
  final String toPersonId;
  final int amountMinor;

  const SettlementRecordInput({
    required this.fromPersonId,
    required this.toPersonId,
    required this.amountMinor,
  });

  @override
  List<Object?> get props => [fromPersonId, toPersonId, amountMinor];
}

/// Debt balance aggregation, pairwise attribution, and minimum-transfer
/// simplification engine.
class SettlementEngine {
  const SettlementEngine._();

  static const int _dpParticipantLimit = 14;

  /// Computes net balances for all participants across [entries] and
  /// [settlements], sorted descending by `netMinor` and ascending by `personId`.
  static List<PersonBalance> computeNetBalances(
    List<SettlementLedgerEntry> entries, [
    List<SettlementRecordInput> settlements = const [],
  ]) {
    final balances = <String, int>{};

    for (final entry in entries) {
      for (final p in entry.paidMinor.entries) {
        if (p.value < 0) {
          throw const DomainValidationException(
            'Paid amounts cannot be negative.',
          );
        }
        balances[p.key] = (balances[p.key] ?? 0) + p.value;
      }
      for (final o in entry.owedMinor.entries) {
        if (o.value < 0) {
          throw const DomainValidationException(
            'Owed amounts cannot be negative.',
          );
        }
        balances[o.key] = (balances[o.key] ?? 0) - o.value;
      }
    }

    for (final s in settlements) {
      if (s.amountMinor < 0) {
        throw const DomainValidationException(
          'Settlement amounts cannot be negative.',
        );
      }
      balances[s.fromPersonId] =
          (balances[s.fromPersonId] ?? 0) + s.amountMinor;
      balances[s.toPersonId] = (balances[s.toPersonId] ?? 0) - s.amountMinor;
    }

    final result = balances.entries
        .map((e) => PersonBalance(personId: e.key, netMinor: e.value))
        .toList()
      ..sort((a, b) {
        final cmp = b.netMinor.compareTo(a.netMinor);
        return cmp != 0 ? cmp : a.personId.compareTo(b.personId);
      });
    return result;
  }

  /// Simplifies [netBalances] into minimum debt transfers.
  ///
  /// Uses exact bitmask DP when there are at most 14 non-zero participants to
  /// maximize disjoint zero-sum subsets (canceling closed loops first), and
  /// greedy largest-debtor-to-largest-creditor matching within each subset (or
  /// across all participants when `N > 14`).
  static List<DebtTransfer> simplify(Map<String, int> netBalances) {
    final nonZero = netBalances.entries.where((e) => e.value != 0).toList()
      ..sort((a, b) => a.key.compareTo(b.key));

    final totalSum = nonZero.fold<int>(0, (acc, e) => acc + e.value);
    if (totalSum != 0) {
      throw DomainValidationException(
        'Net balances must sum to zero (got $totalSum).',
      );
    }

    final n = nonZero.length;
    if (n == 0) {
      return const [];
    }

    if (n > _dpParticipantLimit) {
      return _greedyMatch([
        for (final e in nonZero) (id: e.key, net: e.value),
      ]);
    }

    final fullMask = (1 << n) - 1;
    final subsetSum = List<int>.filled(1 << n, 0);
    for (var mask = 1; mask <= fullMask; mask++) {
      final lsb = mask & -mask;
      final bitIndex = lsb.bitLength - 1;
      subsetSum[mask] = subsetSum[mask ^ lsb] + nonZero[bitIndex].value;
    }

    final dp = List<int>.filled(1 << n, 0);
    final choice = List<int>.filled(1 << n, 0);

    for (var mask = 1; mask <= fullMask; mask++) {
      if (subsetSum[mask] != 0) {
        continue;
      }
      final lsb = mask & -mask;
      final rest = mask ^ lsb;
      var best = 1;
      var bestSub = mask;

      var subRest = rest;
      while (true) {
        final sub = subRest | lsb;
        if (sub != mask && subsetSum[sub] == 0) {
          final rem = mask ^ sub;
          if (dp[rem] > 0) {
            final cand = 1 + dp[rem];
            if (cand > best) {
              best = cand;
              bestSub = sub;
            }
          }
        }
        if (subRest == 0) {
          break;
        }
        subRest = (subRest - 1) & rest;
      }

      dp[mask] = best;
      choice[mask] = bestSub;
    }

    final transfers = <DebtTransfer>[];
    var remainingMask = fullMask;
    while (remainingMask != 0) {
      final sub = choice[remainingMask];
      final group = <({String id, int net})>[];
      for (var i = 0; i < n; i++) {
        if ((sub & (1 << i)) != 0) {
          group.add((id: nonZero[i].key, net: nonZero[i].value));
        }
      }
      transfers.addAll(_greedyMatch(group));
      remainingMask ^= sub;
    }

    return transfers;
  }

  /// Computes direct pairwise transfers by attributing each entry's owed shares
  /// proportionally across that entry's payers, netting bidirectional edges,
  /// and subtracting recorded [settlements].
  static List<DebtTransfer> directPairwise(
    List<SettlementLedgerEntry> entries, [
    List<SettlementRecordInput> settlements = const [],
  ]) {
    // Key is ordered pair (a, b) with a < b; value > 0 means a owes b,
    // value < 0 means b owes a.
    final pairwiseNet = <(String, String), int>{};

    void addDebt(String fromId, String toId, int amount) {
      if (fromId == toId || amount == 0) {
        return;
      }
      if (fromId.compareTo(toId) < 0) {
        final key = (fromId, toId);
        pairwiseNet[key] = (pairwiseNet[key] ?? 0) + amount;
      } else {
        final key = (toId, fromId);
        pairwiseNet[key] = (pairwiseNet[key] ?? 0) - amount;
      }
    }

    for (final entry in entries) {
      for (final p in entry.paidMinor.entries) {
        if (p.value < 0) {
          throw const DomainValidationException(
            'Paid amounts cannot be negative.',
          );
        }
      }
      for (final o in entry.owedMinor.entries) {
        if (o.value < 0) {
          throw const DomainValidationException(
            'Owed amounts cannot be negative.',
          );
        }
      }

      final payers = entry.paidMinor.entries.where((e) => e.value > 0).toList()
        ..sort((a, b) => a.key.compareTo(b.key));
      if (payers.isEmpty) {
        continue;
      }

      final payerWeights = payers.map((p) => p.value).toList();
      final debtors = entry.owedMinor.entries.where((e) => e.value > 0).toList()
        ..sort((a, b) => a.key.compareTo(b.key));

      for (final debtor in debtors) {
        final shares = SplitEngine.distributeByWeights(
          debtor.value,
          payerWeights,
        );
        for (var i = 0; i < payers.length; i++) {
          addDebt(debtor.key, payers[i].key, shares[i]);
        }
      }
    }

    for (final s in settlements) {
      if (s.amountMinor < 0) {
        throw const DomainValidationException(
          'Settlement amounts cannot be negative.',
        );
      }
      // `fromPersonId` paying `toPersonId` reduces what `fromPersonId` owes
      // `toPersonId`.
      addDebt(s.toPersonId, s.fromPersonId, s.amountMinor);
    }

    final transfers = <DebtTransfer>[];
    for (final entry in pairwiseNet.entries) {
      final amount = entry.value;
      if (amount > 0) {
        transfers.add(
          DebtTransfer(
            fromPersonId: entry.key.$1,
            toPersonId: entry.key.$2,
            amountMinor: amount,
          ),
        );
      } else if (amount < 0) {
        transfers.add(
          DebtTransfer(
            fromPersonId: entry.key.$2,
            toPersonId: entry.key.$1,
            amountMinor: -amount,
          ),
        );
      }
    }

    transfers.sort((a, b) {
      final fromCmp = a.fromPersonId.compareTo(b.fromPersonId);
      return fromCmp != 0 ? fromCmp : a.toPersonId.compareTo(b.toPersonId);
    });
    return transfers;
  }

  static List<DebtTransfer> _greedyMatch(List<({String id, int net})> group) {
    final creditors = <({String id, int amount})>[];
    final debtors = <({String id, int amount})>[];

    for (final member in group) {
      if (member.net > 0) {
        creditors.add((id: member.id, amount: member.net));
      } else if (member.net < 0) {
        debtors.add((id: member.id, amount: -member.net));
      }
    }

    final transfers = <DebtTransfer>[];
    while (creditors.isNotEmpty && debtors.isNotEmpty) {
      creditors.sort(_compareParty);
      debtors.sort(_compareParty);

      final creditor = creditors.first;
      final debtor = debtors.first;
      final transferAmount = math.min(creditor.amount, debtor.amount);

      transfers.add(
        DebtTransfer(
          fromPersonId: debtor.id,
          toPersonId: creditor.id,
          amountMinor: transferAmount,
        ),
      );

      final remCreditor = creditor.amount - transferAmount;
      final remDebtor = debtor.amount - transferAmount;

      if (remCreditor == 0) {
        creditors.removeAt(0);
      } else {
        creditors[0] = (id: creditor.id, amount: remCreditor);
      }

      if (remDebtor == 0) {
        debtors.removeAt(0);
      } else {
        debtors[0] = (id: debtor.id, amount: remDebtor);
      }
    }

    return transfers;
  }

  static int _compareParty(
    ({String id, int amount}) a,
    ({String id, int amount}) b,
  ) {
    final amountCmp = b.amount.compareTo(a.amount);
    return amountCmp != 0 ? amountCmp : a.id.compareTo(b.id);
  }
}
