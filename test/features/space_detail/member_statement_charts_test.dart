import 'dart:ui' as ui;

import 'package:collections/core/database/seed.dart' show selfPersonId;
import 'package:collections/core/domain/settlement_engine.dart';
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/repositories/settlement_repository.dart';
import 'package:collections/core/sync/sync_types.dart';
import 'package:collections/design/design.dart';
import 'package:collections/features/space_detail/balances/member_statement.dart';
import 'package:collections/features/space_detail/balances/member_statement_charts.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final day1Ms = DateTime(2026, 12, 12, 12).millisecondsSinceEpoch;
  final day2Ms = DateTime(2026, 12, 13, 18).millisecondsSinceEpoch;
  final day3Ms = DateTime(2026, 12, 15, 10).millisecondsSinceEpoch;
  final sync = SyncMetadata.initial(nowMs: day1Ms);

  Person makePerson(
    String id,
    String name, {
    String? upiId,
    bool isSelf = false,
    String avatarColorKey = 'cobalt',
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
    upiId: 'anish@okicici',
    isSelf: true,
    avatarColorKey: 'cobalt',
  );
  final rahul = makePerson(
    'p_rahul',
    'Rahul',
    upiId: 'rahul@upi',
    avatarColorKey: 'jade',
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
    upiId: 'vikram@upi',
    avatarColorKey: 'amber',
  );

  final allMembers = [anish, rahul, priya, vikram];
  final peopleById = {for (final p in allMembers) p.id: p};

  final catStay = makeCategory('cat_stay', 'Stay', colorKey: 'cobalt', iconKey: 'hotel');
  final catFood = makeCategory('cat_food', 'Food', colorKey: 'coral', iconKey: 'restaurant');
  final catTravel = makeCategory('cat_travel', 'Travel', colorKey: 'teal', iconKey: 'directions_car');
  final catFun = makeCategory('cat_fun', 'Activities', colorKey: 'amber', iconKey: 'celebration');
  final catDrinks = makeCategory('cat_drinks', 'Drinks', colorKey: 'plum', iconKey: 'local_cafe');
  final catMisc = makeCategory('cat_misc', 'Shopping', colorKey: 'ochre', iconKey: 'shopping_bag');
  final categoriesById = {
    for (final c in [catStay, catFood, catTravel, catFun, catDrinks, catMisc])
      c.id: c,
  };

  final tripSpace = Space(
    id: 'space_goa',
    title: 'Goa Trip',
    kind: SpaceKind.split,
    currencyCode: 'INR',
    dateMs: day1Ms,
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
  }) {
    final ts = occurredAtMs ?? day1Ms;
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
        sync: SyncMetadata.initial(nowMs: ts),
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

  MemberStatement buildRichStatement(
    Person target, {
    List<Settlement> settlements = const [],
    List<TransactionWithDetails>? overrideTxs,
  }) {
    final txs = overrideTxs ??
        [
          // Common equal villa stay paid by Anish (₹12,000 -> ₹3,000 each)
          makeTx(
            id: 'tx_villa',
            title: 'Beach Villa Stay',
            amountMinor: 1200000,
            splitMode: SplitMode.equal,
            categoryId: catStay.id,
            occurredAtMs: day1Ms,
            paid: {anish.id: 1200000},
            shares: {
              anish.id: 300000,
              rahul.id: 300000,
              priya.id: 300000,
              vikram.id: 300000,
            },
          ),
          // Custom dinner paid by Rahul (₹6,000)
          makeTx(
            id: 'tx_dinner',
            title: 'Seafood Dinner',
            amountMinor: 600000,
            splitMode: SplitMode.exact,
            categoryId: catFood.id,
            occurredAtMs: day2Ms,
            paid: {rahul.id: 600000},
            shares: {
              anish.id: 100000,
              rahul.id: 200000,
              priya.id: 150000,
              vikram.id: 150000,
            },
          ),
          // Excluded expense (only Priya & Vikram)
          makeTx(
            id: 'tx_spa',
            title: 'Couple Spa',
            amountMinor: 400000,
            splitMode: SplitMode.exact,
            categoryId: catFun.id,
            occurredAtMs: day3Ms,
            paid: {priya.id: 400000},
            shares: {
              priya.id: 200000,
              vikram.id: 200000,
            },
          ),
        ];

    final details = buildBalanceDetails(txs, settlements);
    final balanceMap = {for (final b in details.balances) b.personId: b.netMinor};
    final simplified = SettlementEngine.simplify(balanceMap);
    return computeMemberStatement(
      space: tripSpace,
      member: target,
      transactions: txs,
      balanceDetails: details,
      peopleById: peopleById,
      spaceMembers: allMembers,
      categoriesById: categoriesById,
      simplifiedTransfers: simplified,
    );
  }

  Widget wrap(
    Widget child, {
    ThemeData? theme,
    double width = 420,
  }) {
    return MaterialApp(
      theme: theme ?? AppTheme.light,
      home: Scaffold(
        body: Center(
          child: SingleChildScrollView(
            child: SizedBox(
              width: width,
              child: child,
            ),
          ),
        ),
      ),
    );
  }

  group('MemberSettlementHeroCard', () {
    testWidgets('renders final payment, UPI ID, and reconciled badge when owing',
        (tester) async {
      // Single-transfer scenario: Priya owes Anish ₹2,500 directly.
      final singleTxs = [
        makeTx(
          id: 'tx_single',
          title: 'Beach Villa Stay',
          amountMinor: 500000,
          splitMode: SplitMode.equal,
          categoryId: catStay.id,
          occurredAtMs: day1Ms,
          paid: {anish.id: 500000},
          shares: {anish.id: 250000, priya.id: 250000},
        ),
        makeTx(
          id: 'tx_single_2',
          title: 'Airport Cab',
          amountMinor: 100000,
          splitMode: SplitMode.exact,
          categoryId: catTravel.id,
          occurredAtMs: day3Ms,
          paid: {anish.id: 100000},
          shares: {anish.id: 50000, priya.id: 50000},
        ),
      ];
      final statement = buildRichStatement(priya, overrideTxs: singleTxs);
      expect(statement.memberOwes, isTrue);
      expect(statement.finalTransfers.length, 1);
      expect(statement.isEquationReconciled, isTrue);

      await tester.pumpWidget(
        wrap(MemberSettlementHeroCard(statement: statement, forExport: true)),
      );
      await tester.pump();

      expect(find.text('Final payment'), findsOneWidget);
      expect(find.text('Priya pays Anish'), findsOneWidget);
      expect(find.text('anish@okicici'), findsOneWidget);
      expect(find.text('Reconciled across 2 expenses'), findsOneWidget);
      expect(find.text('Goa Trip · 12 Dec – 15 Dec'), findsOneWidget);
      expect(find.byType(AnimatedAmount), findsNothing);
    });

    testWidgets('renders multiple outgoing transfer bullets when split across creditors',
        (tester) async {
      // Priya: paid ₹4,000, share ₹6,500 -> owes ₹2,500 split across Anish (₹1,500) & Rahul (₹1,000).
      final statement = buildRichStatement(priya);
      expect(statement.memberOwes, isTrue);
      expect(statement.finalTransfers.length, 2);

      await tester.pumpWidget(
        wrap(MemberSettlementHeroCard(statement: statement, forExport: true)),
      );
      await tester.pump();

      expect(find.text('Total to pay'), findsOneWidget);
      expect(find.text('Priya pays Anish'), findsOneWidget);
      expect(find.text('Priya pays Rahul'), findsOneWidget);
      expect(find.text('anish@okicici'), findsOneWidget);
      expect(find.text('rahul@upi'), findsOneWidget);
      expect(find.text('Reconciled across 3 expenses'), findsOneWidget);
    });

    testWidgets('renders amount to receive and member UPI when getting back',
        (tester) async {
      // Anish: paid ₹12,000, share ₹4,000 -> net +₹8,000.
      // Multiple debtors (Priya & Vikram) so transfer bullets render!
      final statement = buildRichStatement(anish);
      expect(statement.memberGetsBack, isTrue);

      await tester.pumpWidget(
        wrap(
          MemberSettlementHeroCard(statement: statement, forExport: false),
          theme: AppTheme.dark,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Total to receive'), findsOneWidget);
      expect(find.textContaining('pays Anish'), findsWidgets);
      expect(find.text('anish@okicici'), findsWidgets);
      expect(find.byType(AnimatedAmount), findsWidgets);
    });

    testWidgets('renders all-settled verdict when settled to zero',
        (tester) async {
      final settlements = [
        Settlement(
          id: 's1',
          spaceId: tripSpace.id,
          fromPersonId: priya.id,
          toPersonId: anish.id,
          amountMinor: 250000,
          paymentMethod: PaymentMethod.upi,
          settledAtMs: day3Ms,
          sync: sync,
        ),
      ];
      final txs = [
        makeTx(
          id: 'tx_pair',
          title: 'Cab',
          amountMinor: 500000,
          splitMode: SplitMode.equal,
          categoryId: catTravel.id,
          paid: {anish.id: 500000},
          shares: {anish.id: 250000, priya.id: 250000},
        ),
      ];
      final statement = buildRichStatement(
        priya,
        settlements: settlements,
        overrideTxs: txs,
      );
      expect(statement.isSettled, isTrue);

      await tester.pumpWidget(
        wrap(MemberSettlementHeroCard(statement: statement, forExport: true)),
      );
      await tester.pump();

      expect(find.text('All settled — nothing to pay'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('BalanceWaterfallCard', () {
    testWidgets('renders without overflow on narrow 340px viewport with settlement',
        (tester) async {
      final settlements = [
        Settlement(
          id: 'set_1',
          spaceId: tripSpace.id,
          fromPersonId: priya.id,
          toPersonId: anish.id,
          amountMinor: 100000,
          paymentMethod: PaymentMethod.upi,
          note: 'Part payment',
          settledAtMs: day3Ms,
          sync: sync,
        ),
      ];
      final statement = buildRichStatement(priya, settlements: settlements);

      await tester.pumpWidget(
        wrap(
          BalanceWaterfallCard(statement: statement),
          width: 340,
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.text('Balance bridge'), findsOneWidget);
      expect(find.textContaining('Paid ₹4,000'), findsOneWidget);
      expect(find.textContaining('Share ₹6,500'), findsOneWidget);
      expect(find.textContaining('Settled ₹1,000'), findsOneWidget);
      expect(find.textContaining('−₹1,500 (owes)'), findsOneWidget);
    });

    testWidgets('renders receiving member bridge and unsplit note in dark theme',
        (tester) async {
      final txs = [
        makeTx(
          id: 'tx_split',
          title: 'Hotel',
          amountMinor: 600000,
          splitMode: SplitMode.equal,
          paid: {anish.id: 600000},
          shares: {anish.id: 300000, rahul.id: 300000},
        ),
        makeTx(
          id: 'tx_solo',
          title: 'Coffee',
          amountMinor: 50000,
          splitMode: SplitMode.none,
          paid: {anish.id: 50000},
        ),
      ];
      final statement = buildRichStatement(anish, overrideTxs: txs);
      expect(statement.unsplitSelfExpenseMinor, 50000);

      await tester.pumpWidget(
        wrap(
          BalanceWaterfallCard(statement: statement),
          theme: AppTheme.dark,
          width: 340,
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.textContaining('+₹3,000 (gets back)'), findsOneWidget);
      expect(find.textContaining('Personal unsplit spend'), findsOneWidget);
    });
  });

  group('TripPaidVsShareCard', () {
    testWidgets('renders all peers and highlights target member', (tester) async {
      final statement = buildRichStatement(rahul);

      await tester.pumpWidget(
        wrap(TripPaidVsShareCard(statement: statement)),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.text('Paid vs fair share'), findsOneWidget);
      expect(find.text('Total trip spend: ₹22,000'), findsOneWidget);
      expect(find.text('Anish'), findsOneWidget);
      expect(find.text('Rahul'), findsOneWidget);
      expect(find.text('Priya'), findsOneWidget);
      expect(find.text('Vikram'), findsOneWidget);
      expect(find.text('Fair share'), findsOneWidget);
    });

    testWidgets('handles zero-total empty state without NaN or overflow',
        (tester) async {
      final emptyStatement = buildRichStatement(anish, overrideTxs: const []);

      await tester.pumpWidget(
        wrap(
          TripPaidVsShareCard(statement: emptyStatement),
          width: 340,
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.text('Total trip spend: ₹0'), findsOneWidget);
      expect(find.text('Anish paid 0%'), findsOneWidget);
      expect(find.text('Others paid 0%'), findsOneWidget);
    });
  });

  group('MemberShareCompositionCard', () {
    testWidgets('renders ring, rollup Other category, split bar, and excluded banner',
        (tester) async {
      final txs = [
        for (final pair in [
          (catStay, 600000, SplitMode.equal),
          (catFood, 300000, SplitMode.exact),
          (catTravel, 200000, SplitMode.exact),
          (catFun, 150000, SplitMode.exact),
          (catDrinks, 100000, SplitMode.exact),
          (catMisc, 50000, SplitMode.exact),
        ])
          makeTx(
            id: 'tx_${pair.$1.id}',
            title: '${pair.$1.name} Bill',
            amountMinor: pair.$2,
            splitMode: pair.$3,
            categoryId: pair.$1.id,
            paid: {anish.id: pair.$2},
            shares: {anish.id: pair.$2 ~/ 2, rahul.id: pair.$2 ~/ 2},
          ),
        // Excluded from Anish
        makeTx(
          id: 'tx_excl',
          title: 'Private Taxi',
          amountMinor: 120000,
          splitMode: SplitMode.equal,
          categoryId: catTravel.id,
          paid: {priya.id: 120000},
          shares: {priya.id: 60000, vikram.id: 60000},
        ),
      ];
      final statement = buildRichStatement(anish, overrideTxs: txs);

      await tester.pumpWidget(
        wrap(MemberShareCompositionCard(statement: statement), width: 340),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.text('Where your share went'), findsOneWidget);
      expect(find.text('Stay'), findsOneWidget);
      expect(find.text('Other'), findsOneWidget);
      expect(find.text('Common vs specific splits'), findsOneWidget);
      expect(find.text('Equally shared with group'), findsOneWidget);
      expect(find.text('Specific / custom splits'), findsOneWidget);
      expect(
        find.text('Not charged for 1 other trip expense (₹1,200 total)'),
        findsOneWidget,
      );
    });
  });

  group('MemberStatementExportCard', () {
    testWidgets('renders cleanly at width 420 and captures via RepaintBoundary',
        (tester) async {
      final settlements = [
        Settlement(
          id: 'set_export',
          spaceId: tripSpace.id,
          fromPersonId: priya.id,
          toPersonId: anish.id,
          amountMinor: 50000,
          paymentMethod: PaymentMethod.upi,
          note: 'Advance',
          settledAtMs: day2Ms,
          sync: sync,
        ),
      ];
      final statement = buildRichStatement(priya, settlements: settlements);
      final boundaryKey = GlobalKey();

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: SingleChildScrollView(
              child: Center(
                child: RepaintBoundary(
                  key: boundaryKey,
                  child: MemberStatementExportCard(
                    statement: statement,
                    peopleById: peopleById,
                    width: 420,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.text('COLLECTIONS · EXPENSE STATEMENT'), findsOneWidget);
      expect(find.text('Itemized expenses'), findsOneWidget);
      expect(find.text('Beach Villa Stay'), findsOneWidget);
      expect(find.text('Seafood Dinner'), findsOneWidget);
      expect(find.text('Couple Spa'), findsOneWidget);
      expect(find.text('Recorded settlements'), findsOneWidget);
      expect(find.text('Priya paid Anish'), findsOneWidget);
      expect(find.text('Generated with Collections · All totals verified'),
          findsOneWidget);
      expect(find.byType(AnimatedAmount), findsNothing);

      // Verify RepaintBoundary can actually rasterize a frame cleanly.
      final boundary = boundaryKey.currentContext!.findRenderObject()!
          as RenderRepaintBoundary;
      final ui.Image image = await tester.runAsync(
            () => boundary.toImage(pixelRatio: 1.0),
          ) ??
          (throw StateError('Failed to rasterize export card'));
      expect(image.width, 420);
      expect(image.height, greaterThan(400));
      image.dispose();
    });

    testWidgets('renders cleanly in dark theme at width 420', (tester) async {
      final statement = buildRichStatement(rahul);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: Scaffold(
            body: SingleChildScrollView(
              child: Center(
                child: MemberStatementExportCard(
                  statement: statement,
                  peopleById: peopleById,
                  width: 420,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.text('Balance bridge'), findsOneWidget);
      expect(find.text('Paid vs fair share'), findsOneWidget);
      expect(find.text('Where your share went'), findsOneWidget);
      expect(find.text('Itemized expenses'), findsOneWidget);
    });

    testWidgets('uses Organizer instead of default You when exporting',
        (tester) async {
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
          id: 'tx_you_owes',
          title: 'Cab Ride',
          amountMinor: 100000,
          splitMode: SplitMode.equal,
          paid: {rahul.id: 100000},
          shares: {defaultSelf.id: 50000, rahul.id: 50000},
        ),
      ];
      final settlements = [
        Settlement(
          id: 's_partial',
          spaceId: tripSpace.id,
          fromPersonId: defaultSelf.id,
          toPersonId: rahul.id,
          amountMinor: 20000,
          paymentMethod: PaymentMethod.upi,
          settledAtMs: day2Ms,
          sync: sync,
        ),
      ];
      final details = buildBalanceDetails(txs, settlements);
      final balanceMap = {
        for (final b in details.balances) b.personId: b.netMinor,
      };
      final statement = computeMemberStatement(
        space: tripSpace,
        member: defaultSelf,
        transactions: txs,
        balanceDetails: details,
        peopleById: localPeople,
        spaceMembers: [defaultSelf, rahul],
        simplifiedTransfers: SettlementEngine.simplify(balanceMap),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: SingleChildScrollView(
              child: Center(
                child: MemberStatementExportCard(
                  statement: statement,
                  peopleById: localPeople,
                  width: 420,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.text('Organizer pays Rahul'), findsOneWidget);
      expect(find.text('Organizer paid 0%'), findsOneWidget);
      expect(find.text('Organizer paid Rahul'), findsOneWidget);
      expect(find.text('You pays Rahul'), findsNothing);
      expect(find.text('You paid Rahul'), findsNothing);
    });

    testWidgets('supports paginated summary and continuation pages',
        (tester) async {
      final settlements = [
        Settlement(
          id: 'set_paged',
          spaceId: tripSpace.id,
          fromPersonId: priya.id,
          toPersonId: anish.id,
          amountMinor: 50000,
          paymentMethod: PaymentMethod.upi,
          settledAtMs: day2Ms,
          sync: sync,
        ),
      ];
      final txs = [
        for (var i = 0; i < 4; i++)
          makeTx(
            id: 'tx_p_$i',
            title: 'Paged Expense $i',
            amountMinor: 40000,
            splitMode: SplitMode.equal,
            categoryId: catFood.id,
            occurredAtMs: day1Ms + i * 1000,
            paid: {anish.id: 40000},
            shares: {anish.id: 20000, priya.id: 20000},
          ),
      ];
      final statement = buildRichStatement(
        priya,
        settlements: settlements,
        overrideTxs: txs,
      );
      final page1Lines = statement.includedExpenseLines.sublist(0, 2);
      final page2Lines = statement.includedExpenseLines.sublist(2, 4);

      // Page 1: summary + slice 1, no reconciliation bar or settlements.
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: SingleChildScrollView(
              child: Center(
                child: MemberStatementExportCard(
                  statement: statement,
                  peopleById: peopleById,
                  includeSummarySections: true,
                  expenseLinesOverride: page1Lines,
                  includeReconciliationAndSettlements: false,
                  pageNumber: 1,
                  totalPages: 2,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.text('Page 1 of 2'), findsOneWidget);
      expect(find.text('Balance bridge'), findsOneWidget);
      expect(find.text('Paged Expense 3'), findsOneWidget);
      expect(find.text('Paged Expense 2'), findsOneWidget);
      expect(find.text('Paged Expense 1'), findsNothing);
      expect(find.text('Recorded settlements'), findsNothing);
      expect(find.textContaining('Continued on page 2'), findsOneWidget);

      // Page 2: compact continuation header + slice 2 + reconciliation & settlements.
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: SingleChildScrollView(
              child: Center(
                child: MemberStatementExportCard(
                  statement: statement,
                  peopleById: peopleById,
                  includeSummarySections: false,
                  expenseLinesOverride: page2Lines,
                  includeReconciliationAndSettlements: true,
                  pageNumber: 2,
                  totalPages: 2,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.text('Page 2 of 2'), findsOneWidget);
      expect(find.text("Goa Trip · Priya's expenses (cont.)"), findsOneWidget);
      expect(find.text('Balance bridge'), findsNothing);
      expect(find.text('Paged Expense 1'), findsOneWidget);
      expect(find.text('Paged Expense 0'), findsOneWidget);
      expect(find.text('Paged Expense 3'), findsNothing);
      expect(find.text('Recorded settlements'), findsOneWidget);
      expect(
        find.text('Generated with Collections · All totals verified · Page 2 of 2'),
        findsOneWidget,
      );
    });
  });
}
