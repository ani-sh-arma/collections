import 'dart:convert';
import 'dart:io';

import 'package:collections/core/database/database.dart';
import 'package:collections/core/database/drift_device_identity_provider.dart';
import 'package:collections/core/database/seed.dart';
import 'package:collections/core/domain/exceptions.dart';
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/repositories/backup_repository.dart';
import 'package:collections/core/database/drift_sync_outbox_writer.dart';
import 'package:collections/core/repositories/drift/drift_backup_repository.dart';
import 'package:collections/core/repositories/drift/drift_space_repository.dart';
import 'package:collections/core/sync/device_identity_provider.dart';
import 'package:collections/core/sync/sync_types.dart';
import 'package:collections/core/utils/csv_exporter.dart';
import 'package:collections/core/utils/share_file_utils.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/sqlite_test_helper.dart';

void main() {
  ensureTestSqliteLoaded();

  const fixedNow = 1735689600000; // 2025-01-01T00:00:00Z
  SyncMetadata meta({int? updatedAt}) => SyncMetadata(
    version: 1,
    syncStatus: SyncStatus.pending,
    updatedByDeviceId: 'device_a',
    createdAt: fixedNow,
    updatedAt: updatedAt ?? fixedNow,
  );

  late AppDatabase db;
  late DriftBackupRepository repo;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    repo = DriftBackupRepository(
      db,
      InMemoryDeviceIdentityProvider(deviceId: 'device_local'),
    );
  });

  tearDown(() async {
    await db.close();
  });

  ExportSnapshot buildRichV2Snapshot() {
    final self = Person(
      id: selfPersonId,
      name: 'You',
      isSelf: true,
      avatarColorKey: 'cobalt',
      sync: meta(),
    );
    final bob = Person(
      id: 'person_bob',
      name: 'Bob',
      phone: '9999999999',
      upiId: 'bob@upi',
      avatarColorKey: 'emerald',
      sync: meta(),
    );
    final charlie = Person(
      id: 'person_charlie',
      name: 'Charlie',
      avatarColorKey: 'amber',
      sync: meta(),
    );

    final catFood = Category(
      id: 'cat_custom_food',
      name: 'Street Food',
      iconKey: 'restaurant',
      colorKey: 'amber',
      kind: CategoryKind.expense,
      isSystem: false,
      position: 20,
      sync: meta(),
    );
    final catStay = Category(
      id: 'cat_custom_stay',
      name: 'Homestay',
      iconKey: 'hotel',
      colorKey: 'cobalt',
      kind: CategoryKind.expense,
      isSystem: false,
      position: 21,
      sync: meta(),
    );

    final personal = Space(
      id: defaultPersonalSpaceId,
      title: 'Personal',
      description: 'Default personal space',
      kind: SpaceKind.personal,
      currencyCode: 'INR',
      iconKey: 'person',
      colorKey: 'cobalt',
      dateMs: fixedNow,
      enabledModules: const {
        SpaceModule.activity,
        SpaceModule.budgets,
        SpaceModule.insights,
      },
      isPinned: true,
      isDefaultPersonal: true,
      sync: meta(),
    );
    final trip = Space(
      id: 'space_trip',
      title: 'Goa Trip',
      description: 'Weekend getaway',
      kind: SpaceKind.split,
      currencyCode: 'INR',
      iconKey: 'flight',
      colorKey: 'teal',
      targetMinor: 2000000,
      dateMs: fixedNow,
      enabledModules: const {
        SpaceModule.activity,
        SpaceModule.balances,
        SpaceModule.plan,
        SpaceModule.budgets,
        SpaceModule.sheet,
      },
      sync: meta(),
    );

    final members = [
      SpaceMember(
        id: 'member_personal_self',
        spaceId: personal.id,
        personId: self.id,
        role: MemberRole.owner,
        joinedAtMs: fixedNow,
        sync: meta(),
      ),
      SpaceMember(
        id: 'member_trip_self',
        spaceId: trip.id,
        personId: self.id,
        role: MemberRole.owner,
        joinedAtMs: fixedNow,
        sync: meta(),
      ),
      SpaceMember(
        id: 'member_trip_bob',
        spaceId: trip.id,
        personId: bob.id,
        role: MemberRole.member,
        joinedAtMs: fixedNow,
        sync: meta(),
      ),
    ];

    final planItem = PlanItem(
      id: 'plan_villa',
      spaceId: trip.id,
      title: 'Villa Booking',
      note: 'Check-in 2 PM',
      categoryId: catStay.id,
      ownerPersonId: bob.id,
      estimatedMinor: 1200000,
      status: PlanItemStatus.booked,
      position: 0,
      dueAtMs: fixedNow + 86400000,
      sync: meta(),
    );

    final tripTx = LedgerTransaction(
      id: 'tx_trip_dinner',
      spaceId: trip.id,
      title: 'Beach Shack Dinner',
      note: 'Shared seafood platter',
      type: TransactionType.expense,
      amountMinor: 300000,
      currencyCode: 'INR',
      paymentMethod: PaymentMethod.upi,
      splitMode: SplitMode.equal,
      categoryId: catFood.id,
      planItemId: planItem.id,
      occurredAtMs: fixedNow,
      sync: meta(),
    );
    final personalTx = LedgerTransaction(
      id: 'tx_personal_coffee',
      spaceId: personal.id,
      title: 'Morning Coffee',
      type: TransactionType.expense,
      amountMinor: 25000,
      currencyCode: 'INR',
      paymentMethod: PaymentMethod.cash,
      splitMode: SplitMode.none,
      categoryId: catStay.id,
      occurredAtMs: fixedNow,
      sync: meta(),
    );

    final payments = [
      TransactionPayment(
        id: 'pay_trip_self',
        transactionId: tripTx.id,
        personId: self.id,
        amountMinor: 300000,
        sync: meta(),
      ),
      TransactionPayment(
        id: 'pay_personal_self',
        transactionId: personalTx.id,
        personId: self.id,
        amountMinor: 25000,
        sync: meta(),
      ),
    ];
    final splits = [
      TransactionSplit(
        id: 'split_trip_self',
        transactionId: tripTx.id,
        personId: self.id,
        shareMinor: 150000,
        sync: meta(),
      ),
      TransactionSplit(
        id: 'split_trip_bob',
        transactionId: tripTx.id,
        personId: bob.id,
        shareMinor: 150000,
        sync: meta(),
      ),
    ];

    final settlement = Settlement(
      id: 'settle_bob_to_self',
      spaceId: trip.id,
      fromPersonId: bob.id,
      toPersonId: self.id,
      amountMinor: 100000,
      paymentMethod: PaymentMethod.upi,
      note: 'Partial settle',
      settledAtMs: fixedNow + 3600000,
      sync: meta(),
    );

    final budget = Budget(
      id: 'budget_trip_food',
      spaceId: trip.id,
      categoryId: catFood.id,
      limitMinor: 500000,
      period: BudgetPeriod.total,
      sync: meta(),
    );

    final sheetColSerial = SheetColumn(
      id: 'col_serial',
      spaceId: trip.id,
      key: 'serial',
      label: 'No.',
      type: SheetColumnType.serial,
      position: 0,
      isFixed: true,
      sync: meta(),
    );
    final sheetColAmount = SheetColumn(
      id: 'col_amount',
      spaceId: trip.id,
      key: 'amount',
      label: 'Deposit',
      type: SheetColumnType.currency,
      position: 1,
      isFixed: true,
      isSummed: true,
      sync: meta(),
    );
    final sheetColTier = SheetColumn(
      id: 'col_tier',
      spaceId: trip.id,
      key: 'tier',
      label: 'Tier',
      type: SheetColumnType.select,
      options: const ['Gold', 'Silver'],
      position: 2,
      sync: meta(),
    );
    final sheetRow = SheetRow(
      id: 'row_1',
      spaceId: trip.id,
      personId: bob.id,
      position: 1,
      paymentStatus: RowPaymentStatus.paid,
      sync: meta(),
    );
    final sheetCells = [
      SheetCell(
        id: 'cell_amount',
        rowId: sheetRow.id,
        columnId: sheetColAmount.id,
        valueMinor: 50000,
        sync: meta(),
      ),
      SheetCell(
        id: 'cell_tier',
        rowId: sheetRow.id,
        columnId: sheetColTier.id,
        valueText: 'Gold',
        sync: meta(),
      ),
    ];

    return ExportSnapshot(
      version: '2.0.0',
      schemaVersion: 2,
      exportedAtMs: fixedNow,
      deviceId: 'device_a',
      spaces: [personal, trip],
      people: [self, bob, charlie],
      spaceMembers: members,
      categories: [catFood, catStay],
      transactions: [tripTx, personalTx],
      payments: payments,
      splits: splits,
      settlements: [settlement],
      planItems: [planItem],
      budgets: [budget],
      sheetColumns: [sheetColSerial, sheetColAmount, sheetColTier],
      sheetRows: [sheetRow],
      sheetCells: sheetCells,
    );
  }

  group('DriftBackupRepository v2.0.0', () {
    test(
      'full export -> toJson -> parseBackupJson -> replaceAll import round-trip',
      () async {
        final seed = buildRichV2Snapshot();
        await repo.importSnapshot(seed, mode: BackupImportMode.replaceAll);

        // Confirm foreign keys are re-enabled after replaceAll.
        final fkState = await db.customSelect('PRAGMA foreign_keys;').getSingle();
        expect(fkState.data.values.first, 1);

        final exported = await repo.exportSnapshot();
        expect(exported.deviceId, 'device_local');

        final jsonStr = jsonEncode(exported.toJson());
        final parsed = parseBackupJson(jsonStr);
        expect(parsed.sourceVersion, '2.0.0');

        // Import into a brand new in-memory DB using replaceAll.
        final targetDb = AppDatabase(NativeDatabase.memory());
        addTearDown(targetDb.close);
        final targetRepo = DriftBackupRepository(
          targetDb,
          InMemoryDeviceIdentityProvider(deviceId: 'device_target'),
        );

        final summary = await targetRepo.importSnapshot(
          parsed.snapshot,
          mode: BackupImportMode.replaceAll,
          sourceVersion: parsed.sourceVersion,
        );

        expect(summary.spacesCount, exported.spaces.length);
        expect(summary.peopleCount, exported.people.length);
        expect(summary.transactionsCount, 2);
        expect(summary.settlementsCount, 1);
        expect(summary.planItemsCount, 1);
        expect(summary.budgetsCount, 1);
        expect(summary.sheetRowsCount, 1);
        expect(summary.sourceVersion, '2.0.0');

        final reExported = await targetRepo.exportSnapshot();
        expect(reExported.spaces.map((s) => s.id).toSet(), {
          defaultPersonalSpaceId,
          'space_trip',
        });
        expect(
          reExported.people.map((p) => p.id).toSet(),
          containsAll([selfPersonId, 'person_bob', 'person_charlie']),
        );
        expect(reExported.transactions.length, 2);
        expect(reExported.payments.length, 2);
        expect(reExported.splits.length, 2);
        expect(reExported.settlements.single.amountMinor, 100000);
        expect(reExported.planItems.single.title, 'Villa Booking');
        expect(reExported.budgets.single.limitMinor, 500000);
        expect(
          reExported.sheetColumns
              .firstWhere((c) => c.id == 'col_tier')
              .options,
          ['Gold', 'Silver'],
        );
        expect(reExported.sheetRows.single.paymentStatus, RowPaymentStatus.paid);
        expect(
          reExported.sheetCells
              .firstWhere((c) => c.id == 'cell_amount')
              .valueMinor,
          50000,
        );

        final fkStateTarget =
            await targetDb.customSelect('PRAGMA foreign_keys;').getSingle();
        expect(fkStateTarget.data.values.first, 1);
      },
    );

    test('selected-space export only includes target space and referenced entities', () async {
      await repo.importSnapshot(
        buildRichV2Snapshot(),
        mode: BackupImportMode.replaceAll,
      );

      final subset = await repo.exportSnapshot(spaceIds: ['space_trip']);

      expect(subset.spaces.map((s) => s.id), ['space_trip']);
      expect(subset.people.map((p) => p.id).toSet(), {selfPersonId, 'person_bob'});
      expect(subset.people.any((p) => p.id == 'person_charlie'), isFalse);
      expect(subset.categories.map((c) => c.id).toSet(), {
        'cat_custom_food',
        'cat_custom_stay',
      });
      expect(subset.transactions.map((t) => t.id), ['tx_trip_dinner']);
      expect(subset.payments.map((p) => p.id), ['pay_trip_self']);
      expect(subset.splits.map((s) => s.id).toSet(), {
        'split_trip_self',
        'split_trip_bob',
      });
      expect(subset.settlements.map((s) => s.id), ['settle_bob_to_self']);
      expect(subset.planItems.map((p) => p.id), ['plan_villa']);
      expect(subset.budgets.map((b) => b.id), ['budget_trip_food']);
      expect(subset.sheetRows.map((r) => r.id), ['row_1']);
      expect(subset.sheetCells.length, 2);
    });

    test(
      'merge mode remaps incoming isSelf person ID and preserves local spaces',
      () async {
        // Trigger DB creation + default seed.
        final initial = await repo.exportSnapshot();
        expect(initial.people.singleWhere((p) => p.isSelf).id, selfPersonId);
        expect(
          initial.spaces.singleWhere((s) => s.isDefaultPersonal).id,
          defaultPersonalSpaceId,
        );

        final foreignSelf = Person(
          id: 'foreign_self_999',
          name: 'Remote Me',
          isSelf: true,
          avatarColorKey: 'rose',
          sync: meta(),
        );
        final alice = Person(
          id: 'person_alice',
          name: 'Alice',
          avatarColorKey: 'violet',
          sync: meta(),
        );
        final foreignPersonal = Space(
          id: 'space_foreign_personal',
          title: 'Remote Personal',
          kind: SpaceKind.personal,
          dateMs: fixedNow,
          isDefaultPersonal: true,
          sync: meta(),
        );
        final sharedSpace = Space(
          id: 'space_shared',
          title: 'Shared Rent',
          kind: SpaceKind.split,
          dateMs: fixedNow,
          sync: meta(),
        );
        final tx = LedgerTransaction(
          id: 'tx_rent',
          spaceId: sharedSpace.id,
          title: 'May Rent',
          type: TransactionType.expense,
          amountMinor: 2000000,
          splitMode: SplitMode.equal,
          occurredAtMs: fixedNow,
          sync: meta(),
        );
        final incoming = ExportSnapshot(
          exportedAtMs: fixedNow,
          people: [foreignSelf, alice],
          spaces: [foreignPersonal, sharedSpace],
          spaceMembers: [
            SpaceMember(
              id: 'm_shared_self',
              spaceId: sharedSpace.id,
              personId: foreignSelf.id,
              role: MemberRole.owner,
              joinedAtMs: fixedNow,
              sync: meta(),
            ),
            SpaceMember(
              id: 'm_shared_alice',
              spaceId: sharedSpace.id,
              personId: alice.id,
              role: MemberRole.member,
              joinedAtMs: fixedNow,
              sync: meta(),
            ),
          ],
          transactions: [tx],
          payments: [
            TransactionPayment(
              id: 'p_rent_self',
              transactionId: tx.id,
              personId: foreignSelf.id,
              amountMinor: 2000000,
              sync: meta(),
            ),
          ],
          splits: [
            TransactionSplit(
              id: 's_rent_self',
              transactionId: tx.id,
              personId: foreignSelf.id,
              shareMinor: 1000000,
              sync: meta(),
            ),
            TransactionSplit(
              id: 's_rent_alice',
              transactionId: tx.id,
              personId: alice.id,
              shareMinor: 1000000,
              sync: meta(),
            ),
          ],
          settlements: [
            Settlement(
              id: 'settle_alice_self',
              spaceId: sharedSpace.id,
              fromPersonId: alice.id,
              toPersonId: foreignSelf.id,
              amountMinor: 500000,
              settledAtMs: fixedNow,
              sync: meta(),
            ),
          ],
          planItems: [
            PlanItem(
              id: 'plan_rent',
              spaceId: sharedSpace.id,
              title: 'Pay landlord',
              ownerPersonId: foreignSelf.id,
              estimatedMinor: 2000000,
              sync: meta(),
            ),
          ],
          sheetColumns: [
            SheetColumn(
              id: 'col_s_serial',
              spaceId: sharedSpace.id,
              key: 'serial',
              label: 'No.',
              type: SheetColumnType.serial,
              position: 0,
              sync: meta(),
            ),
          ],
          sheetRows: [
            SheetRow(
              id: 'row_s_1',
              spaceId: sharedSpace.id,
              personId: foreignSelf.id,
              position: 1,
              sync: meta(),
            ),
          ],
        );

        await repo.importSnapshot(incoming, mode: BackupImportMode.merge);

        final after = await repo.exportSnapshot();
        final activeSelfPeople = after.people.where((p) => p.isSelf).toList();
        expect(activeSelfPeople.length, 1);
        expect(activeSelfPeople.single.id, selfPersonId);
        expect(after.people.any((p) => p.id == 'foreign_self_999'), isFalse);
        expect(after.people.any((p) => p.id == 'person_alice'), isTrue);

        // Local default personal space preserved; foreign personal demoted.
        final defaultSpaces =
            after.spaces.where((s) => s.isDefaultPersonal).toList();
        expect(defaultSpaces.length, 1);
        expect(defaultSpaces.single.id, defaultPersonalSpaceId);
        expect(
          after.spaces
              .firstWhere((s) => s.id == 'space_foreign_personal')
              .isDefaultPersonal,
          isFalse,
        );
        expect(after.spaces.any((s) => s.id == 'space_shared'), isTrue);

        // All references remapped cleanly to local selfPersonId.
        expect(
          after.payments.singleWhere((p) => p.id == 'p_rent_self').personId,
          selfPersonId,
        );
        expect(
          after.splits.singleWhere((s) => s.id == 's_rent_self').personId,
          selfPersonId,
        );
        expect(
          after.settlements
              .singleWhere((s) => s.id == 'settle_alice_self')
              .toPersonId,
          selfPersonId,
        );
        expect(
          after.planItems.singleWhere((p) => p.id == 'plan_rent').ownerPersonId,
          selfPersonId,
        );
        expect(
          after.sheetRows.singleWhere((r) => r.id == 'row_s_1').personId,
          selfPersonId,
        );
        expect(
          after.spaceMembers.any(
            (m) => m.spaceId == 'space_shared' && m.personId == selfPersonId,
          ),
          isTrue,
        );
      },
    );
  });

  group('parseBackupJson validation', () {
    test('throws DomainValidationException on invalid, missing, legacy, or unsupported schemaVersion', () {
      expect(() => parseBackupJson(''), throwsA(isA<DomainValidationException>()));
      expect(
        () => parseBackupJson('{not json'),
        throwsA(isA<DomainValidationException>()),
      );
      expect(
        () => parseBackupJson('[1, 2, 3]'),
        throwsA(isA<DomainValidationException>()),
      );
      expect(
        () => parseBackupJson('{"foo": "bar"}'),
        throwsA(isA<DomainValidationException>()),
      );
      expect(
        () => parseBackupJson('{"schemaVersion": "2", "spaces": []}'),
        throwsA(isA<DomainValidationException>()),
      );
      expect(
        () => parseBackupJson('{"schemaVersion": 3, "spaces": []}'),
        throwsA(isA<DomainValidationException>()),
      );
      expect(
        () => parseBackupJson('{"version": "1.0.0", "events": []}'),
        throwsA(isA<DomainValidationException>()),
      );
      expect(
        () => parseBackupJson('{"schemaVersion": 2, "spaces": [{"id": "s1"}]}'),
        throwsA(isA<DomainValidationException>()),
      );
    });
  });

  group('Wave 1 backup hardening regressions', () {
    test('merge reconciles obsolete payments and splits when incoming tx wins LWW', () async {
      final seed = buildRichV2Snapshot();
      await repo.importSnapshot(seed, mode: BackupImportMode.replaceAll);

      final newerMeta = SyncMetadata(
        version: 2,
        syncStatus: SyncStatus.pending,
        updatedByDeviceId: 'device_b',
        createdAt: fixedNow,
        updatedAt: fixedNow + 5000,
      );
      final updatedTx = seed.transactions
          .firstWhere((t) => t.id == 'tx_trip_dinner')
          .copyWith(amountMinor: 300000, sync: newerMeta);
      final incoming = ExportSnapshot(
        exportedAtMs: fixedNow + 5000,
        spaces: [seed.spaces.firstWhere((s) => s.id == 'space_trip')],
        people: seed.people,
        transactions: [updatedTx],
        payments: [
          TransactionPayment(
            id: 'pay_trip_bob_new',
            transactionId: updatedTx.id,
            personId: 'person_bob',
            amountMinor: 300000,
            sync: newerMeta,
          ),
        ],
        splits: [
          TransactionSplit(
            id: 'split_trip_bob_new',
            transactionId: updatedTx.id,
            personId: 'person_bob',
            shareMinor: 300000,
            sync: newerMeta,
          ),
        ],
      );

      await repo.importSnapshot(incoming, mode: BackupImportMode.merge);

      final exported = await repo.exportSnapshot(spaceIds: ['space_trip']);
      final txPayments =
          exported.payments.where((p) => p.transactionId == updatedTx.id).toList();
      final txSplits =
          exported.splits.where((s) => s.transactionId == updatedTx.id).toList();
      expect(txPayments.map((p) => p.id), ['pay_trip_bob_new']);
      expect(txSplits.map((s) => s.id), ['split_trip_bob_new']);
    });

    test('merge respects LWW and does not regress newer local rows or sheet cells', () async {
      final seed = buildRichV2Snapshot();
      await repo.importSnapshot(seed, mode: BackupImportMode.replaceAll);

      // Advance local transaction and sheet cell timestamps.
      final newerTs = fixedNow + 10000;
      await db.customStatement(
        "UPDATE transactions SET title = 'Local Newer Dinner', updated_at = $newerTs, version = 3 WHERE id = 'tx_trip_dinner'",
      );
      await db.customStatement(
        "UPDATE sheet_cells SET value_minor = 99900, updated_at = $newerTs, version = 3 WHERE id = 'cell_amount'",
      );

      final olderIncoming = ExportSnapshot(
        exportedAtMs: fixedNow + 1000,
        transactions: [
          seed.transactions
              .firstWhere((t) => t.id == 'tx_trip_dinner')
              .copyWith(
                title: 'Stale Incoming Dinner',
                sync: meta(updatedAt: fixedNow + 1000),
              ),
        ],
        payments: [
          TransactionPayment(
            id: 'pay_stale_override',
            transactionId: 'tx_trip_dinner',
            personId: 'person_bob',
            amountMinor: 300000,
            sync: meta(updatedAt: fixedNow + 1000),
          ),
        ],
        sheetCells: [
          SheetCell(
            id: 'cell_amount',
            rowId: 'row_1',
            columnId: 'col_amount',
            valueMinor: 100,
            sync: SyncMetadata(
              version: 2,
              syncStatus: SyncStatus.pending,
              createdAt: fixedNow,
              updatedAt: fixedNow + 1000,
              deletedAt: fixedNow + 1000,
            ),
          ),
        ],
      );

      await repo.importSnapshot(olderIncoming, mode: BackupImportMode.merge);

      final exported = await repo.exportSnapshot(spaceIds: ['space_trip']);
      expect(
        exported.transactions.singleWhere((t) => t.id == 'tx_trip_dinner').title,
        'Local Newer Dinner',
      );
      expect(
        exported.payments.any((p) => p.id == 'pay_stale_override'),
        isFalse,
      );
      final cell =
          exported.sheetCells.singleWhere((c) => c.id == 'cell_amount');
      expect(cell.valueMinor, 99900);
      expect(cell.sync.deletedAt, isNull);
    });

    test('merge preserves local self profile and default personal space fields', () async {
      await repo.exportSnapshot();
      await db.customStatement(
        "UPDATE people SET name = 'Anish Local', phone = '1234567890', upi_id = 'anish@upi', avatar_color_key = 'emerald' WHERE id = '$selfPersonId'",
      );
      await db.customStatement(
        "UPDATE spaces SET title = 'My Personal', currency_code = 'USD' WHERE id = '$defaultPersonalSpaceId'",
      );

      final incoming = ExportSnapshot(
        exportedAtMs: fixedNow + 5000,
        people: [
          Person(
            id: selfPersonId,
            name: 'Remote Name',
            phone: '0000000000',
            upiId: 'remote@upi',
            avatarColorKey: 'rose',
            isSelf: true,
            sync: meta(updatedAt: fixedNow + 5000),
          ),
        ],
        spaces: [
          Space(
            id: defaultPersonalSpaceId,
            title: 'Remote Personal',
            kind: SpaceKind.personal,
            currencyCode: 'EUR',
            dateMs: fixedNow,
            enabledModules: const {SpaceModule.activity},
            isDefaultPersonal: true,
            sync: meta(updatedAt: fixedNow + 5000),
          ),
        ],
      );

      await repo.importSnapshot(incoming, mode: BackupImportMode.merge);

      final after = await repo.exportSnapshot();
      final self = after.people.singleWhere((p) => p.id == selfPersonId);
      expect(self.name, 'Anish Local');
      expect(self.phone, '1234567890');
      expect(self.upiId, 'anish@upi');
      expect(self.avatarColorKey, 'emerald');

      final personal =
          after.spaces.singleWhere((s) => s.id == defaultPersonalSpaceId);
      expect(personal.title, 'My Personal');
      expect(personal.currencyCode, 'USD');
      expect(personal.enabledModules, SpaceKind.personal.defaultModules);
    });

    test('replaceAll recreates default personal space with valid modules and preserves device_id', () async {
      final deviceProvider = DriftDeviceIdentityProvider(db);
      final localRepo = DriftBackupRepository(db, deviceProvider);
      final originalDeviceId = await deviceProvider.getDeviceId();

      await localRepo.importSnapshot(
        const ExportSnapshot(exportedAtMs: fixedNow),
        mode: BackupImportMode.replaceAll,
      );

      deviceProvider.invalidateCache();
      final afterDeviceId = await deviceProvider.getDeviceId();
      expect(afterDeviceId, originalDeviceId);

      final exported = await localRepo.exportSnapshot();
      final defaultSpace =
          exported.spaces.singleWhere((s) => s.isDefaultPersonal);
      expect(defaultSpace.iconKey, 'person');
      expect(defaultSpace.isPinned, isTrue);
      expect(defaultSpace.enabledModules, SpaceKind.personal.defaultModules);

      final self = exported.people.singleWhere((p) => p.isSelf);
      expect(
        exported.spaceMembers.any(
          (m) =>
              m.spaceId == defaultSpace.id &&
              m.personId == self.id &&
              m.role == MemberRole.owner &&
              m.sync.deletedAt == null,
        ),
        isTrue,
      );
    });

    test('single-space export clears cross-space planItemId reference', () async {
      final seed = buildRichV2Snapshot();
      await repo.importSnapshot(seed, mode: BackupImportMode.replaceAll);

      // Link personal tx to trip's plan item directly in DB.
      await db.customStatement(
        "UPDATE transactions SET plan_item_id = 'plan_villa' WHERE id = 'tx_personal_coffee'",
      );

      final exported = await repo.exportSnapshot(
        spaceIds: [defaultPersonalSpaceId],
      );
      expect(exported.planItems, isEmpty);
      expect(
        exported.transactions
            .singleWhere((t) => t.id == 'tx_personal_coffee')
            .planItemId,
        isNull,
      );
    });

    test('importSnapshot rejects negative amounts, self-to-self settlements, and cross-space refs', () async {
      final badTx = ExportSnapshot(
        exportedAtMs: fixedNow,
        transactions: [
          LedgerTransaction(
            id: 'tx_neg',
            spaceId: 's1',
            title: 'Bad',
            type: TransactionType.expense,
            amountMinor: -100,
            splitMode: SplitMode.none,
            occurredAtMs: fixedNow,
            sync: meta(),
          ),
        ],
      );
      await expectLater(
        () => repo.importSnapshot(badTx),
        throwsA(isA<DomainValidationException>()),
      );

      final selfSettlement = ExportSnapshot(
        exportedAtMs: fixedNow,
        settlements: [
          Settlement(
            id: 'set_self',
            spaceId: 's1',
            fromPersonId: 'p1',
            toPersonId: 'p1',
            amountMinor: 500,
            settledAtMs: fixedNow,
            sync: meta(),
          ),
        ],
      );
      await expectLater(
        () => repo.importSnapshot(selfSettlement),
        throwsA(isA<DomainValidationException>()),
      );

      final crossSpacePlan = ExportSnapshot(
        exportedAtMs: fixedNow,
        planItems: [
          PlanItem(
            id: 'plan_s2',
            spaceId: 's2',
            title: 'Other space item',
            sync: meta(),
          ),
        ],
        transactions: [
          LedgerTransaction(
            id: 'tx_cross',
            spaceId: 's1',
            title: 'Cross space',
            type: TransactionType.expense,
            amountMinor: 100,
            splitMode: SplitMode.none,
            planItemId: 'plan_s2',
            occurredAtMs: fixedNow,
            sync: meta(),
          ),
        ],
      );
      await expectLater(
        () => repo.importSnapshot(crossSpacePlan),
        throwsA(isA<DomainValidationException>()),
      );
    });
  });

  group('CsvExporter', () {
    test('exports sheet CSV with RFC-4180 escaping and formatting', () {
      final space = Space(
        id: 's1',
        title: 'Chanda',
        kind: SpaceKind.collection,
        currencyCode: 'INR',
        dateMs: fixedNow,
        sync: meta(),
      );
      final person = Person(
        id: 'p1',
        name: 'Sharma, "Senior"',
        sync: meta(),
      );
      final data = SheetData(
        columns: [
          SheetColumn(
            id: 'c_online',
            spaceId: 's1',
            key: 'online',
            label: 'Online',
            type: SheetColumnType.boolean,
            position: 3,
            sync: meta(),
          ),
          SheetColumn(
            id: 'c_serial',
            spaceId: 's1',
            key: 'serial',
            label: 'No.',
            type: SheetColumnType.serial,
            position: 0,
            sync: meta(),
          ),
          SheetColumn(
            id: 'c_note',
            spaceId: 's1',
            key: 'note',
            label: 'Note',
            type: SheetColumnType.text,
            position: 1,
            sync: meta(),
          ),
          SheetColumn(
            id: 'c_amt',
            spaceId: 's1',
            key: 'amount',
            label: 'Amount',
            type: SheetColumnType.currency,
            position: 2,
            isSummed: true,
            sync: meta(),
          ),
        ],
        rows: [
          SheetRow(
            id: 'r1',
            spaceId: 's1',
            personId: 'p1',
            position: 1,
            paymentStatus: RowPaymentStatus.paid,
            sync: meta(),
          ),
        ],
        cells: [
          SheetCell(
            id: 'ce1',
            rowId: 'r1',
            columnId: 'c_note',
            valueText: 'Line 1\nLine 2, "ok"',
            sync: meta(),
          ),
          SheetCell(
            id: 'ce2',
            rowId: 'r1',
            columnId: 'c_amt',
            valueMinor: 25050,
            sync: meta(),
          ),
          SheetCell(
            id: 'ce3',
            rowId: 'r1',
            columnId: 'c_online',
            valueBool: true,
            sync: meta(),
          ),
        ],
      );

      final csv = CsvExporter.exportSheetToCsv(
        space: space,
        data: data,
        peopleById: {'p1': person},
      );

      expect(
        csv,
        'No.,Note,Amount,Online,Person,Status\r\n'
        '1,"Line 1\nLine 2, ""ok""",₹250.50,Yes,"Sharma, ""Senior""",Paid',
      );
    });

    test('exports activity CSV with escaped titles and notes', () {
      final space = Space(
        id: 's1',
        title: 'Trip',
        kind: SpaceKind.split,
        currencyCode: 'INR',
        dateMs: fixedNow,
        sync: meta(),
      );
      final category = Category(
        id: 'cat1',
        name: 'Food, Drink',
        sync: meta(),
      );
      final tx = LedgerTransaction(
        id: 'tx1',
        spaceId: 's1',
        title: 'Dinner at "Cafe, Goa"',
        note: 'Split evenly\nwith friends',
        type: TransactionType.expense,
        amountMinor: 150000,
        currencyCode: 'INR',
        paymentMethod: PaymentMethod.upi,
        splitMode: SplitMode.equal,
        categoryId: 'cat1',
        occurredAtMs: fixedNow, // 2025-01-01
        sync: meta(),
      );
      final details = TransactionWithDetails(
        transaction: tx,
        payments: [
          TransactionPayment(
            id: 'pay1',
            transactionId: 'tx1',
            personId: 'p1',
            amountMinor: 100000,
            sync: meta(),
          ),
          TransactionPayment(
            id: 'pay2',
            transactionId: 'tx1',
            personId: 'p2',
            amountMinor: 50000,
            sync: meta(),
          ),
        ],
      );

      final csv = CsvExporter.exportActivityToCsv(
        space: space,
        transactions: [details],
        categoriesById: {'cat1': category},
        personNames: {'p1': 'Alice', 'p2': 'Bob'},
      );

      expect(
        csv,
        'Date,Title,Type,Category,Amount,Currency,Payment Method,Split Mode,Paid By,Note\r\n'
        '2025-01-01,"Dinner at ""Cafe, Goa""",expense,"Food, Drink","₹1,500",INR,upi,equal,"Alice (₹1,000); Bob (₹500)","Split evenly\nwith friends"',
      );
    });
  });

  group('share_file_utils helpers', () {
    test('sanitizes slugs, formats sizes, and manages local backups', () async {
      expect(sanitizeFileSlug('Goa Trip! 2025 / #1'), 'goa_trip_2025_1');
      expect(sanitizeFileSlug('   '), 'export');
      expect(formatFileSize(512), '512 B');
      expect(formatFileSize(14541), '14.2 KB');
      expect(formatFileSize(1468006), '1.4 MB');
      expect(
        generateBackupFileName(prefix: 'My Space', extension: '.csv'),
        matches(RegExp(r'^my_space_\d{4}-\d{2}-\d{2}_\d{2}-\d{2}-\d{2}\.csv$')),
      );

      final tempDir = await Directory.systemTemp.createTemp('collections_bk_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final f1 = await saveLocalBackup(
        '{"a":1}',
        fileName: 'b1.json',
        directoryOverride: tempDir,
      );
      await File(f1.path).setLastModified(DateTime(2025, 1, 1));
      final f2 = await saveLocalBackup(
        '{"a":2}',
        fileName: 'b2.json',
        directoryOverride: tempDir,
      );
      await File(f2.path).setLastModified(DateTime(2025, 1, 2));
      final f3 = await saveLocalBackup(
        '{"a":3}',
        fileName: 'b3.json',
        directoryOverride: tempDir,
      );
      await File(f3.path).setLastModified(DateTime(2025, 1, 3));

      final listed = await listLocalBackups(directoryOverride: tempDir);
      expect(listed.map((f) => f.fileName).toList(), [
        'b3.json',
        'b2.json',
        'b1.json',
      ]);
      expect(await readTextFile(f3.path), '{"a":3}');

      final removed = await cleanupOldBackups(
        keepCount: 2,
        directoryOverride: tempDir,
      );
      expect(removed, 1);
      final remaining = await listLocalBackups(directoryOverride: tempDir);
      expect(remaining.map((f) => f.fileName).toList(), ['b3.json', 'b2.json']);
    });
  });

  group('Phase 6 review regressions', () {
    test(
      'exportSnapshot includes soft-deleted referenced category, person, and plan item so replaceAll restores cleanly',
      () async {
        final seed = buildRichV2Snapshot();
        await repo.importSnapshot(seed, mode: BackupImportMode.replaceAll);

        // Soft-delete referenced category, person, and plan item.
        await db.customStatement(
          "UPDATE categories SET deleted_at = $fixedNow WHERE id = 'cat_custom_food'",
        );
        await db.customStatement(
          "UPDATE people SET deleted_at = $fixedNow WHERE id = 'person_bob'",
        );
        await db.customStatement(
          "UPDATE plan_items SET deleted_at = $fixedNow WHERE id = 'plan_villa'",
        );

        final exported = await repo.exportSnapshot();
        expect(
          exported.categories.any(
            (c) => c.id == 'cat_custom_food' && c.sync.deletedAt == fixedNow,
          ),
          isTrue,
        );
        expect(
          exported.people.any(
            (p) => p.id == 'person_bob' && p.sync.deletedAt == fixedNow,
          ),
          isTrue,
        );
        expect(
          exported.planItems.any(
            (i) => i.id == 'plan_villa' && i.sync.deletedAt == fixedNow,
          ),
          isTrue,
        );

        // Restore into a fresh DB via replaceAll — PRAGMA foreign_key_check must pass!
        final targetDb = AppDatabase(NativeDatabase.memory());
        addTearDown(targetDb.close);
        final targetRepo = DriftBackupRepository(
          targetDb,
          InMemoryDeviceIdentityProvider(deviceId: 'device_restore'),
        );
        final summary = await targetRepo.importSnapshot(
          exported,
          mode: BackupImportMode.replaceAll,
        );
        expect(summary.transactionsCount, 2);
      },
    );

    test(
      'importSnapshot protects localSelf and default Personal space from tombstoned incoming rows',
      () async {
        // Trigger initial seed.
        await repo.exportSnapshot();

        final tombstonedIncoming = ExportSnapshot(
          exportedAtMs: fixedNow,
          people: [
            Person(
              id: selfPersonId,
              name: 'Deleted Self',
              isSelf: true,
              sync: SyncMetadata(
                version: 2,
                syncStatus: SyncStatus.pending,
                createdAt: fixedNow,
                updatedAt: fixedNow,
                deletedAt: fixedNow,
              ),
            ),
          ],
          spaces: [
            Space(
              id: defaultPersonalSpaceId,
              title: 'Deleted Personal',
              kind: SpaceKind.personal,
              dateMs: fixedNow,
              isDefaultPersonal: true,
              sync: SyncMetadata(
                version: 2,
                syncStatus: SyncStatus.pending,
                createdAt: fixedNow,
                updatedAt: fixedNow,
                deletedAt: fixedNow,
              ),
            ),
          ],
        );

        // Merge must not overwrite active localSelf or localDefaultPersonal.
        await repo.importSnapshot(
          tombstonedIncoming,
          mode: BackupImportMode.merge,
        );
        final afterMerge = await repo.exportSnapshot();
        expect(
          afterMerge.people.singleWhere((p) => p.id == selfPersonId).sync.deletedAt,
          isNull,
        );
        expect(
          afterMerge.spaces
              .singleWhere((s) => s.id == defaultPersonalSpaceId)
              .sync
              .deletedAt,
          isNull,
        );

        // ReplaceAll with tombstoned self must still ensure an active self + default Personal.
        await repo.importSnapshot(
          tombstonedIncoming,
          mode: BackupImportMode.replaceAll,
        );
        final afterReplace = await repo.exportSnapshot();
        expect(
          afterReplace.people.where((p) => p.isSelf && p.sync.deletedAt == null),
          hasLength(1),
        );
        expect(
          afterReplace.spaces.where(
            (s) => s.isDefaultPersonal && s.sync.deletedAt == null,
          ),
          hasLength(1),
        );
      },
    );

    test('CsvExporter falls back to Deleted person when payer is missing', () {
      final space = Space(
        id: 's_csv',
        title: 'Trip',
        kind: SpaceKind.split,
        currencyCode: 'INR',
        dateMs: fixedNow,
        sync: meta(),
      );
      final tx = LedgerTransaction(
        id: 'tx_del',
        spaceId: 's_csv',
        title: 'Cab',
        type: TransactionType.expense,
        amountMinor: 50000,
        splitMode: SplitMode.equal,
        occurredAtMs: fixedNow,
        sync: meta(),
      );
      final csv = CsvExporter.exportActivityToCsv(
        space: space,
        transactions: [
          TransactionWithDetails(
            transaction: tx,
            payments: [
              TransactionPayment(
                id: 'pay_missing',
                transactionId: 'tx_del',
                personId: 'deleted-uuid-123',
                amountMinor: 50000,
                sync: meta(),
              ),
            ],
            splits: const [],
          ),
        ],
        categoriesById: const {},
        personNames: const {},
      );
      expect(csv, contains('Deleted person'));
      expect(csv, isNot(contains('deleted-uuid-123')));
    });

    test(
      'merge respects LWW for partial-snapshot payments/splits when parent tx is omitted',
      () async {
        final seed = buildRichV2Snapshot();
        await repo.importSnapshot(seed, mode: BackupImportMode.replaceAll);

        final newerTs = fixedNow + 20000;
        final existingPay = seed.payments.first;
        final existingSplit = seed.splits.first;

        await db.customStatement(
          "UPDATE transaction_payments SET amount_minor = 88888, updated_at = $newerTs, version = 5 WHERE id = '${existingPay.id}'",
        );
        await db.customStatement(
          "UPDATE transaction_splits SET share_minor = 77777, updated_at = $newerTs, version = 5 WHERE id = '${existingSplit.id}'",
        );

        final partialOlder = ExportSnapshot(
          exportedAtMs: fixedNow + 1000,
          payments: [
            existingPay.copyWith(
              amountMinor: 11111,
              sync: SyncMetadata(
                version: 2,
                syncStatus: SyncStatus.pending,
                updatedByDeviceId: 'device_a',
                createdAt: fixedNow,
                updatedAt: fixedNow + 1000,
              ),
            ),
          ],
          splits: [
            existingSplit.copyWith(
              shareMinor: 22222,
              sync: SyncMetadata(
                version: 2,
                syncStatus: SyncStatus.pending,
                updatedByDeviceId: 'device_a',
                createdAt: fixedNow,
                updatedAt: fixedNow + 1000,
              ),
            ),
          ],
        );

        await repo.importSnapshot(partialOlder, mode: BackupImportMode.merge);

        final exported = await repo.exportSnapshot(spaceIds: ['space_trip']);
        expect(
          exported.payments
              .singleWhere((p) => p.id == existingPay.id)
              .amountMinor,
          88888,
        );
        expect(
          exported.splits
              .singleWhere((s) => s.id == existingSplit.id)
              .shareMinor,
          77777,
        );
      },
    );

    test(
      'watchSpaceSummaries ignores non-currency sheet cells and non-expense/iou splits',
      () async {
        final seed = buildRichV2Snapshot();
        await repo.importSnapshot(seed, mode: BackupImportMode.replaceAll);

        // Add a non-currency summed sheet column with value_minor set.
        await db.into(db.sheetColumns).insert(
          SheetColumnsCompanion.insert(
            id: 'col_num_sum',
            spaceId: 'space_trip',
            key: 'count',
            label: 'Count',
            type: SheetColumnType.number.name,
            position: 99,
            isSummed: const Value(true),
            createdAt: fixedNow,
            updatedAt: fixedNow,
          ),
        );
        await db.into(db.sheetCells).insert(
          SheetCellsCompanion.insert(
            id: 'cell_num_sum',
            rowId: 'row_1',
            columnId: 'col_num_sum',
            valueMinor: const Value(500000),
            createdAt: fixedNow,
            updatedAt: fixedNow,
          ),
        );

        // Add a poolIn transaction with split_mode != 'none' and payment/split rows.
        await db.into(db.transactions).insert(
          TransactionsCompanion.insert(
            id: 'tx_pool_split',
            spaceId: 'space_trip',
            type: TransactionType.poolIn.name,
            title: 'Pool In Split',
            amountMinor: 100000,
            currencyCode: const Value('INR'),
            paymentMethod: Value(PaymentMethod.upi.name),
            splitMode: Value(SplitMode.equal.name),
            occurredAt: fixedNow,
            createdAt: fixedNow,
            updatedAt: fixedNow,
          ),
        );
        await db.into(db.transactionPayments).insert(
          TransactionPaymentsCompanion.insert(
            id: 'pay_pool_split',
            transactionId: 'tx_pool_split',
            personId: selfPersonId,
            amountMinor: 100000,
            createdAt: fixedNow,
            updatedAt: fixedNow,
          ),
        );
        await db.into(db.transactionSplits).insert(
          TransactionSplitsCompanion.insert(
            id: 'spl_pool_split',
            transactionId: 'tx_pool_split',
            personId: 'person_bob',
            shareMinor: 100000,
            createdAt: fixedNow,
            updatedAt: fixedNow,
          ),
        );

        final spaceRepo = DriftSpaceRepository(
          db,
          DriftSyncOutboxWriter(db),
          InMemoryDeviceIdentityProvider(deviceId: 'device_local'),
        );
        final summaries = await spaceRepo.watchSpaceSummaries().first;
        final trip = summaries.singleWhere((s) => s.space.id == 'space_trip');
        // col_num_sum (500000) must not inflate totalCollectedMinor (only 100000 poolIn + currency cells).
        expect(trip.totalCollectedMinor, isNot(greaterThanOrEqualTo(500000)));
        // tx_pool_split must not contribute +100000 to userNetMinor.
        expect(trip.userNetMinor, lessThan(100000));
      },
    );

    test(
      'reviving canonical default personal space resets kind to personal',
      () async {
        await repo.exportSnapshot();
        await db.customStatement(
          "UPDATE spaces SET kind = 'split', is_default_personal = 1, deleted_at = $fixedNow WHERE id = '$defaultPersonalSpaceId'",
        );

        await repo.importSnapshot(
          ExportSnapshot(exportedAtMs: fixedNow + 1000),
          mode: BackupImportMode.merge,
        );

        final row = await (db.select(db.spaces)
              ..where((t) => t.id.equals(defaultPersonalSpaceId)))
            .getSingle();
        expect(row.deletedAt, isNull);
        expect(row.isDefaultPersonal, isTrue);
        expect(row.kind, SpaceKind.personal.name);
      },
    );
  });

  group('PR #6 currency mismatch protection', () {
    test(
      'merging USD default personal space with records remaps to imported USD space and is idempotent',
      () async {
        // Trigger local seed (INR default personal space).
        final initial = await repo.exportSnapshot();
        final localPersonal = initial.spaces.singleWhere(
          (s) => s.id == defaultPersonalSpaceId,
        );
        expect(localPersonal.currencyCode, 'INR');

        final usdPersonal = Space(
          id: defaultPersonalSpaceId,
          title: 'Personal',
          kind: SpaceKind.personal,
          currencyCode: 'USD',
          dateMs: fixedNow,
          isDefaultPersonal: true,
          sync: meta(),
        );
        final usdPlan = PlanItem(
          id: 'plan_usd_laptop',
          spaceId: defaultPersonalSpaceId,
          title: 'Laptop',
          estimatedMinor: 150000,
          sync: meta(),
        );
        final usdTx = LedgerTransaction(
          id: 'tx_usd_coffee',
          spaceId: defaultPersonalSpaceId,
          title: 'NYC Coffee',
          type: TransactionType.expense,
          amountMinor: 550,
          currencyCode: 'USD',
          paymentMethod: PaymentMethod.card,
          splitMode: SplitMode.none,
          planItemId: usdPlan.id,
          occurredAtMs: fixedNow,
          sync: meta(),
        );
        final usdBudget = Budget(
          id: 'budget_usd_monthly',
          spaceId: defaultPersonalSpaceId,
          limitMinor: 200000,
          period: BudgetPeriod.monthly,
          monthKey: '2025-01',
          sync: meta(),
        );
        final usdSnapshot = ExportSnapshot(
          exportedAtMs: fixedNow,
          spaces: [usdPersonal],
          spaceMembers: [
            SpaceMember(
              id: 'member_personal_self',
              spaceId: defaultPersonalSpaceId,
              personId: selfPersonId,
              role: MemberRole.owner,
              joinedAtMs: fixedNow,
              sync: meta(),
            ),
          ],
          planItems: [usdPlan],
          transactions: [usdTx],
          budgets: [usdBudget],
        );

        await repo.importSnapshot(usdSnapshot, mode: BackupImportMode.merge);

        final remappedId = '${defaultPersonalSpaceId}_imported_usd';
        final after = await repo.exportSnapshot();

        // Local default personal space stays INR with zero USD transactions.
        final defaultSpaces =
            after.spaces.where((s) => s.isDefaultPersonal).toList();
        expect(defaultSpaces, hasLength(1));
        expect(defaultSpaces.single.id, defaultPersonalSpaceId);
        expect(defaultSpaces.single.currencyCode, 'INR');
        expect(
          after.transactions.where((t) => t.spaceId == defaultPersonalSpaceId),
          isEmpty,
        );

        // Imported USD space exists with remapped records and owner membership.
        final importedSpace =
            after.spaces.singleWhere((s) => s.id == remappedId);
        expect(importedSpace.title, 'Personal (USD)');
        expect(importedSpace.isDefaultPersonal, isFalse);
        expect(importedSpace.currencyCode, 'USD');

        final importedTx =
            after.transactions.singleWhere((t) => t.id == usdTx.id);
        expect(importedTx.spaceId, remappedId);
        expect(importedTx.currencyCode, 'USD');
        expect(importedTx.planItemId, usdPlan.id);

        expect(
          after.planItems.singleWhere((p) => p.id == usdPlan.id).spaceId,
          remappedId,
        );
        expect(
          after.budgets.singleWhere((b) => b.id == usdBudget.id).spaceId,
          remappedId,
        );
        expect(
          after.spaceMembers.any(
            (m) =>
                m.spaceId == remappedId &&
                m.personId == selfPersonId &&
                m.role == MemberRole.owner &&
                m.sync.deletedAt == null,
          ),
          isTrue,
        );

        // Re-merging the exact same USD backup is idempotent.
        await repo.importSnapshot(usdSnapshot, mode: BackupImportMode.merge);
        final afterSecondMerge = await repo.exportSnapshot();
        expect(
          afterSecondMerge.spaces.where((s) => s.id == remappedId),
          hasLength(1),
        );
        expect(
          afterSecondMerge.spaces.where((s) => s.isDefaultPersonal),
          hasLength(1),
        );
        expect(
          afterSecondMerge.transactions.where((t) => t.id == usdTx.id),
          hasLength(1),
        );
        expect(
          afterSecondMerge.budgets.where((b) => b.id == usdBudget.id),
          hasLength(1),
        );
        expect(
          afterSecondMerge.planItems.where((p) => p.id == usdPlan.id),
          hasLength(1),
        );
      },
    );

    test(
      'merging empty USD default personal space does not create duplicate space',
      () async {
        final initial = await repo.exportSnapshot();
        final initialSpaceCount = initial.spaces.length;

        final emptyUsdPersonal = ExportSnapshot(
          exportedAtMs: fixedNow,
          spaces: [
            Space(
              id: defaultPersonalSpaceId,
              title: 'Personal',
              kind: SpaceKind.personal,
              currencyCode: 'USD',
              dateMs: fixedNow,
              isDefaultPersonal: true,
              sync: meta(),
            ),
          ],
        );

        await repo.importSnapshot(
          emptyUsdPersonal,
          mode: BackupImportMode.merge,
        );

        final after = await repo.exportSnapshot();
        expect(after.spaces, hasLength(initialSpaceCount));
        expect(
          after.spaces.any(
            (s) => s.id == '${defaultPersonalSpaceId}_imported_usd',
          ),
          isFalse,
        );
        expect(
          after.spaces
              .singleWhere((s) => s.id == defaultPersonalSpaceId)
              .currencyCode,
          'INR',
        );
      },
    );

    test(
      'merging non-default same-ID space with conflicting currency and monetary data throws',
      () async {
        final seed = buildRichV2Snapshot();
        await repo.importSnapshot(seed, mode: BackupImportMode.replaceAll);

        final conflictingTrip = ExportSnapshot(
          exportedAtMs: fixedNow + 5000,
          spaces: [
            seed.spaces
                .firstWhere((s) => s.id == 'space_trip')
                .copyWith(
                  currencyCode: 'USD',
                  sync: meta(updatedAt: fixedNow + 5000),
                ),
          ],
        );

        await expectLater(
          () => repo.importSnapshot(
            conflictingTrip,
            mode: BackupImportMode.merge,
          ),
          throwsA(isA<DomainValidationException>()),
        );
      },
    );

    test(
      'importSnapshot rejects transaction whose currency mismatches its space currency',
      () async {
        final mismatched = ExportSnapshot(
          exportedAtMs: fixedNow,
          spaces: [
            Space(
              id: 'space_inr',
              title: 'INR Space',
              kind: SpaceKind.personal,
              currencyCode: 'INR',
              dateMs: fixedNow,
              sync: meta(),
            ),
          ],
          transactions: [
            LedgerTransaction(
              id: 'tx_wrong_currency',
              spaceId: 'space_inr',
              title: 'USD Expense in INR Space',
              type: TransactionType.expense,
              amountMinor: 500,
              currencyCode: 'USD',
              splitMode: SplitMode.none,
              occurredAtMs: fixedNow,
              sync: meta(),
            ),
          ],
        );

        await expectLater(
          () => repo.importSnapshot(mismatched),
          throwsA(isA<DomainValidationException>()),
        );
      },
    );
  });

  group('PR #6 HeyDeer b6bfdcb3 sheet row paymentStatus reconciliation', () {
    test(
      'merging raised target and newer partial row with newer local cell exceeding target reconciles row to paid',
      () async {
        // Base state (Copy B starting point): ₹150 paid against ₹100 target.
        final baseSpace = Space(
          id: 'space_sheet_reconcile',
          title: 'Club Fees',
          kind: SpaceKind.split,
          currencyCode: 'INR',
          perMemberTargetMinor: 10000, // ₹100
          dateMs: fixedNow,
          enabledModules: const {SpaceModule.sheet},
          sync: meta(updatedAt: fixedNow),
        );
        final bob = Person(
          id: 'person_bob_club',
          name: 'Bob',
          sync: meta(updatedAt: fixedNow),
        );
        final amountCol = SheetColumn(
          id: 'col_club_amount',
          spaceId: baseSpace.id,
          key: 'amount',
          label: 'Paid',
          type: SheetColumnType.currency,
          position: 0,
          isFixed: true,
          isSummed: true,
          sync: meta(updatedAt: fixedNow),
        );
        final baseRow = SheetRow(
          id: 'row_club_bob',
          spaceId: baseSpace.id,
          personId: bob.id,
          position: 0,
          paymentStatus: RowPaymentStatus.paid,
          sync: meta(updatedAt: fixedNow),
        );
        // Copy B (local): cell raised to ₹250 at fixedNow + 5000, row untouched (older, paid).
        final localCell = SheetCell(
          id: 'cell_club_bob_amount',
          rowId: baseRow.id,
          columnId: amountCol.id,
          valueMinor: 25000, // ₹250
          sync: SyncMetadata(
            version: 2,
            syncStatus: SyncStatus.pending,
            updatedByDeviceId: 'device_b',
            createdAt: fixedNow,
            updatedAt: fixedNow + 5000,
          ),
        );

        await repo.importSnapshot(
          ExportSnapshot(
            exportedAtMs: fixedNow + 5000,
            spaces: [baseSpace],
            people: [bob],
            sheetColumns: [amountCol],
            sheetRows: [baseRow],
            sheetCells: [localCell],
          ),
          mode: BackupImportMode.replaceAll,
        );

        // Copy A (incoming): target raised to ₹200 and row written as partial at fixedNow + 2000;
        // cell is still ₹150 at fixedNow (older than Copy B's ₹250 cell).
        final copyA = ExportSnapshot(
          exportedAtMs: fixedNow + 2000,
          spaces: [
            baseSpace.copyWith(
              perMemberTargetMinor: 20000, // ₹200
              sync: SyncMetadata(
                version: 2,
                syncStatus: SyncStatus.pending,
                updatedByDeviceId: 'device_a',
                createdAt: fixedNow,
                updatedAt: fixedNow + 2000,
              ),
            ),
          ],
          people: [bob],
          sheetColumns: [amountCol],
          sheetRows: [
            baseRow.copyWith(
              paymentStatus: RowPaymentStatus.partial,
              sync: SyncMetadata(
                version: 2,
                syncStatus: SyncStatus.pending,
                updatedByDeviceId: 'device_a',
                createdAt: fixedNow,
                updatedAt: fixedNow + 2000,
              ),
            ),
          ],
          sheetCells: [
            localCell.copyWith(
              valueMinor: 15000, // ₹150 (stale)
              sync: meta(updatedAt: fixedNow),
            ),
          ],
        );

        await repo.importSnapshot(copyA, mode: BackupImportMode.merge);

        final after = await repo.exportSnapshot(spaceIds: [baseSpace.id]);
        expect(
          after.spaces.singleWhere((s) => s.id == baseSpace.id).perMemberTargetMinor,
          20000,
        );
        expect(
          after.sheetCells.singleWhere((c) => c.id == localCell.id).valueMinor,
          25000,
        );
        expect(
          after.sheetRows.singleWhere((r) => r.id == baseRow.id).paymentStatus,
          RowPaymentStatus.paid,
        );
      },
    );

    test(
      'reverse conflict: incoming newer cell exceeding local target reconciles row to paid without incoming row update',
      () async {
        final space = Space(
          id: 'space_reverse_reconcile',
          title: 'Dues',
          kind: SpaceKind.split,
          currencyCode: 'INR',
          perMemberTargetMinor: 20000, // ₹200
          dateMs: fixedNow,
          enabledModules: const {SpaceModule.sheet},
          sync: meta(updatedAt: fixedNow),
        );
        final amountCol = SheetColumn(
          id: 'col_reverse_amount',
          spaceId: space.id,
          key: 'amount',
          label: 'Paid',
          type: SheetColumnType.currency,
          position: 0,
          isFixed: true,
          isSummed: true,
          sync: meta(updatedAt: fixedNow),
        );
        final row = SheetRow(
          id: 'row_reverse_1',
          spaceId: space.id,
          position: 0,
          paymentStatus: RowPaymentStatus.partial,
          sync: meta(updatedAt: fixedNow),
        );
        final initialCell = SheetCell(
          id: 'cell_reverse_1',
          rowId: row.id,
          columnId: amountCol.id,
          valueMinor: 15000, // ₹150
          sync: meta(updatedAt: fixedNow),
        );

        await repo.importSnapshot(
          ExportSnapshot(
            exportedAtMs: fixedNow,
            spaces: [space],
            sheetColumns: [amountCol],
            sheetRows: [row],
            sheetCells: [initialCell],
          ),
          mode: BackupImportMode.replaceAll,
        );

        // Incoming supplies only a newer ₹250 cell; row is not included.
        final incoming = ExportSnapshot(
          exportedAtMs: fixedNow + 5000,
          sheetCells: [
            initialCell.copyWith(
              valueMinor: 25000, // ₹250
              sync: SyncMetadata(
                version: 2,
                syncStatus: SyncStatus.pending,
                updatedByDeviceId: 'device_remote',
                createdAt: fixedNow,
                updatedAt: fixedNow + 5000,
              ),
            ),
          ],
        );

        await repo.importSnapshot(incoming, mode: BackupImportMode.merge);

        final after = await repo.exportSnapshot(spaceIds: [space.id]);
        expect(
          after.sheetCells.singleWhere((c) => c.id == initialCell.id).valueMinor,
          25000,
        );
        expect(
          after.sheetRows.singleWhere((r) => r.id == row.id).paymentStatus,
          RowPaymentStatus.paid,
        );
      },
    );

    test(
      'merge preserves manual paymentStatus on unaffected row without target, column, or cell conflict',
      () async {
        // Trigger local seed so DB is non-empty for merge mode.
        await repo.exportSnapshot();

        final unaffectedSpace = Space(
          id: 'space_manual_status',
          title: 'Manual Override',
          kind: SpaceKind.split,
          currencyCode: 'INR',
          perMemberTargetMinor: null,
          dateMs: fixedNow,
          enabledModules: const {SpaceModule.sheet},
          sync: meta(updatedAt: fixedNow),
        );
        final amountCol = SheetColumn(
          id: 'col_manual_amount',
          spaceId: unaffectedSpace.id,
          key: 'amount',
          label: 'Paid',
          type: SheetColumnType.currency,
          position: 0,
          isFixed: true,
          isSummed: true,
          sync: meta(updatedAt: fixedNow),
        );
        final manualRow = SheetRow(
          id: 'row_manual_1',
          spaceId: unaffectedSpace.id,
          position: 0,
          paymentStatus: RowPaymentStatus.partial,
          sync: meta(updatedAt: fixedNow),
        );
        final cell = SheetCell(
          id: 'cell_manual_1',
          rowId: manualRow.id,
          columnId: amountCol.id,
          valueMinor: 20000, // ₹200 with no target; auto-calc would turn this into paid
          sync: meta(updatedAt: fixedNow),
        );

        await repo.importSnapshot(
          ExportSnapshot(
            exportedAtMs: fixedNow,
            spaces: [unaffectedSpace],
            sheetColumns: [amountCol],
            sheetRows: [manualRow],
            sheetCells: [cell],
          ),
          mode: BackupImportMode.merge,
        );

        final after = await repo.exportSnapshot(spaceIds: [unaffectedSpace.id]);
        expect(
          after.sheetRows.singleWhere((r) => r.id == manualRow.id).paymentStatus,
          RowPaymentStatus.partial,
        );
      },
    );

    test(
      'b00ae31d: re-merging unchanged backup preserves manual paymentStatus and row version',
      () async {
        final space = Space(
          id: 'space_b00ae31d',
          title: 'Manual Re-merge',
          kind: SpaceKind.split,
          currencyCode: 'INR',
          perMemberTargetMinor: null,
          dateMs: fixedNow,
          enabledModules: const {SpaceModule.sheet},
          sync: meta(updatedAt: fixedNow),
        );
        final amountCol = SheetColumn(
          id: 'col_b00ae31d_amount',
          spaceId: space.id,
          key: 'amount',
          label: 'Paid',
          type: SheetColumnType.currency,
          position: 0,
          isFixed: true,
          isSummed: true,
          sync: meta(updatedAt: fixedNow),
        );
        final row = SheetRow(
          id: 'row_b00ae31d_1',
          spaceId: space.id,
          position: 0,
          paymentStatus: RowPaymentStatus.partial,
          sync: SyncMetadata(
            version: 2,
            syncStatus: SyncStatus.pending,
            updatedByDeviceId: 'device_local',
            createdAt: fixedNow,
            updatedAt: fixedNow + 1000,
          ),
        );
        final cell = SheetCell(
          id: 'cell_b00ae31d_1',
          rowId: row.id,
          columnId: amountCol.id,
          valueMinor: 20000, // ₹200 with no target
          sync: meta(updatedAt: fixedNow),
        );

        await repo.importSnapshot(
          ExportSnapshot(
            exportedAtMs: fixedNow + 1000,
            spaces: [space],
            sheetColumns: [amountCol],
            sheetRows: [row],
            sheetCells: [cell],
          ),
          mode: BackupImportMode.replaceAll,
        );

        final snapshot = await repo.exportSnapshot();
        final beforeRow = snapshot.sheetRows.singleWhere((r) => r.id == row.id);
        expect(beforeRow.paymentStatus, RowPaymentStatus.partial);
        expect(beforeRow.sync.version, 2);

        // Merge the exact unchanged snapshot back into the same DB.
        await repo.importSnapshot(snapshot, mode: BackupImportMode.merge);

        final after = await repo.exportSnapshot(spaceIds: [space.id]);
        final afterRow = after.sheetRows.singleWhere((r) => r.id == row.id);
        expect(afterRow.paymentStatus, RowPaymentStatus.partial);
        expect(afterRow.sync.version, beforeRow.sync.version);
      },
    );

    test(
      '38955663: winning incoming row with no cell reconciles against local-only payment cell',
      () async {
        final space = Space(
          id: 'space_38955663',
          title: 'Dues',
          kind: SpaceKind.split,
          currencyCode: 'INR',
          perMemberTargetMinor: 10000, // ₹100
          dateMs: fixedNow,
          enabledModules: const {SpaceModule.sheet},
          sync: meta(updatedAt: fixedNow),
        );
        final alice = Person(
          id: 'person_alice_38955663',
          name: 'Alice',
          sync: meta(updatedAt: fixedNow),
        );
        final amountCol = SheetColumn(
          id: 'col_38955663_amount',
          spaceId: space.id,
          key: 'amount',
          label: 'Paid',
          type: SheetColumnType.currency,
          position: 0,
          isFixed: true,
          isSummed: true,
          sync: meta(updatedAt: fixedNow),
        );
        final localRow = SheetRow(
          id: 'row_38955663_1',
          spaceId: space.id,
          position: 0,
          paymentStatus: RowPaymentStatus.paid,
          sync: meta(updatedAt: fixedNow),
        );
        final localCell = SheetCell(
          id: 'cell_38955663_1',
          rowId: localRow.id,
          columnId: amountCol.id,
          valueMinor: 10000, // ₹100
          sync: meta(updatedAt: fixedNow),
        );

        await repo.importSnapshot(
          ExportSnapshot(
            exportedAtMs: fixedNow,
            spaces: [space],
            people: [alice],
            sheetColumns: [amountCol],
            sheetRows: [localRow],
            sheetCells: [localCell],
          ),
          mode: BackupImportMode.replaceAll,
        );

        // Incoming has a newer unpaid row (linked to Alice) and NO sheetCells.
        final incoming = ExportSnapshot(
          exportedAtMs: fixedNow + 5000,
          people: [alice],
          sheetRows: [
            localRow.copyWith(
              personId: alice.id,
              paymentStatus: RowPaymentStatus.unpaid,
              sync: SyncMetadata(
                version: 2,
                syncStatus: SyncStatus.pending,
                updatedByDeviceId: 'device_remote',
                createdAt: fixedNow,
                updatedAt: fixedNow + 5000,
              ),
            ),
          ],
        );

        await repo.importSnapshot(incoming, mode: BackupImportMode.merge);

        final after = await repo.exportSnapshot(spaceIds: [space.id]);
        expect(
          after.sheetCells.singleWhere((c) => c.id == localCell.id).valueMinor,
          10000,
        );
        final afterRow = after.sheetRows.singleWhere((r) => r.id == localRow.id);
        expect(afterRow.personId, alice.id);
        expect(afterRow.paymentStatus, RowPaymentStatus.paid);
      },
    );

    test(
      '1a79bd22 (case A): winning local isSummed=false column reconciles newly imported row to unpaid',
      () async {
        final space = Space(
          id: 'space_1a79bd22_a',
          title: 'Club A',
          kind: SpaceKind.split,
          currencyCode: 'INR',
          perMemberTargetMinor: 10000, // ₹100
          dateMs: fixedNow,
          enabledModules: const {SpaceModule.sheet},
          sync: meta(updatedAt: fixedNow),
        );
        final localCol = SheetColumn(
          id: 'col_1a79bd22_a_custom',
          spaceId: space.id,
          key: 'extra',
          label: 'Extra',
          type: SheetColumnType.currency,
          position: 0,
          isSummed: false,
          sync: SyncMetadata(
            version: 2,
            syncStatus: SyncStatus.pending,
            updatedByDeviceId: 'device_local',
            createdAt: fixedNow,
            updatedAt: fixedNow + 5000,
          ),
        );

        await repo.importSnapshot(
          ExportSnapshot(
            exportedAtMs: fixedNow + 5000,
            spaces: [space],
            sheetColumns: [localCol],
          ),
          mode: BackupImportMode.replaceAll,
        );

        // Incoming has older column with isSummed: true and a brand-new row
        // marked paid with ₹100 only in that column.
        final incoming = ExportSnapshot(
          exportedAtMs: fixedNow + 1000,
          spaces: [space],
          sheetColumns: [
            localCol.copyWith(
              isSummed: true,
              sync: meta(updatedAt: fixedNow + 1000),
            ),
          ],
          sheetRows: [
            SheetRow(
              id: 'row_1a79bd22_a_new',
              spaceId: space.id,
              position: 0,
              paymentStatus: RowPaymentStatus.paid,
              sync: meta(updatedAt: fixedNow + 1000),
            ),
          ],
          sheetCells: [
            SheetCell(
              id: 'cell_1a79bd22_a_new',
              rowId: 'row_1a79bd22_a_new',
              columnId: localCol.id,
              valueMinor: 10000,
              sync: meta(updatedAt: fixedNow + 1000),
            ),
          ],
        );

        await repo.importSnapshot(incoming, mode: BackupImportMode.merge);

        final after = await repo.exportSnapshot(spaceIds: [space.id]);
        expect(
          after.sheetColumns.singleWhere((c) => c.id == localCol.id).isSummed,
          isFalse,
        );
        expect(
          after.sheetRows
              .singleWhere((r) => r.id == 'row_1a79bd22_a_new')
              .paymentStatus,
          RowPaymentStatus.unpaid,
        );
      },
    );

    test(
      '1a79bd22 (case B): winning local isSummed=true column reconciles newly imported row to paid',
      () async {
        final space = Space(
          id: 'space_1a79bd22_b',
          title: 'Club B',
          kind: SpaceKind.split,
          currencyCode: 'INR',
          perMemberTargetMinor: 10000, // ₹100
          dateMs: fixedNow,
          enabledModules: const {SpaceModule.sheet},
          sync: meta(updatedAt: fixedNow),
        );
        final localCol = SheetColumn(
          id: 'col_1a79bd22_b_custom',
          spaceId: space.id,
          key: 'extra',
          label: 'Extra',
          type: SheetColumnType.currency,
          position: 0,
          isSummed: true,
          sync: SyncMetadata(
            version: 2,
            syncStatus: SyncStatus.pending,
            updatedByDeviceId: 'device_local',
            createdAt: fixedNow,
            updatedAt: fixedNow + 5000,
          ),
        );

        await repo.importSnapshot(
          ExportSnapshot(
            exportedAtMs: fixedNow + 5000,
            spaces: [space],
            sheetColumns: [localCol],
          ),
          mode: BackupImportMode.replaceAll,
        );

        // Incoming has older column with isSummed: false and a brand-new row
        // marked unpaid with ₹100 in that column.
        final incoming = ExportSnapshot(
          exportedAtMs: fixedNow + 1000,
          spaces: [space],
          sheetColumns: [
            localCol.copyWith(
              isSummed: false,
              sync: meta(updatedAt: fixedNow + 1000),
            ),
          ],
          sheetRows: [
            SheetRow(
              id: 'row_1a79bd22_b_new',
              spaceId: space.id,
              position: 0,
              paymentStatus: RowPaymentStatus.unpaid,
              sync: meta(updatedAt: fixedNow + 1000),
            ),
          ],
          sheetCells: [
            SheetCell(
              id: 'cell_1a79bd22_b_new',
              rowId: 'row_1a79bd22_b_new',
              columnId: localCol.id,
              valueMinor: 10000,
              sync: meta(updatedAt: fixedNow + 1000),
            ),
          ],
        );

        await repo.importSnapshot(incoming, mode: BackupImportMode.merge);

        final after = await repo.exportSnapshot(spaceIds: [space.id]);
        expect(
          after.sheetColumns.singleWhere((c) => c.id == localCol.id).isSummed,
          isTrue,
        );
        expect(
          after.sheetRows
              .singleWhere((r) => r.id == 'row_1a79bd22_b_new')
              .paymentStatus,
          RowPaymentStatus.paid,
        );
      },
    );
  });
}
