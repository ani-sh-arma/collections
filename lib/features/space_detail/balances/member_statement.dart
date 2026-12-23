import 'dart:math' as math;

import 'package:collections/core/database/seed.dart' as seed show selfPersonId;
import 'package:collections/core/domain/domain.dart';
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/repositories/settlement_repository.dart';
import 'package:collections/features/common/date_labels.dart';
import 'package:collections/features/common/enum_labels.dart';
import 'package:collections/features/common/self_display_name.dart';
import 'package:equatable/equatable.dart';

import 'expense_comparison.dart';

const String uncategorizedStatementKey = '__uncategorized__';
const String defaultExportSenderLabel = 'Organizer';
const String _uncategorizedLabel = 'Uncategorized';
const String _defaultCategoryColorKey = 'slate';
const String _defaultCategoryIconKey = 'category';

/// Resolves a person's display name for exported reports, substituting
/// [defaultExportSenderLabel] (`'Organizer'`) when the self user has not set
/// a custom name yet so shared statements never read `"You pays Rahul"`.
String resolveExportPersonName(
  String personId, {
  required Map<String, Person> peopleById,
  String selfPersonId = seed.selfPersonId,
  Person? fallbackPerson,
}) {
  final resolved = resolvePersonDisplayName(
    personId,
    peopleById: peopleById,
    selfPersonId: selfPersonId,
    fallbackPerson: fallbackPerson,
  );
  if (personId == selfPersonId && isDefaultSelfName(resolved)) {
    return defaultExportSenderLabel;
  }
  return resolved;
}

/// A single trip expense or IOU evaluated from one target member's perspective.
class MemberStatementExpenseLine extends Equatable {
  final LedgerTransaction transaction;
  final Category? category;
  final int expenseTotalMinor;
  final int memberShareMinor;
  final int memberPaidMinor;
  final int netImpactMinor;
  final int participantCount;
  final bool isCommonEqual;
  final Map<String, int> paidByPerson;
  final Map<String, int> sharesByPerson;

  MemberStatementExpenseLine({
    required this.transaction,
    this.category,
    required this.expenseTotalMinor,
    required this.memberShareMinor,
    required this.memberPaidMinor,
    required this.netImpactMinor,
    required this.participantCount,
    required this.isCommonEqual,
    required Map<String, int> paidByPerson,
    required Map<String, int> sharesByPerson,
  }) : paidByPerson = Map<String, int>.unmodifiable(paidByPerson),
       sharesByPerson = Map<String, int>.unmodifiable(sharesByPerson);

  bool get isIncluded => memberShareMinor > 0;
  bool get memberPaidAny => memberPaidMinor > 0;
  bool get isRelevantToMember => isIncluded || memberPaidAny;

  double get shareRatio =>
      expenseTotalMinor <= 0
          ? 0.0
          : (memberShareMinor / expenseTotalMinor).clamp(0.0, 1.0);

  int get sharePercentRounded => (shareRatio * 100).round();

  @override
  List<Object?> get props => [
    transaction,
    category,
    expenseTotalMinor,
    memberShareMinor,
    memberPaidMinor,
    netImpactMinor,
    participantCount,
    isCommonEqual,
    paidByPerson,
    sharesByPerson,
  ];
}

/// Aggregated share for a single category inside a member's statement.
class MemberStatementCategorySlice extends Equatable {
  final String categoryKey;
  final String label;
  final String colorKey;
  final String iconKey;
  final int shareMinor;
  final int expenseCount;
  final double ratio;

  const MemberStatementCategorySlice({
    required this.categoryKey,
    required this.label,
    required this.colorKey,
    required this.iconKey,
    required this.shareMinor,
    required this.expenseCount,
    required this.ratio,
  });

  @override
  List<Object?> get props => [
    categoryKey,
    label,
    colorKey,
    iconKey,
    shareMinor,
    expenseCount,
    ratio,
  ];
}

/// Per-member summary row shown alongside the target member for comparison.
class MemberStatementPeer extends Equatable {
  final String personId;
  final String name;
  final String avatarColorKey;
  final bool isTargetMember;
  final int paidMinor;
  final int shareMinor;
  final int settlementsPaidMinor;
  final int settlementsReceivedMinor;
  final int netBalanceMinor;

  const MemberStatementPeer({
    required this.personId,
    required this.name,
    required this.avatarColorKey,
    required this.isTargetMember,
    required this.paidMinor,
    required this.shareMinor,
    required this.settlementsPaidMinor,
    required this.settlementsReceivedMinor,
    required this.netBalanceMinor,
  });

  @override
  List<Object?> get props => [
    personId,
    name,
    avatarColorKey,
    isTargetMember,
    paidMinor,
    shareMinor,
    settlementsPaidMinor,
    settlementsReceivedMinor,
    netBalanceMinor,
  ];
}

