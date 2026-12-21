import 'package:collections/core/database/database.dart';
import 'package:collections/core/database/drift_device_identity_provider.dart';
import 'package:collections/core/database/drift_sync_outbox_writer.dart';
import 'package:collections/core/domain/exceptions.dart';
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/repositories/drift/drift_budget_repository.dart';
import 'package:collections/core/repositories/drift/drift_category_repository.dart';
import 'package:collections/core/repositories/drift/drift_person_repository.dart';
import 'package:collections/core/repositories/drift/drift_plan_repository.dart';
import 'package:collections/core/repositories/drift/drift_sheet_repository.dart';
import 'package:collections/core/repositories/drift/drift_space_repository.dart';
import 'package:collections/core/repositories/drift/drift_transaction_repository.dart';
import 'package:collections/core/sync/sync_types.dart';
import 'package:drift/drift.dart' show BooleanExpressionOperators, Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/sqlite_test_helper.dart';

void main() {
  ensureTestSqliteLoaded();

  late AppDatabase db;
  late DriftSpaceRepository spaceRepo;
  late DriftSheetRepository sheetRepo;
  late DriftPlanRepository planRepo;
  late DriftBudgetRepository budgetRepo;
  late DriftCategoryRepository categoryRepo;
  late DriftPersonRepository personRepo;
  late DriftTransactionRepository txRepo;
  late int nowMs;
  late Space space;
  late Space otherSpace;
  late Person alice;
  late Category food;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    final outbox = DriftSyncOutboxWriter(db);
    final deviceId = DriftDeviceIdentityProvider(db);
    spaceRepo = DriftSpaceRepository(db, outbox, deviceId);
    sheetRepo = DriftSheetRepository(db, outbox, deviceId);
    planRepo = DriftPlanRepository(db, outbox, deviceId);
    budgetRepo = DriftBudgetRepository(db, outbox, deviceId);
    categoryRepo = DriftCategoryRepository(db, outbox, deviceId);
    personRepo = DriftPersonRepository(db, outbox, deviceId);
    txRepo = DriftTransactionRepository(db, outbox, deviceId);

    nowMs = DateTime(2026, 6, 15, 12).millisecondsSinceEpoch;
    space = await spaceRepo.createSpace(
      Space(
        id: 'space_main',
        title: 'Main',
        kind: SpaceKind.collection,
        currencyCode: 'INR',
        perMemberTargetMinor: 50000,
        targetMinor: 200000,
        dateMs: nowMs,
        enabledModules: SpaceKind.collection.defaultModules,
        sync: SyncMetadata.initial(nowMs: nowMs),
      ),
    );
    otherSpace = await spaceRepo.createSpace(
      Space(
        id: 'space_other',
        title: 'Other',
        kind: SpaceKind.collection,
        currencyCode: 'USD',
        dateMs: nowMs,
        enabledModules: SpaceKind.collection.defaultModules,
        sync: SyncMetadata.initial(nowMs: nowMs),
      ),
    );
    alice = await personRepo.createPerson(
      Person(
        id: 'person_alice',
        name: 'Alice',
        avatarColorKey: 'jade',
        sync: SyncMetadata.initial(nowMs: nowMs),
      ),
    );
    food = await categoryRepo.createCategory(
      Category(
        id: 'cat_test_food',
        name: 'Test Food',
        iconKey: 'utensils',
        colorKey: 'amber',
        sync: SyncMetadata.initial(nowMs: nowMs),
      ),
    );
  });

  tearDown(() async {
    await db.close();
  });

  group('DriftSheetRepository', () {
    test('getSheetTotals partitions all summed currency columns and honors isSummed=false', () async {
      await sheetRepo.createDefaultColumnsAndRows(space.id, rowCount: 3);
      var sheet = await sheetRepo.watchSheet(space.id).first;
      final amountCol = sheet.columns.firstWhere((c) => c.key == 'amount');
      final onlineCol = sheet.columns.firstWhere((c) => c.key == 'online');
      final extraCol = await sheetRepo.addColumn(
        SheetColumn(
          id: 'col_extra',
          spaceId: space.id,
          key: 'extra',
          label: 'Extra',
          type: SheetColumnType.currency,
          position: 4,
          isFixed: false,
          isSummed: true,
          sync: SyncMetadata.initial(nowMs: nowMs),
        ),
      );
      final nonCurrencySummed = await sheetRepo.addColumn(
        SheetColumn(
          id: 'col_note_summed',
          spaceId: space.id,
          key: 'note_summed',
          label: 'Note',
          type: SheetColumnType.text,
          position: 5,
          isFixed: false,
          isSummed: true,
          sync: SyncMetadata.initial(nowMs: nowMs),
        ),
      );

      final r1 = sheet.rows[0];
      final r2 = sheet.rows[1];
      final r3 = sheet.rows[2];

      // r1: online=true, amount=1000, extra=500 -> online 1500
      await sheetRepo.upsertCell(rowId: r1.id, columnId: amountCol.id, valueMinor: 1000);
      await sheetRepo.upsertCell(rowId: r1.id, columnId: extraCol.id, valueMinor: 500);
      await sheetRepo.upsertCell(rowId: r1.id, columnId: onlineCol.id, valueBool: true);
      // r2: online=false, amount=2000, extra=300 -> offline 2300
      await sheetRepo.upsertCell(rowId: r2.id, columnId: amountCol.id, valueMinor: 2000);
      await sheetRepo.upsertCell(rowId: r2.id, columnId: extraCol.id, valueMinor: 300);
      await sheetRepo.upsertCell(rowId: r2.id, columnId: onlineCol.id, valueBool: false);
      // r3: online unset, amount=400 -> offline 400
      await sheetRepo.upsertCell(rowId: r3.id, columnId: amountCol.id, valueMinor: 400);
      // non-currency column with stray valueMinor should be ignored
      await sheetRepo.upsertCell(
        rowId: r1.id,
        columnId: nonCurrencySummed.id,
        valueText: 'hi',
        valueMinor: 99999,
      );

      final totals = await sheetRepo.getSheetTotals(space.id);
      expect(totals.grandTotalMinor, 4200);
      expect(totals.onlineTotalMinor, 1500);
      expect(totals.offlineTotalMinor, 2700);
      expect(
        totals.onlineTotalMinor + totals.offlineTotalMinor,
        totals.grandTotalMinor,
      );
      expect(totals.summedByColumnMinor.containsKey(nonCurrencySummed.id), isFalse);

      // Turn off summing on amount; only extra should remain summed.
      await sheetRepo.updateColumn(amountCol.copyWith(isSummed: false));
      final updatedTotals = await sheetRepo.getSheetTotals(space.id);
      expect(updatedTotals.grandTotalMinor, 800);
      expect(updatedTotals.onlineTotalMinor, 500);
      expect(updatedTotals.offlineTotalMinor, 300);
      expect(
        updatedTotals.onlineTotalMinor + updatedTotals.offlineTotalMinor,
        updatedTotals.grandTotalMinor,
      );
    });

    test('createDefaultColumnsAndRows is idempotent', () async {
      await sheetRepo.createDefaultColumnsAndRows(space.id, rowCount: 3);
      await sheetRepo.createDefaultColumnsAndRows(space.id, rowCount: 5);

      final sheet = await sheetRepo.watchSheet(space.id).first;
      expect(sheet.columns, hasLength(4));
      expect(sheet.rows, hasLength(3));
    });

    test('protects fixed columns on delete/update and clears stale cells on type change', () async {
      await sheetRepo.createDefaultColumnsAndRows(space.id, rowCount: 1);
      final sheet = await sheetRepo.watchSheet(space.id).first;
      final amountCol = sheet.columns.firstWhere((c) => c.key == 'amount');

      await expectLater(
        () => sheetRepo.deleteColumn(amountCol.id),
        throwsA(isA<DomainValidationException>()),
      );

      // Attempting to clear isFixed preserves it.
      final updatedFixed = await sheetRepo.updateColumn(
        amountCol.copyWith(isFixed: false, label: 'Contribution'),
      );
      expect(updatedFixed.isFixed, isTrue);
      expect(updatedFixed.label, 'Contribution');

      // Changing type of a fixed column is rejected.
      await expectLater(
        () => sheetRepo.updateColumn(
          amountCol.copyWith(type: SheetColumnType.text),
        ),
        throwsA(isA<DomainValidationException>()),
      );

      // Non-fixed column type change clears all existing cell value fields.
      final customCol = await sheetRepo.addColumn(
        SheetColumn(
          id: 'col_custom',
          spaceId: space.id,
          key: 'custom',
          label: 'Custom',
          type: SheetColumnType.text,
          position: 4,
          isFixed: false,
          isSummed: false,
          sync: SyncMetadata.initial(nowMs: nowMs),
        ),
      );
      await sheetRepo.upsertCell(
        rowId: sheet.rows.first.id,
        columnId: customCol.id,
        valueText: 'hello',
        valueNumber: 12.5,
        valueMinor: 1250,
        valueBool: true,
      );

      await sheetRepo.updateColumn(
        customCol.copyWith(type: SheetColumnType.number),
      );
      final after = await sheetRepo.watchSheet(space.id).first;
      final cell = after.cells.firstWhere((c) => c.columnId == customCol.id);
      expect(cell.valueText, isNull);
      expect(cell.valueNumber, isNull);
      expect(cell.valueMinor, isNull);
      expect(cell.valueBool, isNull);
      expect(cell.sync.version, 2);
    });

    test('recalculatePaymentStatuses derives status with and without target', () async {
      await sheetRepo.createDefaultColumnsAndRows(space.id, rowCount: 3);
      final sheet = await sheetRepo.watchSheet(space.id).first;
      final amountCol = sheet.columns.firstWhere((c) => c.key == 'amount');

      await sheetRepo.upsertCell(rowId: sheet.rows[0].id, columnId: amountCol.id, valueMinor: 0);
      await sheetRepo.upsertCell(rowId: sheet.rows[1].id, columnId: amountCol.id, valueMinor: 2500);
      await sheetRepo.upsertCell(rowId: sheet.rows[2].id, columnId: amountCol.id, valueMinor: 5000);

      await sheetRepo.recalculatePaymentStatuses(
        space.id,
        perMemberTargetMinor: 5000,
      );
      var updated = await sheetRepo.watchSheet(space.id).first;
      expect(updated.rows[0].paymentStatus, RowPaymentStatus.unpaid);
      expect(updated.rows[1].paymentStatus, RowPaymentStatus.partial);
      expect(updated.rows[2].paymentStatus, RowPaymentStatus.paid);

      await sheetRepo.recalculatePaymentStatuses(space.id);
      updated = await sheetRepo.watchSheet(space.id).first;
      expect(updated.rows[0].paymentStatus, RowPaymentStatus.unpaid);
      expect(updated.rows[1].paymentStatus, RowPaymentStatus.paid);
      expect(updated.rows[2].paymentStatus, RowPaymentStatus.paid);
    });

    test('updateSpace recalculates sheet row payment statuses when perMemberTargetMinor changes', () async {
      final targetSpace = await spaceRepo.updateSpace(
        space.copyWith(perMemberTargetMinor: 10000),
      );
      await sheetRepo.createDefaultColumnsAndRows(targetSpace.id, rowCount: 1);
      final sheet = await sheetRepo.watchSheet(targetSpace.id).first;
      final amountCol = sheet.columns.firstWhere((c) => c.key == 'amount');
      final row = sheet.rows.single;

      await sheetRepo.upsertCell(
        rowId: row.id,
        columnId: amountCol.id,
        valueMinor: 10000,
      );
      await sheetRepo.recalculatePaymentStatuses(
        targetSpace.id,
        perMemberTargetMinor: 10000,
      );

      var totals = await sheetRepo.getSheetTotals(targetSpace.id);
      expect(totals.paidCount, 1);
      expect(totals.partialCount, 0);

      // Clear outbox so we can assert the upsert produced by updateSpace.
      await db.delete(db.syncOutbox).go();

      // Raising target to ₹200 makes ₹100 partial without SheetCubit mounted.
      final raised = await spaceRepo.updateSpace(
        targetSpace.copyWith(perMemberTargetMinor: 20000),
      );
      var updatedSheet = await sheetRepo.watchSheet(targetSpace.id).first;
      expect(updatedSheet.rows.single.paymentStatus, RowPaymentStatus.partial);
      totals = await sheetRepo.getSheetTotals(targetSpace.id);
      expect(totals.paidCount, 0);
      expect(totals.partialCount, 1);

      var outboxRows = await (db.select(db.syncOutbox)
            ..where(
              (o) =>
                  o.entityType.equals(SyncEntityType.sheetRow.name) &
                  o.entityId.equals(row.id) &
                  o.operation.equals(SyncOperation.upsert.name),
            ))
          .get();
      expect(outboxRows, hasLength(1));

      // Lowering target back to ₹100 makes ₹100 paid again.
      final lowered = await spaceRepo.updateSpace(
        raised.copyWith(perMemberTargetMinor: 10000),
      );
      updatedSheet = await sheetRepo.watchSheet(targetSpace.id).first;
      expect(updatedSheet.rows.single.paymentStatus, RowPaymentStatus.paid);
      totals = await sheetRepo.getSheetTotals(targetSpace.id);
      expect(totals.paidCount, 1);
      expect(totals.partialCount, 0);

      // Raising target to ₹200 then clearing to null recalculates back to paid.
      final raisedAgain = await spaceRepo.updateSpace(
        lowered.copyWith(perMemberTargetMinor: 20000),
      );
      updatedSheet = await sheetRepo.watchSheet(targetSpace.id).first;
      expect(updatedSheet.rows.single.paymentStatus, RowPaymentStatus.partial);

      await spaceRepo.updateSpace(
        raisedAgain.copyWith(perMemberTargetMinor: null),
      );
      updatedSheet = await sheetRepo.watchSheet(targetSpace.id).first;
      expect(updatedSheet.rows.single.paymentStatus, RowPaymentStatus.paid);
      totals = await sheetRepo.getSheetTotals(targetSpace.id);
      expect(totals.paidCount, 1);
      expect(totals.partialCount, 0);

      outboxRows = await (db.select(db.syncOutbox)
            ..where(
              (o) =>
                  o.entityType.equals(SyncEntityType.sheetRow.name) &
                  o.entityId.equals(row.id) &
                  o.operation.equals(SyncOperation.upsert.name),
            ))
          .get();
      expect(outboxRows, hasLength(4));
    });

    test('reorderColumns and reorderRows keep partial lists contiguous', () async {
      await sheetRepo.createDefaultColumnsAndRows(space.id, rowCount: 4);
      final initial = await sheetRepo.watchSheet(space.id).first;

      await sheetRepo.reorderColumns(space.id, [
        initial.columns[3].id,
        initial.columns[1].id,
      ]);
      await sheetRepo.reorderRows(space.id, [
        initial.rows[2].id,
        initial.rows[0].id,
      ]);

      final after = await sheetRepo.watchSheet(space.id).first;
      expect(
        after.columns.map((c) => c.id).toList(),
        [
          initial.columns[3].id,
          initial.columns[1].id,
          initial.columns[0].id,
          initial.columns[2].id,
        ],
      );
      expect(after.columns.map((c) => c.position).toList(), [0, 1, 2, 3]);

      expect(
        after.rows.map((r) => r.id).toList(),
        [
          initial.rows[2].id,
          initial.rows[0].id,
          initial.rows[1].id,
          initial.rows[3].id,
        ],
      );
      expect(after.rows.map((r) => r.position).toList(), [1, 2, 3, 4]);
    });

    test('addRow validates active personId and clamps atPosition', () async {
      await sheetRepo.createDefaultColumnsAndRows(space.id, rowCount: 2);

      await expectLater(
        () => sheetRepo.addRow(space.id, personId: 'missing_person'),
        throwsA(isA<DomainValidationException>()),
      );

      final added = await sheetRepo.addRow(
        space.id,
        atPosition: 999,
        personId: alice.id,
      );
      expect(added.position, 3);
      expect(added.personId, alice.id);

      final addedFirst = await sheetRepo.addRow(space.id, atPosition: -5);
      expect(addedFirst.position, 1);

      final after = await sheetRepo.watchSheet(space.id).first;
      expect(after.rows.map((r) => r.position).toList(), [1, 2, 3, 4]);
    });
  });

  group('DriftPlanRepository', () {
    test('rejects cross-space move, empty title, negative estimate, and deleted updateStatus', () async {
      final created = await planRepo.savePlanItem(
        PlanItem(
          id: '',
          spaceId: space.id,
          title: '  Stage setup  ',
          categoryId: food.id,
          ownerPersonId: alice.id,
          estimatedMinor: 10000,
          status: PlanItemStatus.planned,
          position: 0,
          sync: SyncMetadata.initial(nowMs: nowMs),
        ),
      );
      expect(created.id, isNotEmpty);
      expect(created.title, 'Stage setup');

      await expectLater(
        () => planRepo.savePlanItem(created.copyWith(title: '   ')),
        throwsA(isA<DomainValidationException>()),
      );
      await expectLater(
        () => planRepo.savePlanItem(created.copyWith(estimatedMinor: -1)),
        throwsA(isA<DomainValidationException>()),
      );
      await expectLater(
        () => planRepo.savePlanItem(created.copyWith(spaceId: otherSpace.id)),
        throwsA(isA<DomainValidationException>()),
      );

      await planRepo.softDeletePlanItem(created.id);
      await expectLater(
        () => planRepo.updateStatus(created.id, PlanItemStatus.paid),
        throwsA(isA<DomainValidationException>()),
      );
    });

    test('reorderPlanItems keeps partial lists contiguous', () async {
      final p1 = await planRepo.savePlanItem(
        PlanItem(
          id: 'p1',
          spaceId: space.id,
          title: 'One',
          estimatedMinor: 100,
          status: PlanItemStatus.planned,
          position: 0,
          sync: SyncMetadata.initial(nowMs: nowMs),
        ),
      );
      final p2 = await planRepo.savePlanItem(
        PlanItem(
          id: 'p2',
          spaceId: space.id,
          title: 'Two',
          estimatedMinor: 200,
          status: PlanItemStatus.planned,
          position: 1,
          sync: SyncMetadata.initial(nowMs: nowMs),
        ),
      );
      final p3 = await planRepo.savePlanItem(
        PlanItem(
          id: 'p3',
          spaceId: space.id,
          title: 'Three',
          estimatedMinor: 300,
          status: PlanItemStatus.planned,
          position: 2,
          sync: SyncMetadata.initial(nowMs: nowMs),
        ),
      );

      await planRepo.reorderPlanItems(space.id, [p3.id]);
      final items = await planRepo.watchPlanItems(space.id).first;
      expect(items.map((e) => e.item.id).toList(), [p3.id, p1.id, p2.id]);
      expect(items.map((e) => e.item.position).toList(), [0, 1, 2]);
    });
  });

  group('DriftBudgetRepository', () {
    test('validates monthKey, total period, duplicate scope, and generates UUID', () async {
      final created = await budgetRepo.saveBudget(
        Budget(
          id: '',
          spaceId: space.id,
          categoryId: food.id,
          limitMinor: 50000,
          period: BudgetPeriod.monthly,
          monthKey: '2026-06',
          sync: SyncMetadata.initial(nowMs: nowMs),
        ),
      );
      expect(created.id, isNotEmpty);

      // Duplicate active scope rejected.
      await expectLater(
        () => budgetRepo.saveBudget(
          Budget(
            id: '',
            spaceId: space.id,
            categoryId: food.id,
            limitMinor: 60000,
            period: BudgetPeriod.monthly,
            monthKey: '2026-06',
            sync: SyncMetadata.initial(nowMs: nowMs),
          ),
        ),
        throwsA(isA<DomainValidationException>()),
      );

      // Total budget with non-null monthKey rejected.
      await expectLater(
        () => budgetRepo.saveBudget(
          Budget(
            id: '',
            spaceId: space.id,
            categoryId: null,
            limitMinor: 100000,
            period: BudgetPeriod.total,
            monthKey: '2026-06',
            sync: SyncMetadata.initial(nowMs: nowMs),
          ),
        ),
        throwsA(isA<DomainValidationException>()),
      );

      // Invalid monthKey rejected.
      await expectLater(
        () => budgetRepo.saveBudget(
          Budget(
            id: '',
            spaceId: space.id,
            categoryId: null,
            limitMinor: 100000,
            period: BudgetPeriod.monthly,
            monthKey: '2026-13',
            sync: SyncMetadata.initial(nowMs: nowMs),
          ),
        ),
        throwsA(isA<DomainValidationException>()),
      );
    });

    test('filters spent totals by space currency', () async {
      await budgetRepo.saveBudget(
        Budget(
          id: 'b_monthly_food',
          spaceId: space.id,
          categoryId: food.id,
          limitMinor: 50000,
          period: BudgetPeriod.monthly,
          monthKey: '2026-06',
          sync: SyncMetadata.initial(nowMs: nowMs),
        ),
      );

      await txRepo.saveTransaction(
        transaction: LedgerTransaction(
          id: 'tx_inr',
          spaceId: space.id,
          type: TransactionType.expense,
          title: 'Lunch INR',
          amountMinor: 12000,
          currencyCode: 'INR',
          splitMode: SplitMode.none,
          categoryId: food.id,
          occurredAtMs: DateTime(2026, 6, 10).millisecondsSinceEpoch,
          sync: SyncMetadata.initial(nowMs: nowMs),
        ),
      );
      await db.into(db.transactions).insert(
        TransactionsCompanion.insert(
          id: 'tx_usd',
          spaceId: space.id,
          type: TransactionType.expense.name,
          title: 'Lunch USD',
          amountMinor: 5000,
          currencyCode: const Value('USD'),
          paymentMethod: Value(PaymentMethod.upi.name),
          splitMode: Value(SplitMode.none.name),
          categoryId: Value(food.id),
          occurredAt: DateTime(2026, 6, 11).millisecondsSinceEpoch,
          createdAt: nowMs,
          updatedAt: nowMs,
        ),
      );

      final budgets = await budgetRepo
          .watchBudgets(space.id, monthKey: '2026-06')
          .first;
      expect(budgets, hasLength(1));
      expect(budgets.first.spentMinor, 12000);

      // Lowercase currency code in transactions still matches uppercase space currency.
      await db.into(db.transactions).insert(
        TransactionsCompanion.insert(
          id: 'tx_inr_lower',
          spaceId: space.id,
          type: TransactionType.expense.name,
          title: 'Tea inr',
          amountMinor: 3000,
          currencyCode: const Value('inr'),
          paymentMethod: Value(PaymentMethod.upi.name),
          splitMode: Value(SplitMode.none.name),
          categoryId: Value(food.id),
          occurredAt: DateTime(2026, 6, 12).millisecondsSinceEpoch,
          createdAt: nowMs,
          updatedAt: nowMs,
        ),
      );
      final updatedBudgets = await budgetRepo
          .watchBudgets(space.id, monthKey: '2026-06')
          .first;
      expect(updatedBudgets.first.spentMinor, 15000);
    });
  });
}
