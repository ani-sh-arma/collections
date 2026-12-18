import 'dart:convert';

import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/sync/sync_types.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const sync = SyncMetadata(
    version: 2,
    syncStatus: SyncStatus.pending,
    updatedByDeviceId: 'dev_1',
    createdAt: 1700000000000,
    updatedAt: 1700000005000,
  );

  group('ExportSnapshot JSON round-trip', () {
    test('serializes and deserializes full snapshot faithfully', () {
      final snapshot = ExportSnapshot(
        version: '2.0.0',
        schemaVersion: 2,
        exportedAtMs: 1700000010000,
        deviceId: 'dev_1',
        spaces: [
          Space(
            id: 'sp_1',
            title: 'Goa Trip',
            description: 'Friends getaway',
            kind: SpaceKind.split,
            currencyCode: 'INR',
            iconKey: 'flight',
            colorKey: 'cobalt',
            targetMinor: 500000,
            perMemberTargetMinor: 125000,
            dateMs: 1700000000000,
            enabledModules: {SpaceModule.activity, SpaceModule.balances},
            isPinned: true,
            sync: sync,
          ),
        ],
        people: const [
          Person(
            id: 'p_self',
            name: 'You',
            phone: '+919999999999',
            upiId: 'you@upi',
            note: 'Primary',
            isSelf: true,
            avatarColorKey: 'cobalt',
            sync: sync,
          ),
        ],
        spaceMembers: const [
          SpaceMember(
            id: 'sm_1',
            spaceId: 'sp_1',
            personId: 'p_self',
            role: MemberRole.owner,
            joinedAtMs: 1700000000000,
            sync: sync,
          ),
        ],
        categories: const [
          Category(
            id: 'cat_food',
            name: 'Food',
            iconKey: 'restaurant',
            colorKey: 'amber',
            kind: CategoryKind.expense,
            isSystem: true,
            position: 0,
            sync: sync,
          ),
        ],
        transactions: const [
          LedgerTransaction(
            id: 'tx_1',
            spaceId: 'sp_1',
            title: 'Dinner',
            note: 'Beach shack',
            type: TransactionType.expense,
            amountMinor: 240000,
            currencyCode: 'INR',
            paymentMethod: PaymentMethod.upi,
            splitMode: SplitMode.equal,
            categoryId: 'cat_food',
            planItemId: 'plan_1',
            occurredAtMs: 1700000001000,
            sync: sync,
          ),
        ],
        payments: const [
          TransactionPayment(
            id: 'pay_1',
            transactionId: 'tx_1',
            personId: 'p_self',
            amountMinor: 240000,
            sync: sync,
          ),
        ],
        splits: const [
          TransactionSplit(
            id: 'spl_1',
            transactionId: 'tx_1',
            personId: 'p_self',
            shareMinor: 240000,
            inputValue: 10000,
            sync: sync,
          ),
        ],
        settlements: const [
          Settlement(
            id: 'set_1',
            spaceId: 'sp_1',
            fromPersonId: 'p_2',
            toPersonId: 'p_self',
            amountMinor: 50000,
            paymentMethod: PaymentMethod.cash,
            note: 'Partial',
            settledAtMs: 1700000002000,
            sync: sync,
          ),
        ],
        planItems: const [
          PlanItem(
            id: 'plan_1',
            spaceId: 'sp_1',
            title: 'Hotel',
            note: '2 nights',
            categoryId: 'cat_food',
            ownerPersonId: 'p_self',
            estimatedMinor: 300000,
            status: PlanItemStatus.booked,
            position: 0,
            dueAtMs: 1700000099000,
            sync: sync,
          ),
        ],
        budgets: const [
          Budget(
            id: 'bud_1',
            spaceId: 'sp_1',
            categoryId: 'cat_food',
            limitMinor: 400000,
            period: BudgetPeriod.monthly,
            monthKey: '2026-12',
            sync: sync,
          ),
        ],
        sheetColumns: const [
          SheetColumn(
            id: 'col_1',
            spaceId: 'sp_1',
            key: 'tier',
            label: 'Tier',
            type: SheetColumnType.select,
            options: ['Gold', 'Silver'],
            position: 0,
            isFixed: false,
            isSummed: false,
            sync: sync,
          ),
        ],
        sheetRows: const [
          SheetRow(
            id: 'row_1',
            spaceId: 'sp_1',
            personId: 'p_self',
            position: 1,
            paymentStatus: RowPaymentStatus.paid,
            sync: sync,
          ),
        ],
        sheetCells: const [
          SheetCell(
            id: 'cell_1',
            rowId: 'row_1',
            columnId: 'col_1',
            valueText: 'Gold',
            valueNumber: 1.5,
            valueMinor: 1500,
            valueBool: true,
            sync: sync,
          ),
        ],
      );

      final encoded = jsonEncode(snapshot.toJson());
      final decoded = ExportSnapshot.fromJson(
        Map<String, Object?>.from(jsonDecode(encoded) as Map),
      );

      expect(decoded, equals(snapshot));
    });
  });

  group('Sentinel copyWith(null) clearing', () {
    test('Space.copyWith clears nullable targets only when explicitly passed null', () {
      final original = Space(
        id: 'sp_1',
        title: 'Trip',
        kind: SpaceKind.split,
        targetMinor: 10000,
        perMemberTargetMinor: 2500,
        dateMs: 1700000000000,
        sync: sync,
      );

      final preserved = original.copyWith(title: 'Updated');
      expect(preserved.targetMinor, 10000);
      expect(preserved.perMemberTargetMinor, 2500);

      final cleared = original.copyWith(
        targetMinor: null,
        perMemberTargetMinor: null,
      );
      expect(cleared.targetMinor, isNull);
      expect(cleared.perMemberTargetMinor, isNull);
    });

    test('LedgerTransaction.copyWith clears nullable note, categoryId, and planItemId', () {
      const original = LedgerTransaction(
        id: 'tx_1',
        spaceId: 'sp_1',
        title: 'Lunch',
        note: 'Cafe',
        amountMinor: 5000,
        splitMode: SplitMode.equal,
        categoryId: 'cat_food',
        planItemId: 'plan_1',
        occurredAtMs: 1700000000000,
        sync: sync,
      );

      final preserved = original.copyWith(title: 'Brunch');
      expect(preserved.note, 'Cafe');
      expect(preserved.categoryId, 'cat_food');
      expect(preserved.planItemId, 'plan_1');

      final cleared = original.copyWith(
        note: null,
        categoryId: null,
        planItemId: null,
      );
      expect(cleared.note, isNull);
      expect(cleared.categoryId, isNull);
      expect(cleared.planItemId, isNull);
    });

    test('SheetCell.copyWith clears nullable value fields explicitly', () {
      const original = SheetCell(
        id: 'cell_1',
        rowId: 'row_1',
        columnId: 'col_1',
        valueText: 'Room 101',
        valueNumber: 42.5,
        valueMinor: 4250,
        valueBool: true,
        sync: sync,
      );

      final preserved = original.copyWith(id: 'cell_2');
      expect(preserved.valueText, 'Room 101');
      expect(preserved.valueNumber, 42.5);
      expect(preserved.valueMinor, 4250);
      expect(preserved.valueBool, isTrue);

      final cleared = original.copyWith(
        valueText: null,
        valueNumber: null,
        valueMinor: null,
        valueBool: null,
      );
      expect(cleared.valueText, isNull);
      expect(cleared.valueNumber, isNull);
      expect(cleared.valueMinor, isNull);
      expect(cleared.valueBool, isNull);
    });
  });

  group('Full-field Equatable inequality', () {
    test('models with same id but different non-id field are not equal', () {
      final spaceA = Space(
        id: 'sp_1',
        title: 'A',
        kind: SpaceKind.collection,
        dateMs: 1700000000000,
        sync: sync,
      );
      final spaceB = spaceA.copyWith(title: 'B');
      expect(spaceA, isNot(equals(spaceB)));

      const txA = LedgerTransaction(
        id: 'tx_1',
        spaceId: 'sp_1',
        title: 'Coffee',
        amountMinor: 15000,
        splitMode: SplitMode.equal,
        occurredAtMs: 1700000000000,
        sync: sync,
      );
      final txB = txA.copyWith(amountMinor: 15001);
      expect(txA, isNot(equals(txB)));

      const cellA = SheetCell(
        id: 'cell_1',
        rowId: 'row_1',
        columnId: 'col_1',
        valueMinor: 1000,
        sync: sync,
      );
      final cellB = cellA.copyWith(valueMinor: 2000);
      expect(cellA, isNot(equals(cellB)));

      const snapA = ExportSnapshot(exportedAtMs: 1700000000000, deviceId: 'd1');
      final snapB = snapA.copyWith(deviceId: 'd2');
      expect(snapA, isNot(equals(snapB)));
    });
  });
}
