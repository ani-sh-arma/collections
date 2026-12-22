import 'package:collections/core/database/database.dart';
import 'package:collections/core/database/drift_device_identity_provider.dart';
import 'package:collections/core/database/drift_sync_outbox_writer.dart';
import 'package:collections/core/database/seed.dart' show selfPersonId;
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/repositories/drift/drift_person_repository.dart';
import 'package:collections/core/repositories/drift/drift_space_repository.dart';
import 'package:collections/core/repositories/drift/drift_transaction_repository.dart';
import 'package:collections/core/sync/sync_types.dart';
import 'package:collections/design/design.dart';
import 'package:collections/features/space_detail/balances/balances.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/sqlite_test_helper.dart';

void main() {
  ensureTestSqliteLoaded();

  late AppDatabase db;
  late DriftSpaceRepository spaceRepo;
  late DriftPersonRepository personRepo;
  late DriftTransactionRepository txRepo;

  late Space tripSpace;
  late Person self;
  late Person alice;
  late Person bob;
  late Person charlie;
  late List<Person> members;
  late Map<String, Person> peopleById;

  const nowMs = 1766100000000;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    final outbox = DriftSyncOutboxWriter(db);
    final deviceId = DriftDeviceIdentityProvider(db);
    spaceRepo = DriftSpaceRepository(db, outbox, deviceId);
    personRepo = DriftPersonRepository(db, outbox, deviceId);
    txRepo = DriftTransactionRepository(db, outbox, deviceId);

    self = await personRepo.getSelf();
    final sync = SyncMetadata.initial(nowMs: nowMs);

    alice = await personRepo.createPerson(
      Person(
        id: 'person_alice',
        name: 'Alice',
        avatarColorKey: 'coral',
        sync: sync,
      ),
    );
    bob = await personRepo.createPerson(
      Person(
        id: 'person_bob',
        name: 'Bob',
        avatarColorKey: 'jade',
        sync: sync,
      ),
    );
    charlie = await personRepo.createPerson(
      Person(
        id: 'person_charlie',
        name: 'Charlie',
        avatarColorKey: 'amber',
        sync: sync,
      ),
    );

    members = [self, alice, bob, charlie];
    peopleById = {for (final p in members) p.id: p};

    tripSpace = await spaceRepo.createSpace(
      Space(
        id: 'space_goa_trip',
        title: 'Goa trip',
        kind: SpaceKind.split,
        currencyCode: 'INR',
        dateMs: nowMs,
        enabledModules: {SpaceModule.activity, SpaceModule.balances},
        sync: sync,
      ),
      memberPersonIds: [for (final p in members) p.id],
    );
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

  Future<void> addExpense({
    required String id,
    required String title,
    required String payerId,
    required Map<String, int> sharesMinor,
    SplitMode splitMode = SplitMode.exact,
    int occurredAtMs = nowMs,
  }) async {
    final totalMinor = sharesMinor.values.fold<int>(0, (s, v) => s + v);
    final sync = SyncMetadata.initial(nowMs: occurredAtMs);
    await txRepo.saveTransaction(
      transaction: LedgerTransaction(
        id: id,
        spaceId: tripSpace.id,
        title: title,
        type: TransactionType.expense,
        amountMinor: totalMinor,
        currencyCode: 'INR',
        paymentMethod: PaymentMethod.upi,
        splitMode: splitMode,
        occurredAtMs: occurredAtMs,
        sync: sync,
      ),
      payments: [
        TransactionPayment(
          id: '${id}_pay',
          transactionId: id,
          personId: payerId,
          amountMinor: totalMinor,
          sync: sync,
        ),
      ],
      splits: [
        for (final entry in sharesMinor.entries)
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

  testWidgets(
    'shows common hero, expandable list, per-person breakdown, varying cards, filter chips, and navigates to PersonSpaceExpensesPage',
    (tester) async {
      await addExpense(
        id: 'tx_hotel',
        title: 'Hotel stay',
        payerId: self.id,
        splitMode: SplitMode.equal,
        occurredAtMs: nowMs + 1000,
        sharesMinor: {
          self.id: 100000,
          alice.id: 100000,
          bob.id: 100000,
          charlie.id: 100000,
        },
      );
      await addExpense(
        id: 'tx_dinner',
        title: 'Group dinner',
        payerId: alice.id,
        splitMode: SplitMode.equal,
        occurredAtMs: nowMs + 2000,
        sharesMinor: {
          self.id: 50000,
          alice.id: 50000,
          bob.id: 50000,
          charlie.id: 50000,
        },
      );
      await addExpense(
        id: 'tx_scooter',
        title: 'Scooter rental',
        payerId: alice.id,
        splitMode: SplitMode.equal,
        occurredAtMs: nowMs + 3000,
        sharesMinor: {
          alice.id: 50000,
          bob.id: 50000,
        },
      );
      await addExpense(
        id: 'tx_boat',
        title: 'Boat ride',
        payerId: bob.id,
        splitMode: SplitMode.equal,
        occurredAtMs: nowMs + 4000,
        sharesMinor: {
          self.id: 50000,
          alice.id: 50000,
          bob.id: 50000,
        },
      );
      await addExpense(
        id: 'tx_cocktails',
        title: 'Cocktails',
        payerId: charlie.id,
        splitMode: SplitMode.exact,
        occurredAtMs: nowMs + 5000,
        sharesMinor: {
          alice.id: 40000,
          bob.id: 30000,
          self.id: 20000,
          charlie.id: 10000,
        },
      );

      await tester.pumpWidget(
        wrap(
          CompareExpensesPage(
            space: tripSpace,
            peopleById: peopleById,
            members: members,
            transactionRepo: txRepo,
            selfPersonId: selfPersonId,
          ),
        ),
      );

      await pumpUntilFound(tester, find.text('Equally shared by everyone'));
      await tester.pumpAndSettle();

      // Hero card displays per-person common amount and total.
      expect(find.text('Equally shared by everyone'), findsOneWidget);
      expect(find.text('All 4 members'), findsOneWidget);
      expect(find.bySemanticsLabel('₹1,500'), findsOneWidget);
      expect(find.text('Total ₹6,000'), findsOneWidget);
      expect(find.text('2 expenses'), findsOneWidget);
      expect(find.text('View 2 shared expenses'), findsOneWidget);

      // Expand common expenses list.
      await tester.tap(find.byKey(const Key('compare_common_expand_button')));
      await tester.pumpAndSettle();

      expect(find.text('Hide 2 shared expenses'), findsOneWidget);
      expect(find.text('Hotel stay').hitTestable(), findsOneWidget);
      expect(find.text('Group dinner').hitTestable(), findsOneWidget);
      expect(find.text('₹1,000 each'), findsOneWidget);
      expect(find.text('₹500 each'), findsOneWidget);

      // Collapse again to keep the viewport tidy for scrolling assertions.
      await tester.tap(find.byKey(const Key('compare_common_expand_button')));
      await tester.pumpAndSettle();

      final verticalScrollable = find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
      );

      // Per-person breakdown shows formulas and delta / Lowest badges.
      await tester.scrollUntilVisible(
        find.text('Per-person breakdown'),
        200,
        scrollable: verticalScrollable,
      );
      await tester.pumpAndSettle();
      expect(find.text('Per-person breakdown'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.byKey(Key('compare_person_row_${charlie.id}')),
        200,
        scrollable: verticalScrollable,
      );
      await tester.pumpAndSettle();

      expect(
        find.text(
          'Common ₹1,500  +  Individual ₹1,400  =  ₹2,900',
          findRichText: true,
        ),
        findsOneWidget,
      );
      expect(
        find.text(
          'Common ₹1,500  +  Individual ₹1,300  =  ₹2,800',
          findRichText: true,
        ),
        findsOneWidget,
      );
      expect(
        find.text(
          'Common ₹1,500  +  Individual ₹700  =  ₹2,200',
          findRichText: true,
        ),
        findsOneWidget,
      );
      expect(
        find.text(
          'Common ₹1,500  +  Individual ₹100  =  ₹1,600',
          findRichText: true,
        ),
        findsOneWidget,
      );
      expect(find.text('+₹1,300'), findsOneWidget);
      expect(find.text('+₹1,200'), findsOneWidget);
      expect(find.text('+₹600'), findsOneWidget);
      expect(find.text('Lowest'), findsOneWidget);

      // Varying expenses section lists split badges, pills, and excluded notes.
      await tester.scrollUntilVisible(
        find.text('What caused the difference (3)'),
        200,
        scrollable: verticalScrollable,
      );
      await tester.pumpAndSettle();
      expect(find.text('What caused the difference (3)'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('Scooter rental'),
        250,
        scrollable: verticalScrollable,
      );
      await tester.pumpAndSettle();

      expect(find.text('2 of 4 • Equal'), findsOneWidget);
      expect(find.text('3 of 4 • Equal'), findsOneWidget);
      expect(find.text('Unequal split'), findsOneWidget);
      expect(find.text('Not included: You, Charlie'), findsOneWidget);
      expect(find.text('Not included: Charlie'), findsOneWidget);

      // Person filter chip narrows varying list to Charlie's expenses.
      final charlieChip = find.widgetWithText(ChoiceChip, 'Charlie');
      await tester.scrollUntilVisible(
        charlieChip,
        -250,
        scrollable: verticalScrollable,
      );
      await tester.pumpAndSettle();
      await tester.tap(charlieChip);
      await tester.pumpAndSettle();

      expect(find.text('Cocktails'), findsOneWidget);
      expect(find.text('Scooter rental'), findsNothing);
      expect(find.text('Boat ride'), findsNothing);

      // Tapping a person row opens PersonSpaceExpensesPage.
      final aliceRow = find.byKey(Key('compare_person_row_${alice.id}'));
      await tester.scrollUntilVisible(
        aliceRow,
        -250,
        scrollable: verticalScrollable,
      );
      await tester.pumpAndSettle();
      await tester.tap(aliceRow);
      await pumpUntilFound(tester, find.byType(PersonSpaceExpensesPage));
      await tester.pumpAndSettle();

      expect(find.text("Alice's expenses"), findsOneWidget);

      await disposeWidgetTree(tester);
    },
  );

  testWidgets(
    'shows empty-for-person card when filtering to a member with no individual expenses',
    (tester) async {
      await addExpense(
        id: 'tx_common_only',
        title: 'Villa booking',
        payerId: self.id,
        splitMode: SplitMode.equal,
        sharesMinor: {
          self.id: 100000,
          alice.id: 100000,
          bob.id: 100000,
          charlie.id: 100000,
        },
      );
      await addExpense(
        id: 'tx_subset_ab',
        title: 'Kayaking',
        payerId: alice.id,
        splitMode: SplitMode.equal,
        occurredAtMs: nowMs + 1000,
        sharesMinor: {
          alice.id: 50000,
          bob.id: 50000,
        },
      );

      await tester.pumpWidget(
        wrap(
          CompareExpensesPage(
            space: tripSpace,
            peopleById: peopleById,
            members: members,
            transactionRepo: txRepo,
            selfPersonId: selfPersonId,
          ),
        ),
      );

      await pumpUntilFound(tester, find.text('What caused the difference (1)'));
      await tester.pumpAndSettle();

      final charlieChip = find.widgetWithText(ChoiceChip, 'Charlie');
      await tester.scrollUntilVisible(charlieChip, 250);
      await tester.pumpAndSettle();
      await tester.tap(charlieChip);
      await tester.pumpAndSettle();

      expect(find.text('Charlie has no extra expenses'), findsOneWidget);
      expect(
        find.text('Only included in equally shared expenses.'),
        findsOneWidget,
      );
      expect(find.text('Kayaking'), findsNothing);

      await disposeWidgetTree(tester);
    },
  );

  testWidgets('all-equal trip shows Everyone spent equally state', (
    tester,
  ) async {
    await addExpense(
      id: 'tx_equal_1',
      title: 'Airbnb',
      payerId: self.id,
      splitMode: SplitMode.equal,
      sharesMinor: {
        self.id: 200000,
        alice.id: 200000,
        bob.id: 200000,
        charlie.id: 200000,
      },
    );

    await tester.pumpWidget(
      wrap(
        CompareExpensesPage(
          space: tripSpace,
          peopleById: peopleById,
          members: members,
          transactionRepo: txRepo,
          selfPersonId: selfPersonId,
        ),
      ),
    );

    await pumpUntilFound(tester, find.text('Equally shared by everyone'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('Everyone spent equally'),
      200,
    );
    await tester.pumpAndSettle();

    expect(find.text('What caused the difference (0)'), findsOneWidget);
    expect(find.text('Everyone spent equally'), findsOneWidget);
    expect(find.text('~'), findsNothing);
    expect(
      find.text(
        'All expenses in this space were split equally among all 4 participants.',
      ),
      findsOneWidget,
    );

    await disposeWidgetTree(tester);
  });

  testWidgets(
    '3-person remainder equal split shows approximate prefix and rounding-difference copy',
    (tester) async {
      final threeMembers = [self, alice, bob];
      final threePeopleById = {for (final p in threeMembers) p.id: p};

      await addExpense(
        id: 'tx_tea_rounding',
        title: 'Tea & snacks',
        payerId: alice.id,
        splitMode: SplitMode.equal,
        sharesMinor: {
          self.id: 3334,
          alice.id: 3333,
          bob.id: 3333,
        },
      );

      await tester.pumpWidget(
        wrap(
          CompareExpensesPage(
            space: tripSpace,
            peopleById: threePeopleById,
            members: threeMembers,
            transactionRepo: txRepo,
            selfPersonId: selfPersonId,
          ),
        ),
      );

      await pumpUntilFound(tester, find.text('Equally shared by everyone'));
      await tester.pumpAndSettle();

      // Hero card marks the rounded average with ~.
      expect(find.text('~'), findsOneWidget);
      expect(find.bySemanticsLabel('₹33.33'), findsOneWidget);

      // Expanded common row also marks the per-person share with ~.
      await tester.tap(find.byKey(const Key('compare_common_expand_button')));
      await tester.pumpAndSettle();
      expect(find.text('~₹33.33 each'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('Equally split (rounding difference)'),
        200,
      );
      await tester.pumpAndSettle();

      expect(find.text('What caused the difference (0)'), findsOneWidget);
      expect(find.text('Everyone spent equally'), findsNothing);
      expect(find.text('Equally split (rounding difference)'), findsOneWidget);
      expect(
        find.text(
          'All expenses were split equally among all 3 participants; the ₹0.01 difference is from rounding remainders.',
        ),
        findsOneWidget,
      );

      await disposeWidgetTree(tester);
    },
  );

  testWidgets(
    '3-person exact split with 1-paisa difference is shown as causing a difference, not rounding',
    (tester) async {
      final threeMembers = [self, alice, bob];
      final threePeopleById = {for (final p in threeMembers) p.id: p};

      await addExpense(
        id: 'tx_tea_exact',
        title: 'Tea & snacks (exact)',
        payerId: alice.id,
        splitMode: SplitMode.exact,
        sharesMinor: {
          self.id: 3334,
          alice.id: 3333,
          bob.id: 3333,
        },
      );

      await tester.pumpWidget(
        wrap(
          CompareExpensesPage(
            space: tripSpace,
            peopleById: threePeopleById,
            members: threeMembers,
            transactionRepo: txRepo,
            selfPersonId: selfPersonId,
          ),
        ),
      );

      await pumpUntilFound(tester, find.text('What caused the difference (1)'));
      await tester.pumpAndSettle();

      expect(find.text('Equally split (rounding difference)'), findsNothing);
      expect(find.text('Everyone spent equally'), findsNothing);
      expect(find.text('What caused the difference (1)'), findsOneWidget);

      final verticalScrollable = find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
      );
      await tester.scrollUntilVisible(
        find.text('Tea & snacks (exact)'),
        200,
        scrollable: verticalScrollable,
      );
      await tester.pumpAndSettle();

      expect(find.text('Tea & snacks (exact)'), findsOneWidget);

      await disposeWidgetTree(tester);
    },
  );

  testWidgets('empty space shows No expenses to compare state', (tester) async {
    await tester.pumpWidget(
      wrap(
        CompareExpensesPage(
          space: tripSpace,
          peopleById: peopleById,
          members: members,
          transactionRepo: txRepo,
          selfPersonId: selfPersonId,
        ),
      ),
    );

    await pumpUntilFound(tester, find.text('No expenses to compare'));
    await tester.pumpAndSettle();

    expect(find.text('No expenses to compare'), findsOneWidget);

    await disposeWidgetTree(tester);
  });
}
