import 'package:collections/app/app.dart';
import 'package:collections/core/database/database.dart';
import 'package:collections/core/database/drift_device_identity_provider.dart';
import 'package:collections/core/database/seed.dart' as seed;
import 'package:collections/core/di/service_locator.dart';
import 'package:collections/core/models/v2_models.dart';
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
import 'package:collections/features/common/self_display_name.dart';
import 'package:collections/features/onboarding/name_setup_sheet.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/sqlite_test_helper.dart';

Person _person(String id, String name, {bool isSelf = false}) => Person(
  id: id,
  name: name,
  isSelf: isSelf,
  avatarColorKey: 'cobalt',
  sync: SyncMetadata.initial(nowMs: 1000),
);

void main() {
  ensureTestSqliteLoaded();

  group('self_display_name helpers', () {
    test('isDefaultSelfName detects null, blank, and You case-insensitively', () {
      expect(isDefaultSelfName(null), isTrue);
      expect(isDefaultSelfName(''), isTrue);
      expect(isDefaultSelfName('   '), isTrue);
      expect(isDefaultSelfName('You'), isTrue);
      expect(isDefaultSelfName('  you  '), isTrue);
      expect(isDefaultSelfName('YOU'), isTrue);
      expect(isDefaultSelfName('Anish'), isFalse);
      expect(isDefaultSelfName('  Priya  '), isFalse);
    });

    test('resolveSelfDisplayName trims valid names and falls back cleanly', () {
      expect(resolveSelfDisplayName(null), 'You');
      expect(resolveSelfDisplayName(null, fallback: 'Me'), 'Me');
      expect(resolveSelfDisplayName(_person('p1', '   ', isSelf: true)), 'You');
      expect(
        resolveSelfDisplayName(_person('p1', '  Anish  ', isSelf: true)),
        'Anish',
      );
    });

    test('resolvePersonDisplayName resolves map, fallback, and defaults', () {
      final self = _person(seed.selfPersonId, '  Anish  ', isSelf: true);
      final priya = _person('p_priya', '  Priya  ');
      final peopleById = {self.id: self, priya.id: priya};

      expect(
        resolvePersonDisplayName(seed.selfPersonId, peopleById: peopleById),
        'Anish',
      );
      expect(
        resolvePersonDisplayName('p_priya', peopleById: peopleById),
        'Priya',
      );
      expect(
        resolvePersonDisplayName(
          'p_rohan',
          peopleById: peopleById,
          fallbackPerson: _person('p_rohan', '  Rohan  '),
        ),
        'Rohan',
      );
      expect(
        resolvePersonDisplayName(
          'p_other',
          peopleById: peopleById,
          fallbackPerson: _person('p_rohan', 'Rohan'),
        ),
        'Member',
      );
      expect(
        resolvePersonDisplayName(seed.selfPersonId, peopleById: const {}),
        'You',
      );
      expect(
        resolvePersonDisplayName(
          'custom_self',
          peopleById: const {},
          selfPersonId: 'custom_self',
        ),
        'You',
      );
      expect(
        resolvePersonDisplayName(
          'p_unknown',
          peopleById: {'p_unknown': _person('p_unknown', '   ')},
          fallbackPerson: _person('p_unknown', 'Fallback Name'),
        ),
        'Fallback Name',
      );
    });

    test('grammar-aware labels adapt between default You and real name', () {
      for (final defaultName in <String?>[null, '', '   ', 'You', ' you ']) {
        expect(selfPaidLabel(defaultName), 'You paid');
        expect(selfShareLabel(defaultName), 'Your share');
        expect(selfExpensesTitle(defaultName), 'Your expenses');
        expect(selfOwedSummaryLabel(defaultName), "You're owed");
        expect(selfOweSummaryLabel(defaultName), 'You owe');
        expect(owesSelfLabel(defaultName), 'Owes you');
        expect(
          selfOwesOtherLabel(defaultName, 'Priya', '₹250'),
          'You owe Priya ₹250',
        );
        expect(
          otherOwesSelfLabel(defaultName, 'Priya', '₹250'),
          'Priya owes you ₹250',
        );
      }

      expect(selfPaidLabel('  Anish  '), 'Anish paid');
      expect(selfShareLabel('  Anish  '), "Anish's share");
      expect(selfExpensesTitle('  Anish  '), "Anish's expenses");
      expect(selfOwedSummaryLabel('  Anish  '), 'Owed to Anish');
      expect(selfOweSummaryLabel('  Anish  '), 'Anish owes');
      expect(owesSelfLabel('  Anish  '), 'Owes Anish');
      expect(
        selfOwesOtherLabel('  Anish  ', 'Priya', '₹250'),
        'Anish owes Priya ₹250',
      );
      expect(
        otherOwesSelfLabel('  Anish  ', 'Priya', '₹250'),
        'Priya owes Anish ₹250',
      );
    });
  });

  group('NameSetupSheet onboarding in AppShell', () {
    late AppDatabase db;
    late InMemoryPreferencesRepository prefs;
    late PersonRepository personRepo;

    setUp(() async {
      await sl.reset();

      db = AppDatabase(NativeDatabase.memory());
      prefs = InMemoryPreferencesRepository(
        themeMode: ThemeMode.system,
        hasCompletedNameSetup: false,
      );
      final deviceId = DriftDeviceIdentityProvider(db);
      const outbox = NoOpSyncOutboxWriter();
      personRepo = DriftPersonRepository(db, outbox, deviceId);

      sl.registerSingleton<PreferencesRepository>(prefs);
      sl.registerSingleton<AppDatabase>(db);
      sl.registerSingleton<DeviceIdentityProvider>(deviceId);
      sl.registerSingleton<SyncOutboxWriter>(outbox);
      sl.registerSingleton<SpaceRepository>(
        DriftSpaceRepository(db, outbox, deviceId),
      );
      sl.registerSingleton<PersonRepository>(personRepo);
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
      'first launch opens NameSetupSheet, validates blank, and saves name',
      (WidgetTester tester) async {
        await tester.pumpWidget(CollectionsApp(preferencesRepository: prefs));
        await tester.pumpAndSettle();

        expect(find.byType(NameSetupSheet), findsOneWidget);
        expect(find.text('Welcome to Collections'), findsOneWidget);

        await tester.tap(find.byKey(const Key('name_setup_continue_button')));
        await tester.pumpAndSettle();
        expect(find.text('Enter your name'), findsOneWidget);
        expect(prefs.getHasCompletedNameSetup(), isFalse);

        await tester.enterText(
          find.byKey(const Key('name_setup_name_field')),
          'Anish',
        );
        await tester.enterText(
          find.byKey(const Key('name_setup_upi_field')),
          'anish@okaxis',
        );
        await tester.tap(find.byKey(const Key('name_setup_continue_button')));
        await tester.pumpAndSettle();

        expect(find.byType(NameSetupSheet), findsNothing);
        final updatedSelf = await personRepo.getSelf();
        expect(updatedSelf.name, 'Anish');
        expect(updatedSelf.upiId, 'anish@okaxis');
        expect(prefs.getHasCompletedNameSetup(), isTrue);

        await drainAndDispose(tester);
      },
    );

    testWidgets(
      'existing user with customized name skips sheet and marks setup complete',
      (WidgetTester tester) async {
        final self = await personRepo.getSelf();
        await personRepo.updatePerson(self.copyWith(name: 'Priya'));

        await tester.pumpWidget(CollectionsApp(preferencesRepository: prefs));
        await tester.pumpAndSettle();

        expect(find.byType(NameSetupSheet), findsNothing);
        expect(prefs.getHasCompletedNameSetup(), isTrue);
        expect((await personRepo.getSelf()).name, 'Priya');

        await drainAndDispose(tester);
      },
    );

    testWidgets(
      'tapping Skip for now dismisses sheet, keeps You, and marks complete',
      (WidgetTester tester) async {
        await tester.pumpWidget(CollectionsApp(preferencesRepository: prefs));
        await tester.pumpAndSettle();

        expect(find.byType(NameSetupSheet), findsOneWidget);

        await tester.tap(find.byKey(const Key('name_setup_skip_button')));
        await tester.pumpAndSettle();

        expect(find.byType(NameSetupSheet), findsNothing);
        expect((await personRepo.getSelf()).name, 'You');
        expect(prefs.getHasCompletedNameSetup(), isTrue);

        await drainAndDispose(tester);
      },
    );
  });
}
