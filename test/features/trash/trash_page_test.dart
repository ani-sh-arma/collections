import 'package:collections/core/database/database.dart';
import 'package:collections/core/database/drift_device_identity_provider.dart';
import 'package:collections/core/database/drift_sync_outbox_writer.dart';
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/repositories/drift/drift_person_repository.dart';
import 'package:collections/core/repositories/drift/drift_space_repository.dart';
import 'package:collections/core/repositories/drift/drift_transaction_repository.dart';
import 'package:collections/core/repositories/preferences_repository.dart';
import 'package:collections/core/sync/sync_types.dart';
import 'package:collections/design/design.dart';
import 'package:collections/features/common/enum_labels.dart';
import 'package:collections/features/trash/trash.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/sqlite_test_helper.dart';

void main() {
  ensureTestSqliteLoaded();

  late AppDatabase db;
  late DriftSpaceRepository spaceRepo;
  late DriftTransactionRepository txRepo;
  late DriftPersonRepository personRepo;
  late InMemoryPreferencesRepository prefsRepo;

  final baseSync = SyncMetadata.initial(nowMs: 1700000000000);

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    final outbox = DriftSyncOutboxWriter(db);
    final deviceId = DriftDeviceIdentityProvider(db);
    spaceRepo = DriftSpaceRepository(db, outbox, deviceId);
    txRepo = DriftTransactionRepository(db, outbox, deviceId);
    personRepo = DriftPersonRepository(db, outbox, deviceId);
    prefsRepo = InMemoryPreferencesRepository(defaultCurrencyCode: 'INR');

    // Run schema creation + initial seed (self person + default personal space).
    await personRepo.getSelf();
  });

  tearDown(() async {
    await db.close();
  });

  Widget wrap(Widget child) {
    return MaterialApp(
      theme: AppTheme.light,
      home: MediaQuery(
        data: const MediaQueryData(
          size: Size(430, 932),
          disableAnimations: true,
        ),
        child: child,
      ),
    );
  }

  Widget buildTrashPage() {
    return wrap(
      TrashPage(
        spaceRepository: spaceRepo,
        transactionRepository: txRepo,
        preferencesRepository: prefsRepo,
      ),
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

  Future<void> disposeWidgetTree(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(Duration.zero);
    await tester.pump(const Duration(milliseconds: 10));
  }

  Future<Space> seedSpace({
    required String id,
    required String title,
    SpaceKind kind = SpaceKind.split,
  }) {
    return spaceRepo.createSpace(
      Space(
        id: id,
        title: title,
        kind: kind,
        currencyCode: 'INR',
        iconKey: kind.defaultIconKey,
        colorKey: 'cobalt',
        dateMs: 1700000000000,
        sync: baseSync,
      ),
    );
  }

  Future<LedgerTransaction> seedTransaction({
    required String id,
    required String spaceId,
    required String title,
    int amountMinor = 25000,
  }) async {
    final saved = await txRepo.saveTransaction(
      transaction: LedgerTransaction(
        id: id,
        spaceId: spaceId,
        title: title,
        type: TransactionType.expense,
        amountMinor: amountMinor,
        splitMode: SplitMode.none,
        occurredAtMs: DateTime.now().millisecondsSinceEpoch,
        sync: baseSync,
      ),
    );
    return saved.transaction;
  }

  testWidgets('renders empty state when trash has no items', (tester) async {
    await tester.pumpWidget(buildTrashPage());
    await pumpUntilFound(tester, find.text('Trash is empty'));

    expect(find.text('Trash'), findsOneWidget);
    expect(find.text('Trash is empty'), findsOneWidget);
    expect(
      find.text(
        'Deleted spaces and entries appear here so you can restore them.',
      ),
      findsOneWidget,
    );
    expect(find.text('Empty trash'), findsNothing);

    await disposeWidgetTree(tester);
  });

  testWidgets('shows trashed space and entry and restores both',
      (tester) async {
    final activeSpace = await seedSpace(
      id: 'space-active',
      title: 'Flat 4B',
      kind: SpaceKind.split,
    );
    final trashedSpace = await seedSpace(
      id: 'space-goa',
      title: 'Goa trip',
      kind: SpaceKind.split,
    );
    final trashedTx = await seedTransaction(
      id: 'tx-dinner',
      spaceId: activeSpace.id,
      title: 'Pizza night',
      amountMinor: 120000,
    );

    await spaceRepo.softDeleteSpace(trashedSpace.id);
    await txRepo.softDeleteTransaction(trashedTx.id);

    await tester.pumpWidget(buildTrashPage());
    await pumpUntilFound(tester, find.text('Goa trip'));
    await pumpUntilFound(tester, find.text('Pizza night'));

    expect(find.text('Spaces'), findsOneWidget);
    expect(find.text('Entries'), findsOneWidget);
    expect(find.text('Goa trip'), findsOneWidget);
    expect(find.text('Pizza night'), findsOneWidget);
    expect(find.text('₹1,200'), findsOneWidget);
    expect(find.text('Flat 4B, Deleted today'), findsOneWidget);
    expect(find.text('Split, Deleted today'), findsOneWidget);

    final restoreButtons = find.widgetWithText(TextButton, 'Restore');
    expect(restoreButtons, findsNWidgets(2));

    // Restore space first.
    await tester.tap(restoreButtons.first);
    await pumpUntilFound(tester, find.text('Restored "Goa trip".'));
    await tester.pumpAndSettle();

    expect(find.text('Goa trip'), findsNothing);
    final restoredSpace =
        await tester.runAsync(() => spaceRepo.getSpaceById(trashedSpace.id));
    expect(restoredSpace, isNotNull);

    // Restore entry next.
    await tester.tap(find.widgetWithText(TextButton, 'Restore'));
    await pumpUntilFound(tester, find.text('Restored "Pizza night".'));
    await tester.pumpAndSettle();

    final restoredTx =
        await tester.runAsync(() => txRepo.getTransactionById(trashedTx.id));
    expect(restoredTx, isNotNull);
    expect(find.text('Trash is empty'), findsOneWidget);

    await disposeWidgetTree(tester);
  });

  testWidgets('delete forever removes entry permanently after confirmation',
      (tester) async {
    final activeSpace = await seedSpace(
      id: 'space-home',
      title: 'Home ledger',
      kind: SpaceKind.split,
    );
    final tx = await seedTransaction(
      id: 'tx-coffee',
      spaceId: activeSpace.id,
      title: 'Cold coffee',
      amountMinor: 18000,
    );
    await txRepo.softDeleteTransaction(tx.id);

    await tester.pumpWidget(buildTrashPage());
    await pumpUntilFound(tester, find.text('Cold coffee'));

    await tester.tap(find.byTooltip('Delete forever'));
    await tester.pumpAndSettle();

    expect(find.text('Delete entry forever?'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Delete forever'));
    await pumpUntilFound(tester, find.text('Trash is empty'));

    final trashed =
        await tester.runAsync(() => txRepo.watchTrashedTransactions().first);
    final active = await tester.runAsync(() => txRepo.getTransactionById(tx.id));
    expect(trashed, isEmpty);
    expect(active, isNull);

    await disposeWidgetTree(tester);
  });

  testWidgets('empty trash permanently clears all trashed spaces and entries',
      (tester) async {
    final activeSpace = await seedSpace(
      id: 'space-keep',
      title: 'Active flat',
      kind: SpaceKind.split,
    );
    final trashedSpace = await seedSpace(
      id: 'space-old',
      title: 'Old trip',
      kind: SpaceKind.split,
    );
    final activeSpaceTx = await seedTransaction(
      id: 'tx-old-1',
      spaceId: activeSpace.id,
      title: 'Cab fare',
      amountMinor: 35000,
    );
    final trashedSpaceTx = await seedTransaction(
      id: 'tx-old-2',
      spaceId: trashedSpace.id,
      title: 'Beach shack',
      amountMinor: 75000,
    );

    await txRepo.softDeleteTransaction(activeSpaceTx.id);
    await txRepo.softDeleteTransaction(trashedSpaceTx.id);
    await spaceRepo.softDeleteSpace(trashedSpace.id);

    await tester.pumpWidget(buildTrashPage());
    await pumpUntilFound(tester, find.text('Old trip'));
    await pumpUntilFound(tester, find.text('Cab fare'));

    await tester.tap(find.widgetWithText(TextButton, 'Empty trash'));
    await tester.pumpAndSettle();

    expect(find.text('Empty trash?'), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.widgetWithText(TextButton, 'Empty trash'),
      ),
    );
    await pumpUntilFound(tester, find.text('Trash is empty'));

    final remainingSpaces =
        await tester.runAsync(() => spaceRepo.watchTrashedSpaces().first);
    final remainingTxs =
        await tester.runAsync(() => txRepo.watchTrashedTransactions().first);
    expect(remainingSpaces, isEmpty);
    expect(remainingTxs, isEmpty);

    await disposeWidgetTree(tester);
  });

  testWidgets('restoring entry in a locked space shows lock snackbar',
      (tester) async {
    final space = await seedSpace(
      id: 'space-locked',
      title: 'Locked trip',
      kind: SpaceKind.split,
    );
    final tx = await seedTransaction(
      id: 'tx-locked',
      spaceId: space.id,
      title: 'Hotel deposit',
      amountMinor: 500000,
    );
    await txRepo.softDeleteTransaction(tx.id);
    await spaceRepo.setLocked(space.id, true);

    await tester.pumpWidget(buildTrashPage());
    await pumpUntilFound(tester, find.text('Hotel deposit'));

    await tester.tap(find.widgetWithText(TextButton, 'Restore'));
    await pumpUntilFound(
      tester,
      find.text('Unlock the space to restore this entry.'),
    );

    expect(
      find.text('Unlock the space to restore this entry.'),
      findsOneWidget,
    );
    expect(find.text('Hotel deposit'), findsOneWidget);

    await disposeWidgetTree(tester);
  });
}