/// A settlement transfer involving the target member, oriented with metadata.
class MemberStatementTransfer extends Equatable {
  final DebtTransfer transfer;
  final String counterpartyId;
  final String counterpartyName;
  final String? counterpartyUpiId;
  final bool isOutgoing;

  const MemberStatementTransfer({
    required this.transfer,
    required this.counterpartyId,
    required this.counterpartyName,
    this.counterpartyUpiId,
    required this.isOutgoing,
  });

  int get amountMinor => transfer.amountMinor;

  @override
  List<Object?> get props => [
    transfer,
    counterpartyId,
    counterpartyName,
    counterpartyUpiId,
    isOutgoing,
  ];
}

/// Complete, reconciled settlement statement for a single [member] in a [space].
class MemberStatement extends Equatable {
  final Space space;
  final Person member;
  final int? earliestExpenseMs;
  final int? latestExpenseMs;

  final int tripTotalExpenseMinor;
  final int tripExpenseCount;
  final int memberPaidMinor;
  final int otherMembersPaidMinor;
  final int memberShareMinor;
  final int otherMembersShareMinor;
  final int settlementsPaidMinor;
  final int settlementsReceivedMinor;
  final int netBalanceMinor;
  final int unsplitSelfExpenseMinor;

  final int commonShareMinor;
  final int varyingShareMinor;
  final int includedExpenseCount;
  final int excludedExpenseCount;
  final int excludedTripTotalMinor;

  final List<MemberStatementExpenseLine> allExpenseLines;
  final List<MemberStatementExpenseLine> includedExpenseLines;
  final List<MemberStatementExpenseLine> excludedOnlyExpenseLines;
  final List<MemberStatementCategorySlice> categorySlices;
  final List<MemberStatementPeer> peers;
  final List<MemberStatementTransfer> finalTransfers;
  final List<MemberStatementTransfer> directTransfers;
  final List<Settlement> memberSettlements;
  final ExpenseComparisonResult comparison;

  MemberStatement({
    required this.space,
    required this.member,
    this.earliestExpenseMs,
    this.latestExpenseMs,
    required this.tripTotalExpenseMinor,
    required this.tripExpenseCount,
    required this.memberPaidMinor,
    required this.otherMembersPaidMinor,
    required this.memberShareMinor,
    required this.otherMembersShareMinor,
    required this.settlementsPaidMinor,
    required this.settlementsReceivedMinor,
    required this.netBalanceMinor,
    required this.unsplitSelfExpenseMinor,
    required this.commonShareMinor,
    required this.varyingShareMinor,
    required this.includedExpenseCount,
    required this.excludedExpenseCount,
    required this.excludedTripTotalMinor,
    required List<MemberStatementExpenseLine> allExpenseLines,
    required List<MemberStatementExpenseLine> includedExpenseLines,
    required List<MemberStatementExpenseLine> excludedOnlyExpenseLines,
    required List<MemberStatementCategorySlice> categorySlices,
    required List<MemberStatementPeer> peers,
    required List<MemberStatementTransfer> finalTransfers,
    required List<MemberStatementTransfer> directTransfers,
    required List<Settlement> memberSettlements,
    required this.comparison,
  }) : allExpenseLines = List<MemberStatementExpenseLine>.unmodifiable(
         allExpenseLines,
       ),
       includedExpenseLines = List<MemberStatementExpenseLine>.unmodifiable(
         includedExpenseLines,
       ),
       excludedOnlyExpenseLines = List<MemberStatementExpenseLine>.unmodifiable(
         excludedOnlyExpenseLines,
       ),
       categorySlices = List<MemberStatementCategorySlice>.unmodifiable(
         categorySlices,
       ),
       peers = List<MemberStatementPeer>.unmodifiable(peers),
       finalTransfers = List<MemberStatementTransfer>.unmodifiable(
         finalTransfers,
       ),
       directTransfers = List<MemberStatementTransfer>.unmodifiable(
         directTransfers,
       ),
       memberSettlements = List<Settlement>.unmodifiable(memberSettlements);

  int get netSettlementAdjustmentMinor =>
      settlementsPaidMinor - settlementsReceivedMinor;

  int get balanceEquationResultMinor =>
      memberPaidMinor - memberShareMinor + netSettlementAdjustmentMinor;

  bool get isEquationReconciled =>
      balanceEquationResultMinor == netBalanceMinor;

  bool get isSettled => netBalanceMinor == 0 && finalTransfers.isEmpty;
  bool get memberOwes => netBalanceMinor < 0;
  bool get memberGetsBack => netBalanceMinor > 0;

