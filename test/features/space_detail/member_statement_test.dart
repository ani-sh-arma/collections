import 'package:collections/core/database/seed.dart' show selfPersonId;
import 'package:collections/core/domain/settlement_engine.dart';
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/repositories/settlement_repository.dart';
import 'package:collections/core/sync/sync_types.dart';
import 'package:collections/features/space_detail/balances/member_statement.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const baseMs = 1766100000000;
  final sync = SyncMetadata.initial(nowMs: baseMs);

  Person makePerson(
    String id,
    String name, {
    String? upiId,
    bool isSelf = false,
    String avatarColorKey = 'coral',
  }) {
    return Person(
      id: id,
      name: name,
      upiId: upiId,
      isSelf: isSelf,
      avatarColorKey: avatarColorKey,
      sync: sync,
    );
  }

  Category makeCategory(
    String id,
    String name, {
    String colorKey = 'teal',
    String iconKey = 'restaurant',
  }) {
    return Category(
      id: id,
      name: name,
      colorKey: colorKey,
      iconKey: iconKey,
      sync: sync,
    );
  }

  final anish = makePerson(
    selfPersonId,
    'Anish',
    upiId: 'anish@upi',
    isSelf: true,
    avatarColorKey: 'indigo',
  );
  final rahul = makePerson(
    'p_rahul',
    'Rahul',
    upiId: 'rahul@upi',
    avatarColorKey: 'emerald',
  );
  final priya = makePerson(
    'p_priya',
    'Priya',
    upiId: 'priya@upi',
    avatarColorKey: 'coral',
  );
  final vikram = makePerson(
    'p_vikram',
    'Vikram',
    avatarColorKey: 'amber',
  );

  final allMembers = [anish, rahul, priya, vikram];
  final peopleById = {for (final p in allMembers) p.id: p};

  final catStay = makeCategory('cat_stay', 'Stay', colorKey: 'indigo', iconKey: 'hotel');
  final catFood = makeCategory('cat_food', 'Food', colorKey: 'coral', iconKey: 'restaurant');
  final catTravel = makeCategory('cat_travel', 'Travel', colorKey: 'teal', iconKey: 'directions_car');
  final catFun = makeCategory('cat_fun', 'Activities', colorKey: 'amber', iconKey: 'kayaking');
  final categoriesById = {
    catStay.id: catStay,
    catFood.id: catFood,
    catTravel.id: catTravel,
    catFun.id: catFun,
  };

  final tripSpace = Space(
    id: 'space_goa',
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
    String? categoryId,
    Map<String, int> paid = const {},
    Map<String, int> shares = const {},
    int? occurredAtMs,
    bool deleted = false,
  }) {
    final ts = occurredAtMs ?? baseMs;
    final txSync = SyncMetadata.initial(nowMs: ts).copyWith(
      deletedAt: deleted ? ts + 10 : null,
    );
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
        categoryId: categoryId,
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
            sync: SyncMetadata.initial(nowMs: ts),
          ),
      ],
      splits: [
        for (final entry in shares.entries)
          TransactionSplit(
            id: '${id}_split_${entry.key}',
            transactionId: id,
            personId: entry.key,
            shareMinor: entry.value,
            sync: SyncMetadata.initial(nowMs: ts),
          ),
      ],
    );
  }

  /// Builds a [SpaceBalanceDetails] snapshot using the exact same rules as
  /// `DriftSettlementRepository._buildDetailedLedgerEntries`.
  SpaceBalanceDetails buildBalanceDetails(
    List<TransactionWithDetails> transactions, [
    List<Settlement> settlements = const [],
  ]) {
    final detailedEntries = <DetailedLedgerEntry>[];
    for (final details in transactions) {
      final tx = details.transaction;
      if (tx.sync.isDeleted) continue;
      if (tx.type != TransactionType.expense && tx.type != TransactionType.iou) {
        continue;
      }
      if (tx.splitMode == SplitMode.none) continue;
      if (details.payments.isEmpty || details.splits.isEmpty) continue;

      final paidMinor = <String, int>{};
      for (final p in details.payments) {
        if (p.sync.isDeleted || p.amountMinor <= 0) continue;
        paidMinor[p.personId] = (paidMinor[p.personId] ?? 0) + p.amountMinor;
      }
      final owedMinor = <String, int>{};
      for (final s in details.splits) {
        if (s.sync.isDeleted || s.shareMinor <= 0) continue;
        owedMinor[s.personId] = (owedMinor[s.personId] ?? 0) + s.shareMinor;
      }
      if (paidMinor.isEmpty || owedMinor.isEmpty) continue;

      detailedEntries.add(
        DetailedLedgerEntry(
          transactionId: tx.id,
          title: tx.title,
          occurredAtMs: tx.occurredAtMs,
          totalAmountMinor: tx.amountMinor,
          paidMinor: paidMinor,
          owedMinor: owedMinor,
        ),
      );
    }

    final activeSettlements = [
      for (final s in settlements)
        if (!s.sync.isDeleted) s,
    ];
    final settlementInputs = [
      for (final s in activeSettlements)
        SettlementRecordInput(
          fromPersonId: s.fromPersonId,
          toPersonId: s.toPersonId,
          amountMinor: s.amountMinor,
        ),
    ];
    final detailedSettlements = [
      for (final s in activeSettlements)
        DetailedSettlementInput(
          settlementId: s.id,
          fromPersonId: s.fromPersonId,
          toPersonId: s.toPersonId,
          amountMinor: s.amountMinor,
          settledAtMs: s.settledAtMs,
          note: s.note,
        ),
    ];

    return SpaceBalanceDetails(
      directBreakdowns: SettlementEngine.directPairwiseBreakdown(
        detailedEntries,
        detailedSettlements,
      ),
      transactionTraces: SettlementEngine.traceTransactions(detailedEntries),
      settlements: settlements,
      balances: SettlementEngine.computeNetBalances(
        [for (final e in detailedEntries) e.toLedgerEntry()],
        settlementInputs,
      ),
    );
  }

  group('computeMemberStatement — 4-person realistic trip', () {
    final txs = [
      // Common equal split 4 ways (with 1-paisa remainder): Anish paid ₹12,000.01
      makeTx(
        id: 'tx_hotel',
        title: 'Beach Villa',
        amountMinor: 1200001,
        splitMode: SplitMode.equal,
        categoryId: catStay.id,
        occurredAtMs: baseMs,
        paid: {anish.id: 1200001},
        shares: {
          anish.id: 300001,
          rahul.id: 300000,
          priya.id: 300000,
          vikram.id: 300000,
        },
      ),
      // Multi-payer common equal split: Rahul paid ₹1,600, Priya paid ₹2,400
      makeTx(
        id: 'tx_cab',
        title: 'Airport Cabs',
        amountMinor: 400000,
        splitMode: SplitMode.equal,
        categoryId: catTravel.id,
        occurredAtMs: baseMs + 86400000,
        paid: {rahul.id: 160000, priya.id: 240000},
        shares: {
          anish.id: 100000,
          rahul.id: 100000,
          priya.id: 100000,
          vikram.id: 100000,
        },
      ),
      // Unequal split across all 4: Anish paid ₹5,000
      makeTx(
        id: 'tx_dinner',
        title: 'Seafood Dinner',
        amountMinor: 500000,
        splitMode: SplitMode.exact,
        categoryId: catFood.id,
        occurredAtMs: baseMs + 2 * 86400000,
        paid: {anish.id: 500000},
        shares: {
          anish.id: 100000,
          rahul.id: 150000,
          priya.id: 120000,
          vikram.id: 130000,
        },
      ),
      // Subset split: Priya & Vikram kayaking (Rahul & Anish excluded)
      makeTx(
        id: 'tx_kayak',
        title: 'Kayaking',
        amountMinor: 200000,
        splitMode: SplitMode.exact,
        categoryId: catFun.id,
        occurredAtMs: baseMs + 3 * 86400000,
        paid: {priya.id: 200000},
        shares: {priya.id: 100000, vikram.id: 100000},
      ),
      // Zero-share payer expense: Rahul paid ₹500 for Vikram's surfboard rental
      makeTx(
        id: 'tx_surf',
        title: 'Surfboard Rental',
        amountMinor: 50000,
        splitMode: SplitMode.exact,
        categoryId: catFun.id,
        occurredAtMs: baseMs + 4 * 86400000,
        paid: {rahul.id: 50000},
        shares: {vikram.id: 50000},
      ),
      // Excluded expense for Rahul: Vikram solo snack (uncategorized)
      makeTx(
        id: 'tx_snack',
        title: 'Airport Coffee',
        amountMinor: 35000,
        splitMode: SplitMode.exact,
        categoryId: null,
        occurredAtMs: baseMs + 5 * 86400000,
        paid: {vikram.id: 35000},
        shares: {vikram.id: 35000},
      ),
      // Soft-deleted expense (must be ignored)
      makeTx(
        id: 'tx_deleted',
        title: 'Cancelled Boat',
        amountMinor: 900000,
        splitMode: SplitMode.equal,
        categoryId: catFun.id,
        occurredAtMs: baseMs + 6 * 86400000,
        paid: {anish.id: 900000},
        shares: {
          anish.id: 225000,
          rahul.id: 225000,
          priya.id: 225000,
          vikram.id: 225000,
        },
        deleted: true,
      ),
    ];

    final settlements = [
      // Partial settlement: Rahul paid Anish ₹1,000
      Settlement(
        id: 'set_1',
        spaceId: tripSpace.id,
        fromPersonId: rahul.id,
        toPersonId: anish.id,
        amountMinor: 100000,
        paymentMethod: PaymentMethod.upi,
        note: 'First installment',
        settledAtMs: baseMs + 5 * 86400000 + 3600000,
        sync: sync,
      ),
      // Soft-deleted settlement (must be ignored)
      Settlement(
        id: 'set_deleted',
        spaceId: tripSpace.id,
        fromPersonId: vikram.id,
        toPersonId: anish.id,
        amountMinor: 50000,
        paymentMethod: PaymentMethod.cash,
        settledAtMs: baseMs + 5 * 86400000 + 7200000,
        sync: sync.copyWith(deletedAt: baseMs + 5 * 86400000 + 8000000),
      ),
    ];

    final balanceDetails = buildBalanceDetails(txs, settlements);

    test('reconciles exact math and invariants for every member', () {
      const expectedTripTotal =
          1200001 + 400000 + 500000 + 200000 + 50000 + 35000;

      for (final member in allMembers) {
        final stmt = computeMemberStatement(
          space: tripSpace,
          member: member,
          transactions: txs,
          balanceDetails: balanceDetails,
          peopleById: peopleById,
          spaceMembers: allMembers,
          categoriesById: categoriesById,
        );

        expect(stmt.tripTotalExpenseMinor, expectedTripTotal);
        expect(stmt.tripExpenseCount, 6);
        expect(stmt.isEquationReconciled, isTrue, reason: member.name);
        expect(
          stmt.balanceEquationResultMinor,
          stmt.netBalanceMinor,
          reason: member.name,
        );

        // Final transfers sum reconciles with netBalanceMinor (incoming - outgoing).
        final transferNet = stmt.finalTransfers.fold<int>(
          0,
          (sum, t) => sum + (t.isOutgoing ? -t.amountMinor : t.amountMinor),
        );
        expect(transferNet, stmt.netBalanceMinor, reason: member.name);

        // Paid & share partition trip total.
        expect(
          stmt.memberPaidMinor + stmt.otherMembersPaidMinor,
          stmt.tripTotalExpenseMinor,
        );
        expect(
          stmt.memberShareMinor + stmt.otherMembersShareMinor,
          stmt.tripTotalExpenseMinor,
        );

        // Common + varying == member share.
        expect(
          stmt.commonShareMinor + stmt.varyingShareMinor,
          stmt.memberShareMinor,
        );

        // Included + excluded == total expenses.
        expect(
          stmt.includedExpenseCount + stmt.excludedExpenseCount,
          stmt.tripExpenseCount,
        );
        expect(stmt.includedExpenseLines.length, stmt.includedExpenseCount);
        expect(stmt.excludedOnlyExpenseLines.length, stmt.excludedExpenseCount);

        // Category slices sum to memberShareMinor and ratios sum to ~1.0.
        final sliceSum = stmt.categorySlices.fold<int>(
          0,
          (sum, s) => sum + s.shareMinor,
        );
        expect(sliceSum, stmt.memberShareMinor);
        if (stmt.memberShareMinor > 0) {
          final ratioSum = stmt.categorySlices.fold<double>(
            0.0,
            (sum, s) => sum + s.ratio,
          );
          expect(ratioSum, closeTo(1.0, 1e-9));
        }

        // Sorted desc by shareMinor.
        for (var i = 1; i < stmt.categorySlices.length; i++) {
          expect(
            stmt.categorySlices[i - 1].shareMinor,
            greaterThanOrEqualTo(stmt.categorySlices[i].shareMinor),
          );
        }

        // Peers list contains everyone with consistent balances.
        expect(stmt.peers, hasLength(4));
        expect(stmt.peers.where((p) => p.isTargetMember), hasLength(1));
        expect(
          stmt.peers.firstWhere((p) => p.isTargetMember).netBalanceMinor,
          stmt.netBalanceMinor,
        );
        for (final peer in stmt.peers) {
          expect(
            peer.paidMinor -
                peer.shareMinor +
                peer.settlementsPaidMinor -
                peer.settlementsReceivedMinor,
            peer.netBalanceMinor,
          );
        }
      }
    });

    test('includes zero-share payer expense and accurately counts excluded expenses', () {
      final rahulStmt = computeMemberStatement(
        space: tripSpace,
        member: rahul,
        transactions: txs,
        balanceDetails: balanceDetails,
        peopleById: peopleById,
        spaceMembers: allMembers,
        categoriesById: categoriesById,
      );

      // Rahul paid: 1,60,000 (cab) + 50,000 (surf) = 2,10,000
      // Rahul share: 3,00,000 (hotel) + 1,00,000 (cab) + 1,50,000 (dinner) = 5,50,000
      // Rahul settlements paid: 1,00,000
      // Net: 2,10,000 - 5,50,000 + 1,00,000 = -2,40,000 (owes ₹2,400)
      expect(rahulStmt.memberPaidMinor, 210000);
      expect(rahulStmt.memberShareMinor, 550000);
      expect(rahulStmt.commonShareMinor, 400000);
      expect(rahulStmt.varyingShareMinor, 150000);
      expect(rahulStmt.settlementsPaidMinor, 100000);
      expect(rahulStmt.settlementsReceivedMinor, 0);
      expect(rahulStmt.netBalanceMinor, -240000);
      expect(rahulStmt.memberOwes, isTrue);
      expect(rahulStmt.memberGetsBack, isFalse);
      expect(rahulStmt.isSettled, isFalse);
      expect(rahulStmt.memberSettlements.map((s) => s.id), ['set_1']);

      // Surfboard rental must appear in includedExpenseLines with +₹500 net impact.
      final surfLine = rahulStmt.includedExpenseLines.firstWhere(
        (l) => l.transaction.id == 'tx_surf',
      );
      expect(surfLine.memberShareMinor, 0);
      expect(surfLine.memberPaidMinor, 50000);
      expect(surfLine.netImpactMinor, 50000);
      expect(surfLine.isIncluded, isFalse);
      expect(surfLine.memberPaidAny, isTrue);
      expect(surfLine.isRelevantToMember, isTrue);
      expect(surfLine.shareRatio, 0.0);
      expect(surfLine.sharePercentRounded, 0);

      // Excluded expenses for Rahul: Kayaking (₹2,000) + Airport Coffee (₹350).
      expect(rahulStmt.excludedExpenseCount, 2);
      expect(rahulStmt.excludedTripTotalMinor, 235000);
      expect(
        rahulStmt.excludedOnlyExpenseLines.map((l) => l.transaction.id).toList(),
        ['tx_snack', 'tx_kayak'],
      );
      expect(rahulStmt.earliestExpenseMs, baseMs);
      expect(rahulStmt.latestExpenseMs, baseMs + 5 * 86400000);
    });

    test('formats statement text and caption with real names, UPI ID, equation, and reassurance', () {
      final rahulStmt = computeMemberStatement(
        space: tripSpace,
        member: rahul,
        transactions: txs,
        balanceDetails: balanceDetails,
        peopleById: peopleById,
        spaceMembers: allMembers,
        categoriesById: categoriesById,
      );

      final text = formatMemberStatementText(
        rahulStmt,
        peopleById: peopleById,
      );

      expect(text, contains("Goa Trip — Rahul's Expense Statement"));
      expect(text, contains('Final Settlement'));
      expect(text, contains('Rahul pays Anish ₹2,400 (anish@upi)'));
      expect(text, contains('Paid during trip: ₹2,100'));
      expect(
        text,
        contains(
          "Rahul's share of expenses: ₹5,500 (Common: ₹4,000 · Specific: ₹1,500)",
        ),
      );
      expect(text, contains('Already settled (paid): +₹1,000'));
      expect(
        text,
        contains('Owes ₹2,400 (₹2,100 − ₹5,500 + ₹1,000 = −₹2,400)'),
      );
      expect(text, contains('Total trip expenses: ₹23,850.01 (6 expenses)'));
      expect(text, contains('- Anish: paid ₹17,000.01 · share ₹5,000.01'));
      expect(text, contains('Surfboard Rental'));
      expect(text, contains('Impact: +₹500'));
      expect(
        text,
        contains('Excluded from 2 other trip expenses (₹2,350) — ₹0 charged.'),
      );
      expect(text, contains('Recorded settlements'));
      expect(text, contains('Rahul paid Anish ₹1,000 (UPI, First installment)'));
      expect(text, isNot(contains('You')));

      final caption = formatMemberStatementCaption(rahulStmt);
      expect(caption, contains("Goa Trip — Rahul's Settlement Statement"));
      expect(caption, contains('Paid ₹2,100 · Share ₹5,500 · Owes ₹2,400'));
      expect(caption, contains('Rahul pays Anish ₹2,400 (anish@upi)'));
      expect(caption, isNot(contains('You')));
    });

    test('incoming transfer shows target member UPI ID', () {
      final anishStmt = computeMemberStatement(
        space: tripSpace,
        member: anish,
        transactions: txs,
        balanceDetails: balanceDetails,
        peopleById: peopleById,
        spaceMembers: allMembers,
        categoriesById: categoriesById,
      );

      expect(anishStmt.memberGetsBack, isTrue);
      expect(anishStmt.finalTransfers.every((t) => !t.isOutgoing), isTrue);

      final text = formatMemberStatementText(
        anishStmt,
        peopleById: peopleById,
      );
      expect(text, contains('(anish@upi)'));
      expect(text, isNot(contains('You')));
    });
  });

  group('edge cases', () {
    test('unsplit SplitMode.none expense preserves exact balance equation', () {
      final txs = [
        // Normal unsplit self-paid expense.
        makeTx(
          id: 'tx_self',
          title: 'Personal Book',
          amountMinor: 50000,
          splitMode: SplitMode.none,
          categoryId: catFun.id,
          paid: {anish.id: 50000},
          shares: const {},
        ),
        // Corrupt unsplit row that still carries stray splits: must ignore splits!
        makeTx(
          id: 'tx_self_corrupt',
          title: 'Personal Earphones',
          amountMinor: 120000,
          splitMode: SplitMode.none,
          categoryId: null,
          paid: {anish.id: 120000},
          shares: {anish.id: 60000, rahul.id: 60000},
        ),
        // Normal split expense alongside.
        makeTx(
          id: 'tx_shared',
          title: 'Lunch',
          amountMinor: 100000,
          splitMode: SplitMode.equal,
          categoryId: catFood.id,
          paid: {anish.id: 100000},
          shares: {anish.id: 50000, rahul.id: 50000},
        ),
      ];

      final balanceDetails = buildBalanceDetails(txs);

      final anishStmt = computeMemberStatement(
        space: tripSpace,
        member: anish,
        transactions: txs,
        balanceDetails: balanceDetails,
        peopleById: peopleById,
        spaceMembers: [anish, rahul],
        categoriesById: categoriesById,
      );

      expect(anishStmt.unsplitSelfExpenseMinor, 170000);
      expect(anishStmt.memberPaidMinor, 270000);
      expect(anishStmt.memberShareMinor, 220000);
      expect(anishStmt.netBalanceMinor, 50000);
      expect(anishStmt.isEquationReconciled, isTrue);

      // Corrupt unsplit expense must map to uncategorized slice cleanly.
      final uncat = anishStmt.categorySlices.firstWhere(
        (s) => s.categoryKey == uncategorizedStatementKey,
      );
      expect(uncat.label, 'Uncategorized');
      expect(uncat.colorKey, 'slate');
      expect(uncat.iconKey, 'category');
      expect(uncat.shareMinor, 120000);

      final rahulStmt = computeMemberStatement(
        space: tripSpace,
        member: rahul,
        transactions: txs,
        balanceDetails: balanceDetails,
        peopleById: peopleById,
        spaceMembers: [anish, rahul],
        categoriesById: categoriesById,
      );
      expect(rahulStmt.unsplitSelfExpenseMinor, 0);
      expect(rahulStmt.memberPaidMinor, 0);
      expect(rahulStmt.memberShareMinor, 50000);
      expect(rahulStmt.netBalanceMinor, -50000);
      expect(rahulStmt.excludedExpenseCount, 2);
      expect(rahulStmt.excludedTripTotalMinor, 170000);
      expect(rahulStmt.isEquationReconciled, isTrue);
    });

    test('skips income, poolIn, poolOut, and incomplete split transactions', () {
      final txs = [
        makeTx(
          id: 'tx_inc',
          title: 'Cashback',
          type: TransactionType.income,
          amountMinor: 50000,
          paid: {anish.id: 50000},
          shares: {anish.id: 25000, rahul.id: 25000},
        ),
        makeTx(
          id: 'tx_pin',
          title: 'Pool deposit',
          type: TransactionType.poolIn,
          amountMinor: 100000,
          paid: {rahul.id: 100000},
          shares: {rahul.id: 100000},
        ),
        makeTx(
          id: 'tx_pout',
          title: 'Pool spend',
          type: TransactionType.poolOut,
          amountMinor: 80000,
          paid: {anish.id: 80000},
          shares: {anish.id: 40000, rahul.id: 40000},
        ),
        makeTx(
          id: 'tx_split_no_splits',
          title: 'Broken split',
          splitMode: SplitMode.equal,
          amountMinor: 30000,
          paid: {anish.id: 30000},
          shares: const {},
        ),
        makeTx(
          id: 'tx_split_no_payments',
          title: 'No payer split',
          splitMode: SplitMode.equal,
          amountMinor: 40000,
          paid: const {},
          shares: {anish.id: 20000, rahul.id: 20000},
        ),
        makeTx(
          id: 'tx_valid_iou',
          title: 'Coffee IOU',
          type: TransactionType.iou,
          splitMode: SplitMode.exact,
          amountMinor: 25000,
          paid: {anish.id: 25000},
          shares: {rahul.id: 25000},
        ),
      ];

      final balanceDetails = buildBalanceDetails(txs);
      final stmt = computeMemberStatement(
        space: tripSpace,
        member: rahul,
        transactions: txs,
        balanceDetails: balanceDetails,
        peopleById: peopleById,
        spaceMembers: [anish, rahul],
      );

      expect(stmt.tripExpenseCount, 1);
      expect(stmt.tripTotalExpenseMinor, 25000);
      expect(stmt.memberShareMinor, 25000);
      expect(stmt.memberPaidMinor, 0);
      expect(stmt.netBalanceMinor, -25000);
      expect(stmt.isEquationReconciled, isTrue);
    });

    test('settled member reports isSettled true and settled formatter text', () {
      final txs = [
        makeTx(
          id: 'tx_even',
          title: 'Shared Cab',
          splitMode: SplitMode.equal,
          amountMinor: 100000,
          paid: {anish.id: 100000},
          shares: {anish.id: 50000, rahul.id: 50000},
        ),
      ];
      final settlements = [
        Settlement(
          id: 'set_full',
          spaceId: tripSpace.id,
          fromPersonId: rahul.id,
          toPersonId: anish.id,
          amountMinor: 50000,
          paymentMethod: PaymentMethod.upi,
          settledAtMs: baseMs + 5000,
          sync: sync,
        ),
      ];

      final balanceDetails = buildBalanceDetails(txs, settlements);
      final stmt = computeMemberStatement(
        space: tripSpace,
        member: rahul,
        transactions: txs,
        balanceDetails: balanceDetails,
        peopleById: peopleById,
        spaceMembers: [anish, rahul],
      );

      expect(stmt.netBalanceMinor, 0);
      expect(stmt.finalTransfers, isEmpty);
      expect(stmt.isSettled, isTrue);
      expect(stmt.memberOwes, isFalse);
      expect(stmt.memberGetsBack, isFalse);
      expect(stmt.isEquationReconciled, isTrue);

      final text = formatMemberStatementText(stmt, peopleById: peopleById);
      expect(text, contains('All settled — ₹0 to pay!'));
      expect(text, contains('Settled (₹0)'));

      final caption = formatMemberStatementCaption(stmt);
      expect(caption, contains('All settled'));
      expect(caption, contains('All settled — ₹0 to pay!'));
    });

    test('empty space produces safe zero values with no NaN or Infinity', () {
      const emptyDetails = SpaceBalanceDetails(
        directBreakdowns: [],
        transactionTraces: [],
        settlements: [],
        balances: [],
      );

      final stmt = computeMemberStatement(
        space: tripSpace,
        member: anish,
        transactions: const [],
        balanceDetails: emptyDetails,
        peopleById: peopleById,
        spaceMembers: [anish],
      );

      expect(stmt.tripTotalExpenseMinor, 0);
      expect(stmt.tripExpenseCount, 0);
      expect(stmt.memberPaidMinor, 0);
      expect(stmt.otherMembersPaidMinor, 0);
      expect(stmt.memberShareMinor, 0);
      expect(stmt.otherMembersShareMinor, 0);
      expect(stmt.netBalanceMinor, 0);
      expect(stmt.isEquationReconciled, isTrue);
      expect(stmt.isSettled, isTrue);
      expect(stmt.memberShareOfTripRatio, 0.0);
      expect(stmt.memberPaidOfTripRatio, 0.0);
      expect(stmt.memberShareOfTripRatio.isFinite, isTrue);
      expect(stmt.memberPaidOfTripRatio.isFinite, isTrue);
      expect(stmt.earliestExpenseMs, isNull);
      expect(stmt.latestExpenseMs, isNull);
      expect(stmt.allExpenseLines, isEmpty);
      expect(stmt.includedExpenseLines, isEmpty);
      expect(stmt.excludedOnlyExpenseLines, isEmpty);
      expect(stmt.categorySlices, isEmpty);
      expect(stmt.finalTransfers, isEmpty);
      expect(stmt.directTransfers, isEmpty);
      expect(stmt.memberSettlements, isEmpty);

      final text = formatMemberStatementText(stmt, peopleById: peopleById);
      expect(text, contains("Goa Trip — Anish's Expense Statement"));
      expect(text, contains('All settled — ₹0 to pay!'));
      expect(text, contains('No expenses involving Anish yet.'));
    });

    test('collections on models are unmodifiable', () {
      const emptyDetails = SpaceBalanceDetails(
        directBreakdowns: [],
        transactionTraces: [],
        settlements: [],
        balances: [],
      );
      final stmt = computeMemberStatement(
        space: tripSpace,
        member: anish,
        transactions: const [],
        balanceDetails: emptyDetails,
        peopleById: peopleById,
        spaceMembers: [anish],
      );

      expect(() => stmt.allExpenseLines.clear(), throwsUnsupportedError);
      expect(() => stmt.includedExpenseLines.clear(), throwsUnsupportedError);
      expect(() => stmt.excludedOnlyExpenseLines.clear(), throwsUnsupportedError);
      expect(() => stmt.categorySlices.clear(), throwsUnsupportedError);
      expect(() => stmt.peers.clear(), throwsUnsupportedError);
      expect(() => stmt.finalTransfers.clear(), throwsUnsupportedError);
      expect(() => stmt.directTransfers.clear(), throwsUnsupportedError);
      expect(() => stmt.memberSettlements.clear(), throwsUnsupportedError);
    });
  });

  group('default self name disambiguation for exports', () {
    test('resolveExportPersonName maps default self names to Organizer', () {
      final defaultSelf = makePerson(selfPersonId, 'You', isSelf: true);
      final map = {
        defaultSelf.id: defaultSelf,
        rahul.id: rahul,
      };

      expect(
        resolveExportPersonName(selfPersonId, peopleById: map),
        defaultExportSenderLabel,
      );
      expect(
        resolveExportPersonName(
          selfPersonId,
          peopleById: {
            selfPersonId: makePerson(selfPersonId, '   ', isSelf: true),
          },
        ),
        defaultExportSenderLabel,
      );
      expect(
        resolveExportPersonName(rahul.id, peopleById: map),
        'Rahul',
      );
      expect(
        resolveExportPersonName(
          selfPersonId,
          peopleById: {selfPersonId: anish},
        ),
        'Anish',
      );
    });

    test('text and caption replace default You with Organizer in both directions', () {
      final defaultSelf = makePerson(
        selfPersonId,
        'You',
        upiId: 'me@upi',
        isSelf: true,
      );
      final localPeople = {
        defaultSelf.id: defaultSelf,
        rahul.id: rahul,
      };
      final txs = [
        makeTx(
          id: 'tx_default_self',
          title: 'Dinner',
          amountMinor: 100000,
          splitMode: SplitMode.equal,
          paid: {rahul.id: 100000},
          shares: {defaultSelf.id: 50000, rahul.id: 50000},
        ),
      ];
      final details = buildBalanceDetails(txs);

      final selfStmt = computeMemberStatement(
        space: tripSpace,
        member: defaultSelf,
        transactions: txs,
        balanceDetails: details,
        peopleById: localPeople,
        spaceMembers: [defaultSelf, rahul],
      );
      final selfText = formatMemberStatementText(
        selfStmt,
        peopleById: localPeople,
      );
      final selfCaption = formatMemberStatementCaption(
        selfStmt,
        peopleById: localPeople,
      );
      expect(selfText, contains('Organizer pays Rahul ₹500'));
      expect(selfText, contains("Organizer's Expense Statement"));
      expect(selfText, contains("Organizer's share of expenses"));
      expect(selfText, isNot(contains('You pays')));
      expect(selfText, isNot(contains("You's")));
      expect(selfCaption, contains('Organizer pays Rahul ₹500'));
      expect(selfCaption, isNot(contains('You pays')));

      final rahulStmt = computeMemberStatement(
        space: tripSpace,
        member: rahul,
        transactions: txs,
        balanceDetails: details,
        peopleById: localPeople,
        spaceMembers: [defaultSelf, rahul],
      );
      final rahulText = formatMemberStatementText(
        rahulStmt,
        peopleById: localPeople,
      );
      final rahulCaption = formatMemberStatementCaption(
        rahulStmt,
        peopleById: localPeople,
      );
      expect(rahulText, contains('Organizer pays Rahul ₹500'));
      expect(rahulText, contains('- Organizer: paid ₹0 · share ₹500'));
      expect(rahulText, isNot(contains('You pays')));
      expect(rahulCaption, contains('Organizer pays Rahul ₹500'));
      expect(rahulCaption, isNot(contains('You pays')));
    });
  });
}
