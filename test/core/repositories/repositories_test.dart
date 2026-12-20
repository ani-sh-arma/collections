import 'dart:convert';

import 'package:collections/core/database/database.dart';
import 'package:collections/core/database/drift_device_identity_provider.dart';
import 'package:collections/core/database/drift_sync_outbox_writer.dart';
import 'package:collections/core/database/seed.dart';
import 'package:collections/core/domain/exceptions.dart';
import 'package:collections/core/domain/settlement_engine.dart';
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/repositories/drift/drift_budget_repository.dart';
import 'package:collections/core/repositories/drift/drift_category_repository.dart';
import 'package:collections/core/repositories/drift/drift_person_repository.dart';
import 'package:collections/core/repositories/drift/drift_plan_repository.dart';
import 'package:collections/core/repositories/drift/drift_settlement_repository.dart';
import 'package:collections/core/repositories/drift/drift_sheet_repository.dart';
import 'package:collections/core/repositories/drift/drift_space_repository.dart';
import 'package:collections/core/repositories/drift/drift_transaction_repository.dart';
import 'package:collections/core/sync/sync_types.dart';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/sqlite_test_helper.dart';

void main() {
  ensureTestSqliteLoaded();

  late AppDatabase db;
  late DriftSyncOutboxWriter outbox;
  late DriftDeviceIdentityProvider deviceIdentity;

  late DriftSpaceRepository spaceRepo;
  late DriftPersonRepository personRepo;
  late DriftCategoryRepository categoryRepo;
  late DriftTransactionRepository txRepo;
  late DriftSettlementRepository settlementRepo;
  late DriftPlanRepository planRepo;
  late DriftBudgetRepository budgetRepo;
  late DriftSheetRepository sheetRepo;

  final dummySync = SyncMetadata.initial(nowMs: 1700000000000);

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    outbox = DriftSyncOutboxWriter(db);
    deviceIdentity = DriftDeviceIdentityProvider(db);

    spaceRepo = DriftSpaceRepository(db, outbox, deviceIdentity);
    personRepo = DriftPersonRepository(db, outbox, deviceIdentity);
    categoryRepo = DriftCategoryRepository(db, outbox, deviceIdentity);
    txRepo = DriftTransactionRepository(db, outbox, deviceIdentity);
    settlementRepo = DriftSettlementRepository(db, outbox, deviceIdentity);
    planRepo = DriftPlanRepository(db, outbox, deviceIdentity);
    budgetRepo = DriftBudgetRepository(db, outbox, deviceIdentity);
    sheetRepo = DriftSheetRepository(db, outbox, deviceIdentity);

    // Ensure onCreate + seedInitialData run before tests inspect tables directly.
    await personRepo.getSelf();
  });

  tearDown(() async {
    await db.close();
  });

  Future<Person> createPerson(String id, String name) {
    return personRepo.createPerson(
      Person(id: id, name: name, sync: dummySync),
    );
  }

  Future<Space> createSpace(
    String id,
    String title, {
    SpaceKind kind = SpaceKind.split,
    List<String> memberPersonIds = const [],
  }) {
    return spaceRepo.createSpace(
      Space(
        id: id,
        title: title,
        kind: kind,
        dateMs: 1700000000000,
        sync: dummySync,
      ),
      memberPersonIds: memberPersonIds,
    );
  }

  group('DriftSpaceRepository', () {
    test('createSpace + watchSpaces reactivity and updateSpace', () async {
      final emitted = <List<Space>>[];
      final sub = spaceRepo.watchSpaces().listen(emitted.add);
      addTearDown(sub.cancel);

      await pumpEventQueue();
      expect(emitted, isNotEmpty);
      expect(emitted.last.map((s) => s.id), contains(defaultPersonalSpaceId));

      await createPerson('p_alice', 'Alice');
      final created = await createSpace(
        'sp_trip',
        'Coorg Trip',
        memberPersonIds: ['p_alice'],
      );
      await pumpEventQueue();

      expect(created.id, 'sp_trip');
      expect(created.sync.version, 1);
      expect(emitted.last.map((s) => s.id), contains('sp_trip'));

      final members = await spaceRepo.watchSpaceMembers('sp_trip').first;
      expect(members.map((m) => m.id), [selfPersonId, 'p_alice']);

      final updated = await spaceRepo.updateSpace(
        created.copyWith(title: 'Coorg Weekend', targetMinor: 250000),
      );
      expect(updated.title, 'Coorg Weekend');
      expect(updated.targetMinor, 250000);
      expect(updated.sync.version, 2);
    });

    test('lock enforcement blocks writes while archive/pin still work', () async {
      await createPerson('p_alice', 'Alice');
      final space = await createSpace('sp_lock', 'Locked Space');

      await spaceRepo.setLocked(space.id, true);

      await expectLater(
        spaceRepo.updateSpace(space.copyWith(title: 'Blocked')),
        throwsA(isA<SpaceLockedException>()),
      );
      await expectLater(
        spaceRepo.softDeleteSpace(space.id),
        throwsA(isA<SpaceLockedException>()),
      );
      await expectLater(
        spaceRepo.addMember(space.id, 'p_alice'),
        throwsA(isA<SpaceLockedException>()),
      );
      await expectLater(
        spaceRepo.removeMember(space.id, selfPersonId),
        throwsA(isA<SpaceLockedException>()),
      );

      // Pinning and archiving must succeed even when locked.
      await spaceRepo.setPinned(space.id, true);
      await spaceRepo.setArchived(space.id, true);

      final activeOnly = await spaceRepo.watchSpaces(includeArchived: false).first;
      expect(activeOnly.any((s) => s.id == space.id), isFalse);

      final withArchived = await spaceRepo.watchSpaces(includeArchived: true).first;
      final archivedCopy = withArchived.singleWhere((s) => s.id == space.id);
      expect(archivedCopy.isLocked, isTrue);
      expect(archivedCopy.isPinned, isTrue);
      expect(archivedCopy.isArchived, isTrue);

      await spaceRepo.setLocked(space.id, false);
      final unlockedUpdate = await spaceRepo.updateSpace(
        archivedCopy.copyWith(title: 'Unlocked Title'),
      );
      expect(unlockedUpdate.title, 'Unlocked Title');
    });

    test('softDeleteSpace rejects default personal, supports trash/restore/permanent delete', () async {
      await expectLater(
        spaceRepo.softDeleteSpace(defaultPersonalSpaceId),
        throwsA(isA<DomainValidationException>()),
      );
      await expectLater(
        spaceRepo.permanentlyDeleteSpace(defaultPersonalSpaceId),
        throwsA(isA<DomainValidationException>()),
      );

      await createSpace('sp_temp', 'Temp Space');
      await spaceRepo.softDeleteSpace('sp_temp');

      final active = await spaceRepo.watchSpaces(includeArchived: true).first;
      expect(active.any((s) => s.id == 'sp_temp'), isFalse);

      final trashed = await spaceRepo.watchTrashedSpaces().first;
      expect(trashed.map((s) => s.id), contains('sp_temp'));

      await spaceRepo.restoreSpace('sp_temp');
      expect(
        (await spaceRepo.watchTrashedSpaces().first).any((s) => s.id == 'sp_temp'),
        isFalse,
      );
      expect(
        (await spaceRepo.watchSpaces().first).any((s) => s.id == 'sp_temp'),
        isTrue,
      );

      await spaceRepo.permanentlyDeleteSpace('sp_temp');
      expect(await spaceRepo.getSpaceById('sp_temp'), isNull);
      expect(
        (await spaceRepo.watchTrashedSpaces().first).any((s) => s.id == 'sp_temp'),
        isFalse,
      );
    });

    test('addMember idempotency and restoring soft-deleted membership', () async {
      await createPerson('p_bob', 'Bob');
      await createSpace('sp_mem', 'Members Space');

      await spaceRepo.addMember('sp_mem', 'p_bob');
      await spaceRepo.addMember('sp_mem', 'p_bob');

      var members = await spaceRepo.watchSpaceMembers('sp_mem').first;
      expect(members.where((m) => m.id == 'p_bob'), hasLength(1));

      await spaceRepo.removeMember('sp_mem', 'p_bob');
      members = await spaceRepo.watchSpaceMembers('sp_mem').first;
      expect(members.any((m) => m.id == 'p_bob'), isFalse);

      await spaceRepo.addMember('sp_mem', 'p_bob', role: MemberRole.owner);
      members = await spaceRepo.watchSpaceMembers('sp_mem').first;
      expect(members.where((m) => m.id == 'p_bob'), hasLength(1));
    });

    test('watchSpaceSummaries handles empty space and all-offline collection with zero cast errors', () async {
      await createSpace('sp_empty', 'Empty Split', kind: SpaceKind.split);
      await createSpace('sp_coll', 'Offline Collection', kind: SpaceKind.collection);
      await sheetRepo.createDefaultColumnsAndRows('sp_coll', rowCount: 2);

      final sheet = await sheetRepo.watchSheet('sp_coll').first;
      final amountCol = sheet.columns.singleWhere((c) => c.key == 'amount');
      final onlineCol = sheet.columns.singleWhere((c) => c.key == 'online');
      final row1 = sheet.rows[0];
      final row2 = sheet.rows[1];

      await sheetRepo.upsertCell(
        rowId: row1.id,
        columnId: amountCol.id,
        valueMinor: 50000,
      );
      await sheetRepo.upsertCell(
        rowId: row1.id,
        columnId: onlineCol.id,
        valueBool: false,
      );
      await sheetRepo.upsertCell(
        rowId: row2.id,
        columnId: amountCol.id,
        valueMinor: 25000,
      );
      await sheetRepo.setRowPaymentStatus(row1.id, RowPaymentStatus.paid);

      final summaries = await spaceRepo.watchSpaceSummaries().first;
      final emptySummary = summaries.singleWhere((s) => s.space.id == 'sp_empty');
      expect(emptySummary.totalSpentMinor, 0);
      expect(emptySummary.totalCollectedMinor, 0);
      expect(emptySummary.userNetMinor, 0);
      expect(emptySummary.memberCount, 1);
      expect(emptySummary.paidRowCount, 0);
      expect(emptySummary.totalRowCount, 0);

      final collSummary = summaries.singleWhere((s) => s.space.id == 'sp_coll');
      expect(collSummary.totalCollectedMinor, 75000);
      expect(collSummary.totalSpentMinor, 0);
      expect(collSummary.paidRowCount, 1);
      expect(collSummary.totalRowCount, 2);
      expect(collSummary.memberCount, 1);
    });
  });

  group('DriftPersonRepository & DriftCategoryRepository', () {
    test('person CRUD, soft-delete/restore, and self guards', () async {
      await expectLater(
        personRepo.createPerson(
          Person(id: 'p_dup_self', name: 'Clone', isSelf: true, sync: dummySync),
        ),
        throwsA(isA<DomainValidationException>()),
      );

      await expectLater(
        personRepo.softDeletePerson(selfPersonId),
        throwsA(isA<DomainValidationException>()),
      );

      final created = await personRepo.createPerson(
        Person(
          id: 'p_rohan',
          name: 'Rohan',
          phone: '9999999999',
          sync: dummySync,
        ),
      );
      final updated = await personRepo.updatePerson(
        created.copyWith(name: 'Rohan Sharma', isSelf: true),
      );
      // updatePerson preserves existing isSelf (false).
      expect(updated.isSelf, isFalse);
      expect(updated.name, 'Rohan Sharma');
      expect(updated.sync.version, 2);

      await personRepo.softDeletePerson('p_rohan');
      expect(await personRepo.getPersonById('p_rohan'), isNull);
      expect(
        (await personRepo.watchPeople().first).any((p) => p.id == 'p_rohan'),
        isFalse,
      );

      await personRepo.restorePerson('p_rohan');
      final restored = await personRepo.getPersonById('p_rohan');
      expect(restored, isNotNull);
      expect(restored!.sync.version, 4);
    });

    test('category CRUD, kind filtering, and system category guard', () async {
      await expectLater(
        categoryRepo.softDeleteCategory('cat_food'),
        throwsA(isA<DomainValidationException>()),
      );

      final custom = await categoryRepo.createCategory(
        Category(
          id: 'cat_custom_puja',
          name: 'Puja Items',
          iconKey: 'temple',
          colorKey: 'gold',
          kind: CategoryKind.expense,
          position: 99,
          sync: dummySync,
        ),
      );
      expect(custom.sync.version, 1);

      final updated = await categoryRepo.updateCategory(
        custom.copyWith(name: 'Puja Supplies', isSystem: true),
      );
      expect(updated.isSystem, isFalse);
      expect(updated.name, 'Puja Supplies');
      expect(updated.sync.version, 2);

      final expenseCats = await categoryRepo
          .watchCategories(kind: CategoryKind.expense)
          .first;
      expect(expenseCats.any((c) => c.id == 'cat_custom_puja'), isTrue);
      expect(expenseCats.any((c) => c.id == 'cat_salary'), isFalse);

      final incomeCats = await categoryRepo
          .watchCategories(kind: CategoryKind.income)
          .first;
      expect(incomeCats.any((c) => c.id == 'cat_custom_puja'), isFalse);
      expect(incomeCats.any((c) => c.id == 'cat_salary'), isTrue);
      expect(incomeCats.any((c) => c.id == 'cat_other'), isTrue); // kind = both

      await categoryRepo.softDeleteCategory('cat_custom_puja');
      expect(await categoryRepo.getCategoryById('cat_custom_puja'), isNull);
    });
  });

  group('DriftTransactionRepository & DriftSettlementRepository', () {
    test('multi-payer saveTransaction, child replacement on update, balances, transfers, and settlements', () async {
      await createPerson('p_alice', 'Alice');
      await createPerson('p_bob', 'Bob');
      await createSpace(
        'sp_1',
        'Goa',
        memberPersonIds: ['p_alice', 'p_bob'],
      );

      // Multi-payer: Self paid 6000, Alice paid 4000 (total 10000).
      // Splits: Self 2000, Alice 3000, Bob 5000.
      // Net balances: Self +4000, Alice +1000, Bob -5000.
      final saved = await txRepo.saveTransaction(
        transaction: LedgerTransaction(
          id: 'tx_1',
          spaceId: 'sp_1',
          title: 'Hotel',
          amountMinor: 10000,
          splitMode: SplitMode.exact,
          occurredAtMs: 1700000001000,
          sync: dummySync,
        ),
        payments: [
          TransactionPayment(
            id: 'pay_self',
            transactionId: 'tx_1',
            personId: selfPersonId,
            amountMinor: 6000,
            sync: dummySync,
          ),
          TransactionPayment(
            id: 'pay_alice',
            transactionId: 'tx_1',
            personId: 'p_alice',
            amountMinor: 4000,
            sync: dummySync,
          ),
        ],
        splits: [
          TransactionSplit(
            id: 'spl_self',
            transactionId: 'tx_1',
            personId: selfPersonId,
            shareMinor: 2000,
            sync: dummySync,
          ),
          TransactionSplit(
            id: 'spl_alice',
            transactionId: 'tx_1',
            personId: 'p_alice',
            shareMinor: 3000,
            sync: dummySync,
          ),
          TransactionSplit(
            id: 'spl_bob',
            transactionId: 'tx_1',
            personId: 'p_bob',
            shareMinor: 5000,
            sync: dummySync,
          ),
        ],
      );
      expect(saved.payments, hasLength(2));
      expect(saved.splits, hasLength(3));

      var balances = await settlementRepo.watchSpaceBalances('sp_1').first;
      expect(
        balances,
        equals(const [
          PersonBalance(personId: selfPersonId, netMinor: 4000),
          PersonBalance(personId: 'p_alice', netMinor: 1000),
          PersonBalance(personId: 'p_bob', netMinor: -5000),
        ]),
      );

      final simplified = await settlementRepo.watchSimplifiedTransfers('sp_1').first;
      expect(
        simplified,
        unorderedEquals(const [
          DebtTransfer(fromPersonId: 'p_bob', toPersonId: selfPersonId, amountMinor: 4000),
          DebtTransfer(fromPersonId: 'p_bob', toPersonId: 'p_alice', amountMinor: 1000),
        ]),
      );

      final direct = await settlementRepo.watchDirectTransfers('sp_1').first;
      // Bob owes 5000 distributed 60/40 => 3000 to self, 2000 to Alice;
      // Alice owes 3000 distributed 60/40 => 1800 to self, 1200 to Alice;
      // Self owes 2000 distributed 60/40 => 1200 to self, 800 to Alice.
      // Net Alice<->Self: Alice owes Self 1800 - 800 = 1000.
      expect(
        direct,
        unorderedEquals(const [
          DebtTransfer(fromPersonId: 'p_alice', toPersonId: selfPersonId, amountMinor: 1000),
          DebtTransfer(fromPersonId: 'p_bob', toPersonId: selfPersonId, amountMinor: 3000),
          DebtTransfer(fromPersonId: 'p_bob', toPersonId: 'p_alice', amountMinor: 2000),
        ]),
      );

      // Partial settlement: Bob pays Self 2000.
      await settlementRepo.recordSettlement(
        Settlement(
          id: 'set_1',
          spaceId: 'sp_1',
          fromPersonId: 'p_bob',
          toPersonId: selfPersonId,
          amountMinor: 2000,
          settledAtMs: 1700000002000,
          sync: dummySync,
        ),
      );
      balances = await settlementRepo.watchSpaceBalances('sp_1').first;
      expect(
        balances,
        equals(const [
          PersonBalance(personId: selfPersonId, netMinor: 2000),
          PersonBalance(personId: 'p_alice', netMinor: 1000),
          PersonBalance(personId: 'p_bob', netMinor: -3000),
        ]),
      );

      // Full settlement for remaining debts.
      await settlementRepo.recordSettlement(
        Settlement(
          id: 'set_2',
          spaceId: 'sp_1',
          fromPersonId: 'p_bob',
          toPersonId: selfPersonId,
          amountMinor: 2000,
          settledAtMs: 1700000003000,
          sync: dummySync,
        ),
      );
      await settlementRepo.recordSettlement(
        Settlement(
          id: 'set_3',
          spaceId: 'sp_1',
          fromPersonId: 'p_bob',
          toPersonId: 'p_alice',
          amountMinor: 1000,
          settledAtMs: 1700000004000,
          sync: dummySync,
        ),
      );
      expect(
        await settlementRepo.watchSimplifiedTransfers('sp_1').first,
        isEmpty,
      );

      // Update tx_1: replace child payments and splits (Bob removed).
      final updatedTx = await txRepo.saveTransaction(
        transaction: saved.transaction.copyWith(
          title: 'Hotel Updated',
          amountMinor: 8000,
        ),
        payments: [
          TransactionPayment(
            id: 'pay_self',
            transactionId: 'tx_1',
            personId: selfPersonId,
            amountMinor: 8000,
            sync: dummySync,
          ),
        ],
        splits: [
          TransactionSplit(
            id: 'spl_self',
            transactionId: 'tx_1',
            personId: selfPersonId,
            shareMinor: 4000,
            sync: dummySync,
          ),
          TransactionSplit(
            id: 'spl_alice_new',
            transactionId: 'tx_1',
            personId: 'p_alice',
            shareMinor: 4000,
            sync: dummySync,
          ),
        ],
      );
      expect(updatedTx.transaction.sync.version, 2);
      expect(updatedTx.payments.map((p) => p.id), ['pay_self']);
      expect(
        updatedTx.splits.map((s) => s.id),
        unorderedEquals(['spl_self', 'spl_alice_new']),
      );

      final reloaded = await txRepo.getTransactionById('tx_1');
      expect(reloaded, isNotNull);
      expect(reloaded!.payments, hasLength(1));
      expect(reloaded.splits, hasLength(2));
    });

    test('watchCrossSpaceBalances aggregates across 2 spaces and lock enforcement works', () async {
      await createPerson('p_alice', 'Alice');
      await createPerson('p_bob', 'Bob');
      await createSpace('sp_a', 'Space A', memberPersonIds: ['p_alice']);
      await createSpace('sp_b', 'Space B', memberPersonIds: ['p_alice', 'p_bob']);

      // Space A: Self pays 6000, split Self 3000 & Alice 3000 -> Alice owes Self +3000.
      await txRepo.saveTransaction(
        transaction: LedgerTransaction(
          id: 'tx_a1',
          spaceId: 'sp_a',
          title: 'Cab',
          amountMinor: 6000,
          splitMode: SplitMode.equal,
          occurredAtMs: 1700000001000,
          sync: dummySync,
        ),
        payments: [
          TransactionPayment(
            id: 'pay_a1',
            transactionId: 'tx_a1',
            personId: selfPersonId,
            amountMinor: 6000,
            sync: dummySync,
          ),
        ],
        splits: [
          TransactionSplit(
            id: 'spl_a1_s',
            transactionId: 'tx_a1',
            personId: selfPersonId,
            shareMinor: 3000,
            sync: dummySync,
          ),
          TransactionSplit(
            id: 'spl_a1_a',
            transactionId: 'tx_a1',
            personId: 'p_alice',
            shareMinor: 3000,
            sync: dummySync,
          ),
        ],
      );

      // Space B: Alice pays 2000 for Self & Alice -> Self owes Alice -1000.
      await txRepo.saveTransaction(
        transaction: LedgerTransaction(
          id: 'tx_b1',
          spaceId: 'sp_b',
          title: 'Snacks',
          amountMinor: 2000,
          splitMode: SplitMode.equal,
          occurredAtMs: 1700000002000,
          sync: dummySync,
        ),
        payments: [
          TransactionPayment(
            id: 'pay_b1',
            transactionId: 'tx_b1',
            personId: 'p_alice',
            amountMinor: 2000,
            sync: dummySync,
          ),
        ],
        splits: [
          TransactionSplit(
            id: 'spl_b1_s',
            transactionId: 'tx_b1',
            personId: selfPersonId,
            shareMinor: 1000,
            sync: dummySync,
          ),
          TransactionSplit(
            id: 'spl_b1_a',
            transactionId: 'tx_b1',
            personId: 'p_alice',
            shareMinor: 1000,
            sync: dummySync,
          ),
        ],
      );

      // Space B: Self pays 10000 for Self & Bob -> Bob owes Self +5000.
      await txRepo.saveTransaction(
        transaction: LedgerTransaction(
          id: 'tx_b2',
          spaceId: 'sp_b',
          title: 'Tickets',
          amountMinor: 10000,
          splitMode: SplitMode.equal,
          occurredAtMs: 1700000003000,
          sync: dummySync,
        ),
        payments: [
          TransactionPayment(
            id: 'pay_b2',
            transactionId: 'tx_b2',
            personId: selfPersonId,
            amountMinor: 10000,
            sync: dummySync,
          ),
        ],
        splits: [
          TransactionSplit(
            id: 'spl_b2_s',
            transactionId: 'tx_b2',
            personId: selfPersonId,
            shareMinor: 5000,
            sync: dummySync,
          ),
          TransactionSplit(
            id: 'spl_b2_b',
            transactionId: 'tx_b2',
            personId: 'p_bob',
            shareMinor: 5000,
            sync: dummySync,
          ),
        ],
      );

      final cross = await settlementRepo
          .watchCrossSpaceBalances(selfPersonId: selfPersonId)
          .first;
      expect(cross.map((c) => c.person.id), ['p_bob', 'p_alice']);
      expect(cross[0].totalNetMinor, 5000);
      expect(cross[0].breakdown, [
        const PersonSpaceBalance(
          spaceId: 'sp_b',
          spaceTitle: 'Space B',
          netMinor: 5000,
        ),
      ]);
      expect(cross[1].totalNetMinor, 2000);
      expect(cross[1].breakdown, [
        const PersonSpaceBalance(
          spaceId: 'sp_a',
          spaceTitle: 'Space A',
          netMinor: 3000,
        ),
        const PersonSpaceBalance(
          spaceId: 'sp_b',
          spaceTitle: 'Space B',
          netMinor: -1000,
        ),
      ]);

      // Lock enforcement for transactions & settlements.
      await settlementRepo.recordSettlement(
        Settlement(
          id: 'set_lock',
          spaceId: 'sp_a',
          fromPersonId: 'p_alice',
          toPersonId: selfPersonId,
          amountMinor: 500,
          settledAtMs: 1700000004000,
          sync: dummySync,
        ),
      );
      await spaceRepo.setLocked('sp_a', true);

      await expectLater(
        txRepo.saveTransaction(
          transaction: LedgerTransaction(
            id: 'tx_blocked',
            spaceId: 'sp_a',
            title: 'Blocked',
            amountMinor: 100,
            splitMode: SplitMode.none,
            occurredAtMs: 1700000005000,
            sync: dummySync,
          ),
        ),
        throwsA(isA<SpaceLockedException>()),
      );
      await expectLater(
        txRepo.softDeleteTransaction('tx_a1'),
        throwsA(isA<SpaceLockedException>()),
      );
      await expectLater(
        settlementRepo.recordSettlement(
          Settlement(
            id: 'set_blocked',
            spaceId: 'sp_a',
            fromPersonId: 'p_alice',
            toPersonId: selfPersonId,
            amountMinor: 500,
            settledAtMs: 1700000006000,
            sync: dummySync,
          ),
        ),
        throwsA(isA<SpaceLockedException>()),
      );
      await expectLater(
        settlementRepo.softDeleteSettlement('set_lock'),
        throwsA(isA<SpaceLockedException>()),
      );
    });

    test('watchSpaceBalanceDetails emits reactive atomic snapshot with breakdowns, traces, settlements, and balances', () async {
      await createPerson('p_alice', 'Alice');
      await createPerson('p_bob', 'Bob');
      await createSpace(
        'sp_det',
        'Details Space',
        memberPersonIds: ['p_alice', 'p_bob'],
      );

      final emissions = <dynamic>[];
      final sub =
          settlementRepo.watchSpaceBalanceDetails('sp_det').listen(emissions.add);
      addTearDown(sub.cancel);

      await pumpEventQueue();
      expect(emissions, isNotEmpty);
      expect(emissions.last.directBreakdowns, isEmpty);
      expect(emissions.last.transactionTraces, isEmpty);
      expect(emissions.last.settlements, isEmpty);
      expect(emissions.last.balances, isEmpty);

      // Pool / non-split transaction must be excluded from traces & balances.
      await txRepo.saveTransaction(
        transaction: LedgerTransaction(
          id: 'tx_pool',
          spaceId: 'sp_det',
          title: 'Pool In',
          type: TransactionType.poolIn,
          amountMinor: 5000,
          splitMode: SplitMode.none,
          occurredAtMs: 1700000000500,
          sync: dummySync,
        ),
      );

      // tx_1 (older): Self pays 6000 for Self (2000), Alice (2000), Bob (2000).
      await txRepo.saveTransaction(
        transaction: LedgerTransaction(
          id: 'tx_1',
          spaceId: 'sp_det',
          title: 'Dinner',
          amountMinor: 6000,
          splitMode: SplitMode.equal,
          occurredAtMs: 1700000001000,
          sync: dummySync,
        ),
        payments: [
          TransactionPayment(
            id: 'pay_1',
            transactionId: 'tx_1',
            personId: selfPersonId,
            amountMinor: 6000,
            sync: dummySync,
          ),
        ],
        splits: [
          TransactionSplit(
            id: 'spl_1s',
            transactionId: 'tx_1',
            personId: selfPersonId,
            shareMinor: 2000,
            sync: dummySync,
          ),
          TransactionSplit(
            id: 'spl_1a',
            transactionId: 'tx_1',
            personId: 'p_alice',
            shareMinor: 2000,
            sync: dummySync,
          ),
          TransactionSplit(
            id: 'spl_1b',
            transactionId: 'tx_1',
            personId: 'p_bob',
            shareMinor: 2000,
            sync: dummySync,
          ),
        ],
      );

      // tx_2 (newer): Alice pays 500 for Self.
      await txRepo.saveTransaction(
        transaction: LedgerTransaction(
          id: 'tx_2',
          spaceId: 'sp_det',
          title: 'Coffee',
          amountMinor: 500,
          splitMode: SplitMode.exact,
          occurredAtMs: 1700000002000,
          sync: dummySync,
        ),
        payments: [
          TransactionPayment(
            id: 'pay_2',
            transactionId: 'tx_2',
            personId: 'p_alice',
            amountMinor: 500,
            sync: dummySync,
          ),
        ],
        splits: [
          TransactionSplit(
            id: 'spl_2s',
            transactionId: 'tx_2',
            personId: selfPersonId,
            shareMinor: 500,
            sync: dummySync,
          ),
        ],
      );

      await pumpEventQueue();
      var details = await settlementRepo.watchSpaceBalanceDetails('sp_det').first;
      expect(
        details.transactionTraces.map((t) => t.transactionId).toList(),
        const ['tx_2', 'tx_1'],
      );
      expect(
        details.directBreakdowns.map((b) => b.transfer).toList(),
        await settlementRepo.watchDirectTransfers('sp_det').first,
      );
      expect(
        details.balances,
        await settlementRepo.watchSpaceBalances('sp_det').first,
      );

      // Record settlements out of chronological order; repo returns newest-first.
      await settlementRepo.recordSettlement(
        Settlement(
          id: 'set_old',
          spaceId: 'sp_det',
          fromPersonId: 'p_alice',
          toPersonId: selfPersonId,
          amountMinor: 400,
          note: 'First UPI',
          settledAtMs: 1700000003000,
          sync: dummySync,
        ),
      );
      await settlementRepo.recordSettlement(
        Settlement(
          id: 'set_new',
          spaceId: 'sp_det',
          fromPersonId: 'p_bob',
          toPersonId: selfPersonId,
          amountMinor: 2000,
          note: 'Full paid',
          settledAtMs: 1700000004000,
          sync: dummySync,
        ),
      );

      await pumpEventQueue();
      details = emissions.last;
      expect(
        details.settlements.map((s) => s.id).toList(),
        const ['set_new', 'set_old'],
      );
      // Bob settled in full so only Alice -> Self remains (2000 - 500 - 400 = 1100).
      expect(details.directBreakdowns, hasLength(1));
      final aliceBd = details.directBreakdowns.single;
      expect(
        aliceBd.transfer,
        const DebtTransfer(
          fromPersonId: 'p_alice',
          toPersonId: selfPersonId,
          amountMinor: 1100,
        ),
      );
      expect(aliceBd.grossOwedMinor, 2000);
      expect(aliceBd.grossOffsetMinor, 500);
      expect(aliceBd.settlementsPaidByFromMinor, 400);
      expect(aliceBd.settlementsPaidByToMinor, 0);
      expect(
        aliceBd.items.map((i) => (i.sourceId, i.kind, i.signedDeltaMinor)).toList(),
        const [
          ('tx_1', DirectContributionKind.expenseOwed, 2000),
          ('tx_2', DirectContributionKind.expenseOffset, -500),
          ('set_old', DirectContributionKind.settlementPaid, -400),
        ],
      );
      expect(aliceBd.items.last.note, 'First UPI');

      // Soft-deleting set_new reactively brings Bob back.
      await settlementRepo.softDeleteSettlement('set_new');
      await pumpEventQueue();
      details = emissions.last;
      expect(details.settlements.map((s) => s.id).toList(), const ['set_old']);
      expect(
        details.directBreakdowns.map((b) => b.transfer).toList(),
        const [
          DebtTransfer(
            fromPersonId: 'p_alice',
            toPersonId: selfPersonId,
            amountMinor: 1100,
          ),
          DebtTransfer(
            fromPersonId: 'p_bob',
            toPersonId: selfPersonId,
            amountMinor: 2000,
          ),
        ],
      );
    });
  });

  group('DriftPlanRepository & DriftBudgetRepository', () {
    test('savePlanItem, linked tx actualMinor & varianceMinor, updateStatus, reorderPlanItems', () async {
      await createSpace('sp_plan', 'Wedding', kind: SpaceKind.plan);

      await planRepo.savePlanItem(
        PlanItem(
          id: 'plan_venue',
          spaceId: 'sp_plan',
          title: 'Venue',
          estimatedMinor: 50000,
          position: 0,
          sync: dummySync,
        ),
      );
      await planRepo.savePlanItem(
        PlanItem(
          id: 'plan_decor',
          spaceId: 'sp_plan',
          title: 'Decor',
          estimatedMinor: 20000,
          position: 1,
          sync: dummySync,
        ),
      );

      await txRepo.saveTransaction(
        transaction: LedgerTransaction(
          id: 'tx_v1',
          spaceId: 'sp_plan',
          title: 'Venue Deposit',
          amountMinor: 35000,
          splitMode: SplitMode.none,
          planItemId: 'plan_venue',
          occurredAtMs: 1700000001000,
          sync: dummySync,
        ),
      );
      await txRepo.saveTransaction(
        transaction: LedgerTransaction(
          id: 'tx_v2',
          spaceId: 'sp_plan',
          title: 'Venue Final',
          amountMinor: 20000,
          splitMode: SplitMode.none,
          planItemId: 'plan_venue',
          occurredAtMs: 1700000002000,
          sync: dummySync,
        ),
      );

      await planRepo.updateStatus('plan_venue', PlanItemStatus.paid);
      await planRepo.reorderPlanItems('sp_plan', ['plan_decor', 'plan_venue']);

      final items = await planRepo.watchPlanItems('sp_plan').first;
      expect(items.map((e) => e.item.id), ['plan_decor', 'plan_venue']);
      expect(items[0].item.position, 0);
      expect(items[0].actualMinor, 0);
      expect(items[0].varianceMinor, 20000);

      expect(items[1].item.position, 1);
      expect(items[1].item.status, PlanItemStatus.paid);
      expect(items[1].actualMinor, 55000);
      expect(items[1].varianceMinor, -5000);
    });

    test('watchBudgets separates monthly vs total and category vs overall', () async {
      await budgetRepo.saveBudget(
        Budget(
          id: 'b_dec_all',
          spaceId: defaultPersonalSpaceId,
          categoryId: null,
          limitMinor: 100000,
          period: BudgetPeriod.monthly,
          monthKey: '2026-12',
          sync: dummySync,
        ),
      );
      await budgetRepo.saveBudget(
        Budget(
          id: 'b_dec_food',
          spaceId: defaultPersonalSpaceId,
          categoryId: 'cat_food',
          limitMinor: 30000,
          period: BudgetPeriod.monthly,
          monthKey: '2026-12',
          sync: dummySync,
        ),
      );
      await budgetRepo.saveBudget(
        Budget(
          id: 'b_nov_food',
          spaceId: defaultPersonalSpaceId,
          categoryId: 'cat_food',
          limitMinor: 25000,
          period: BudgetPeriod.monthly,
          monthKey: '2026-11',
          sync: dummySync,
        ),
      );
      await budgetRepo.saveBudget(
        Budget(
          id: 'b_total_food',
          spaceId: defaultPersonalSpaceId,
          categoryId: 'cat_food',
          limitMinor: 80000,
          period: BudgetPeriod.total,
          sync: dummySync,
        ),
      );
      await budgetRepo.saveBudget(
        Budget(
          id: 'b_total_all',
          spaceId: defaultPersonalSpaceId,
          categoryId: null,
          limitMinor: 200000,
          period: BudgetPeriod.total,
          sync: dummySync,
        ),
      );

      final dec10 = DateTime.utc(2026, 12, 10).millisecondsSinceEpoch;
      final nov15 = DateTime.utc(2026, 11, 15).millisecondsSinceEpoch;

      // Dec Food expense: 12000
      await txRepo.saveTransaction(
        transaction: LedgerTransaction(
          id: 'tx_dec_food',
          spaceId: defaultPersonalSpaceId,
          title: 'Lunch',
          type: TransactionType.expense,
          amountMinor: 12000,
          splitMode: SplitMode.none,
          categoryId: 'cat_food',
          occurredAtMs: dec10,
          sync: dummySync,
        ),
      );
      // Dec Travel expense: 20000
      await txRepo.saveTransaction(
        transaction: LedgerTransaction(
          id: 'tx_dec_travel',
          spaceId: defaultPersonalSpaceId,
          title: 'Train',
          type: TransactionType.expense,
          amountMinor: 20000,
          splitMode: SplitMode.none,
          categoryId: 'cat_travel',
          occurredAtMs: dec10,
          sync: dummySync,
        ),
      );
      // Nov Food expense: 15000
      await txRepo.saveTransaction(
        transaction: LedgerTransaction(
          id: 'tx_nov_food',
          spaceId: defaultPersonalSpaceId,
          title: 'Nov Dinner',
          type: TransactionType.expense,
          amountMinor: 15000,
          splitMode: SplitMode.none,
          categoryId: 'cat_food',
          occurredAtMs: nov15,
          sync: dummySync,
        ),
      );
      // Dec Income should NOT count toward expense spend
      await txRepo.saveTransaction(
        transaction: LedgerTransaction(
          id: 'tx_dec_income',
          spaceId: defaultPersonalSpaceId,
          title: 'Salary',
          type: TransactionType.income,
          amountMinor: 500000,
          splitMode: SplitMode.none,
          categoryId: 'cat_salary',
          occurredAtMs: dec10,
          sync: dummySync,
        ),
      );

      final budgets = await budgetRepo
          .watchBudgets(defaultPersonalSpaceId, monthKey: '2026-12')
          .first;
      expect(budgets.any((b) => b.budget.id == 'b_nov_food'), isFalse);

      final byId = {for (final b in budgets) b.budget.id: b};
      expect(byId['b_dec_all']!.spentMinor, 32000);
      expect(byId['b_dec_all']!.remainingMinor, 68000);
      expect(byId['b_dec_food']!.spentMinor, 12000);
      expect(byId['b_dec_food']!.remainingMinor, 18000);
      expect(byId['b_total_food']!.spentMinor, 27000);
      expect(byId['b_total_all']!.spentMinor, 47000);
    });

    test('watchBudgets uses local calendar month boundaries', () async {
      await budgetRepo.saveBudget(
        Budget(
          id: 'b_dec_local',
          spaceId: defaultPersonalSpaceId,
          categoryId: null,
          limitMinor: 50000,
          period: BudgetPeriod.monthly,
          monthKey: '2026-12',
          sync: dummySync,
        ),
      );
      await budgetRepo.saveBudget(
        Budget(
          id: 'b_nov_local',
          spaceId: defaultPersonalSpaceId,
          categoryId: null,
          limitMinor: 50000,
          period: BudgetPeriod.monthly,
          monthKey: '2026-11',
          sync: dummySync,
        ),
      );

      final decStartPlus1Min = DateTime(2026, 12, 1, 0, 1).millisecondsSinceEpoch;
      final novEndMinus1Min = DateTime(2026, 11, 30, 23, 59).millisecondsSinceEpoch;

      await txRepo.saveTransaction(
        transaction: LedgerTransaction(
          id: 'tx_dec_boundary',
          spaceId: defaultPersonalSpaceId,
          title: 'Early Dec Coffee',
          type: TransactionType.expense,
          amountMinor: 1200,
          splitMode: SplitMode.none,
          categoryId: 'cat_food',
          occurredAtMs: decStartPlus1Min,
          sync: dummySync,
        ),
      );
      await txRepo.saveTransaction(
        transaction: LedgerTransaction(
          id: 'tx_nov_boundary',
          spaceId: defaultPersonalSpaceId,
          title: 'Late Nov Cab',
          type: TransactionType.expense,
          amountMinor: 3400,
          splitMode: SplitMode.none,
          categoryId: 'cat_travel',
          occurredAtMs: novEndMinus1Min,
          sync: dummySync,
        ),
      );

      final decBudgets = await budgetRepo
          .watchBudgets(defaultPersonalSpaceId, monthKey: '2026-12')
          .first;
      final novBudgets = await budgetRepo
          .watchBudgets(defaultPersonalSpaceId, monthKey: '2026-11')
          .first;

      expect(
        decBudgets.singleWhere((b) => b.budget.id == 'b_dec_local').spentMinor,
        1200,
      );
      expect(
        novBudgets.singleWhere((b) => b.budget.id == 'b_nov_local').spentMinor,
        3400,
      );
    });
  });

  group('DriftSheetRepository', () {
    test('defaults, upsertCell clearing to null, getSheetTotals empty/offline/online/mixed', () async {
      await createSpace('sp_sheet', 'Puja Chanda', kind: SpaceKind.collection);
      await sheetRepo.createDefaultColumnsAndRows('sp_sheet', rowCount: 3);

      var sheet = await sheetRepo.watchSheet('sp_sheet').first;
      expect(sheet.columns.map((c) => c.key), ['serial', 'room', 'amount', 'online']);
      expect(sheet.rows.map((r) => r.position), [1, 2, 3]);

      final roomCol = sheet.columns.singleWhere((c) => c.key == 'room');
      final amountCol = sheet.columns.singleWhere((c) => c.key == 'amount');
      final onlineCol = sheet.columns.singleWhere((c) => c.key == 'online');

      // Empty totals
      var totals = await sheetRepo.getSheetTotals('sp_sheet');
      expect(totals.grandTotalMinor, 0);
      expect(totals.onlineTotalMinor, 0);
      expect(totals.offlineTotalMinor, 0);
      expect(totals.unpaidCount, 3);
      expect(totals.totalRowCount, 3);

      // Upsert then clear text & minor back to null
      await sheetRepo.upsertCell(
        rowId: sheet.rows[0].id,
        columnId: roomCol.id,
        valueText: 'A-101',
      );
      await sheetRepo.upsertCell(
        rowId: sheet.rows[0].id,
        columnId: roomCol.id,
        valueText: null,
      );
      sheet = await sheetRepo.watchSheet('sp_sheet').first;
      expect(sheet.cellAt(sheet.rows[0].id, roomCol.id)!.valueText, isNull);

      // All offline
      await sheetRepo.upsertCell(
        rowId: sheet.rows[0].id,
        columnId: amountCol.id,
        valueMinor: 10000,
      );
      await sheetRepo.upsertCell(
        rowId: sheet.rows[1].id,
        columnId: amountCol.id,
        valueMinor: 20000,
      );
      await sheetRepo.upsertCell(
        rowId: sheet.rows[1].id,
        columnId: onlineCol.id,
        valueBool: false,
      );
      totals = await sheetRepo.getSheetTotals('sp_sheet');
      expect(totals.grandTotalMinor, 30000);
      expect(totals.offlineTotalMinor, 30000);
      expect(totals.onlineTotalMinor, 0);

      // Mixed (row 0 online, row 1 offline)
      await sheetRepo.upsertCell(
        rowId: sheet.rows[0].id,
        columnId: onlineCol.id,
        valueBool: true,
      );
      totals = await sheetRepo.getSheetTotals('sp_sheet');
      expect(totals.grandTotalMinor, 30000);
      expect(totals.onlineTotalMinor, 10000);
      expect(totals.offlineTotalMinor, 20000);

      // All online
      await sheetRepo.upsertCell(
        rowId: sheet.rows[1].id,
        columnId: onlineCol.id,
        valueBool: true,
      );
      totals = await sheetRepo.getSheetTotals('sp_sheet');
      expect(totals.grandTotalMinor, 30000);
      expect(totals.onlineTotalMinor, 30000);
      expect(totals.offlineTotalMinor, 0);
    });

    test('addRow(atPosition: 2), deleteRow reindex, reorderRows scoped to spaceId, and lock enforcement', () async {
      await createSpace('sp_s1', 'Sheet 1', kind: SpaceKind.collection);
      await createSpace('sp_s2', 'Sheet 2', kind: SpaceKind.collection);

      await sheetRepo.createDefaultColumnsAndRows('sp_s1', rowCount: 3);
      await sheetRepo.createDefaultColumnsAndRows('sp_s2', rowCount: 2);

      final s1Before = await sheetRepo.watchSheet('sp_s1').first;
      final r1 = s1Before.rows[0].id;
      final r2 = s1Before.rows[1].id;
      final r3 = s1Before.rows[2].id;

      final inserted = await sheetRepo.addRow('sp_s1', atPosition: 2);
      expect(inserted.position, 2);

      var s1Rows = (await sheetRepo.watchSheet('sp_s1').first).rows;
      expect(s1Rows.map((r) => (r.id, r.position)).toList(), [
        (r1, 1),
        (inserted.id, 2),
        (r2, 3),
        (r3, 4),
      ]);

      // Delete position 2 -> remaining rows reindex 1..3.
      await sheetRepo.deleteRow(inserted.id);
      s1Rows = (await sheetRepo.watchSheet('sp_s1').first).rows;
      expect(s1Rows.map((r) => (r.id, r.position)).toList(), [
        (r1, 1),
        (r2, 2),
        (r3, 3),
      ]);

      // reorderRows normal list & filtered by spaceId: foreign row ID must not mutate sp_s2.
      final s2Before = (await sheetRepo.watchSheet('sp_s2').first).rows;
      await sheetRepo.reorderRows('sp_s1', [r3, r1, r2]);
      await sheetRepo.reorderRows('sp_s1', [s2Before[0].id]);

      s1Rows = (await sheetRepo.watchSheet('sp_s1').first).rows;
      expect(s1Rows.map((r) => (r.id, r.position)).toList(), [
        (r3, 1),
        (r1, 2),
        (r2, 3),
      ]);

      final s2After = (await sheetRepo.watchSheet('sp_s2').first).rows;
      expect(s2After.map((r) => (r.id, r.position)).toList(), [
        (s2Before[0].id, 1),
        (s2Before[1].id, 2),
      ]);

      // Lock enforcement
      await spaceRepo.setLocked('sp_s1', true);
      await expectLater(
        sheetRepo.addRow('sp_s1'),
        throwsA(isA<SpaceLockedException>()),
      );
      await expectLater(
        sheetRepo.deleteRow(r1),
        throwsA(isA<SpaceLockedException>()),
      );
      await expectLater(
        sheetRepo.reorderRows('sp_s1', [r1, r2, r3]),
        throwsA(isA<SpaceLockedException>()),
      );
      await expectLater(
        sheetRepo.upsertCell(
          rowId: r1,
          columnId: s1Before.columns.first.id,
          valueText: 'blocked',
        ),
        throwsA(isA<SpaceLockedException>()),
      );
    });

    test('reorderRows maintains contiguous 1..N positions when rowIds contains foreign or missing IDs', () async {
      await createSpace('sp_r1', 'Sheet R1', kind: SpaceKind.collection);
      await createSpace('sp_r2', 'Sheet R2', kind: SpaceKind.collection);

      await sheetRepo.createDefaultColumnsAndRows('sp_r1', rowCount: 3);
      await sheetRepo.createDefaultColumnsAndRows('sp_r2', rowCount: 1);

      final s1RowsBefore = (await sheetRepo.watchSheet('sp_r1').first).rows;
      final s2RowsBefore = (await sheetRepo.watchSheet('sp_r2').first).rows;
      final r1 = s1RowsBefore[0].id;
      final r2 = s1RowsBefore[1].id;
      final r3 = s1RowsBefore[2].id;
      final foreignId = s2RowsBefore[0].id;

      await sheetRepo.reorderRows('sp_r1', [r3, foreignId, r1, r2]);

      final s1RowsAfter = (await sheetRepo.watchSheet('sp_r1').first).rows;
      expect(s1RowsAfter.map((r) => (r.id, r.position)).toList(), [
        (r3, 1),
        (r1, 2),
        (r2, 3),
      ]);
      final s2RowsAfter = (await sheetRepo.watchSheet('sp_r2').first).rows;
      expect(s2RowsAfter.single.position, 1);
    });
  });

  group('SyncOutbox & DeviceIdentityProvider', () {
    test('deviceId persists across calls and instances; outbox records valid JSON, bumped version, and deviceId', () async {
      final firstId = await deviceIdentity.getDeviceId();
      final secondId = await deviceIdentity.getDeviceId();
      expect(firstId, isNotEmpty);
      expect(secondId, firstId);

      final secondProvider = DriftDeviceIdentityProvider(db);
      expect(await secondProvider.getDeviceId(), firstId);

      final space = await createSpace('sp_sync', 'Sync Test');
      await spaceRepo.updateSpace(space.copyWith(title: 'Sync Test v2'));

      final outboxRows = await (db.select(db.syncOutbox)
            ..where(
              (o) =>
                  o.entityType.equals(SyncEntityType.space.name) &
                  o.entityId.equals('sp_sync'),
            )
            ..orderBy([(o) => OrderingTerm.asc(o.createdAt)]))
          .get();

      expect(outboxRows, hasLength(2));

      final createPayload = Map<String, Object?>.from(
        jsonDecode(outboxRows[0].payloadJson) as Map,
      );
      expect(createPayload['id'], 'sp_sync');
      expect(createPayload['version'], 1);
      expect(createPayload['updatedByDeviceId'], firstId);

      final updatePayload = Map<String, Object?>.from(
        jsonDecode(outboxRows[1].payloadJson) as Map,
      );
      expect(updatePayload['title'], 'Sync Test v2');
      expect(updatePayload['version'], 2);
      expect(updatePayload['updatedByDeviceId'], firstId);
    });
  });

  group('Repository integrity & multi-currency guards', () {
    test('watchCrossSpaceBalances preserves currencyCode and does not cancel across currencies', () async {
      await createPerson('p_alice', 'Alice');
      await createPerson('p_bob', 'Bob');
      await spaceRepo.createSpace(
        Space(
          id: 'sp_inr',
          title: 'India Trip',
          kind: SpaceKind.split,
          currencyCode: 'INR',
          dateMs: 1700000000000,
          sync: dummySync,
        ),
        memberPersonIds: ['p_alice', 'p_bob'],
      );
      await spaceRepo.createSpace(
        Space(
          id: 'sp_usd',
          title: 'US Trip',
          kind: SpaceKind.split,
          currencyCode: 'USD',
          dateMs: 1700000000000,
          sync: dummySync,
        ),
        memberPersonIds: ['p_alice'],
      );

      // INR: Alice owes Self +1000
      await txRepo.saveTransaction(
        transaction: LedgerTransaction(
          id: 'tx_inr_a',
          spaceId: 'sp_inr',
          title: 'INR Dinner',
          currencyCode: 'INR',
          amountMinor: 2000,
          splitMode: SplitMode.equal,
          occurredAtMs: 1700000001000,
          sync: dummySync,
        ),
        payments: [
          TransactionPayment(
            id: 'pay_inr_a',
            transactionId: 'tx_inr_a',
            personId: selfPersonId,
            amountMinor: 2000,
            sync: dummySync,
          ),
        ],
        splits: [
          TransactionSplit(
            id: 'spl_inr_a1',
            transactionId: 'tx_inr_a',
            personId: selfPersonId,
            shareMinor: 1000,
            sync: dummySync,
          ),
          TransactionSplit(
            id: 'spl_inr_a2',
            transactionId: 'tx_inr_a',
            personId: 'p_alice',
            shareMinor: 1000,
            sync: dummySync,
          ),
        ],
      );

      // USD: Self owes Alice -1000 (would cancel to 0 if summed naively!)
      await txRepo.saveTransaction(
        transaction: LedgerTransaction(
          id: 'tx_usd_a',
          spaceId: 'sp_usd',
          title: 'USD Coffee',
          currencyCode: 'USD',
          amountMinor: 2000,
          splitMode: SplitMode.equal,
          occurredAtMs: 1700000002000,
          sync: dummySync,
        ),
        payments: [
          TransactionPayment(
            id: 'pay_usd_a',
            transactionId: 'tx_usd_a',
            personId: 'p_alice',
            amountMinor: 2000,
            sync: dummySync,
          ),
        ],
        splits: [
          TransactionSplit(
            id: 'spl_usd_a1',
            transactionId: 'tx_usd_a',
            personId: selfPersonId,
            shareMinor: 1000,
            sync: dummySync,
          ),
          TransactionSplit(
            id: 'spl_usd_a2',
            transactionId: 'tx_usd_a',
            personId: 'p_alice',
            shareMinor: 1000,
            sync: dummySync,
          ),
        ],
      );

      // INR: Bob owes Self +500 (sort weight 500 < Alice's 2000)
      await txRepo.saveTransaction(
        transaction: LedgerTransaction(
          id: 'tx_inr_b',
          spaceId: 'sp_inr',
          title: 'INR Cab',
          currencyCode: 'INR',
          amountMinor: 1000,
          splitMode: SplitMode.equal,
          occurredAtMs: 1700000003000,
          sync: dummySync,
        ),
        payments: [
          TransactionPayment(
            id: 'pay_inr_b',
            transactionId: 'tx_inr_b',
            personId: selfPersonId,
            amountMinor: 1000,
            sync: dummySync,
          ),
        ],
        splits: [
          TransactionSplit(
            id: 'spl_inr_b1',
            transactionId: 'tx_inr_b',
            personId: selfPersonId,
            shareMinor: 500,
            sync: dummySync,
          ),
          TransactionSplit(
            id: 'spl_inr_b2',
            transactionId: 'tx_inr_b',
            personId: 'p_bob',
            shareMinor: 500,
            sync: dummySync,
          ),
        ],
      );

      final cross = await settlementRepo
          .watchCrossSpaceBalances(selfPersonId: selfPersonId)
          .first;
      expect(cross.map((c) => c.person.id), ['p_alice', 'p_bob']);
      final alice = cross[0];
      expect(alice.hasMultipleCurrencies, isTrue);
      expect(alice.isSettled, isFalse);
      expect(alice.totalsByCurrencyMinor, {'INR': 1000, 'USD': -1000});
      expect(alice.breakdown.map((b) => b.currencyCode), ['INR', 'USD']);
    });

    test('saveTransaction validates splits, currency, planItem space, child ID hijacking, and cascades soft-delete/restore', () async {
      await createPerson('p_alice', 'Alice');
      await createSpace('sp_1', 'Space 1', memberPersonIds: ['p_alice']);
      await createSpace('sp_2', 'Space 2', kind: SpaceKind.plan);
      await planRepo.savePlanItem(
        PlanItem(
          id: 'plan_foreign',
          spaceId: 'sp_2',
          title: 'Foreign item',
          estimatedMinor: 1000,
          sync: dummySync,
        ),
      );

      // Currency mismatch
      await expectLater(
        txRepo.saveTransaction(
          transaction: LedgerTransaction(
            id: 'tx_bad_curr',
            spaceId: 'sp_1',
            title: 'Wrong Currency',
            currencyCode: 'USD',
            amountMinor: 1000,
            splitMode: SplitMode.none,
            occurredAtMs: 1700000001000,
            sync: dummySync,
          ),
        ),
        throwsA(isA<DomainValidationException>()),
      );

      // Unbalanced split payments
      await expectLater(
        txRepo.saveTransaction(
          transaction: LedgerTransaction(
            id: 'tx_bad_pay',
            spaceId: 'sp_1',
            title: 'Unbalanced Pay',
            amountMinor: 1000,
            splitMode: SplitMode.exact,
            occurredAtMs: 1700000001000,
            sync: dummySync,
          ),
          payments: [
            TransactionPayment(
              id: 'pay_short',
              transactionId: 'tx_bad_pay',
              personId: selfPersonId,
              amountMinor: 500,
              sync: dummySync,
            ),
          ],
          splits: [
            TransactionSplit(
              id: 'spl_ok',
              transactionId: 'tx_bad_pay',
              personId: selfPersonId,
              shareMinor: 1000,
              sync: dummySync,
            ),
          ],
        ),
        throwsA(isA<DomainValidationException>()),
      );

      // Cross-space planItemId
      await expectLater(
        txRepo.saveTransaction(
          transaction: LedgerTransaction(
            id: 'tx_bad_plan',
            spaceId: 'sp_1',
            title: 'Cross-space Plan',
            amountMinor: 1000,
            splitMode: SplitMode.none,
            planItemId: 'plan_foreign',
            occurredAtMs: 1700000001000,
            sync: dummySync,
          ),
        ),
        throwsA(isA<DomainValidationException>()),
      );

      // Valid split transaction
      final saved = await txRepo.saveTransaction(
        transaction: LedgerTransaction(
          id: 'tx_valid',
          spaceId: 'sp_1',
          title: 'Valid Split',
          amountMinor: 1000,
          splitMode: SplitMode.equal,
          occurredAtMs: 1700000001000,
          sync: dummySync,
        ),
        payments: [
          TransactionPayment(
            id: 'pay_owned',
            transactionId: 'tx_valid',
            personId: selfPersonId,
            amountMinor: 1000,
            sync: dummySync,
          ),
        ],
        splits: [
          TransactionSplit(
            id: 'spl_owned',
            transactionId: 'tx_valid',
            personId: selfPersonId,
            shareMinor: 1000,
            sync: dummySync,
          ),
        ],
      );
      expect(saved.transaction.id, 'tx_valid');

      // Child ID hijacking from another transaction rejected
      await expectLater(
        txRepo.saveTransaction(
          transaction: LedgerTransaction(
            id: 'tx_hijack',
            spaceId: 'sp_1',
            title: 'Hijack',
            amountMinor: 1000,
            splitMode: SplitMode.equal,
            occurredAtMs: 1700000002000,
            sync: dummySync,
          ),
          payments: [
            TransactionPayment(
              id: 'pay_owned',
              transactionId: 'tx_hijack',
              personId: selfPersonId,
              amountMinor: 1000,
              sync: dummySync,
            ),
          ],
          splits: [
            TransactionSplit(
              id: 'spl_new',
              transactionId: 'tx_hijack',
              personId: selfPersonId,
              shareMinor: 1000,
              sync: dummySync,
            ),
          ],
        ),
        throwsA(isA<DomainValidationException>()),
      );

      // Soft-delete cascades to payments & splits
      await txRepo.softDeleteTransaction('tx_valid');
      var payRow = await (db.select(db.transactionPayments)
            ..where((p) => p.id.equals('pay_owned')))
          .getSingle();
      var splRow = await (db.select(db.transactionSplits)
            ..where((s) => s.id.equals('spl_owned')))
          .getSingle();
      expect(payRow.deletedAt, isNotNull);
      expect(splRow.deletedAt, isNotNull);

      // Restore cascades back to payments & splits
      await txRepo.restoreTransaction('tx_valid');
      payRow = await (db.select(db.transactionPayments)
            ..where((p) => p.id.equals('pay_owned')))
          .getSingle();
      splRow = await (db.select(db.transactionSplits)
            ..where((s) => s.id.equals('spl_owned')))
          .getSingle();
      expect(payRow.deletedAt, isNull);
      expect(splRow.deletedAt, isNull);
    });

    test('permanentlyDeleteTransaction succeeds on trashed tx when parent space is locked or trashed', () async {
      await createSpace('sp_perm', 'Perm Space');
      await txRepo.saveTransaction(
        transaction: LedgerTransaction(
          id: 'tx_perm_locked',
          spaceId: 'sp_perm',
          title: 'In Locked Space',
          amountMinor: 500,
          splitMode: SplitMode.none,
          occurredAtMs: 1700000001000,
          sync: dummySync,
        ),
      );
      await txRepo.softDeleteTransaction('tx_perm_locked');
      await spaceRepo.setLocked('sp_perm', true);
      await txRepo.permanentlyDeleteTransaction('tx_perm_locked');
      expect(
        await (db.select(db.transactions)
              ..where((t) => t.id.equals('tx_perm_locked')))
            .getSingleOrNull(),
        isNull,
      );

      await spaceRepo.setLocked('sp_perm', false);
      await txRepo.saveTransaction(
        transaction: LedgerTransaction(
          id: 'tx_perm_trashed',
          spaceId: 'sp_perm',
          title: 'In Trashed Space',
          amountMinor: 500,
          splitMode: SplitMode.none,
          occurredAtMs: 1700000002000,
          sync: dummySync,
        ),
      );
      await txRepo.softDeleteTransaction('tx_perm_trashed');
      await spaceRepo.softDeleteSpace('sp_perm');
      await txRepo.permanentlyDeleteTransaction('tx_perm_trashed');
      expect(
        await (db.select(db.transactions)
              ..where((t) => t.id.equals('tx_perm_trashed')))
            .getSingleOrNull(),
        isNull,
      );
    });

    test('updateSpace guards currency change with monetary data and protects default personal space', () async {
      final personal = (await spaceRepo.getSpaceById(defaultPersonalSpaceId))!;
      await expectLater(
        spaceRepo.updateSpace(personal.copyWith(kind: SpaceKind.split)),
        throwsA(isA<DomainValidationException>()),
      );
      await expectLater(
        spaceRepo.updateSpace(personal.copyWith(isArchived: true)),
        throwsA(isA<DomainValidationException>()),
      );
      await expectLater(
        spaceRepo.setArchived(defaultPersonalSpaceId, true),
        throwsA(isA<DomainValidationException>()),
      );

      final sp = await createSpace('sp_curr', 'Currency Space');
      expect(await spaceRepo.hasMonetaryData(sp.id), isFalse);

      // Currency change allowed when empty
      final updatedEmpty = await spaceRepo.updateSpace(
        sp.copyWith(currencyCode: 'USD'),
      );
      expect(updatedEmpty.currencyCode, 'USD');

      await txRepo.saveTransaction(
        transaction: LedgerTransaction(
          id: 'tx_curr_lock',
          spaceId: sp.id,
          title: 'Coffee',
          currencyCode: 'USD',
          amountMinor: 400,
          splitMode: SplitMode.none,
          occurredAtMs: 1700000001000,
          sync: dummySync,
        ),
      );
      expect(await spaceRepo.hasMonetaryData(sp.id), isTrue);
      await expectLater(
        spaceRepo.updateSpace(updatedEmpty.copyWith(currencyCode: 'EUR')),
        throwsA(isA<DomainValidationException>()),
      );
      // Blank currencyCode preserves existing currency instead of throwing.
      final preserved = await spaceRepo.updateSpace(
        updatedEmpty.copyWith(currencyCode: '   '),
      );
      expect(preserved.currencyCode, 'USD');
    });

    test('createSpace validates title and targets and normalizes currencyCode', () async {
      await expectLater(
        spaceRepo.createSpace(
          Space(
            id: 'sp_blank_title',
            title: '   ',
            kind: SpaceKind.split,
            dateMs: 1700000000000,
            sync: dummySync,
          ),
        ),
        throwsA(isA<DomainValidationException>()),
      );
      await expectLater(
        spaceRepo.createSpace(
          Space(
            id: 'sp_neg_target',
            title: 'Bad Target',
            kind: SpaceKind.split,
            targetMinor: -100,
            dateMs: 1700000000000,
            sync: dummySync,
          ),
        ),
        throwsA(isA<DomainValidationException>()),
      );
      await expectLater(
        spaceRepo.createSpace(
          Space(
            id: 'sp_neg_member_target',
            title: 'Bad Member Target',
            kind: SpaceKind.split,
            perMemberTargetMinor: -50,
            dateMs: 1700000000000,
            sync: dummySync,
          ),
        ),
        throwsA(isA<DomainValidationException>()),
      );

      final created = await spaceRepo.createSpace(
        Space(
          id: 'sp_norm_curr',
          title: '  Euro Trip  ',
          kind: SpaceKind.split,
          currencyCode: ' eur ',
          dateMs: 1700000000000,
          sync: dummySync,
        ),
      );
      expect(created.title, 'Euro Trip');
      expect(created.currencyCode, 'EUR');

      final defaultCurr = await spaceRepo.createSpace(
        Space(
          id: 'sp_blank_curr',
          title: 'Blank Curr',
          kind: SpaceKind.split,
          currencyCode: '   ',
          dateMs: 1700000000000,
          sync: dummySync,
        ),
      );
      expect(defaultCurr.currencyCode, 'INR');
    });

    test('updateCategory trims name and rejects blank name', () async {
      final cat = await categoryRepo.createCategory(
        Category(
          id: 'cat_trim_test',
          name: 'Hobbies',
          kind: CategoryKind.expense,
          sync: dummySync,
        ),
      );

      await expectLater(
        categoryRepo.updateCategory(cat.copyWith(name: '   ')),
        throwsA(isA<DomainValidationException>()),
      );

      final updated = await categoryRepo.updateCategory(
        cat.copyWith(name: '  Gaming  '),
      );
      expect(updated.name, 'Gaming');
    });

    test('removeMember protects owner and self', () async {
      await createPerson('p_alice', 'Alice');
      await createSpace('sp_owner', 'Owner Space', memberPersonIds: ['p_alice']);

      await expectLater(
        spaceRepo.removeMember('sp_owner', selfPersonId),
        throwsA(isA<DomainValidationException>()),
      );

      // Non-owner can still be removed.
      await spaceRepo.removeMember('sp_owner', 'p_alice');
      final members = await spaceRepo.watchSpaceMembers('sp_owner').first;
      expect(members.map((m) => m.id), [selfPersonId]);
    });

    test('softDeleteCategory cascades soft-delete to linked budgets', () async {
      final cat = await categoryRepo.createCategory(
        Category(
          id: 'cat_custom_cascade',
          name: 'Pets',
          kind: CategoryKind.expense,
          isSystem: true, // forced to false by createCategory
          sync: dummySync,
        ),
      );
      expect(cat.isSystem, isFalse);

      await budgetRepo.saveBudget(
        Budget(
          id: 'b_pets',
          spaceId: defaultPersonalSpaceId,
          categoryId: cat.id,
          limitMinor: 5000,
          period: BudgetPeriod.total,
          sync: dummySync,
        ),
      );

      await categoryRepo.softDeleteCategory(cat.id);
      final budgetRow = await (db.select(db.budgets)
            ..where((b) => b.id.equals('b_pets')))
          .getSingle();
      expect(budgetRow.deletedAt, isNotNull);
    });

    test('recordSettlement rejects missing or deleted people', () async {
      await createPerson('p_deleted', 'Gone');
      await createSpace('sp_set_val', 'Set Val', memberPersonIds: ['p_deleted']);
      await personRepo.softDeletePerson('p_deleted');

      await expectLater(
        settlementRepo.recordSettlement(
          Settlement(
            id: 'set_missing',
            spaceId: 'sp_set_val',
            fromPersonId: 'p_nonexistent',
            toPersonId: selfPersonId,
            amountMinor: 500,
            settledAtMs: 1700000001000,
            sync: dummySync,
          ),
        ),
        throwsA(isA<DomainValidationException>()),
      );
      await expectLater(
        settlementRepo.recordSettlement(
          Settlement(
            id: 'set_deleted',
            spaceId: 'sp_set_val',
            fromPersonId: 'p_deleted',
            toPersonId: selfPersonId,
            amountMinor: 500,
            settledAtMs: 1700000001000,
            sync: dummySync,
          ),
        ),
        throwsA(isA<DomainValidationException>()),
      );
    });
  });
}