  double get memberShareOfTripRatio =>
      tripTotalExpenseMinor <= 0
          ? 0.0
          : (memberShareMinor / tripTotalExpenseMinor).clamp(0.0, 1.0);

  double get memberPaidOfTripRatio =>
      tripTotalExpenseMinor <= 0
          ? 0.0
          : (memberPaidMinor / tripTotalExpenseMinor).clamp(0.0, 1.0);

  @override
  List<Object?> get props => [
    space,
    member,
    earliestExpenseMs,
    latestExpenseMs,
    tripTotalExpenseMinor,
    tripExpenseCount,
    memberPaidMinor,
    otherMembersPaidMinor,
    memberShareMinor,
    otherMembersShareMinor,
    settlementsPaidMinor,
    settlementsReceivedMinor,
    netBalanceMinor,
    unsplitSelfExpenseMinor,
    commonShareMinor,
    varyingShareMinor,
    includedExpenseCount,
    excludedExpenseCount,
    excludedTripTotalMinor,
    allExpenseLines,
    includedExpenseLines,
    excludedOnlyExpenseLines,
    categorySlices,
    peers,
    finalTransfers,
    directTransfers,
    memberSettlements,
    comparison,
  ];
}

bool _isStatementExpenseTx(LedgerTransaction tx) =>
    !tx.sync.isDeleted &&
    (tx.type == TransactionType.expense || tx.type == TransactionType.iou);

String _displayNameOf(
  String personId, {
  required Map<String, Person> peopleById,
  required String selfPersonId,
}) {
  final name = peopleById[personId]?.name;
  if (name != null && name.isNotEmpty) return name;
  return personId == selfPersonId ? 'You' : 'Member';
}

String? _cleanUpi(String? raw) {
  final trimmed = raw?.trim() ?? '';
  return trimmed.isEmpty ? null : trimmed;
}

