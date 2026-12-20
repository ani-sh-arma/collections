import 'dart:developer';

import 'package:get_it/get_it.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../database/database.dart';
import '../database/drift_device_identity_provider.dart';
import '../repositories/backup_repository.dart';
import '../repositories/budget_repository.dart';
import '../repositories/category_repository.dart';
import '../repositories/drift/drift_backup_repository.dart';
import '../repositories/drift/drift_budget_repository.dart';
import '../repositories/drift/drift_category_repository.dart';
import '../repositories/drift/drift_person_repository.dart';
import '../repositories/drift/drift_plan_repository.dart';
import '../repositories/drift/drift_settlement_repository.dart';
import '../repositories/drift/drift_sheet_repository.dart';
import '../repositories/drift/drift_space_repository.dart';
import '../repositories/drift/drift_transaction_repository.dart';
import '../repositories/person_repository.dart';
import '../repositories/plan_repository.dart';
import '../repositories/preferences_repository.dart';
import '../repositories/settlement_repository.dart';
import '../repositories/shared_preferences_repository.dart';
import '../repositories/sheet_repository.dart';
import '../repositories/space_repository.dart';
import '../repositories/transaction_repository.dart';
import '../sync/sync.dart';

final GetIt sl = GetIt.instance;

Future<void> setupServiceLocator() async {
  try {
    // Preferences
    if (!sl.isRegistered<PreferencesRepository>()) {
      final prefs = await SharedPreferences.getInstance();
      sl.registerLazySingleton<PreferencesRepository>(
        () => SharedPreferencesRepository(prefs),
      );
    }

    // Database
    sl.registerLazySingleton<AppDatabase>(
      () => AppDatabase(),
      dispose: (db) => db.close(),
    );

    // Sync & device identity
    sl.registerLazySingleton<DeviceIdentityProvider>(
      () => DriftDeviceIdentityProvider(sl<AppDatabase>()),
    );
    sl.registerLazySingleton<SyncOutboxWriter>(
      () => const NoOpSyncOutboxWriter(),
    );
    sl.registerLazySingleton<ConflictResolver>(
      () => const LastWriteWinsResolver(),
    );
    sl.registerLazySingleton<SyncEngine>(() => const NoOpSyncEngine());

    // v2 Repositories
    sl.registerLazySingleton<SpaceRepository>(
      () => DriftSpaceRepository(
        sl<AppDatabase>(),
        sl<SyncOutboxWriter>(),
        sl<DeviceIdentityProvider>(),
      ),
    );
    sl.registerLazySingleton<PersonRepository>(
      () => DriftPersonRepository(
        sl<AppDatabase>(),
        sl<SyncOutboxWriter>(),
        sl<DeviceIdentityProvider>(),
      ),
    );
    sl.registerLazySingleton<CategoryRepository>(
      () => DriftCategoryRepository(
        sl<AppDatabase>(),
        sl<SyncOutboxWriter>(),
        sl<DeviceIdentityProvider>(),
      ),
    );
    sl.registerLazySingleton<TransactionRepository>(
      () => DriftTransactionRepository(
        sl<AppDatabase>(),
        sl<SyncOutboxWriter>(),
        sl<DeviceIdentityProvider>(),
      ),
    );
    sl.registerLazySingleton<SettlementRepository>(
      () => DriftSettlementRepository(
        sl<AppDatabase>(),
        sl<SyncOutboxWriter>(),
        sl<DeviceIdentityProvider>(),
      ),
    );
    sl.registerLazySingleton<PlanRepository>(
      () => DriftPlanRepository(
        sl<AppDatabase>(),
        sl<SyncOutboxWriter>(),
        sl<DeviceIdentityProvider>(),
      ),
    );
    sl.registerLazySingleton<BudgetRepository>(
      () => DriftBudgetRepository(
        sl<AppDatabase>(),
        sl<SyncOutboxWriter>(),
        sl<DeviceIdentityProvider>(),
      ),
    );
    sl.registerLazySingleton<SheetRepository>(
      () => DriftSheetRepository(
        sl<AppDatabase>(),
        sl<SyncOutboxWriter>(),
        sl<DeviceIdentityProvider>(),
      ),
    );

    sl.registerLazySingleton<BackupRepository>(
      () => DriftBackupRepository(
        sl<AppDatabase>(),
        sl<DeviceIdentityProvider>(),
        conflictResolver: sl<ConflictResolver>(),
        outboxWriter: sl<SyncOutboxWriter>(),
      ),
    );

    // Eagerly open and verify the database so startup errors trigger recovery.
    await sl<AppDatabase>().customSelect('SELECT 1').getSingle();
  } catch (e) {
    log('Error setting up service locator: $e');
    await sl.reset();
    rethrow;
  }
}

Future<void> resetServiceLocator() async {
  await sl.reset();
  await setupServiceLocator();
}
