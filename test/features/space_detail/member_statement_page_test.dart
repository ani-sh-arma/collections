import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:collections/core/database/database.dart';
import 'package:collections/core/database/drift_device_identity_provider.dart';
import 'package:collections/core/database/drift_sync_outbox_writer.dart';
import 'package:collections/core/database/seed.dart' show selfPersonId;
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/repositories/drift/drift_person_repository.dart';
import 'package:collections/core/repositories/drift/drift_settlement_repository.dart';
import 'package:collections/core/repositories/drift/drift_space_repository.dart';
import 'package:collections/core/repositories/drift/drift_transaction_repository.dart';
import 'package:collections/core/repositories/settlement_repository.dart';
import 'package:collections/core/repositories/transaction_repository.dart';
import 'package:collections/core/sync/sync_types.dart';
import 'package:collections/design/design.dart';
import 'package:collections/features/space_detail/balances/balances.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/sqlite_test_helper.dart';

class _ControlledTxRepo implements TransactionRepository {
  final StreamController<List<TransactionWithDetails>> controller;
  _ControlledTxRepo(this.controller);

  @override
  Stream<List<TransactionWithDetails>> watchSpaceTransactions(String spaceId) =>
      controller.stream;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _ControlledSettlementRepo implements SettlementRepository {
  final StreamController<SpaceBalanceDetails> controller;
  _ControlledSettlementRepo(this.controller);

  @override
  Stream<SpaceBalanceDetails> watchSpaceBalanceDetails(String spaceId) =>
      controller.stream;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  ensureTestSqliteLoaded();

  late AppDatabase db;
  late DriftSpaceRepository spaceRepo;
  late DriftPersonRepository personRepo;
  late DriftTransactionRepository txRepo;
  late DriftSettlementRepository settlementRepo;

  late Space tripSpace;
  late Person alice;
  late Person bob;
  late Person charlie;
  late List<Person> members;
  late Map<String, Person> peopleById;
  late Map<String, Category> categoriesById;

  const nowMs = 1766100000000;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    final outbox = DriftSyncOutboxWriter(db);
    final deviceId = DriftDeviceIdentityProvider(db);
    spaceRepo = DriftSpaceRepository(db, outbox, deviceId);
    personRepo = DriftPersonRepository(db, outbox, deviceId);
    txRepo = DriftTransactionRepository(db, outbox, deviceId);
    settlementRepo = DriftSettlementRepository(db, outbox, deviceId);

    final sync = SyncMetadata.initial(nowMs: nowMs);

    alice = await personRepo.createPerson(
      Person(
        id: 'person_alice',
        name: 'Alice',
        avatarColorKey: 'coral',
        upiId: 'alice@okicici',
        sync: sync,
      ),
    );
    bob = await personRepo.createPerson(
      Person(
        id: 'person_bob',
        name: 'Bob',
        avatarColorKey: 'jade',
        upiId: 'bob@okaxis',
        sync: sync,
      ),
    );
    charlie = await personRepo.createPerson(
      Person(
        id: 'person_charlie',
        name: 'Charlie',
        avatarColorKey: 'amber',
        upiId: 'charlie@ybl',
        sync: sync,
      ),
    );

    members = [alice, bob, charlie];
    peopleById = {
      for (final p in members) p.id: p,
    };

    tripSpace = await spaceRepo.createSpace(
      Space(
        id: 'space_coorg',
        title: 'Coorg trip',
        kind: SpaceKind.split,
        currencyCode: 'INR',
        dateMs: nowMs,
        enabledModules: {SpaceModule.activity, SpaceModule.balances},
        sync: sync,
      ),
      memberPersonIds: [alice.id, bob.id, charlie.id],
    );

    categoriesById = {
      'cat_stay': Category(
        id: 'cat_stay',
        name: 'Stay',
        iconKey: 'hotel',
        colorKey: 'blue',
        kind: CategoryKind.expense,
        sync: sync,
      ),
      'cat_food': Category(
        id: 'cat_food',
        name: 'Food',
        iconKey: 'restaurant',
        colorKey: 'coral',
        kind: CategoryKind.expense,
        sync: sync,
      ),
      'cat_travel': Category(
        id: 'cat_travel',
        name: 'Travel',
        iconKey: 'directions_car',
        colorKey: 'jade',
        kind: CategoryKind.expense,
        sync: sync,
      ),
    };
  });

  tearDown(() async {
    await db.close();
  });

  Future<void> saveTx({
    required String id,
    required String title,
    required int amountMinor,
    String? categoryId,
    int occurredAtMs = nowMs,
    SplitMode splitMode = SplitMode.exact,
    required List<({String personId, int amountMinor})> payments,
    required List<({String personId, int shareMinor})> splits,
  }) async {
    final sync = SyncMetadata.initial(nowMs: occurredAtMs);
    final tx = LedgerTransaction(
      id: id,
      spaceId: tripSpace.id,
      title: title,
      type: TransactionType.expense,
      amountMinor: amountMinor,
      currencyCode: 'INR',
      categoryId: categoryId,
      paymentMethod: PaymentMethod.upi,
      splitMode: splitMode,
      occurredAtMs: occurredAtMs,
      sync: sync,
    );
    await txRepo.saveTransaction(
      transaction: tx,
      payments: [
        for (var i = 0; i < payments.length; i++)
          TransactionPayment(
            id: '${id}_pay_$i',
            transactionId: id,
            personId: payments[i].personId,
            amountMinor: payments[i].amountMinor,
            sync: sync,
          ),
      ],
      splits: [
        for (var i = 0; i < splits.length; i++)
          TransactionSplit(
            id: '${id}_split_$i',
            transactionId: id,
            personId: splits[i].personId,
            shareMinor: splits[i].shareMinor,
            inputValue: splits[i].shareMinor,
            sync: sync,
          ),
      ],
    );
  }

  /// Seeds a realistic 3-person trip:
  /// - Villa stay: ₹3,000 paid by Bob, split equally (₹1,000 each) -> Food/Stay
  /// - Group dinner: ₹900 paid by Alice, split equally (₹300 each)
  /// - Bob & Charlie safari: ₹800 paid by Charlie, split Bob ₹400 / Charlie ₹400
  ///   (Alice excluded, ₹0 share)
  /// - Settlement: Alice paid Bob ₹200
  ///
  /// Resulting balances:
  /// - Alice: paid ₹900, share ₹1,300, settled +₹200 -> net −₹200 (owes ₹200)
  /// - Bob: paid ₹3,000, share ₹1,700, settled −₹200 -> net +₹1,100 (gets back ₹1,100)
  /// - Charlie: paid ₹800, share ₹1,700 -> net −₹900 (owes ₹900)
  Future<void> seedRealisticTrip() async {
    await saveTx(
      id: 'tx_villa',
      title: 'Homestay villa',
      amountMinor: 300000,
      categoryId: 'cat_stay',
      occurredAtMs: nowMs + 3000,
      splitMode: SplitMode.equal,
      payments: [(personId: bob.id, amountMinor: 300000)],
      splits: [
        (personId: alice.id, shareMinor: 100000),
        (personId: bob.id, shareMinor: 100000),
        (personId: charlie.id, shareMinor: 100000),
      ],
    );
    await saveTx(
      id: 'tx_dinner',
      title: 'Estate dinner',
      amountMinor: 90000,
      categoryId: 'cat_food',
      occurredAtMs: nowMs + 2000,
      splitMode: SplitMode.equal,
      payments: [(personId: alice.id, amountMinor: 90000)],
      splits: [
        (personId: alice.id, shareMinor: 30000),
        (personId: bob.id, shareMinor: 30000),
        (personId: charlie.id, shareMinor: 30000),
      ],
    );
    await saveTx(
      id: 'tx_safari',
      title: 'Jeep safari',
      amountMinor: 80000,
      categoryId: 'cat_travel',
      occurredAtMs: nowMs + 1000,
      splitMode: SplitMode.exact,
      payments: [(personId: charlie.id, amountMinor: 80000)],
      splits: [
        (personId: bob.id, shareMinor: 40000),
        (personId: charlie.id, shareMinor: 40000),
      ],
    );
    await settlementRepo.recordSettlement(
      Settlement(
        id: 'settle_alice_bob',
        spaceId: tripSpace.id,
        fromPersonId: alice.id,
        toPersonId: bob.id,
        amountMinor: 20000,
        paymentMethod: PaymentMethod.upi,
        note: 'Advance transfer',
        settledAtMs: nowMs + 4000,
        sync: SyncMetadata.initial(nowMs: nowMs + 4000),
      ),
    );
  }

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

  Future<void> scrollTo(WidgetTester tester, Finder finder) async {
    await tester.scrollUntilVisible(
      finder,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
  }

  Future<void> disposeWidgetTree(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(Duration.zero);
    await tester.pump(const Duration(milliseconds: 20));
  }

  testWidgets(
    'renders hero verdict, charts, itemized expenses, settlement, and toggles excluded expense',
    (tester) async {
      await seedRealisticTrip();

      await tester.pumpWidget(
        wrap(
          MemberStatementPage(
            space: tripSpace,
            person: alice,
            peopleById: peopleById,
            members: members,
            categoriesById: categoriesById,
            transactionRepo: txRepo,
            settlementRepo: settlementRepo,
            selfPersonId: selfPersonId,
          ),
        ),
      );

      await pumpUntilFound(tester, find.byType(MemberSettlementHeroCard));
      await tester.pumpAndSettle();

      // AppBar title & hero verdict.
      expect(find.text("Alice's statement"), findsOneWidget);
      expect(find.text('Coorg trip'), findsOneWidget);
      expect(find.text('Final payment'), findsOneWidget);
      expect(find.text('Alice pays Bob'), findsWidgets);

      // Charts.
      await scrollTo(tester, find.text('Balance bridge'));
      expect(find.byType(BalanceWaterfallCard), findsOneWidget);

      await scrollTo(tester, find.text('Paid vs fair share'));
      expect(find.byType(TripPaidVsShareCard), findsOneWidget);

      await scrollTo(tester, find.text('Where your share went'));
      expect(find.byType(MemberShareCompositionCard), findsOneWidget);

      // Expense breakdown: relevant expenses shown, excluded hidden initially.
      await scrollTo(tester, find.text('Expense breakdown'));
      expect(find.text('Relevant (2)'), findsOneWidget);
      expect(find.text('All trip (3)'), findsOneWidget);

      await scrollTo(tester, find.text('Homestay villa'));
      expect(find.text('Homestay villa'), findsOneWidget);
      await scrollTo(tester, find.text('Estate dinner'));
      expect(find.text('Estate dinner'), findsOneWidget);
      expect(find.text('Jeep safari'), findsNothing);

      // Toggle to All trip (3) -> reveals Jeep safari.
      await tester.scrollUntilVisible(
        find.text('All trip (3)'),
        -300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('All trip (3)'));
      await tester.pumpAndSettle();

      await scrollTo(tester, find.text('Jeep safari'));
      expect(find.text('Jeep safari'), findsOneWidget);

      // Toggle back to Relevant (2) -> hides Jeep safari again.
      await tester.scrollUntilVisible(
        find.text('Relevant (2)'),
        -300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('Relevant (2)'));
      await tester.pumpAndSettle();

      expect(find.text('Jeep safari'), findsNothing);

      // Recorded settlements section.
      await scrollTo(tester, find.text('Recorded settlements (1)'));
      expect(find.text('Recorded settlements (1)'), findsOneWidget);
      expect(find.textContaining('Advance transfer'), findsOneWidget);

      await disposeWidgetTree(tester);
    },
  );

  testWidgets('switching member chip updates statement, verdict, and title live',
      (tester) async {
    await seedRealisticTrip();

    await tester.pumpWidget(
      wrap(
        MemberStatementPage(
          space: tripSpace,
          person: alice,
          peopleById: peopleById,
          members: members,
          categoriesById: categoriesById,
          transactionRepo: txRepo,
          settlementRepo: settlementRepo,
          selfPersonId: selfPersonId,
        ),
      ),
    );

    await pumpUntilFound(tester, find.byType(MemberSettlementHeroCard));
    await tester.pumpAndSettle();

    expect(find.text("Alice's statement"), findsOneWidget);
    expect(find.text('Final payment'), findsOneWidget);

    // Switch to Bob (gets back ₹1,100).
    await tester.tap(find.byKey(const Key('statement_member_chip_person_bob')));
    await tester.pumpAndSettle();

    expect(find.text("Bob's statement"), findsOneWidget);
    expect(find.text("Share Bob's statement"), findsOneWidget);
    expect(find.text('Total to receive'), findsOneWidget);
    expect(find.bySemanticsLabel('₹1,100'), findsWidgets);

    // Switch to Charlie (owes ₹900).
    await tester
        .tap(find.byKey(const Key('statement_member_chip_person_charlie')));
    await tester.pumpAndSettle();

    expect(find.text("Charlie's statement"), findsOneWidget);
    expect(find.text("Share Charlie's statement"), findsOneWidget);
    expect(find.text('Final payment'), findsOneWidget);
    expect(find.text('Charlie pays Bob'), findsWidgets);

    await disposeWidgetTree(tester);
  });

  testWidgets('share bottom sheet invokes PNG, text, and copy actions cleanly',
      (tester) async {
    await seedRealisticTrip();

    final fakePng = Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10]);
    var pngRenderCount = 0;
    String? sharedFileName;
    String? sharedCaption;
    String? sharedImageSubject;
    Uint8List? sharedBytes;

    String? sharedText;
    String? sharedTextSubject;

    String? copiedText;

    await tester.pumpWidget(
      wrap(
        MemberStatementPage(
          space: tripSpace,
          person: alice,
          peopleById: peopleById,
          members: members,
          categoriesById: categoriesById,
          transactionRepo: txRepo,
          settlementRepo: settlementRepo,
          selfPersonId: selfPersonId,
          renderPngOverride: () async {
            pngRenderCount++;
            return fakePng;
          },
          shareImageOverride: (bytes, fileName, caption, subject) async {
            sharedBytes = bytes;
            sharedFileName = fileName;
            sharedCaption = caption;
            sharedImageSubject = subject;
          },
          shareTextOverride: (text, subject) async {
            sharedText = text;
            sharedTextSubject = subject;
          },
          copyTextOverride: (text) async {
            copiedText = text;
          },
        ),
      ),
    );

    await pumpUntilFound(tester, find.byType(MemberSettlementHeroCard));
    await tester.pumpAndSettle();

    // 1. PNG share option.
    await tester.tap(find.byKey(const Key('statement_primary_share_button')));
    await tester.pumpAndSettle();

    expect(find.text("Share Alice's statement"), findsWidgets);
    await tester.tap(find.byKey(const Key('share_statement_png_option')));
    await tester.pumpAndSettle();

    expect(pngRenderCount, 1);
    expect(sharedBytes, fakePng);
    expect(sharedFileName, 'coorg_trip_alice_statement.png');
    expect(sharedCaption, contains('Coorg trip'));
    expect(sharedCaption, contains('Alice'));
    expect(sharedImageSubject, "Coorg trip — Alice's statement");

    // 2. Text share option (opened from AppBar button).
    await tester.tap(find.byKey(const Key('statement_appbar_share_button')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('share_statement_text_option')));
    await tester.pumpAndSettle();

    expect(sharedText, contains("Coorg trip — Alice's Expense Statement"));
    expect(sharedText, contains('Homestay villa'));
    expect(sharedText, contains('Estate dinner'));
    expect(sharedText, contains('Alice pays Bob ₹200'));
    expect(sharedTextSubject, "Coorg trip — Alice's statement");

    // 3. Copy option -> shows 'Statement copied' snackbar.
    await tester.tap(find.byKey(const Key('statement_primary_share_button')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('share_statement_copy_option')));
    await tester.pumpAndSettle();

    expect(copiedText, contains("Coorg trip — Alice's Expense Statement"));
    expect(find.text('Statement copied'), findsOneWidget);

    await disposeWidgetTree(tester);
  });

  testWidgets('captureMemberStatementPng renders real PNG bytes off-screen',
      (tester) async {
    await seedRealisticTrip();

    final txs = await txRepo.watchSpaceTransactions(tripSpace.id).first;
    final details =
        await settlementRepo.watchSpaceBalanceDetails(tripSpace.id).first;
    final statement = computeMemberStatement(
      space: tripSpace,
      member: alice,
      transactions: txs,
      balanceDetails: details,
      peopleById: peopleById,
      spaceMembers: members,
      categoriesById: categoriesById,
      selfPersonId: selfPersonId,
    );

    late BuildContext capturedContext;
    await tester.pumpWidget(
      wrap(
        Scaffold(
          body: Builder(
            builder: (context) {
              capturedContext = context;
              return const SizedBox.shrink();
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    Uint8List? pngBytes;
    await tester.runAsync(() async {
      final captureFuture = captureMemberStatementPng(
        capturedContext,
        statement: statement,
        peopleById: peopleById,
        maxPixelRatio: 1.0,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 32));
      pngBytes = await captureFuture;
    });

    expect(pngBytes, isNotNull);
    expect(pngBytes!.length, greaterThan(100));
    // Verify standard PNG magic bytes: 89 50 4E 47 0D 0A 1A 0A.
    expect(pngBytes!.sublist(0, 8), [137, 80, 78, 71, 13, 10, 26, 10]);
    // Pump once so Overlay finishes removing the disposed OverlayEntry.
    await tester.pump();
    expect(find.byType(MemberStatementExportCard), findsNothing);

    await disposeWidgetTree(tester);
  });

  testWidgets(
    'keeps error recovery visible and AppBar share disabled when balance stream emits after tx error',
    (tester) async {
      await seedRealisticTrip();
      final initialTxs = await txRepo.watchSpaceTransactions(tripSpace.id).first;
      final initialDetails =
          await settlementRepo.watchSpaceBalanceDetails(tripSpace.id).first;

      final txController =
          StreamController<List<TransactionWithDetails>>.broadcast();
      final balanceController =
          StreamController<SpaceBalanceDetails>.broadcast();
      addTearDown(txController.close);
      addTearDown(balanceController.close);

      await tester.pumpWidget(
        wrap(
          MemberStatementPage(
            space: tripSpace,
            person: alice,
            peopleById: peopleById,
            members: members,
            categoriesById: categoriesById,
            transactionRepo: _ControlledTxRepo(txController),
            settlementRepo: _ControlledSettlementRepo(balanceController),
            selfPersonId: selfPersonId,
          ),
        ),
      );
      await tester.pump();

      // Emit valid initial data -> content renders and AppBar share is enabled.
      txController.add(initialTxs);
      balanceController.add(initialDetails);
      await tester.pumpAndSettle();

      expect(find.byType(MemberSettlementHeroCard), findsOneWidget);
      var appBarShare = tester.widget<IconButton>(
        find.byKey(const Key('statement_appbar_share_button')),
      );
      expect(appBarShare.onPressed, isNotNull);

      // Transactions stream fails -> ErrorRecoveryView shown and share disabled.
      txController.addError(StateError('tx stream failed'));
      await tester.pumpAndSettle();

      expect(find.byType(ErrorRecoveryView), findsOneWidget);
      appBarShare = tester.widget<IconButton>(
        find.byKey(const Key('statement_appbar_share_button')),
      );
      expect(appBarShare.onPressed, isNull);

      // Balance stream emits valid data -> tx error MUST NOT be cleared!
      balanceController.add(initialDetails);
      await tester.pumpAndSettle();

      expect(find.byType(ErrorRecoveryView), findsOneWidget);
      appBarShare = tester.widget<IconButton>(
        find.byKey(const Key('statement_appbar_share_button')),
      );
      expect(appBarShare.onPressed, isNull);

      // Transactions stream recovers -> statement returns and share re-enables.
      txController.add(initialTxs);
      await tester.pumpAndSettle();

      expect(find.byType(ErrorRecoveryView), findsNothing);
      expect(find.byType(MemberSettlementHeroCard), findsOneWidget);
      appBarShare = tester.widget<IconButton>(
        find.byKey(const Key('statement_appbar_share_button')),
      );
      expect(appBarShare.onPressed, isNotNull);

      await disposeWidgetTree(tester);
    },
  );

  testWidgets(
    'share bottom sheet scrolls without overflow on short 640x320 landscape viewport',
    (tester) async {
      await seedRealisticTrip();
      final defaultSelf = Person(
        id: selfPersonId,
        name: 'You',
        avatarColorKey: 'indigo',
        isSelf: true,
        sync: SyncMetadata.initial(nowMs: nowMs),
      );
      final localPeople = {
        ...peopleById,
        defaultSelf.id: defaultSelf,
      };

      final previousSize = tester.view.physicalSize;
      final previousRatio = tester.view.devicePixelRatio;
      tester.view.physicalSize = const Size(640, 320);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.physicalSize = previousSize;
        tester.view.devicePixelRatio = previousRatio;
      });

      await tester.pumpWidget(
        wrap(
          MemberStatementPage(
            space: tripSpace,
            person: defaultSelf,
            peopleById: localPeople,
            members: [defaultSelf, alice, bob],
            categoriesById: categoriesById,
            transactionRepo: txRepo,
            settlementRepo: settlementRepo,
            selfPersonId: selfPersonId,
            renderPngOverride: () async => throw StateError('render failed'),
          ),
        ),
      );

      await pumpUntilFound(tester, find.byKey(const Key('statement_appbar_share_button')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('statement_appbar_share_button')));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(
        find.byKey(const Key('share_statement_default_name_notice')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('share_statement_png_option')), findsOneWidget);
      expect(find.byKey(const Key('share_statement_text_option')), findsOneWidget);
      expect(find.byKey(const Key('share_statement_copy_option')), findsOneWidget);

      // Trigger inline error banner on short viewport and ensure still zero overflow.
      await tester.tap(find.byKey(const Key('share_statement_png_option')));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.textContaining('Could not generate the image report'), findsOneWidget);

      await disposeWidgetTree(tester);
    },
  );

  testWidgets(
    'simplification card heading says "How are payments simplified?" when 0 final transfers remain',
    (tester) async {
      // A->B->C chain: Bob owes Alice ₹1,000 and Charlie owes Bob ₹1,000.
      // Simplified result: Charlie pays Alice ₹1,000 (Bob has 0 final transfers).
      await saveTx(
        id: 'tx_chain_ab',
        title: 'Hotel',
        amountMinor: 100000,
        categoryId: 'cat_stay',
        occurredAtMs: nowMs + 1000,
        splitMode: SplitMode.exact,
        payments: [(personId: alice.id, amountMinor: 100000)],
        splits: [(personId: bob.id, shareMinor: 100000)],
      );
      await saveTx(
        id: 'tx_chain_bc',
        title: 'Transport',
        amountMinor: 100000,
        categoryId: 'cat_travel',
        occurredAtMs: nowMs + 2000,
        splitMode: SplitMode.exact,
        payments: [(personId: bob.id, amountMinor: 100000)],
        splits: [(personId: charlie.id, shareMinor: 100000)],
      );

      await tester.pumpWidget(
        wrap(
          MemberStatementPage(
            space: tripSpace,
            person: bob,
            peopleById: peopleById,
            members: members,
            categoriesById: categoriesById,
            transactionRepo: txRepo,
            settlementRepo: settlementRepo,
            selfPersonId: selfPersonId,
          ),
        ),
      );

      await pumpUntilFound(tester, find.byType(MemberSettlementHeroCard));
      await tester.pumpAndSettle();

      await scrollTo(tester, find.text('How are payments simplified?'));
      expect(find.text('How are payments simplified?'), findsOneWidget);
      expect(find.text('Why one simplified payment?'), findsNothing);

      await disposeWidgetTree(tester);
    },
  );

  testWidgets(
    'captureMemberStatementPngPages paginates long statements and enforces strict maxTextureHeightPx',
    (tester) async {
      for (var i = 0; i < 12; i++) {
        await saveTx(
          id: 'tx_long_$i',
          title: 'Expense #$i',
          amountMinor: 10000,
          categoryId: 'cat_food',
          occurredAtMs: nowMs + i * 1000,
          splitMode: SplitMode.equal,
          payments: [(personId: alice.id, amountMinor: 10000)],
          splits: [
            (personId: alice.id, shareMinor: 5000),
            (personId: bob.id, shareMinor: 5000),
          ],
        );
      }

      final txs = await txRepo.watchSpaceTransactions(tripSpace.id).first;
      final details =
          await settlementRepo.watchSpaceBalanceDetails(tripSpace.id).first;
      final statement = computeMemberStatement(
        space: tripSpace,
        member: alice,
        transactions: txs,
        balanceDetails: details,
        peopleById: peopleById,
        spaceMembers: members,
        categoriesById: categoriesById,
        selfPersonId: selfPersonId,
      );

      late BuildContext capturedContext;
      await tester.pumpWidget(
        wrap(
          Scaffold(
            body: Builder(
              builder: (context) {
                capturedContext = context;
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      List<Uint8List>? pages;
      Uint8List? cappedSinglePage;
      await tester.runAsync(() async {
        final pagesFuture = captureMemberStatementPngPages(
          capturedContext,
          statement: statement,
          peopleById: peopleById,
          maxPixelRatio: 1.0,
          firstPageMaxExpenses: 4,
          continuationPageMaxExpenses: 5,
        );
        var pagesDone = false;
        pagesFuture.whenComplete(() => pagesDone = true);
        while (!pagesDone) {
          await tester.pump();
          await Future<void>.delayed(const Duration(milliseconds: 16));
        }
        pages = await pagesFuture;

        // Strict cap test: force maxTextureHeightPx well below logicalHeight * 0.5.
        final capFuture = captureMemberStatementPng(
          capturedContext,
          statement: statement,
          peopleById: peopleById,
          maxPixelRatio: 2.0,
          maxTextureHeightPx: 450,
        );
        var capDone = false;
        capFuture.whenComplete(() => capDone = true);
        while (!capDone) {
          await tester.pump();
          await Future<void>.delayed(const Duration(milliseconds: 16));
        }
        cappedSinglePage = await capFuture;
      });

      expect(pages, isNotNull);
      // 12 items: page 1 (4) + page 2 (5) + page 3 (3) = 3 pages.
      expect(pages, hasLength(3));
      for (final page in pages!) {
        expect(page.sublist(0, 8), [137, 80, 78, 71, 13, 10, 26, 10]);
      }

      expect(cappedSinglePage, isNotNull);
      final codec = await tester.runAsync(
        () => ui.instantiateImageCodec(cappedSinglePage!),
      );
      final frame = await tester.runAsync(() => codec!.getNextFrame());
      expect(frame!.image.height, lessThanOrEqualTo(450));
      frame.image.dispose();
      codec?.dispose();

      await tester.pump();
      await disposeWidgetTree(tester);
    },
  );

  testWidgets(
    'share sheet forwards multi-page PNG filenames when renderPngPagesOverride returns multiple pages',
    (tester) async {
      await seedRealisticTrip();
      final p1 = Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10, 1]);
      final p2 = Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10, 2]);
      List<({Uint8List bytes, String fileName})>? capturedPages;
      String? capturedSubject;

      await tester.pumpWidget(
        wrap(
          MemberStatementPage(
            space: tripSpace,
            person: alice,
            peopleById: peopleById,
            members: members,
            categoriesById: categoriesById,
            transactionRepo: txRepo,
            settlementRepo: settlementRepo,
            selfPersonId: selfPersonId,
            renderPngPagesOverride: () async => [p1, p2],
            shareImagesOverride: (pages, caption, subject) async {
              capturedPages = pages;
              capturedSubject = subject;
            },
          ),
        ),
      );

      await pumpUntilFound(tester, find.byType(MemberSettlementHeroCard));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('statement_primary_share_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('share_statement_png_option')));
      await tester.pumpAndSettle();

      expect(capturedPages, hasLength(2));
      expect(
        capturedPages!.map((p) => p.fileName).toList(),
        [
          'coorg_trip_alice_statement_p1_of_2.png',
          'coorg_trip_alice_statement_p2_of_2.png',
        ],
      );
      expect(capturedSubject, "Coorg trip — Alice's statement");

      await disposeWidgetTree(tester);
    },
  );

  testWidgets(
    'MemberStatementView embeds cleanly without Scaffold and defaults to first member when initialPerson is null',
    (tester) async {
      await seedRealisticTrip();

      await tester.pumpWidget(
        wrap(
          Scaffold(
            body: MemberStatementView(
              space: tripSpace,
              peopleById: peopleById,
              members: members,
              categoriesById: categoriesById,
              transactionRepo: txRepo,
              settlementRepo: settlementRepo,
              selfPersonId: selfPersonId,
            ),
          ),
        ),
      );

      await pumpUntilFound(tester, find.byType(MemberSettlementHeroCard));
      await tester.pumpAndSettle();

      expect(find.byType(AppBar), findsNothing);
      expect(find.text("Share Alice's statement"), findsOneWidget);
      expect(tester.takeException(), isNull);

      await disposeWidgetTree(tester);
    },
  );
}