/// Computes an exact, reconciled [MemberStatement] for [member] inside [space].
///
/// Mirrors [DriftSettlementRepository]'s ledger inclusion rules so that
/// `memberPaidMinor - memberShareMinor + settlementsPaidMinor - settlementsReceivedMinor == netBalanceMinor`
/// holds with zero discrepancy:
/// - Skips deleted transactions, `income`, `poolIn`, and `poolOut`.
/// - For `SplitMode.none` with positive payments, treats each payer's payment
///   as their own share (`shares = paid`), preserving `paid - share == 0`.
/// - For split transactions (`SplitMode != none`), requires both positive
///   payments and positive splits to mirror the settlement ledger.
MemberStatement computeMemberStatement({
  required Space space,
  required Person member,
  required List<TransactionWithDetails> transactions,
  required SpaceBalanceDetails balanceDetails,
  required Map<String, Person> peopleById,
  List<Person> spaceMembers = const [],
  Map<String, Category> categoriesById = const {},
  List<DebtTransfer>? simplifiedTransfers,
  List<DebtTransfer>? directTransfers,
  String selfPersonId = seed.selfPersonId,
}) {
  final resolvedPeople = <String, Person>{
    ...peopleById,
    for (final p in spaceMembers) p.id: p,
    member.id: peopleById[member.id] ?? member,
  };

  String nameOf(String personId) => _displayNameOf(
    personId,
    peopleById: resolvedPeople,
    selfPersonId: selfPersonId,
  );

  // Normalize transactions so computeExpenseComparison agrees on soft-deleted
  // filtering and SplitMode.none handling (even if corrupt rows carry splits).
  final normalizedForComparison = <TransactionWithDetails>[];
  final processedEntries =
      <
        ({
          LedgerTransaction tx,
          Map<String, int> paid,
          Map<String, int> shares,
          int expenseTotalMinor,
        })
      >[];

  final paidByPeer = <String, int>{};
  final shareByPeer = <String, int>{};
  var unsplitSelfExpenseMinor = 0;

  for (final details in transactions) {
    final tx = details.transaction;
    if (!_isStatementExpenseTx(tx)) continue;

    final paid = <String, int>{};
    for (final payment in details.payments) {
      if (payment.sync.isDeleted || payment.amountMinor <= 0) continue;
      paid[payment.personId] =
          (paid[payment.personId] ?? 0) + payment.amountMinor;
    }

    final rawShares = <String, int>{};
    for (final split in details.splits) {
      if (split.sync.isDeleted || split.shareMinor <= 0) continue;
      rawShares[split.personId] =
          (rawShares[split.personId] ?? 0) + split.shareMinor;
    }

    final Map<String, int> shares;
    if (tx.splitMode == SplitMode.none) {
      if (tx.type != TransactionType.expense || paid.isEmpty) continue;
      shares = Map<String, int>.from(paid);
      unsplitSelfExpenseMinor += paid[member.id] ?? 0;
      normalizedForComparison.add(
        TransactionWithDetails(
          transaction: tx,
          payments: [
            for (final p in details.payments)
              if (!p.sync.isDeleted && p.amountMinor > 0) p,
          ],
          splits: const [],
        ),
      );
    } else if (paid.isEmpty || rawShares.isEmpty) {
      // Matches DriftSettlementRepository: split transactions without both
      // payments and splits do not enter the settlement ledger.
      continue;
    } else {
      shares = rawShares;
      normalizedForComparison.add(
        TransactionWithDetails(
          transaction: tx,
          payments: [
            for (final p in details.payments)
              if (!p.sync.isDeleted && p.amountMinor > 0) p,
          ],
          splits: [
            for (final s in details.splits)
              if (!s.sync.isDeleted && s.shareMinor > 0) s,
          ],
        ),
      );
    }

    final positiveShareSum = shares.values.fold<int>(0, (sum, v) => sum + v);
    final expenseTotalMinor =
        positiveShareSum > 0 ? positiveShareSum : tx.amountMinor;

    for (final entry in paid.entries) {
      paidByPeer[entry.key] = (paidByPeer[entry.key] ?? 0) + entry.value;
    }
    for (final entry in shares.entries) {
      shareByPeer[entry.key] = (shareByPeer[entry.key] ?? 0) + entry.value;
    }

    processedEntries.add((
      tx: tx,
      paid: paid,
      shares: shares,
      expenseTotalMinor: expenseTotalMinor,
    ));
  }

  final comparison = computeExpenseComparison(
    normalizedForComparison,
    peopleById: resolvedPeople,
    spaceMembers: spaceMembers,
    selfPersonId: selfPersonId,
  );
  final commonTxIds = <String>{
    for (final item in comparison.commonExpenses) item.transaction.id,
  };

  // Build per-expense lines and aggregate trip/member/category totals.
  final allLines = <MemberStatementExpenseLine>[];
  var tripTotalExpenseMinor = 0;
  var memberPaidMinor = 0;
  var memberShareMinor = 0;
  var commonShareMinor = 0;
  var varyingShareMinor = 0;
  int? earliestExpenseMs;
  int? latestExpenseMs;

  final categoryTotals =
      <
        String,
        ({
          String label,
          String colorKey,
          String iconKey,
          int shareMinor,
          int expenseCount,
        })
      >{};

  for (final entry in processedEntries) {
    final tx = entry.tx;
    final txId = tx.id;
    final catId = tx.categoryId?.trim();
    final category =
        (catId != null && catId.isNotEmpty) ? categoriesById[catId] : null;

    final txMemberPaid = entry.paid[member.id] ?? 0;
    final txMemberShare = entry.shares[member.id] ?? 0;
    final isCommon = commonTxIds.contains(txId);

    tripTotalExpenseMinor += entry.expenseTotalMinor;
    memberPaidMinor += txMemberPaid;
    memberShareMinor += txMemberShare;

    if (isCommon) {
      commonShareMinor += txMemberShare;
    } else {
      varyingShareMinor += txMemberShare;
    }

    if (earliestExpenseMs == null || tx.occurredAtMs < earliestExpenseMs) {
      earliestExpenseMs = tx.occurredAtMs;
    }
    if (latestExpenseMs == null || tx.occurredAtMs > latestExpenseMs) {
      latestExpenseMs = tx.occurredAtMs;
    }

    if (txMemberShare > 0) {
      final key = category != null ? category.id : uncategorizedStatementKey;
      final label =
          (category != null && category.name.trim().isNotEmpty)
              ? category.name.trim()
              : _uncategorizedLabel;
      final colorKey =
          (category != null && category.colorKey.trim().isNotEmpty)
              ? category.colorKey.trim()
              : _defaultCategoryColorKey;
      final iconKey =
          (category != null && category.iconKey.trim().isNotEmpty)
              ? category.iconKey.trim()
              : _defaultCategoryIconKey;
      final prev = categoryTotals[key];
      categoryTotals[key] = (
        label: label,
        colorKey: colorKey,
        iconKey: iconKey,
        shareMinor: (prev?.shareMinor ?? 0) + txMemberShare,
        expenseCount: (prev?.expenseCount ?? 0) + 1,
      );
    }

    allLines.add(
      MemberStatementExpenseLine(
        transaction: tx,
        category: category,
        expenseTotalMinor: entry.expenseTotalMinor,
        memberShareMinor: txMemberShare,
        memberPaidMinor: txMemberPaid,
        netImpactMinor: txMemberPaid - txMemberShare,
        participantCount: entry.shares.length,
        isCommonEqual: isCommon,
        paidByPerson: entry.paid,
        sharesByPerson: entry.shares,
      ),
    );
  }

  // Sort newest first, tie-break tx.id ASC.
  allLines.sort((a, b) {
    final dateCmp = b.transaction.occurredAtMs.compareTo(
      a.transaction.occurredAtMs,
    );
    if (dateCmp != 0) return dateCmp;
    return a.transaction.id.compareTo(b.transaction.id);
  });

  final includedLines = <MemberStatementExpenseLine>[];
  final excludedOnlyLines = <MemberStatementExpenseLine>[];
  var excludedTripTotalMinor = 0;

  for (final line in allLines) {
    if (line.isRelevantToMember) {
      includedLines.add(line);
    } else {
      excludedOnlyLines.add(line);
      excludedTripTotalMinor += line.expenseTotalMinor;
    }
  }

  // Category slices sorted shareMinor DESC, label ASC.
  final categorySlices = [
    for (final entry in categoryTotals.entries)
      MemberStatementCategorySlice(
        categoryKey: entry.key,
        label: entry.value.label,
        colorKey: entry.value.colorKey,
        iconKey: entry.value.iconKey,
        shareMinor: entry.value.shareMinor,
        expenseCount: entry.value.expenseCount,
        ratio:
            memberShareMinor <= 0
                ? 0.0
                : (entry.value.shareMinor / memberShareMinor).clamp(0.0, 1.0),
      ),
  ]..sort((a, b) {
    final shareCmp = b.shareMinor.compareTo(a.shareMinor);
    if (shareCmp != 0) return shareCmp;
    final labelCmp = a.label.toLowerCase().compareTo(b.label.toLowerCase());
    if (labelCmp != 0) return labelCmp;
    return a.categoryKey.compareTo(b.categoryKey);
  });

  // Settlements aggregation (ignore soft-deleted settlements).
  final activeSettlements = [
    for (final s in balanceDetails.settlements)
      if (!s.sync.isDeleted) s,
  ];
  final settlementsPaidByPeer = <String, int>{};
  final settlementsReceivedByPeer = <String, int>{};
  final memberSettlements = <Settlement>[];

  for (final s in activeSettlements) {
    if (s.amountMinor <= 0) continue;
    settlementsPaidByPeer[s.fromPersonId] =
        (settlementsPaidByPeer[s.fromPersonId] ?? 0) + s.amountMinor;
    settlementsReceivedByPeer[s.toPersonId] =
        (settlementsReceivedByPeer[s.toPersonId] ?? 0) + s.amountMinor;
    if (s.fromPersonId == member.id || s.toPersonId == member.id) {
      memberSettlements.add(s);
    }
  }

  memberSettlements.sort((a, b) {
    final dateCmp = b.settledAtMs.compareTo(a.settledAtMs);
    if (dateCmp != 0) return dateCmp;
    return a.id.compareTo(b.id);
  });

  final balanceMap = <String, int>{
    for (final b in balanceDetails.balances) b.personId: b.netMinor,
  };

  final peerIds = <String>{
    for (final p in spaceMembers) p.id,
    ...paidByPeer.keys,
    ...shareByPeer.keys,
    ...settlementsPaidByPeer.keys,
    ...settlementsReceivedByPeer.keys,
    ...balanceMap.keys,
  };

  final peers = [
    for (final id in peerIds)
      MemberStatementPeer(
        personId: id,
        name: nameOf(id),
        avatarColorKey: resolvedPeople[id]?.avatarColorKey ?? '',
        isTargetMember: id == member.id,
        paidMinor: paidByPeer[id] ?? 0,
        shareMinor: shareByPeer[id] ?? 0,
        settlementsPaidMinor: settlementsPaidByPeer[id] ?? 0,
        settlementsReceivedMinor: settlementsReceivedByPeer[id] ?? 0,
        netBalanceMinor:
            balanceMap[id] ??
            ((paidByPeer[id] ?? 0) -
                (shareByPeer[id] ?? 0) +
                (settlementsPaidByPeer[id] ?? 0) -
                (settlementsReceivedByPeer[id] ?? 0)),
      ),
  ]..sort((a, b) {
    final shareCmp = b.shareMinor.compareTo(a.shareMinor);
    if (shareCmp != 0) return shareCmp;
    final paidCmp = b.paidMinor.compareTo(a.paidMinor);
    if (paidCmp != 0) return paidCmp;
    final nameCmp = a.name.toLowerCase().compareTo(b.name.toLowerCase());
    if (nameCmp != 0) return nameCmp;
    return a.personId.compareTo(b.personId);
  });

  final memberSettlementsPaid = settlementsPaidByPeer[member.id] ?? 0;
  final memberSettlementsReceived = settlementsReceivedByPeer[member.id] ?? 0;
  final memberNetBalance =
      balanceMap[member.id] ??
      (memberPaidMinor -
          memberShareMinor +
          memberSettlementsPaid -
          memberSettlementsReceived);

  // Resolve transfers involving target member.
  final resolvedSimplified =
      simplifiedTransfers ?? SettlementEngine.simplify(balanceMap);
  final resolvedDirect =
      directTransfers ??
      [for (final b in balanceDetails.directBreakdowns) b.transfer];

  List<MemberStatementTransfer> mapMemberTransfers(
    List<DebtTransfer> transfers,
  ) {
    final mapped = <MemberStatementTransfer>[];
    for (final t in transfers) {
      if (t.amountMinor <= 0 || t.fromPersonId == t.toPersonId) continue;
      final bool isOutgoing;
      final String counterpartyId;
      if (t.fromPersonId == member.id) {
        isOutgoing = true;
        counterpartyId = t.toPersonId;
      } else if (t.toPersonId == member.id) {
        isOutgoing = false;
        counterpartyId = t.fromPersonId;
      } else {
        continue;
      }
      mapped.add(
        MemberStatementTransfer(
          transfer: t,
          counterpartyId: counterpartyId,
          counterpartyName: nameOf(counterpartyId),
          counterpartyUpiId: _cleanUpi(resolvedPeople[counterpartyId]?.upiId),
          isOutgoing: isOutgoing,
        ),
      );
    }
    mapped.sort((a, b) {
      if (a.isOutgoing != b.isOutgoing) {
        return a.isOutgoing ? -1 : 1;
      }
      final amountCmp = b.amountMinor.compareTo(a.amountMinor);
      if (amountCmp != 0) return amountCmp;
      final nameCmp = a.counterpartyName.toLowerCase().compareTo(
        b.counterpartyName.toLowerCase(),
      );
      if (nameCmp != 0) return nameCmp;
      return a.counterpartyId.compareTo(b.counterpartyId);
    });
    return mapped;
  }

  return MemberStatement(
    space: space,
    member: member,
    earliestExpenseMs: earliestExpenseMs,
    latestExpenseMs: latestExpenseMs,
    tripTotalExpenseMinor: tripTotalExpenseMinor,
    tripExpenseCount: allLines.length,
    memberPaidMinor: memberPaidMinor,
    otherMembersPaidMinor: math.max(0, tripTotalExpenseMinor - memberPaidMinor),
    memberShareMinor: memberShareMinor,
    otherMembersShareMinor: math.max(
      0,
      tripTotalExpenseMinor - memberShareMinor,
    ),
    settlementsPaidMinor: memberSettlementsPaid,
    settlementsReceivedMinor: memberSettlementsReceived,
    netBalanceMinor: memberNetBalance,
    unsplitSelfExpenseMinor: unsplitSelfExpenseMinor,
    commonShareMinor: commonShareMinor,
    varyingShareMinor: varyingShareMinor,
    includedExpenseCount: includedLines.length,
    excludedExpenseCount: excludedOnlyLines.length,
    excludedTripTotalMinor: excludedTripTotalMinor,
    allExpenseLines: allLines,
    includedExpenseLines: includedLines,
    excludedOnlyExpenseLines: excludedOnlyLines,
    categorySlices: categorySlices,
    peers: peers,
    finalTransfers: mapMemberTransfers(resolvedSimplified),
    directTransfers: mapMemberTransfers(resolvedDirect),
    memberSettlements: memberSettlements,
    comparison: comparison,
  );
}

