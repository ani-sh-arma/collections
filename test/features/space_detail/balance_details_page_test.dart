import 'package:collections/core/database/database.dart';
import 'package:collections/core/database/drift_device_identity_provider.dart';
import 'package:collections/core/database/drift_sync_outbox_writer.dart';
import 'package:collections/core/database/seed.dart' show selfPersonId;
import 'package:collections/core/domain/domain.dart';
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/repositories/drift/drift_person_repository.dart';
import 'package:collections/core/repositories/drift/drift_settlement_repository.dart';
import 'package:collections/core/repositories/drift/drift_space_repository.dart';
import 'package:collections/core/repositories/drift/drift_transaction_repository.dart';
import 'package:collections/core/sync/sync_types.dart';
import 'package:collections/design/design.dart';
import 'package:collections/features/common/date_labels.dart';
import 'package:collections/features/space_detail/balances/balances.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
  late Person self;
  late Person alice;
  late Person bob;
  late Person charlie;
  late Map<String, Person> peopleById;

  const baseMs = 1766100000000;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    final outbox = DriftSyncOutboxWriter(db);
    final deviceId = DriftDeviceIdentityProvider(db);
    spaceRepo = DriftSpaceRepository(db, outbox, deviceId);
    personRepo = DriftPersonRepository(db, outbox, deviceId);
    txRepo = DriftTransactionRepository(db, outbox, deviceId);
    settlementRepo = DriftSettlementRepository(db, outbox, deviceId);

    self = await personRepo.getSelf();
    final sync = SyncMetadata.initial(nowMs: baseMs);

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
        id: 'space_details_trip',
        title: 'Manali trip',
        kind: SpaceKind.split,
        currencyCode: 'INR',
        dateMs: baseMs,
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
      home: child,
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

  Future<void> saveExpense({
    required String id,
    required String title,
    required int totalMinor,
    required Map<String, int> paidMinor,
    required Map<String, int> owedMinor,
    int? occurredAtMs,
  }) async {
    final ts = occurredAtMs ?? baseMs;
    final sync = SyncMetadata.initial(nowMs: ts);
    await txRepo.saveTransaction(
      transaction: LedgerTransaction(
        id: id,
        spaceId: tripSpace.id,
        title: title,
        type: TransactionType.expense,
        amountMinor: totalMinor,
        currencyCode: 'INR',
        paymentMethod: PaymentMethod.upi,
        splitMode: SplitMode.exact,
        occurredAtMs: ts,
        sync: sync,
      ),
      payments: [
        for (final entry in paidMinor.entries)
          TransactionPayment(
            id: '${id}_pay_${entry.key}',
            transactionId: id,
            personId: entry.key,
            amountMinor: entry.value,
            sync: sync,
          ),
      ],
      splits: [
        for (final entry in owedMinor.entries)
          TransactionSplit(
            id: '${id}_split_${entry.key}',
            transactionId: id,
            personId: entry.key,
            shareMinor: entry.value,
            inputValue: entry.value,
            sync: sync,
          ),
      ],
    );
  }

  group('formatFullPaymentDetailsSummary', () {
    test('formats traces, obligations, self-paid entries, and settlements', () {
      final traces = [
        TransactionTransferTrace(
          transactionId: 'tx_1',
          title: 'Dinner',
          occurredAtMs: baseMs,
          totalAmountMinor: 200000,
          paidMinor: {bob.id: 200000},
          owedMinor: {alice.id: 100000, bob.id: 100000},
          obligations: [
            PaymentObligation(
              fromPersonId: alice.id,
              toPersonId: bob.id,
              amountMinor: 100000,
            ),
          ],
        ),
        TransactionTransferTrace(
          transactionId: 'tx_2',
          title: 'Personal coffee',
          occurredAtMs: baseMs + 1000,
          totalAmountMinor: 15000,
          paidMinor: {alice.id: 15000},
          owedMinor: {alice.id: 15000},
          obligations: const [],
        ),
      ];
      final settlements = [
        Settlement(
          id: 's_1',
          spaceId: tripSpace.id,
          fromPersonId: alice.id,
          toPersonId: bob.id,
          amountMinor: 50000,
          paymentMethod: PaymentMethod.upi,
          note: 'GPay',
          settledAtMs: baseMs + 2000,
          sync: SyncMetadata.initial(nowMs: baseMs + 2000),
        ),
      ];

      final summary = formatFullPaymentDetailsSummary(
        space: tripSpace,
        traces: traces,
        settlements: settlements,
        peopleById: peopleById,
      );

      expect(summary, contains('Manali trip'));
      expect(summary, contains('Full payment details'));
      expect(summary, contains('Dinner (${formatShortDate(baseMs)}) — ₹2,000'));
      expect(summary, contains('Paid by Bob'));
      expect(summary, contains('- Alice pays Bob ₹1,000'));
      expect(summary, contains('- No transfer needed (self-paid)'));
      expect(summary, contains('Recorded settlements'));
      expect(
        summary,
        contains(
          '- Alice paid Bob ₹500 (${formatShortDate(baseMs + 2000)}, UPI, GPay)',
        ),
      );
    });
  });

  group('BalanceDetailsPage', () {
    testWidgets(
      'Direct tab shows direct pairwise transfers for A->B->C chain',
      (tester) async {
        await saveExpense(
          id: 'tx_ab',
          title: 'Cab',
          totalMinor: 50000,
          paidMinor: {bob.id: 50000},
          owedMinor: {alice.id: 50000},
        );
        await saveExpense(
          id: 'tx_bc',
          title: 'Dinner',
          totalMinor: 50000,
          paidMinor: {charlie.id: 50000},
          owedMinor: {bob.id: 50000},
        );

        await tester.pumpWidget(
          wrap(
            BalanceDetailsPage(
              space: tripSpace,
              peopleById: peopleById,
              settlementRepo: settlementRepo,
              selfPersonId: selfPersonId,
            ),
          ),
        );

        await pumpUntilFound(tester, find.text('Alice pays Bob'));
        await tester.pumpAndSettle();

        expect(find.text('Alice pays Bob'), findsOneWidget);
        expect(find.text('Bob pays Charlie'), findsOneWidget);
        expect(find.text('Alice pays Charlie'), findsNothing);

        await disposeWidgetTree(tester);
      },
    );

    testWidgets(
      'expands and collapses accordion breakdown for multi-event pair',
      (tester) async {
        // 1. Bob pays ₹2,000 split equally with Alice (Alice owes Bob ₹1,000)
        await saveExpense(
          id: 'tx_hotel',
          title: 'Hotel',
          totalMinor: 200000,
          paidMinor: {bob.id: 200000},
          owedMinor: {alice.id: 100000, bob.id: 100000},
          occurredAtMs: baseMs,
        );
        // 2. Alice pays ₹600 split equally with Bob (Bob owes Alice ₹300 offset)
        await saveExpense(
          id: 'tx_snacks',
          title: 'Snacks',
          totalMinor: 60000,
          paidMinor: {alice.id: 60000},
          owedMinor: {alice.id: 30000, bob.id: 30000},
          occurredAtMs: baseMs + 86400000,
        );
        // 3. Alice settles ₹200 with Bob
        await settlementRepo.recordSettlement(
          Settlement(
            id: 'settle_partial',
            spaceId: tripSpace.id,
            fromPersonId: alice.id,
            toPersonId: bob.id,
            amountMinor: 20000,
            paymentMethod: PaymentMethod.upi,
            note: 'GPay partial',
            settledAtMs: baseMs + 172800000,
            sync: SyncMetadata.initial(nowMs: baseMs + 172800000),
          ),
        );

        await tester.pumpWidget(
          wrap(
            BalanceDetailsPage(
              space: tripSpace,
              peopleById: peopleById,
              settlementRepo: settlementRepo,
              selfPersonId: selfPersonId,
            ),
          ),
        );

        await pumpUntilFound(tester, find.text('Alice pays Bob'));
        await tester.pumpAndSettle();

        expect(find.text('3 items • View calculation'), findsOneWidget);
        expect(
          tester.widget<AnimatedCrossFade>(find.byType(AnimatedCrossFade)).crossFadeState,
          CrossFadeState.showFirst,
        );

        final header = find.byKey(
          Key('direct_transfer_header_${alice.id}_${bob.id}'),
        );
        await tester.tap(header);
        await tester.pumpAndSettle();

        expect(find.text('3 items • Hide calculation'), findsOneWidget);
        expect(find.text('How this was calculated'), findsOneWidget);
        expect(find.text('Hotel'), findsOneWidget);
        expect(find.text('Snacks'), findsOneWidget);
        expect(find.text('Settlement'), findsOneWidget);
        expect(find.text(formatShortDate(baseMs)), findsOneWidget);
        expect(find.text('+₹1,000'), findsOneWidget);
        expect(find.text('-₹300'), findsWidgets);
        expect(find.text('-₹200'), findsWidgets);
        expect(find.text('Alice owed Bob'), findsOneWidget);
        expect(find.text('Less Bob owed Alice'), findsOneWidget);
        expect(find.text('Less settled by Alice'), findsOneWidget);
        expect(find.text('Net Alice pays Bob'), findsOneWidget);
        expect(find.text('₹500'), findsWidgets);

        // Collapse on second tap.
        await tester.tap(header);
        await tester.pumpAndSettle();

        expect(find.text('3 items • View calculation'), findsOneWidget);
        final crossFade = tester.widget<AnimatedCrossFade>(
          find.byType(AnimatedCrossFade),
        );
        expect(crossFade.crossFadeState, CrossFadeState.showFirst);

        await disposeWidgetTree(tester);
      },
    );

    testWidgets(
      'Full details tab shows payment trace, own-share footnote, settlements, and person filters',
      (tester) async {
        await saveExpense(
          id: 'tx_dinner',
          title: 'Dinner',
          totalMinor: 300000,
          paidMinor: {bob.id: 300000},
          owedMinor: {alice.id: 100000, bob.id: 100000, charlie.id: 100000},
          occurredAtMs: baseMs,
        );
        await saveExpense(
          id: 'tx_coffee',
          title: 'Coffee',
          totalMinor: 40000,
          paidMinor: {alice.id: 40000},
          owedMinor: {alice.id: 20000, charlie.id: 20000},
          occurredAtMs: baseMs + 3600000,
        );
        await settlementRepo.recordSettlement(
          Settlement(
            id: 'settle_ab',
            spaceId: tripSpace.id,
            fromPersonId: alice.id,
            toPersonId: bob.id,
            amountMinor: 50000,
            paymentMethod: PaymentMethod.upi,
            note: 'Part 1',
            settledAtMs: baseMs + 7200000,
            sync: SyncMetadata.initial(nowMs: baseMs + 7200000),
          ),
        );

        await tester.pumpWidget(
          wrap(
            BalanceDetailsPage(
              space: tripSpace,
              peopleById: peopleById,
              settlementRepo: settlementRepo,
              selfPersonId: selfPersonId,
            ),
          ),
        );

        await pumpUntilFound(tester, find.text('Full details'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Full details'));
        await tester.pumpAndSettle();

        expect(find.text('Dinner'), findsOneWidget);
        expect(find.text('Paid by Bob'), findsOneWidget);
        expect(find.text('Alice pays Bob'), findsOneWidget);
        expect(find.text('Charlie pays Bob'), findsOneWidget);
        expect(find.text('Own share: Bob ₹1,000'), findsOneWidget);

        expect(find.text('Coffee'), findsOneWidget);
        expect(find.text('Paid by Alice'), findsOneWidget);
        expect(find.text('Charlie pays Alice'), findsOneWidget);
        expect(find.text('Own share: Alice ₹200'), findsOneWidget);

        expect(find.text('Recorded settlements'), findsOneWidget);
        await tester.scrollUntilVisible(
          find.text('Alice paid Bob'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('Alice paid Bob'), findsOneWidget);

        // Scroll back up to filter chips.
        await tester.scrollUntilVisible(
          find.widgetWithText(ChoiceChip, 'Bob'),
          -200,
          scrollable: find.byType(Scrollable).first,
        );
        // Filter to Bob -> Coffee (Alice/Charlie only) should be hidden.
        await tester.tap(find.widgetWithText(ChoiceChip, 'Bob'));
        await tester.pumpAndSettle();

        expect(find.text('Dinner'), findsOneWidget);
        expect(find.text('Coffee'), findsNothing);
        expect(find.text('Alice paid Bob'), findsOneWidget);

        // Filter back to All -> Coffee reappears.
        await tester.tap(find.widgetWithText(ChoiceChip, 'All'));
        await tester.pumpAndSettle();
        expect(find.text('Coffee'), findsOneWidget);

        await disposeWidgetTree(tester);
      },
    );

    testWidgets(
      'Mark settled works from Direct tab and is hidden when space is locked or archived',
      (tester) async {
        await saveExpense(
          id: 'tx_direct_settle',
          title: 'Tickets',
          totalMinor: 50000,
          paidMinor: {bob.id: 50000},
          owedMinor: {alice.id: 50000},
        );

        await tester.pumpWidget(
          wrap(
            BalanceDetailsPage(
              space: tripSpace,
              peopleById: peopleById,
              settlementRepo: settlementRepo,
              selfPersonId: selfPersonId,
            ),
          ),
        );

        await pumpUntilFound(tester, find.text('Mark settled'));
        await tester.pumpAndSettle();

        // Tapping Mark settled should NOT expand the accordion.
        await tester.tap(find.text('Mark settled'));
        await tester.pumpAndSettle();
        expect(find.text('Record settlement'), findsOneWidget);
        expect(
          tester.widget<AnimatedCrossFade>(find.byType(AnimatedCrossFade)).crossFadeState,
          CrossFadeState.showFirst,
        );

        await tester.tap(
          find.descendant(
            of: find.byType(BottomSheet),
            matching: find.text('Mark settled'),
          ),
        );
        await pumpUntilFound(tester, find.text('All settled'));
        await tester.pumpAndSettle();

        expect(find.text('No direct transfers pending.'), findsOneWidget);
        expect(find.text('Settlement recorded'), findsOneWidget);

        // Add another expense and render locked space.
        await saveExpense(
          id: 'tx_direct_locked',
          title: 'Taxi',
          totalMinor: 30000,
          paidMinor: {charlie.id: 30000},
          owedMinor: {alice.id: 30000},
        );

        await tester.pumpWidget(
          wrap(
            BalanceDetailsPage(
              space: tripSpace.copyWith(isLocked: true),
              peopleById: peopleById,
              settlementRepo: settlementRepo,
              selfPersonId: selfPersonId,
            ),
          ),
        );
        await pumpUntilFound(tester, find.text('Alice pays Charlie'));
        await tester.pumpAndSettle();
        expect(find.text('Mark settled'), findsNothing);

        // Archived space also hides Mark settled.
        await tester.pumpWidget(
          wrap(
            BalanceDetailsPage(
              space: tripSpace.copyWith(isArchived: true),
              peopleById: peopleById,
              settlementRepo: settlementRepo,
              selfPersonId: selfPersonId,
            ),
          ),
        );
        await pumpUntilFound(tester, find.text('Alice pays Charlie'));
        await tester.pumpAndSettle();
        expect(find.text('Mark settled'), findsNothing);

        await disposeWidgetTree(tester);
      },
    );

    testWidgets(
      'Full details Copy summary respects active person filter chip',
      (tester) async {
        String? copiedText;
        final messenger = tester.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            final args = call.arguments as Map<dynamic, dynamic>;
            copiedText = args['text'] as String?;
          }
          return null;
        });
        addTearDown(
          () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
        );

        await saveExpense(
          id: 'tx_dinner_copy',
          title: 'Dinner',
          totalMinor: 300000,
          paidMinor: {bob.id: 300000},
          owedMinor: {alice.id: 100000, bob.id: 100000, charlie.id: 100000},
          occurredAtMs: baseMs,
        );
        await saveExpense(
          id: 'tx_coffee_copy',
          title: 'Coffee',
          totalMinor: 40000,
          paidMinor: {alice.id: 40000},
          owedMinor: {alice.id: 20000, charlie.id: 20000},
          occurredAtMs: baseMs + 3600000,
        );
        await settlementRepo.recordSettlement(
          Settlement(
            id: 'settle_ab_copy',
            spaceId: tripSpace.id,
            fromPersonId: alice.id,
            toPersonId: bob.id,
            amountMinor: 50000,
            paymentMethod: PaymentMethod.upi,
            note: 'Part 1',
            settledAtMs: baseMs + 7200000,
            sync: SyncMetadata.initial(nowMs: baseMs + 7200000),
          ),
        );

        await tester.pumpWidget(
          wrap(
            BalanceDetailsPage(
              space: tripSpace,
              peopleById: peopleById,
              settlementRepo: settlementRepo,
              selfPersonId: selfPersonId,
            ),
          ),
        );

        await pumpUntilFound(tester, find.text('Full details'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Full details'));
        await tester.pumpAndSettle();

        // With All selected, Copy summary includes both Dinner and Coffee.
        await tester.tap(find.byTooltip('Copy summary'));
        await tester.pumpAndSettle();
        expect(copiedText, isNotNull);
        expect(copiedText, contains('Dinner'));
        expect(copiedText, contains('Coffee'));
        expect(copiedText, contains('Alice paid Bob'));

        // Filter to Bob -> Copy summary excludes Coffee (Alice & Charlie only).
        copiedText = null;
        await tester.tap(find.widgetWithText(ChoiceChip, 'Bob'));
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('Copy summary'));
        await tester.pumpAndSettle();
        expect(copiedText, isNotNull);
        expect(copiedText, contains('Dinner'));
        expect(copiedText, contains('Alice paid Bob'));
        expect(copiedText, isNot(contains('Coffee')));

        await disposeWidgetTree(tester);
      },
    );
  });
}
