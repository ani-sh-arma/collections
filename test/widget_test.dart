import 'package:collections/constants/app_constants.dart';
import 'package:collections/constants/theme.dart';
import 'package:collections/core/database/database.dart';
import 'package:collections/core/database/drift_device_identity_provider.dart';
import 'package:collections/core/database/drift_sync_outbox_writer.dart';
import 'package:collections/core/di/service_locator.dart';
import 'package:collections/core/repositories/drift_event_repository.dart';
import 'package:collections/core/repositories/event_repository.dart';
import 'package:collections/core/sync/device_identity_provider.dart';
import 'package:collections/core/sync/sync_outbox_writer.dart';
import 'package:collections/features/events/cubit/events_cubit.dart';
import 'package:collections/features/events/pages/events_page.dart';
import 'package:collections/features/import_export/cubit/import_export_cubit.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/sqlite_test_helper.dart';

void main() {
  ensureTestSqliteLoaded();

  late AppDatabase db;

  setUp(() async {
    await sl.reset();
    db = AppDatabase(NativeDatabase.memory());

    sl.registerLazySingleton<AppDatabase>(() => db);
    sl.registerLazySingleton<DeviceIdentityProvider>(
      () => DriftDeviceIdentityProvider(db),
    );
    sl.registerLazySingleton<SyncOutboxWriter>(
      () => DriftSyncOutboxWriter(db),
    );
    sl.registerLazySingleton<EventRepository>(
      () => DriftEventRepository(
        db,
        outbox: sl<SyncOutboxWriter>(),
        deviceId: sl<DeviceIdentityProvider>(),
      ),
    );
    sl.registerFactory<EventsCubit>(
      () => EventsCubit(repository: sl<EventRepository>()),
    );
    sl.registerFactory<ImportExportCubit>(
      () => ImportExportCubit(repository: sl<EventRepository>()),
    );
  });

  tearDown(() async {
    await sl.reset();
    await db.close();
  });

  testWidgets('EventsPage renders empty state when database has no events', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: const EventsPage(),
      ),
    );

    await tester.pumpAndSettle();

    expect(find.text(AppConstants.appName), findsOneWidget);
    expect(find.text('No Events Yet'), findsOneWidget);
    expect(find.text('Create First Event'), findsOneWidget);
    expect(find.text('New Event'), findsOneWidget);
  });
}