String _formatExpenseCount(int count) =>
    count == 1 ? '1 expense' : '$count expenses';

String _formatSigned(int minor, String Function(int) fmt) {
  if (minor > 0) return '+${fmt(minor)}';
  if (minor < 0) return '−${fmt(-minor)}';
  return fmt(0);
}

String _resolveExportNameFromStatement(
  String personId, {
  required MemberStatement statement,
  required Map<String, Person> peopleById,
  required String selfPersonId,
  String? fallbackLabel,
}) {
  if (peopleById.containsKey(personId) || personId == statement.member.id) {
    return resolveExportPersonName(
      personId,
      peopleById: peopleById,
      selfPersonId: selfPersonId,
      fallbackPerson: personId == statement.member.id ? statement.member : null,
    );
  }
  var raw = fallbackLabel?.trim() ?? '';
  if (raw.isEmpty) {
    for (final peer in statement.peers) {
      if (peer.personId == personId && peer.name.trim().isNotEmpty) {
        raw = peer.name.trim();
        break;
      }
    }
  }
  if (personId == selfPersonId && isDefaultSelfName(raw)) {
    return defaultExportSenderLabel;
  }
  if (raw.isNotEmpty) return raw;
  return personId == selfPersonId ? defaultExportSenderLabel : 'Member';
}

