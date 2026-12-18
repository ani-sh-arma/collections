import 'dart:developer';

import 'package:get_it/get_it.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app/theme_cubit.dart';
import '../../features/event_detail/cubit/event_detail_cubit.dart';
import '../../features/events/cubit/events_cubit.dart';
import '../../features/import_export/cubit/import_export_cubit.dart';
import '../database/database.dart';
import '../database/drift_device_identity_provider.dart';
import '../repositories/budget_repository.dart';
import '../repositories/category_repository.dart';
import '../repositories/drift/drift_budget_repository.dart';
import '../repositories/drift/drift_category_repository.dart';
import '../repositories/drift/drift_person_repository.dart';
import '../repositories/drift/drift_plan_repository.dart';
import '../repositories/drift/drift_settlement_repository.dart';
import '../repositories/drift/drift_sheet_repository.dart';
import '../repositories/drift/drift_space_repository.dart';
import '../repositories/drift/drift_transaction_repository.dart';
import '../repositories/drift_event_repository.dart';
import '../repositories/event_repository.dart';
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
    // Preferences & app theme
    if (!sl.isRegistered<PreferencesRepository>()) {
      final prefs = await SharedPreferences.getInstance();
      sl.registerLazySingleton<PreferencesRepository>(
        () => SharedPreferencesRepository(prefs),
      );
    }
    sl.registerFactory<ThemeCubit>(
      () => ThemeCubit(sl<PreferencesRepository>()),
    );

    // Database
    sl.registerLazySingleton<AppDatabase>(() => AppDatabase());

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

    // Legacy v1 compatibility repository & cubits
    sl.registerLazySingleton<EventRepository>(
      () => DriftEventRepository(
        sl<AppDatabase>(),
        outbox: sl<SyncOutboxWriter>(),
        deviceId: sl<DeviceIdentityProvider>(),
      ),
    );

    sl.registerFactory<EventsCubit>(
      () => EventsCubit(repository: sl<EventRepository>()),
    );

    sl.registerFactory<EventDetailCubit>(
      () => EventDetailCubit(repository: sl<EventRepository>()),
    );

    sl.registerFactory<ImportExportCubit>(
      () => ImportExportCubit(repository: sl<EventRepository>()),
    );
  } catch (e) {
    log('Error setting up service locator: $e');
    rethrow;
  }
}

Future<void> resetServiceLocator() async {
  await sl.reset();
  await setupServiceLocator();
}
