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
import 'package:collections/features/space_detail/activity/activity_filter.dart';
import 'package:collections/features/space_detail/activity/activity_tab.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/sqlite_test_helper.dart';

TransactionWithDetails _makeTx({
  required String id,
  String spaceId = 'space_1',
  String title = 'Entry',
  TransactionType type = TransactionType.expense,
  int amountMinor = 10000,
  PaymentMethod paymentMethod = PaymentMethod.upi,
  SplitMode splitMode = SplitMode.none,
  String? categoryId,
  required DateTime occurredAt,
  List<(String personId, int amountMinor)> payments = const [],
  List<(String personId, int shareMinor)> splits = const [],
}) {
  final ms = occurredAt.millisecondsSinceEpoch;
  final sync = SyncMetadata.initial(nowMs: ms);
  return TransactionWithDetails(
    transaction: LedgerTransaction(
      id: id,
      spaceId: spaceId,
      title: title,
      type: type,
      amountMinor: amountMinor,
      currencyCode: 'INR',
      paymentMethod: paymentMethod,
      splitMode: splitMode,
      categoryId: categoryId,
      occurredAtMs: ms,
      sync: sync,
    ),
    payments: [
      for (var i = 0; i < payments.length; i++)
        TransactionPayment(
          id: '${id}_p$i',
          transactionId: id,
          personId: payments[i].$1,
          amountMinor: payments[i].$2,
          sync: sync,
        ),
    ],
    splits: [
      for (var i = 0; i < splits.length; i++)
        TransactionSplit(
          id: '${id}_s$i',
          transactionId: id,
          personId: splits[i].$1,
          shareMinor: splits[i].$2,
          sync: sync,
        ),
    ],
  );
}

Category _makeCategory(String id, String name, {int position = 0, String colorKey = 'cobalt', String iconKey = 'restaurant'}) {
  return Category(
    id: id,
    name: name,
    colorKey: colorKey,
    iconKey: iconKey,
    position: position,
    sync: SyncMetadata.initial(nowMs: 1000),
  );
}