String _formatTransferLine(
  MemberStatementTransfer transfer, {
  required MemberStatement statement,
  required Map<String, Person> peopleById,
  required String selfPersonId,
  required String Function(int) fmt,
}) {
  final memberName = _resolveExportNameFromStatement(
    statement.member.id,
    statement: statement,
    peopleById: peopleById,
    selfPersonId: selfPersonId,
  );
  final counterpartyName = _resolveExportNameFromStatement(
    transfer.counterpartyId,
    statement: statement,
    peopleById: peopleById,
    selfPersonId: selfPersonId,
    fallbackLabel: transfer.counterpartyName,
  );
  if (transfer.isOutgoing) {
    final upi = _cleanUpi(transfer.counterpartyUpiId);
    final upiSuffix = upi != null ? ' ($upi)' : '';
    return '$memberName pays $counterpartyName ${fmt(transfer.amountMinor)}$upiSuffix';
  }
  final memberUpi = _cleanUpi(statement.member.upiId);
  final upiSuffix = memberUpi != null ? ' ($memberUpi)' : '';
  return '$counterpartyName pays $memberName ${fmt(transfer.amountMinor)}$upiSuffix';
}

/// Formats a [MemberStatement] as a structured, WhatsApp-ready plain-text
/// settlement report using real member names from [peopleById].
String formatMemberStatementText(
  MemberStatement statement, {
  required Map<String, Person> peopleById,
  String selfPersonId = seed.selfPersonId,
  bool trimZeroDecimals = true,
}) {
  final currency = statement.space.currencyCode;
  String fmt(int minor) =>
      Money(minor, currency).format(trimZeroDecimals: trimZeroDecimals);

  String nameOf(String personId, {String? fallbackLabel}) =>
      _resolveExportNameFromStatement(
        personId,
        statement: statement,
        peopleById: peopleById,
        selfPersonId: selfPersonId,
        fallbackLabel: fallbackLabel,
      );

  final memberName = nameOf(statement.member.id);
  final lines = <String>[
    "${statement.space.title} — $memberName's Expense Statement",
  ];

  final earliest = statement.earliestExpenseMs;
  final latest = statement.latestExpenseMs;
  if (earliest != null && latest != null) {
    final start = formatShortDate(earliest);
    final end = formatShortDate(latest);
    lines.add(start == end ? start : '$start – $end');
  }

  // Final Settlement section.
  lines
    ..add('')
    ..add('Final Settlement');
  if (statement.isSettled) {
    lines.add('All settled — ${fmt(0)} to pay!');
  } else if (statement.finalTransfers.isNotEmpty) {
    lines.add(
      statement.finalTransfers.length == 1
          ? 'Final payment to settle:'
          : 'Final payments to settle:',
    );
    for (final transfer in statement.finalTransfers) {
      lines.add(
        '- ${_formatTransferLine(transfer, statement: statement, peopleById: peopleById, selfPersonId: selfPersonId, fmt: fmt)}',
      );
    }
  } else if (statement.memberOwes) {
    lines.add('$memberName owes ${fmt(-statement.netBalanceMinor)}');
  } else {
    lines.add('$memberName gets back ${fmt(statement.netBalanceMinor)}');
  }

  // Balance calculation section.
  final equationParts = <String>[
    '${fmt(statement.memberPaidMinor)} − ${fmt(statement.memberShareMinor)}',
  ];
  if (statement.settlementsPaidMinor > 0) {
    equationParts.add('+ ${fmt(statement.settlementsPaidMinor)}');
  }
  if (statement.settlementsReceivedMinor > 0) {
    equationParts.add('− ${fmt(statement.settlementsReceivedMinor)}');
  }
  final equation =
      '${equationParts.join(' ')} = ${_formatSigned(statement.balanceEquationResultMinor, fmt)}';

  lines
    ..add('')
    ..add('How this balance is calculated')
    ..add('Paid during trip: ${fmt(statement.memberPaidMinor)}')
    ..add(
      "$memberName's share of expenses: ${fmt(statement.memberShareMinor)} "
      '(Common: ${fmt(statement.commonShareMinor)} · Specific: ${fmt(statement.varyingShareMinor)})',
    );
  if (statement.settlementsPaidMinor > 0) {
    lines.add(
      'Already settled (paid): +${fmt(statement.settlementsPaidMinor)}',
    );
  }
  if (statement.settlementsReceivedMinor > 0) {
    lines.add(
      'Already settled (received): −${fmt(statement.settlementsReceivedMinor)}',
    );
  }

  final finalBalanceLabel =
      statement.memberOwes
          ? 'Owes ${fmt(-statement.netBalanceMinor)}'
          : statement.memberGetsBack
          ? 'Gets back ${fmt(statement.netBalanceMinor)}'
          : 'Settled (${fmt(0)})';
  lines.add('Final balance: $finalBalanceLabel ($equation)');

  // Trip overview section.
  lines
    ..add('')
    ..add("Trip overview (Everyone's spend vs share)")
    ..add(
      'Total trip expenses: ${fmt(statement.tripTotalExpenseMinor)} '
      '(${_formatExpenseCount(statement.tripExpenseCount)})',
    );
  for (final peer in statement.peers) {
    final peerStatus =
        peer.netBalanceMinor > 0
            ? 'gets back ${fmt(peer.netBalanceMinor)}'
            : peer.netBalanceMinor < 0
            ? 'owes ${fmt(-peer.netBalanceMinor)}'
            : 'settled';
    final peerName = nameOf(peer.personId, fallbackLabel: peer.name);
    lines.add(
      '- $peerName: paid ${fmt(peer.paidMinor)} · share ${fmt(peer.shareMinor)} ($peerStatus)',
    );
  }

  // Expense breakdown section.
  lines
    ..add('')
    ..add(
      'Complete expense breakdown (${_formatExpenseCount(statement.includedExpenseLines.length)})',
    );
  if (statement.includedExpenseLines.isEmpty) {
    lines.add('No expenses involving $memberName yet.');
  } else {
    for (final line in statement.includedExpenseLines) {
      final dateLabel = formatShortDate(line.transaction.occurredAtMs);
      final payers = line.paidByPerson.entries.toList()
        ..sort((a, b) => a.key.compareTo(b.key));
      final paidByText =
          payers.length == 1
              ? nameOf(payers.first.key)
              : payers.isEmpty
              ? '—'
              : payers.map((e) => '${nameOf(e.key)} ${fmt(e.value)}').join(', ');
      final impactText = _formatSigned(line.netImpactMinor, fmt);
      lines.add(
        '- $dateLabel · ${line.transaction.title} — ${fmt(line.expenseTotalMinor)} '
        '| Paid by $paidByText '
        "| $memberName's share: ${fmt(line.memberShareMinor)} (${line.sharePercentRounded}%) "
        '| Impact: $impactText',
      );
    }
  }
  if (statement.excludedExpenseCount > 0) {
    lines.add(
      'Excluded from ${statement.excludedExpenseCount} other trip '
      '${statement.excludedExpenseCount == 1 ? 'expense' : 'expenses'} '
      '(${fmt(statement.excludedTripTotalMinor)}) — ${fmt(0)} charged.',
    );
  }

  // Recorded settlements section.
  if (statement.memberSettlements.isNotEmpty) {
    lines
      ..add('')
      ..add('Recorded settlements');
    for (final s in statement.memberSettlements) {
      final dateLabel = formatShortDate(s.settledAtMs);
      final note = s.note?.trim() ?? '';
      final meta =
          note.isEmpty
              ? s.paymentMethod.label
              : '${s.paymentMethod.label}, $note';
      lines.add(
        '- $dateLabel · ${nameOf(s.fromPersonId)} paid ${nameOf(s.toPersonId)} '
        '${fmt(s.amountMinor)} ($meta)',
      );
    }
  }

  return lines.join('\n');
}

