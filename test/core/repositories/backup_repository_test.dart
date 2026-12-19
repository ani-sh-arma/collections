import 'dart:convert';
import 'dart:io';

import 'package:collections/core/database/database.dart';
import 'package:collections/core/database/seed.dart';
import 'package:collections/core/domain/exceptions.dart';
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/repositories/backup_repository.dart';
import 'package:collections/core/repositories/drift/drift_backup_repository.dart';
import 'package:collections/core/sync/device_identity_provider.dart';
import 'package:collections/core/sync/sync_types.dart';
import 'package:collections/core/utils/csv_exporter.dart';
import 'package:collections/core/utils/share_file_utils.dart';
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
        expect(parsed.wasLegacyV1, isFalse);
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

  group('Legacy v1.0.0 compatibility', () {
    test('parses and merges legacy v1 JSON cleanly', () async {
      final legacyJson = jsonEncode({
        'version': '1.0.0',
        'exportedAt': fixedNow,
        'events': [
          {
            'event': {
              'id': 'ev_puja_2024',
              'title': 'Durga Puja 2024',
              'description': 'Annual chanda collection',
              'date': fixedNow,
              'locked': true,
              'gradientColorA': '#065F46',
              'gradientColorB': '#064E3B',
              'createdAt': fixedNow,
              'updatedAt': fixedNow + 1000,
            },
            'columns': [
              {
                'id': 'c_addcol',
                'eventId': 'ev_puja_2024',
                'key': 'addcol',
                'label': '+',
                'type': 'action',
                'position': 4,
                'fixed': true,
              },
              {
                'id': 'c_serial',
                'eventId': 'ev_puja_2024',
                'key': 'serial',
                'label': 'No.',
                'type': 'serial',
                'position': 0,
                'fixed': true,
              },
              {
                'id': 'c_room',
                'eventId': 'ev_puja_2024',
                'key': 'room',
                'label': 'Flat',
                'type': 'text',
                'position': 1,
                'fixed': true,
              },
              {
                'id': 'c_amount',
                'eventId': 'ev_puja_2024',
                'key': 'amount',
                'label': 'Amount',
                'type': 'number',
                'position': 2,
                'fixed': true,
              },
              {
                'id': 'c_online',
                'eventId': 'ev_puja_2024',
                'key': 'online',
                'label': 'Online',
                'type': 'boolean',
                'position': 3,
                'fixed': true,
              },
              {
                'id': 'c_action',
                'eventId': 'ev_puja_2024',
                'key': 'action',
                'label': 'Action',
                'type': 'action',
                'position': 5,
                'fixed': false,
              },
            ],
            'rows': [
              {
                'id': 'r_1',
                'eventId': 'ev_puja_2024',
                'position': 1,
                'createdAt': fixedNow,
                'updatedAt': fixedNow,
              },
              {
                'id': 'r_2',
                'eventId': 'ev_puja_2024',
                'position': 2,
                'createdAt': fixedNow,
                'updatedAt': fixedNow,
              },
            ],
            'cells': [
              {
                'id': 'cell_r1_room',
                'rowId': 'r_1',
                'columnId': 'c_room',
                'valueText': 'A-101',
              },
              {
                'id': 'cell_r1_amt_old',
                'rowId': 'r_1',
                'columnId': 'c_amount',
                'valueNumber': 100.0,
              },
              {
                'id': 'cell_r1_amt_new',
                'rowId': 'r_1',
                'columnId': 'c_amount',
                'valueNumber': 250.5,
              },
              {
                'id': 'cell_r1_online',
                'rowId': 'r_1',
                'columnId': 'c_online',
                'valueBool': true,
              },
              {
                'id': 'cell_r1_addcol',
                'rowId': 'r_1',
                'columnId': 'c_addcol',
                'valueText': 'ignored',
              },
            ],
          },
        ],
      });

      final parsed = parseBackupJson(legacyJson);
      expect(parsed.wasLegacyV1, isTrue);
      expect(parsed.sourceVersion, '1.0.0');

      final space = parsed.snapshot.spaces.single;
      expect(space.id, 'ev_puja_2024');
      expect(space.kind, SpaceKind.collection);
      expect(space.enabledModules, {SpaceModule.sheet});
      expect(space.isLocked, isTrue);
      expect(space.colorKey, 'emerald');

      final cols = parsed.snapshot.sheetColumns;
      expect(cols.map((c) => c.key).toList(), [
        'serial',
        'room',
        'amount',
        'online',
      ]);
      expect(cols.map((c) => c.position).toList(), [0, 1, 2, 3]);
      final amountCol = cols.firstWhere((c) => c.key == 'amount');
      expect(amountCol.type, SheetColumnType.currency);
      expect(amountCol.isSummed, isTrue);
      final onlineCol = cols.firstWhere((c) => c.key == 'online');
      expect(onlineCol.type, SheetColumnType.boolean);

      final amountCell = parsed.snapshot.sheetCells.singleWhere(
        (c) => c.rowId == 'r_1' && c.columnId == 'c_amount',
      );
      expect(amountCell.valueMinor, 25050);
      expect(amountCell.valueNumber, isNull);
      expect(
        parsed.snapshot.sheetCells.any((c) => c.columnId == 'c_addcol'),
        isFalse,
      );

      final r1 = parsed.snapshot.sheetRows.firstWhere((r) => r.id == 'r_1');
      final r2 = parsed.snapshot.sheetRows.firstWhere((r) => r.id == 'r_2');
      expect(r1.paymentStatus, RowPaymentStatus.paid);
      expect(r2.paymentStatus, RowPaymentStatus.unpaid);

      final summary = await repo.importSnapshot(
        parsed.snapshot,
        mode: BackupImportMode.merge,
        sourceVersion: parsed.sourceVersion,
      );
      expect(summary.spacesCount, 1);
      expect(summary.sheetRowsCount, 2);
      expect(summary.sourceVersion, '1.0.0');

      final exported = await repo.exportSnapshot();
      expect(exported.spaces.any((s) => s.id == 'ev_puja_2024'), isTrue);
      expect(
        exported.spaceMembers.any(
          (m) => m.spaceId == 'ev_puja_2024' && m.personId == selfPersonId,
        ),
        isTrue,
      );
    });
  });

  group('parseBackupJson validation', () {
    test('throws DomainValidationException on invalid or unknown inputs', () {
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
        () => parseBackupJson('{"schemaVersion": 2, "spaces": [{"id": "s1"}]}'),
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
  });
}
