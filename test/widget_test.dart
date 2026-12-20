import 'package:collections/app/app.dart';
import 'package:collections/core/database/database.dart';
import 'package:collections/core/database/drift_device_identity_provider.dart';
import 'package:collections/core/di/service_locator.dart';
import 'package:collections/core/repositories/drift/drift_backup_repository.dart';
import 'package:collections/core/repositories/drift/drift_budget_repository.dart';
import 'package:collections/core/repositories/drift/drift_category_repository.dart';
import 'package:collections/core/repositories/drift/drift_person_repository.dart';
import 'package:collections/core/repositories/drift/drift_plan_repository.dart';
import 'package:collections/core/repositories/drift/drift_settlement_repository.dart';
import 'package:collections/core/repositories/drift/drift_sheet_repository.dart';
import 'package:collections/core/repositories/drift/drift_space_repository.dart';
import 'package:collections/core/repositories/drift/drift_transaction_repository.dart';
import 'package:collections/core/repositories/repositories.dart';
import 'package:collections/core/sync/sync.dart';
import 'package:collections/features/common/space_summary_tile.dart';
import 'package:collections/features/import_export/import_export.dart';
import 'package:collections/features/settings/settings.dart';
import 'package:collections/features/trash/trash.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/sqlite_test_helper.dart';

void main() {
  ensureTestSqliteLoaded();

  late AppDatabase db;
  late InMemoryPreferencesRepository prefs;

  setUp(() async {
    await sl.reset();

    db = AppDatabase(NativeDatabase.memory());
    prefs = InMemoryPreferencesRepository(themeMode: ThemeMode.system);
    final deviceId = DriftDeviceIdentityProvider(db);
    const outbox = NoOpSyncOutboxWriter();

    sl.registerSingleton<PreferencesRepository>(prefs);
    sl.registerSingleton<AppDatabase>(db);
    sl.registerSingleton<DeviceIdentityProvider>(deviceId);
    sl.registerSingleton<SyncOutboxWriter>(outbox);
    sl.registerSingleton<SpaceRepository>(
      DriftSpaceRepository(db, outbox, deviceId),
    );
    sl.registerSingleton<PersonRepository>(
      DriftPersonRepository(db, outbox, deviceId),
    );
    sl.registerSingleton<CategoryRepository>(
      DriftCategoryRepository(db, outbox, deviceId),
    );
    sl.registerSingleton<TransactionRepository>(
      DriftTransactionRepository(db, outbox, deviceId),
    );
    sl.registerSingleton<SettlementRepository>(
      DriftSettlementRepository(db, outbox, deviceId),
    );
    sl.registerSingleton<PlanRepository>(
      DriftPlanRepository(db, outbox, deviceId),
    );
    sl.registerSingleton<BudgetRepository>(
      DriftBudgetRepository(db, outbox, deviceId),
    );
    sl.registerSingleton<SheetRepository>(
      DriftSheetRepository(db, outbox, deviceId),
    );
    sl.registerSingleton<BackupRepository>(
      DriftBackupRepository(db, deviceId),
    );
    sl.registerSingleton<SyncEngine>(const NoOpSyncEngine());
  });

  tearDown(() async {
    await db.close();
    await sl.reset();
  });

  Future<void> drainAndDispose(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 10));
  }

  testWidgets(
    'CollectionsApp boots into AppShell with Overview and seeded Personal space',
    (WidgetTester tester) async {
      await tester.pumpWidget(CollectionsApp(preferencesRepository: prefs));
      await tester.pumpAndSettle();

      expect(find.text('Collections'), findsOneWidget);
      expect(find.text('This month'), findsOneWidget);
      expect(find.text('Personal'), findsOneWidget);
      expect(find.text('Overview'), findsOneWidget);
      expect(find.text('Spaces'), findsOneWidget);
      expect(find.text('People'), findsOneWidget);
      expect(find.byType(NavigationBar), findsOneWidget);

      await drainAndDispose(tester);
    },
  );

  testWidgets('Switching tabs shows live Spaces and People views', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(CollectionsApp(preferencesRepository: prefs));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Spaces'));
    await tester.pumpAndSettle();

    expect(find.text('Spaces'), findsNWidgets(2));
    expect(find.text('Search spaces'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(SpaceSummaryTile),
        matching: find.text('Personal'),
      ),
      findsOneWidget,
    );

    await tester.tap(find.text('People'));
    await tester.pumpAndSettle();

    expect(find.text('People'), findsNWidgets(2));
    expect(find.text('No people yet'), findsOneWidget);
    expect(find.text('Add person'), findsOneWidget);

    await drainAndDispose(tester);
  });

  testWidgets(
    'Settings switches theme mode to dark and persists preference',
    (WidgetTester tester) async {
      await tester.pumpWidget(CollectionsApp(preferencesRepository: prefs));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Settings'));
      await tester.pumpAndSettle();

      expect(find.byType(SettingsPage), findsOneWidget);
      expect(find.text('Appearance'), findsOneWidget);

      await tester.tap(find.text('Dark'));
      await tester.pumpAndSettle();

      expect(prefs.getThemeMode(), ThemeMode.dark);
      final materialApp = tester.widget<MaterialApp>(find.byType(MaterialApp));
      expect(materialApp.themeMode, ThemeMode.dark);

      await drainAndDispose(tester);
    },
  );

  testWidgets(
    'CollectionsApp renders ErrorRecoveryView on initError and invokes retry',
    (WidgetTester tester) async {
      var retried = false;

      await tester.pumpWidget(
        CollectionsApp(
          initError: Exception('disk full'),
          onRetryInit: () => retried = true,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Could not open storage'), findsOneWidget);
      expect(find.textContaining('disk full'), findsOneWidget);

      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();

      expect(retried, isTrue);

      await drainAndDispose(tester);
    },
  );

  testWidgets(
    'Settings navigates to BackupRestorePage and TrashPage via AppRouter',
    (WidgetTester tester) async {
      await tester.pumpWidget(CollectionsApp(preferencesRepository: prefs));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Settings'));
      await tester.pumpAndSettle();
      expect(find.byType(SettingsPage), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('Backup and restore'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('Backup and restore'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(BackupRestorePage), findsOneWidget);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(SettingsPage), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('Trash'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('Trash'));
      await tester.pumpAndSettle();
      expect(find.byType(TrashPage), findsOneWidget);

      await drainAndDispose(tester);
    },
  );

  test('GetIt reset invokes AppDatabase dispose callback', () async {
    await sl.reset();

    var disposed = false;
    final disposableDb = AppDatabase(NativeDatabase.memory());
    sl.registerLazySingleton<AppDatabase>(
      () => disposableDb,
      dispose: (database) async {
        disposed = true;
        await database.close();
      },
    );

    // Materialize the lazy singleton before resetting.
    final row = await sl<AppDatabase>().customSelect('SELECT 1 AS ok').getSingle();
    expect(row.read<int>('ok'), 1);

    await sl.reset();
    expect(disposed, isTrue);
  });
}