/// Formats a concise 2–3 line caption to accompany a shared statement image.
String formatMemberStatementCaption(
  MemberStatement statement, {
  Map<String, Person> peopleById = const {},
  String selfPersonId = seed.selfPersonId,
  bool trimZeroDecimals = true,
}) {
  final currency = statement.space.currencyCode;
  String fmt(int minor) =>
      Money(minor, currency).format(trimZeroDecimals: trimZeroDecimals);

  final memberName = _resolveExportNameFromStatement(
    statement.member.id,
    statement: statement,
    peopleById: peopleById,
    selfPersonId: selfPersonId,
  );
  final status =
      statement.memberOwes
          ? 'Owes ${fmt(-statement.netBalanceMinor)}'
          : statement.memberGetsBack
          ? 'Gets back ${fmt(statement.netBalanceMinor)}'
          : 'All settled';

  final lines = <String>[
    "${statement.space.title} — $memberName's Settlement Statement",
    'Paid ${fmt(statement.memberPaidMinor)} · Share ${fmt(statement.memberShareMinor)} · $status',
  ];

  if (statement.isSettled) {
    lines.add('All settled — ${fmt(0)} to pay!');
  } else if (statement.finalTransfers.isNotEmpty) {
    final first = _formatTransferLine(
      statement.finalTransfers.first,
      statement: statement,
      peopleById: peopleById,
      selfPersonId: selfPersonId,
      fmt: fmt,
    );
    final extraCount = statement.finalTransfers.length - 1;
    lines.add(
      extraCount > 0 ? '$first (+$extraCount more)' : first,
    );
  }

  return lines.join('\n');
}
