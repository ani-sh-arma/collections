import 'package:collections/app/theme_cubit.dart';
import 'package:collections/core/database/database.dart';
import 'package:collections/core/database/drift_device_identity_provider.dart';
import 'package:collections/core/database/seed.dart'
    show defaultPersonalSpaceId;
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/repositories/drift/drift_category_repository.dart';
import 'package:collections/core/repositories/drift/drift_person_repository.dart';
import 'package:collections/core/repositories/drift/drift_space_repository.dart';
import 'package:collections/core/repositories/drift/drift_transaction_repository.dart';
import 'package:collections/core/repositories/repositories.dart';
import 'package:collections/core/sync/sync.dart';
import 'package:collections/design/design.dart';
import 'package:collections/features/settings/settings.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/sqlite_test_helper.dart';

void main() {
  ensureTestSqliteLoaded();

  late AppDatabase db;
  late InMemoryPreferencesRepository prefs;
  late ThemeCubit themeCubit;
  late PersonRepository personRepo;
  late CategoryRepository categoryRepo;
  late SpaceRepository spaceRepo;
  late TransactionRepository transactionRepo;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    prefs = InMemoryPreferencesRepository(
      themeMode: ThemeMode.system,
      defaultCurrencyCode: 'INR',
      trimZeroDecimals: true,
    );
    themeCubit = ThemeCubit(prefs);

    final deviceId = DriftDeviceIdentityProvider(db);
    const outbox = NoOpSyncOutboxWriter();

    personRepo = DriftPersonRepository(db, outbox, deviceId);
    categoryRepo = DriftCategoryRepository(db, outbox, deviceId);
    spaceRepo = DriftSpaceRepository(db, outbox, deviceId);
    transactionRepo = DriftTransactionRepository(db, outbox, deviceId);
  });

  tearDown(() async {
    await themeCubit.close();
    await db.close();
  });

  Future<void> pumpSettings(
    WidgetTester tester, {
    VoidCallback? onOpenBackupRestore,
    VoidCallback? onOpenTrash,
  }) async {
    await tester.pumpWidget(
      BlocProvider<ThemeCubit>.value(
        value: themeCubit,
        child: BlocBuilder<ThemeCubit, ThemeMode>(
          builder: (context, themeMode) {
            return MaterialApp(
              theme: AppTheme.light,
              darkTheme: AppTheme.dark,
              themeMode: themeMode,
              home: SettingsPage(
                preferencesRepository: prefs,
                personRepository: personRepo,
                categoryRepository: categoryRepo,
                spaceRepository: spaceRepo,
                transactionRepository: transactionRepo,
                syncEngine: const NoOpSyncEngine(),
                onOpenBackupRestore: onOpenBackupRestore,
                onOpenTrash: onOpenTrash,
              ),
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> drainAndDispose(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 10));
  }

  testWidgets('switches theme mode to Dark and persists preference', (
    tester,
  ) async {
    await pumpSettings(tester);

    expect(find.text('Appearance'), findsOneWidget);
    expect(find.text('System'), findsOneWidget);
    expect(find.text('Light'), findsOneWidget);
    expect(find.text('Dark'), findsOneWidget);

    await tester.tap(find.text('Dark'));
    await tester.pumpAndSettle();

    expect(themeCubit.state, ThemeMode.dark);
    expect(prefs.getThemeMode(), ThemeMode.dark);
    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(app.themeMode, ThemeMode.dark);

    await drainAndDispose(tester);
  });

  testWidgets(
    'changes default currency to USD and toggles decimal trimming live',
    (tester) async {
      await pumpSettings(tester);

      expect(find.text('INR (₹)'), findsOneWidget);
      expect(find.text('Preview: ₹1,250'), findsOneWidget);

      await tester.tap(find.text('Default currency'));
      await tester.pumpAndSettle();

      await tester.tap(find.text(r'USD ($)'));
      await tester.pumpAndSettle();

      expect(prefs.getDefaultCurrencyCode(), 'USD');
      expect(find.text(r'USD ($)'), findsOneWidget);
      expect(find.text(r'Preview: $1,250'), findsOneWidget);

      await tester.tap(find.byType(SwitchListTile));
      await tester.pumpAndSettle();

      expect(prefs.getTrimZeroDecimals(), isFalse);
      expect(find.text(r'Preview: $1,250.00'), findsOneWidget);

      await drainAndDispose(tester);
    },
  );

  testWidgets('edits self profile and updates SettingsPage immediately', (
    tester,
  ) async {
    await pumpSettings(tester);

    expect(find.text('Add your UPI ID for settlements'), findsOneWidget);

    await tester.tap(find.text('Add your UPI ID for settlements'));
    await tester.pumpAndSettle();

    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'Anish Roy');
    await tester.enterText(fields.at(1), 'anish@okaxis');
    await tester.tap(find.text('Save profile'));
    await tester.pumpAndSettle();

    final self = await personRepo.getSelf();
    expect(self.name, 'Anish Roy');
    expect(self.upiId, 'anish@okaxis');

    expect(find.text('Anish Roy'), findsOneWidget);
    expect(find.text('anish@okaxis'), findsOneWidget);

    await drainAndDispose(tester);
  });

  testWidgets('updates Trash badge count reactively for spaces and transactions', (
    tester,
  ) async {
    await pumpSettings(tester);

    expect(find.byKey(const ValueKey('trash_count_badge')), findsNothing);

    final now = DateTime.now().millisecondsSinceEpoch;
    final space = await spaceRepo.createSpace(
      Space(
        id: '',
        title: 'Weekend Trip',
        description: '',
        kind: SpaceKind.split,
        currencyCode: 'INR',
        iconKey: 'flight',
        colorKey: 'cobalt',
        dateMs: now,
        enabledModules: SpaceKind.split.defaultModules,
        sync: SyncMetadata.initial(nowMs: now),
      ),
    );

    await spaceRepo.softDeleteSpace(space.id);
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('Trash'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    final badgeFinder = find.byKey(const ValueKey('trash_count_badge'));
    expect(badgeFinder, findsOneWidget);
    expect(
      find.descendant(of: badgeFinder, matching: find.text('1')),
      findsOneWidget,
    );

    final tx = await transactionRepo.saveTransaction(
      transaction: LedgerTransaction(
        id: '',
        spaceId: defaultPersonalSpaceId,
        title: 'Coffee',
        type: TransactionType.expense,
        amountMinor: 25000,
        currencyCode: 'INR',
        splitMode: SplitMode.none,
        occurredAtMs: now,
        sync: SyncMetadata.initial(nowMs: now),
      ),
    );
    await transactionRepo.softDeleteTransaction(tx.transaction.id);
    await tester.pumpAndSettle();

    expect(
      find.descendant(of: badgeFinder, matching: find.text('2')),
      findsOneWidget,
    );

    await drainAndDispose(tester);
  });

  testWidgets(
    'opens CategoriesPage, creates a custom category, and deletes it',
    (tester) async {
      await pumpSettings(tester);

      await tester.scrollUntilVisible(
        find.text('Categories'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('Categories'));
      await tester.pumpAndSettle();

      expect(find.byType(CategoriesPage), findsOneWidget);
      expect(find.text('Default'), findsWidgets);

      await tester.tap(find.byTooltip('Add category'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'Subscriptions Test');
      await tester.tap(find.text('Add category'));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Subscriptions Test'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(find.text('Subscriptions Test'), findsOneWidget);
      var rows = await db.select(db.categories).get();
      expect(
        rows.any((c) => c.name == 'Subscriptions Test' && c.deletedAt == null),
        isTrue,
      );

      final customRow = find.ancestor(
        of: find.text('Subscriptions Test'),
        matching: find.byType(InkWell),
      );
      await tester.tap(
        find.descendant(
          of: customRow,
          matching: find.byTooltip('Delete category'),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();

      expect(find.text('Subscriptions Test'), findsNothing);
      rows = await db.select(db.categories).get();
      expect(
        rows.any((c) => c.name == 'Subscriptions Test' && c.deletedAt == null),
        isFalse,
      );

      await drainAndDispose(tester);
    },
  );
}