void main() {
  ensureTestSqliteLoaded();

  group('ActivityFilter unit tests', () {
    final now = DateTime(2026, 12, 24, 15, 30);

    final dinnerSplit = _makeTx(
      id: 'tx_1',
      title: 'Beach dinner',
      type: TransactionType.expense,
      amountMinor: 120000, // ₹1,200
      paymentMethod: PaymentMethod.upi,
      splitMode: SplitMode.equal,
      categoryId: 'cat_food',
      occurredAt: DateTime(2026, 12, 24, 10, 0),
      payments: [('rohan', 120000), ('priya', 0)],
      splits: [(selfPersonId, 60000), ('rohan', 60000), ('priya', 0)],
    );

    final taxiUnsplit = _makeTx(
      id: 'tx_2',
      title: 'Airport taxi',
      type: TransactionType.expense,
      amountMinor: 50000, // ₹500
      paymentMethod: PaymentMethod.cash,
      splitMode: SplitMode.none,
      categoryId: 'cat_travel',
      occurredAt: DateTime(2026, 12, 18, 8, 0), // 6 days ago
      payments: [(selfPersonId, 50000)],
    );

    final uncategorizedIncome = _makeTx(
      id: 'tx_3',
      title: 'Refund',
      type: TransactionType.income,
      amountMinor: 30000, // ₹300
      paymentMethod: PaymentMethod.bank,
      splitMode: SplitMode.none,
      categoryId: null,
      occurredAt: DateTime(2026, 12, 1, 12, 0), // this month, > 7 days ago
      payments: [('priya', 30000)],
    );

    final oldIou = _makeTx(
      id: 'tx_4',
      title: 'Movie ticket IOU',
      type: TransactionType.iou,
      amountMinor: 25000, // ₹250
      paymentMethod: PaymentMethod.card,
      splitMode: SplitMode.exact,
      categoryId: 'cat_fun',
      occurredAt: DateTime(2026, 11, 25, 20, 0), // 29 days ago, previous month
      payments: [('priya', 25000)],
      splits: [('rohan', 25000)],
    );

    final ancientTx = _makeTx(
      id: 'tx_5',
      title: 'Old bill',
      type: TransactionType.poolOut,
      amountMinor: 80000, // ₹800
      paymentMethod: PaymentMethod.other,
      splitMode: SplitMode.none,
      categoryId: 'cat_travel',
      occurredAt: DateTime(2026, 11, 24, 9, 0), // 30 days ago
      payments: [('rohan', 80000)],
    );

    test('empty filter matches all entries and reports zero active criteria', () {
      const filter = ActivityFilter();
      expect(filter.isEmpty, isTrue);
      expect(filter.isNotEmpty, isFalse);
      expect(filter.activeCriteriaCount, 0);
      for (final tx in [dinnerSplit, taxiUnsplit, uncategorizedIncome, oldIou, ancientTx]) {
        expect(filter.matches(tx, now: now), isTrue);
      }
    });

    test('filters by single and multiple entry types (OR within dimension)', () {
      const expenseOnly = ActivityFilter(types: {TransactionType.expense});
      expect(expenseOnly.matches(dinnerSplit), isTrue);
      expect(expenseOnly.matches(taxiUnsplit), isTrue);
      expect(expenseOnly.matches(uncategorizedIncome), isFalse);
      expect(expenseOnly.matches(oldIou), isFalse);

      const expenseOrIou = ActivityFilter(
        types: {TransactionType.expense, TransactionType.iou},
      );
      expect(expenseOrIou.activeCriteriaCount, 1);
      expect(expenseOrIou.matches(dinnerSplit), isTrue);
      expect(expenseOrIou.matches(oldIou), isTrue);
      expect(expenseOrIou.matches(uncategorizedIncome), isFalse);
    });

    test('filters by category including uncategorizedFilterKey', () {
      const uncat = ActivityFilter(categoryIds: {uncategorizedFilterKey});
      expect(uncat.matches(uncategorizedIncome), isTrue);
      expect(uncat.matches(dinnerSplit), isFalse);

      const foodOrUncat = ActivityFilter(
        categoryIds: {'cat_food', uncategorizedFilterKey},
      );
      expect(foodOrUncat.matches(dinnerSplit), isTrue);
      expect(foodOrUncat.matches(uncategorizedIncome), isTrue);
      expect(foodOrUncat.matches(taxiUnsplit), isFalse);
    });

    test('paidByPersonIds matches positive payments only', () {
      const byRohan = ActivityFilter(paidByPersonIds: {'rohan'});
      expect(byRohan.matches(dinnerSplit), isTrue);
      expect(byRohan.matches(ancientTx), isTrue);
      expect(byRohan.matches(taxiUnsplit), isFalse);

      // Priya has a 0-amount payment on dinnerSplit, must not match.
      const byPriya = ActivityFilter(paidByPersonIds: {'priya'});
      expect(byPriya.matches(dinnerSplit), isFalse);
      expect(byPriya.matches(uncategorizedIncome), isTrue);
      expect(byPriya.matches(oldIou), isTrue);
    });

    test('participantPersonIds matches positive splits and unsplit expense payers', () {
      const withSelf = ActivityFilter(participantPersonIds: {selfPersonId});
      expect(withSelf.matches(dinnerSplit), isTrue); // positive split
      expect(withSelf.matches(taxiUnsplit), isTrue); // unsplit expense payer
      expect(withSelf.matches(oldIou), isFalse);

      // Priya has a 0-amount split on dinnerSplit -> must not match dinnerSplit.
      // Priya is payer on uncategorizedIncome (not expense) -> must not match.
      const withPriya = ActivityFilter(participantPersonIds: {'priya'});
      expect(withPriya.matches(dinnerSplit), isFalse);
      expect(withPriya.matches(uncategorizedIncome), isFalse);
    });

    test('filters by paymentMethod and splitMode', () {
      const upiOrCash = ActivityFilter(
        paymentMethods: {PaymentMethod.upi, PaymentMethod.cash},
      );
      expect(upiOrCash.matches(dinnerSplit), isTrue);
      expect(upiOrCash.matches(taxiUnsplit), isTrue);
      expect(upiOrCash.matches(oldIou), isFalse);

      const equalOrExact = ActivityFilter(
        splitModes: {SplitMode.equal, SplitMode.exact},
      );
      expect(equalOrExact.matches(dinnerSplit), isTrue);
      expect(equalOrExact.matches(oldIou), isTrue);
      expect(equalOrExact.matches(taxiUnsplit), isFalse);
    });

    test('date presets match local calendar boundaries accurately', () {
      const last7 = ActivityFilter(datePreset: ActivityDatePreset.last7Days);
      expect(last7.matches(dinnerSplit, now: now), isTrue); // today
      expect(last7.matches(taxiUnsplit, now: now), isTrue); // 6 days ago
      expect(last7.matches(uncategorizedIncome, now: now), isFalse); // 23 days ago
      final tomorrowTx = _makeTx(
        id: 'tx_future',
        occurredAt: DateTime(2026, 12, 25, 0, 1),
      );
      expect(last7.matches(tomorrowTx, now: now), isFalse);

      const last30 = ActivityFilter(datePreset: ActivityDatePreset.last30Days);
      expect(last30.matches(oldIou, now: now), isTrue); // 29 days ago
      expect(last30.matches(ancientTx, now: now), isFalse); // 30 days ago

      const thisMonth = ActivityFilter(datePreset: ActivityDatePreset.thisMonth);
      expect(thisMonth.matches(dinnerSplit, now: now), isTrue);
      expect(thisMonth.matches(uncategorizedIncome, now: now), isTrue); // Dec 1
      expect(thisMonth.matches(oldIou, now: now), isFalse); // Nov 25

      final custom = ActivityFilter(
        datePreset: ActivityDatePreset.custom,
        customStartDate: DateTime(2026, 11, 25, 23, 59),
        customEndDate: DateTime(2026, 12, 18, 0, 0),
      );
      expect(custom.matches(oldIou, now: now), isTrue); // inclusive start day
      expect(custom.matches(uncategorizedIncome, now: now), isTrue);
      expect(custom.matches(taxiUnsplit, now: now), isTrue); // inclusive end day
      expect(custom.matches(ancientTx, now: now), isFalse);
      expect(custom.matches(dinnerSplit, now: now), isFalse);

      const emptyCustom = ActivityFilter(datePreset: ActivityDatePreset.custom);
      expect(emptyCustom.hasDateFilter, isFalse);
      expect(emptyCustom.isEmpty, isTrue);
    });

    test('amount bounds are inclusive and combine cleanly', () {
      const minOnly = ActivityFilter(minAmountMinor: 50000);
      expect(minOnly.matches(taxiUnsplit), isTrue);
      expect(minOnly.matches(dinnerSplit), isTrue);
      expect(minOnly.matches(uncategorizedIncome), isFalse);

      const maxOnly = ActivityFilter(maxAmountMinor: 50000);
      expect(maxOnly.matches(taxiUnsplit), isTrue);
      expect(maxOnly.matches(oldIou), isTrue);
      expect(maxOnly.matches(dinnerSplit), isFalse);

      const range = ActivityFilter(
        minAmountMinor: 30000,
        maxAmountMinor: 80000,
      );
      expect(range.activeCriteriaCount, 1);
      expect(range.matches(uncategorizedIncome), isTrue);
      expect(range.matches(taxiUnsplit), isTrue);
      expect(range.matches(ancientTx), isTrue);
      expect(range.matches(oldIou), isFalse);
      expect(range.matches(dinnerSplit), isFalse);
    });

    test('combines AND across dimensions and counts active criteria', () {
      final filter = ActivityFilter(
        types: const {TransactionType.expense, TransactionType.iou},
        categoryIds: const {'cat_food', 'cat_fun'},
        paidByPersonIds: const {'rohan', 'priya'},
        datePreset: ActivityDatePreset.thisMonth,
        minAmountMinor: 100000,
      );
      expect(filter.activeCriteriaCount, 5);
      expect(filter.matches(dinnerSplit, now: now), isTrue);
      expect(filter.matches(oldIou, now: now), isFalse); // outside this month & < min
      expect(filter.matches(taxiUnsplit, now: now), isFalse);

      final cleared = filter.copyWith(
        clearDateRange: true,
        clearMinAmount: true,
      );
      expect(cleared.activeCriteriaCount, 3);
      expect(cleared.hasDateFilter, isFalse);
      expect(cleared.hasAmountFilter, isFalse);
    });

    test('deriveActivityFilterOptions derives relevant options and hides empty splits', () {
      final categories = {
        'cat_food': _makeCategory('cat_food', 'Food', position: 2),
        'cat_travel': _makeCategory('cat_travel', 'Travel', position: 1),
        'cat_unused': _makeCategory('cat_unused', 'Unused', position: 3),
      };
      final names = {
        selfPersonId: 'You',
        'rohan': 'Rohan',
        'priya': 'Priya',
      };

      // Personal-like list without any splits.
      final personalOptions = deriveActivityFilterOptions(
        [taxiUnsplit, uncategorizedIncome],
        categoriesById: categories,
        personNames: names,
      );
      expect(personalOptions.availableTypes, [
        TransactionType.expense,
        TransactionType.income,
      ]);
      expect(personalOptions.availableCategories.map((c) => c.id), ['cat_travel']);
      expect(personalOptions.hasUncategorized, isTrue);
      expect(personalOptions.availableParticipantIds, isEmpty);

      // List with splits includes participants and sorts categories by position.
      final splitOptions = deriveActivityFilterOptions(
        [dinnerSplit, taxiUnsplit],
        categoriesById: categories,
        personNames: names,
      );
      expect(splitOptions.hasUncategorized, isFalse);
      expect(splitOptions.availableCategories.map((c) => c.id), [
        'cat_travel',
        'cat_food',
      ]);
      expect(splitOptions.availablePayerIds, ['rohan', selfPersonId]);
      expect(splitOptions.availableParticipantIds, ['rohan', selfPersonId]);
      expect(splitOptions.availableSplitModes, [
        SplitMode.equal,
        SplitMode.none,
      ]);
    });

    test('amount parsing and formatting helpers handle decimals and blanks', () {
      expect(parseMajorAmountToMinor('', 'INR'), isNull);
      expect(parseMajorAmountToMinor('abc', 'INR'), isNull);
      expect(parseMajorAmountToMinor('1,250.5', 'INR'), 125050);
      expect(parseMajorAmountToMinor('500', 'INR'), 50000);
      expect(parseMajorAmountToMinor('500', 'JPY'), 500);
      expect(formatMinorForInput(50000, 'INR'), '500');
      expect(formatMinorForInput(125050, 'INR'), '1250.5');
      expect(
        formatAmountFilterLabel(
          minAmountMinor: 10000,
          maxAmountMinor: 50000,
          currencyCode: 'INR',
        ),
        '₹100 – ₹500',
      );
      expect(
        formatCustomDateRange(
          DateTime(2026, 12, 10),
          DateTime(2026, 12, 20),
          now: now,
        ),
        '10 Dec – 20 Dec',
      );
    });
  });

  group('ActivityTab filtering widget tests', () {
    late AppDatabase db;
    late DriftSpaceRepository spaceRepo;
    late DriftPersonRepository personRepo;
    late DriftTransactionRepository txRepo;

    setUp(() async {
      db = AppDatabase(NativeDatabase.memory());
      final outbox = DriftSyncOutboxWriter(db);
      final deviceId = DriftDeviceIdentityProvider(db);
      spaceRepo = DriftSpaceRepository(db, outbox, deviceId);
      personRepo = DriftPersonRepository(db, outbox, deviceId);
      txRepo = DriftTransactionRepository(db, outbox, deviceId);
      // Trigger onCreate + initial seed (self, default categories, Personal space).
      await personRepo.getSelf();
    });

    tearDown(() async {
      await db.close();
    });

    Future<void> seedPeopleAndSpace(Space space) async {
      final now = DateTime.now().millisecondsSinceEpoch;
      final sync = SyncMetadata.initial(nowMs: now);
      await personRepo.createPerson(
        Person(id: 'person_rohan', name: 'Rohan', sync: sync),
      );
      await personRepo.createPerson(
        Person(id: 'person_priya', name: 'Priya', sync: sync),
      );
      await spaceRepo.createSpace(
        space,
        memberPersonIds: const [selfPersonId, 'person_rohan', 'person_priya'],
      );
    }

    Future<void> insertTx(TransactionWithDetails details) async {
      await txRepo.saveTransaction(
        transaction: details.transaction,
        payments: details.payments,
        splits: details.splits,
      );
    }

    Future<void> pumpUntilFound(
      WidgetTester tester,
      Finder finder, {
      int maxTicks = 25,
    }) async {
      for (var i = 0; i < maxTicks; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        if (finder.evaluate().isNotEmpty) return;
      }
    }

    Future<void> disposeTree(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(Duration.zero);
      await tester.pump(const Duration(milliseconds: 20));
    }

    testWidgets(
      'applies category + paid-by filter, updates summary live, removes chip, and clears all',
      (tester) async {
        final now = DateTime.now();
        final space = Space(
          id: 'space_filter_test',
          title: 'Goa Trip',
          kind: SpaceKind.split,
          currencyCode: 'INR',
          dateMs: now.millisecondsSinceEpoch,
          enabledModules: {SpaceModule.activity, SpaceModule.balances},
          sync: SyncMetadata.initial(nowMs: now.millisecondsSinceEpoch),
        );
        await seedPeopleAndSpace(space);

        final categories = {
          'cat_food': _makeCategory('cat_food', 'Food', colorKey: 'coral', iconKey: 'restaurant', position: 0),
          'cat_travel': _makeCategory('cat_travel', 'Travel', colorKey: 'cobalt', iconKey: 'directions_car', position: 1),
        };
        final personNames = {
          selfPersonId: 'You',
          'person_rohan': 'Rohan',
          'person_priya': 'Priya',
        };

        await insertTx(
          _makeTx(
            id: 'tx_rohan_food',
            spaceId: space.id,
            title: 'Beach Shack',
            amountMinor: 50000, // ₹500
            categoryId: 'cat_food',
            splitMode: SplitMode.equal,
            occurredAt: now,
            payments: [('person_rohan', 50000)],
            splits: [(selfPersonId, 25000), ('person_rohan', 25000)],
          ),
        );
        await insertTx(
          _makeTx(
            id: 'tx_priya_food',
            spaceId: space.id,
            title: 'Cafe Latte',
            amountMinor: 40000, // ₹400
            categoryId: 'cat_food',
            splitMode: SplitMode.equal,
            occurredAt: now.subtract(const Duration(hours: 1)),
            payments: [('person_priya', 40000)],
            splits: [(selfPersonId, 20000), ('person_priya', 20000)],
          ),
        );
        await insertTx(
          _makeTx(
            id: 'tx_rohan_travel',
            spaceId: space.id,
            title: 'Scooter Rental',
            amountMinor: 110000, // ₹1,100
            categoryId: 'cat_travel',
            splitMode: SplitMode.equal,
            occurredAt: now.subtract(const Duration(hours: 2)),
            payments: [('person_rohan', 110000)],
            splits: [(selfPersonId, 55000), ('person_rohan', 55000)],
          ),
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: Scaffold(
              body: ActivityTab(
                space: space,
                categoriesById: categories,
                personNames: personNames,
                transactionRepo: txRepo,
              ),
            ),
          ),
        );

        await pumpUntilFound(tester, find.text('Beach Shack'));
        await tester.pumpAndSettle();

        expect(find.text('Beach Shack'), findsOneWidget);
        expect(find.text('Cafe Latte'), findsOneWidget);
        expect(find.text('Scooter Rental'), findsOneWidget);
        expect(find.bySemanticsLabel('₹2,000'), findsWidgets);

        // Open filter sheet.
        await tester.tap(find.byKey(const Key('activity_filter_button')));
        await tester.pumpAndSettle();

        expect(find.text('Filter activity'), findsOneWidget);
        expect(find.text('3 of 3 entries'), findsOneWidget);

        // Select Category = Food -> 2 of 3 entries.
        await tester.tap(find.widgetWithText(FilterChip, 'Food'));
        await tester.pumpAndSettle();
        expect(find.text('2 of 3 entries'), findsOneWidget);

        // Select Paid by = Rohan -> 1 of 3 entries.
        final paidByRohanChip = find
            .descendant(
              of: find.byType(BottomSheet),
              matching: find.widgetWithText(FilterChip, 'Rohan'),
            )
            .first;
        await tester.ensureVisible(paidByRohanChip);
        await tester.tap(paidByRohanChip);
        await tester.pumpAndSettle();

        expect(find.text('1 of 3 entries'), findsOneWidget);
        expect(find.text('Show 1 entry'), findsOneWidget);

        // Apply filter.
        await tester.tap(find.byKey(const Key('activity_filter_apply_button')));
        await tester.pumpAndSettle();

        expect(find.text('Beach Shack'), findsOneWidget);
        expect(find.text('Cafe Latte'), findsNothing);
        expect(find.text('Scooter Rental'), findsNothing);
        expect(find.text('Filtered'), findsOneWidget);
        expect(find.text('Showing 1 of 3'), findsOneWidget);
        expect(find.bySemanticsLabel('₹500'), findsWidgets);
        expect(find.text('Food'), findsOneWidget);
        expect(find.text('Paid: Rohan'), findsOneWidget);

        // Remove the Paid: Rohan chip directly from the active chip strip.
        await tester.tap(find.byTooltip('Remove Paid: Rohan'));
        await tester.pumpAndSettle();

        expect(find.text('Beach Shack'), findsOneWidget);
        expect(find.text('Cafe Latte'), findsOneWidget);
        expect(find.text('Scooter Rental'), findsNothing);
        expect(find.text('Showing 2 of 3'), findsOneWidget);
        expect(find.bySemanticsLabel('₹900'), findsWidgets);

        // Clear all restores all entries and hides Filtered indicator.
        await tester.tap(find.byKey(const Key('activity_filter_clear_all_chip')));
        await tester.pumpAndSettle();

        expect(find.text('Beach Shack'), findsOneWidget);
        expect(find.text('Cafe Latte'), findsOneWidget);
        expect(find.text('Scooter Rental'), findsOneWidget);
        expect(find.text('Filtered'), findsNothing);
        expect(find.bySemanticsLabel('₹2,000'), findsWidgets);

        await disposeTree(tester);
      },
    );

    testWidgets(
      'combines search + filter and recovers from empty filtered states',
      (tester) async {
        final now = DateTime.now();
        final space = Space(
          id: 'space_filter_empty',
          title: 'Daily',
          kind: SpaceKind.personal,
          currencyCode: 'INR',
          dateMs: now.millisecondsSinceEpoch,
          enabledModules: SpaceKind.personal.defaultModules,
          sync: SyncMetadata.initial(nowMs: now.millisecondsSinceEpoch),
        );
        await seedPeopleAndSpace(space);

        final categories = {
          'cat_food': _makeCategory('cat_food', 'Food', colorKey: 'coral', iconKey: 'restaurant'),
          'cat_travel': _makeCategory('cat_travel', 'Travel', colorKey: 'cobalt', iconKey: 'directions_car'),
        };

        await insertTx(
          _makeTx(
            id: 'tx_p_1',
            spaceId: space.id,
            title: 'Lunch',
            amountMinor: 30000,
            categoryId: 'cat_food',
            paymentMethod: PaymentMethod.upi,
            occurredAt: now,
            payments: [(selfPersonId, 30000)],
          ),
        );
        await insertTx(
          _makeTx(
            id: 'tx_p_2',
            spaceId: space.id,
            title: 'Metro',
            amountMinor: 10000,
            categoryId: 'cat_travel',
            paymentMethod: PaymentMethod.cash,
            occurredAt: now.subtract(const Duration(hours: 1)),
            payments: [(selfPersonId, 10000)],
          ),
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: Scaffold(
              body: ActivityTab(
                space: space,
                categoriesById: categories,
                personNames: {selfPersonId: 'You'},
                transactionRepo: txRepo,
              ),
            ),
          ),
        );

        await pumpUntilFound(tester, find.text('Lunch'));
        await tester.pumpAndSettle();

        // Filter sheet hides Paid by / Split with / Split mode for Personal single-payer space.
        await tester.tap(find.byKey(const Key('activity_filter_button')));
        await tester.pumpAndSettle();
        expect(find.text('Paid by'), findsNothing);
        expect(find.text('Split with'), findsNothing);
        expect(find.text('Split mode'), findsNothing);

        // Apply Food filter.
        await tester.tap(find.widgetWithText(FilterChip, 'Food'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('activity_filter_apply_button')));
        await tester.pumpAndSettle();

        expect(find.text('Lunch'), findsOneWidget);
        expect(find.text('Metro'), findsNothing);

        // Combine with search query matching only Metro -> empty state with Clear all.
        await tester.enterText(find.byType(TextField), 'Metro');
        await tester.pumpAndSettle();

        expect(find.text('No matching entries'), findsOneWidget);
        expect(find.text('Try adjusting your search or filters.'), findsOneWidget);

        await tester.tap(find.widgetWithText(FilledButton, 'Clear all'));
        await tester.pumpAndSettle();

        expect(find.text('Lunch'), findsOneWidget);
        expect(find.text('Metro'), findsOneWidget);

        // Filter-only empty state via high min amount shows Clear filters.
        await tester.tap(find.byKey(const Key('activity_filter_button')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('activity_filter_min_amount_field')),
          '5000',
        );
        await tester.pumpAndSettle();
        expect(find.text('Show 0 entries'), findsOneWidget);
        await tester.tap(find.byKey(const Key('activity_filter_apply_button')));
        await tester.pumpAndSettle();

        expect(find.text('No entries match the active filters.'), findsOneWidget);
        await tester.tap(find.widgetWithText(FilledButton, 'Clear filters'));
        await tester.pumpAndSettle();

        expect(find.text('Lunch'), findsOneWidget);
        expect(find.text('Metro'), findsOneWidget);

        await disposeTree(tester);
      },
    );

    testWidgets(
      'filter sheet fits short landscape viewport without overflow',
      (tester) async {
        tester.view.physicalSize = const Size(800, 380);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final now = DateTime.now();
        final space = Space(
          id: 'space_filter_landscape',
          title: 'Trip',
          kind: SpaceKind.split,
          currencyCode: 'INR',
          dateMs: now.millisecondsSinceEpoch,
          enabledModules: {SpaceModule.activity},
          sync: SyncMetadata.initial(nowMs: now.millisecondsSinceEpoch),
        );
        await seedPeopleAndSpace(space);
        await insertTx(
          _makeTx(
            id: 'tx_land_1',
            spaceId: space.id,
            title: 'Dinner',
            amountMinor: 60000,
            categoryId: 'cat_food',
            splitMode: SplitMode.equal,
            occurredAt: now,
            payments: [('person_rohan', 60000)],
            splits: [(selfPersonId, 30000), ('person_rohan', 30000)],
          ),
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.dark,
            home: Scaffold(
              body: ActivityTab(
                space: space,
                categoriesById: {
                  'cat_food': _makeCategory('cat_food', 'Food'),
                },
                personNames: {selfPersonId: 'You', 'person_rohan': 'Rohan'},
                transactionRepo: txRepo,
              ),
            ),
          ),
        );

        await pumpUntilFound(tester, find.text('Dinner'));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('activity_filter_button')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('activity_filter_apply_button')), findsOneWidget);
        expect(tester.takeException(), isNull);

        await disposeTree(tester);
      },
    );
  });
}
