import 'package:collections/core/database/database.dart';
import 'package:collections/core/database/drift_device_identity_provider.dart';
import 'package:collections/core/database/drift_sync_outbox_writer.dart';
import 'package:collections/core/database/seed.dart';
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/repositories/drift/drift_person_repository.dart';
import 'package:collections/core/repositories/drift/drift_sheet_repository.dart';
import 'package:collections/core/repositories/drift/drift_space_repository.dart';
import 'package:collections/core/repositories/drift/drift_transaction_repository.dart';
import 'package:collections/core/repositories/preferences_repository.dart';
import 'package:collections/core/sync/sync_types.dart';
import 'package:collections/design/design.dart';
import 'package:collections/features/common/enum_labels.dart';
import 'package:collections/features/spaces/spaces.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/sqlite_test_helper.dart';

void main() {
  ensureTestSqliteLoaded();

  late AppDatabase db;
  late DriftSpaceRepository spaceRepo;
  late DriftPersonRepository personRepo;
  late DriftSheetRepository sheetRepo;
  late InMemoryPreferencesRepository prefsRepo;

  final baseSync = SyncMetadata.initial(nowMs: 1700000000000);

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    final outbox = DriftSyncOutboxWriter(db);
    final deviceId = DriftDeviceIdentityProvider(db);
    spaceRepo = DriftSpaceRepository(db, outbox, deviceId);
    personRepo = DriftPersonRepository(db, outbox, deviceId);
    sheetRepo = DriftSheetRepository(db, outbox, deviceId);
    prefsRepo = InMemoryPreferencesRepository(defaultCurrencyCode: 'INR');

    // Ensure onCreate + initial seed run (creates self person + default personal space).
    await personRepo.getSelf();
  });

  tearDown(() async {
    await db.close();
  });

  Future<Space> seedSpace({
    required String id,
    required String title,
    String description = '',
    required SpaceKind kind,
    String currencyCode = 'INR',
    bool isArchived = false,
  }) async {
    final created = await spaceRepo.createSpace(
      Space(
        id: id,
        title: title,
        description: description,
        kind: kind,
        currencyCode: currencyCode,
        iconKey: kind.defaultIconKey,
        colorKey: 'cobalt',
        dateMs: 1700000000000,
        sync: baseSync,
      ),
    );
    if (isArchived) {
      await spaceRepo.setArchived(created.id, true);
      return (await spaceRepo.getSpaceById(created.id))!;
    }
    return created;
  }

  Widget wrap(Widget child) {
    return MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(body: child),
    );
  }

  Future<void> pumpUntilFound(
    WidgetTester tester,
    Finder finder, {
    int maxTicks = 20,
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

  group('SpacesCubit', () {
    test('supports pin, lock, archive toggle, soft-delete, and undo restore',
        () async {
      final split = await seedSpace(
        id: 'space-goa',
        title: 'Goa trip',
        description: 'Beach weekend',
        kind: SpaceKind.split,
      );

      final cubit = SpacesCubit(spaceRepo);
      addTearDown(cubit.close);

      await expectLater(
        cubit.stream,
        emitsThrough(
          predicate<SpacesState>(
            (s) =>
                s.status == SpacesStatus.ready &&
                s.summaries.any((x) => x.space.id == split.id),
          ),
        ),
      );

      // Pin
      await cubit.togglePin(split);
      await expectLater(
        cubit.stream,
        emitsThrough(
          predicate<SpacesState>(
            (s) => s.summaries
                .firstWhere((x) => x.space.id == split.id)
                .space
                .isPinned,
          ),
        ),
      );

      // Lock
      await cubit.toggleLock(split);
      await expectLater(
        cubit.stream,
        emitsThrough(
          predicate<SpacesState>(
            (s) => s.summaries
                .firstWhere((x) => x.space.id == split.id)
                .space
                .isLocked,
          ),
        ),
      );

      // Archive hides it by default; toggleShowArchived brings it back without blanking.
      await cubit.toggleArchive(split);
      await expectLater(
        cubit.stream,
        emitsThrough(
          predicate<SpacesState>(
            (s) => !s.summaries.any((x) => x.space.id == split.id),
          ),
        ),
      );

      final observedStates = <SpacesState>[];
      final obsSub = cubit.stream.listen(observedStates.add);
      addTearDown(obsSub.cancel);

      cubit.toggleShowArchived();
      await expectLater(
        cubit.stream,
        emitsThrough(
          predicate<SpacesState>(
            (s) =>
                s.showArchived &&
                s.summaries.any((x) => x.space.id == split.id),
          ),
        ),
      );
      expect(
        observedStates.every((s) => s.summaries.isNotEmpty),
        isTrue,
        reason: 'Refreshing archived filter must not clear summaries.',
      );

      // Unlock then soft-delete and restore.
      final lockedSplit = (await spaceRepo.getSpaceById(split.id))!;
      await cubit.toggleLock(lockedSplit);
      await cubit.softDelete(split.id);
      await expectLater(
        cubit.stream,
        emitsThrough(
          predicate<SpacesState>(
            (s) => !s.summaries.any((x) => x.space.id == split.id),
          ),
        ),
      );

      await cubit.restore(split.id);
      await expectLater(
        cubit.stream,
        emitsThrough(
          predicate<SpacesState>(
            (s) => s.summaries.any((x) => x.space.id == split.id),
          ),
        ),
      );
    });
  });

  group('SpacesTab', () {
    testWidgets('filters spaces by kind chip, archived toggle, and search query',
        (tester) async {
      await seedSpace(
        id: 'sp-split',
        title: 'Goa trip',
        description: 'Beach villa and cabs',
        kind: SpaceKind.split,
      );
      await seedSpace(
        id: 'sp-collection',
        title: 'Durga Puja',
        description: 'Building chanda pool',
        kind: SpaceKind.collection,
      );
      await seedSpace(
        id: 'sp-plan',
        title: 'Wedding budget',
        description: 'Venue and catering',
        kind: SpaceKind.plan,
      );
      await seedSpace(
        id: 'sp-archived',
        title: 'Old Flat',
        description: 'Previous lease',
        kind: SpaceKind.split,
        isArchived: true,
      );

      String? openedId;
      await tester.pumpWidget(
        wrap(
          SpacesTab(
            spaceRepository: spaceRepo,
            onOpenSpace: (id) => openedId = id,
          ),
        ),
      );

      await pumpUntilFound(tester, find.text('Goa trip'));

      expect(find.text('Goa trip'), findsOneWidget);
      expect(find.text('Durga Puja'), findsOneWidget);
      expect(find.text('Wedding budget'), findsOneWidget);
      expect(find.text('Old Flat'), findsNothing);

      // Kind filter: Collections
      await tester.tap(find.widgetWithText(FilterChip, 'Collections'));
      await tester.pumpAndSettle();
      expect(find.text('Durga Puja'), findsOneWidget);
      expect(find.text('Goa trip'), findsNothing);
      expect(find.text('Wedding budget'), findsNothing);

      // Back to All
      await tester.tap(find.widgetWithText(FilterChip, 'All'));
      await tester.pumpAndSettle();
      expect(find.text('Goa trip'), findsOneWidget);
      expect(find.text('Durga Puja'), findsOneWidget);

      // Search matches description case-insensitively
      await tester.enterText(find.byType(TextField), 'catering');
      await tester.pumpAndSettle();
      expect(find.text('Wedding budget'), findsOneWidget);
      expect(find.text('Goa trip'), findsNothing);

      // Clear search button restores list
      await tester.tap(find.byTooltip('Clear search'));
      await tester.pumpAndSettle();
      expect(find.text('Goa trip'), findsOneWidget);

      // Toggle Archived chip shows archived space
      final archivedChip = find.widgetWithText(FilterChip, 'Archived');
      await tester.ensureVisible(archivedChip);
      await tester.tap(archivedChip);
      await pumpUntilFound(tester, find.text('Old Flat'));
      expect(find.text('Old Flat'), findsOneWidget);

      // Tapping a row invokes onOpenSpace with its id
      await tester.tap(find.text('Goa trip'));
      await tester.pump();
      expect(openedId, 'sp-split');

      await disposeWidgetTree(tester);
    });

    testWidgets('long-press soft-deletes space and Undo restores it',
        (tester) async {
      await seedSpace(
        id: 'sp-temp',
        title: 'Dinner night',
        kind: SpaceKind.split,
      );

      await tester.pumpWidget(
        wrap(SpacesTab(spaceRepository: spaceRepo)),
      );
      await pumpUntilFound(tester, find.text('Dinner night'));

      await tester.longPress(find.text('Dinner night'));
      await tester.pumpAndSettle();

      expect(find.text('Move to Trash'), findsOneWidget);
      await tester.tap(find.text('Move to Trash'));
      await tester.pumpAndSettle();

      // Cancelling the confirmation dialog keeps the space.
      expect(find.text('Move "Dinner night" to Trash?'), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();

      final kept =
          await tester.runAsync(() => spaceRepo.getSpaceById('sp-temp'));
      expect(kept, isNotNull);

      // Re-open actions and confirm Move to Trash.
      await tester.longPress(find.text('Dinner night'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Move to Trash'));
      await tester.pumpAndSettle();
      expect(find.text('Move "Dinner night" to Trash?'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Move to Trash'));
      await tester.pumpAndSettle();

      expect(find.text('Moved "Dinner night" to Trash'), findsOneWidget);
      expect(find.text('Undo'), findsOneWidget);

      final deleted =
          await tester.runAsync(() => spaceRepo.getSpaceById('sp-temp'));
      expect(deleted, isNull);

      await tester.tap(find.text('Undo'));
      await pumpUntilFound(tester, find.text('Dinner night'));

      final restored =
          await tester.runAsync(() => spaceRepo.getSpaceById('sp-temp'));
      expect(restored, isNotNull);

      await disposeWidgetTree(tester);
    });

    testWidgets('shows Clear filters CTA on 0-result search and clears filters',
        (tester) async {
      await seedSpace(
        id: 'sp-alpha',
        title: 'Alpha trip',
        kind: SpaceKind.split,
      );

      await tester.pumpWidget(
        wrap(SpacesTab(spaceRepository: spaceRepo)),
      );
      await pumpUntilFound(tester, find.text('Alpha trip'));

      await tester.tap(find.widgetWithText(FilterChip, 'Collections'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'no-match-xyz');
      await tester.pumpAndSettle();

      expect(find.text('No matching spaces'), findsOneWidget);
      expect(find.text('Clear filters'), findsOneWidget);
      expect(find.text('Create space'), findsNothing);

      await tester.tap(find.text('Clear filters'));
      await tester.pumpAndSettle();

      expect(find.text('Alpha trip'), findsOneWidget);

      await disposeWidgetTree(tester);
    });
  });

  group('CreateSpaceSheet', () {
    testWidgets(
        'creates collection space and initializes default sheet columns and rows',
        (tester) async {
      await personRepo.createPerson(
        Person(
          id: 'person-ananya',
          name: 'Ananya',
          sync: baseSync,
        ),
      );

      Space? savedSpace;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: FilledButton(
                  onPressed: () async {
                    savedSpace = await showCreateSpaceSheet(
                      context,
                      spaceRepository: spaceRepo,
                      personRepository: personRepo,
                      sheetRepository: sheetRepo,
                      preferencesRepository: prefsRepo,
                    );
                  },
                  child: const Text('Open sheet'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open sheet'));
      await tester.pumpAndSettle();

      // Choose Collection preset
      await tester.tap(find.text('Collection'));
      await tester.pumpAndSettle();

      // Fill title & target amounts
      final titleField = find.widgetWithText(TextField, 'Name');
      await tester.ensureVisible(titleField);
      await tester.enterText(titleField, 'Diwali Pool');

      final targetField = find.widgetWithText(TextField, 'Target amount');
      await tester.ensureVisible(targetField);
      await tester.enterText(targetField, '500 * 10');

      final perMemberField =
          find.widgetWithText(TextField, 'Per-member target');
      await tester.ensureVisible(perMemberField);
      await tester.enterText(perMemberField, '500');

      // Select Ananya as member (wait for watchPeople stream to emit).
      await pumpUntilFound(tester, find.widgetWithText(FilterChip, 'Ananya'));
      expect(find.widgetWithText(FilterChip, 'You'), findsOneWidget);
      await tester.ensureVisible(find.widgetWithText(FilterChip, 'Ananya'));
      await tester.tap(find.widgetWithText(FilterChip, 'Ananya'));
      await tester.pumpAndSettle();

      // Save
      final saveButton = find.widgetWithText(FilledButton, 'Create space');
      await tester.ensureVisible(saveButton);
      await tester.tap(saveButton);
      await tester.pumpAndSettle();

      expect(savedSpace, isNotNull);
      expect(savedSpace!.title, 'Diwali Pool');
      expect(savedSpace!.kind, SpaceKind.collection);
      expect(savedSpace!.enabledModules, contains(SpaceModule.sheet));
      expect(savedSpace!.targetMinor, 500000);
      expect(savedSpace!.perMemberTargetMinor, 50000);

      final sheetData =
          await tester.runAsync(() => sheetRepo.watchSheet(savedSpace!.id).first);
      expect(sheetData!.columns, isNotEmpty);
      expect(sheetData.rows.length, 5);

      final members = await tester
          .runAsync(() => spaceRepo.watchSpaceMembers(savedSpace!.id).first);
      expect(members!.map((p) => p.name), containsAll(['You', 'Ananya']));

      await disposeWidgetTree(tester);
    });

    testWidgets('shows inline error when editing a locked space',
        (tester) async {
      final locked = await seedSpace(
        id: 'sp-locked',
        title: 'Locked trip',
        kind: SpaceKind.split,
      );
      await spaceRepo.setLocked(locked.id, true);
      final reloaded = (await spaceRepo.getSpaceById(locked.id))!;

      await tester.pumpWidget(
        wrap(
          CreateSpaceSheet(
            existing: reloaded,
            spaceRepository: spaceRepo,
            personRepository: personRepo,
            sheetRepository: sheetRepo,
            preferencesRepository: prefsRepo,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final titleField = find.widgetWithText(TextField, 'Name');
      await tester.enterText(titleField, 'Renamed trip');

      final saveButton = find.widgetWithText(FilledButton, 'Save changes');
      await tester.ensureVisible(saveButton);
      await tester.tap(saveButton);
      await tester.pumpAndSettle();

      expect(
        find.text('This space is locked. Unlock it to save changes.'),
        findsOneWidget,
      );

      await disposeWidgetTree(tester);
    });

    testWidgets('locks currency on populated space and kind on default Personal space',
        (tester) async {
      final outbox = DriftSyncOutboxWriter(db);
      final deviceId = DriftDeviceIdentityProvider(db);
      final txRepo = DriftTransactionRepository(db, outbox, deviceId);

      final personal = (await spaceRepo.getSpaceById(defaultPersonalSpaceId))!;
      await txRepo.saveTransaction(
        transaction: LedgerTransaction(
          id: 'tx-pop',
          spaceId: personal.id,
          title: 'Lunch',
          type: TransactionType.expense,
          amountMinor: 25000,
          splitMode: SplitMode.none,
          occurredAtMs: 1700000000000,
          sync: baseSync,
        ),
      );

      await tester.pumpWidget(
        wrap(
          CreateSpaceSheet(
            existing: personal,
            spaceRepository: spaceRepo,
            personRepository: personRepo,
            sheetRepository: sheetRepo,
            preferencesRepository: prefsRepo,
          ),
        ),
      );
      await pumpUntilFound(
        tester,
        find.text('Currency locked after amounts are recorded'),
      );

      expect(
        find.text('Default Personal space cannot change type'),
        findsOneWidget,
      );
      expect(
        find.text('Currency locked after amounts are recorded'),
        findsOneWidget,
      );

      final usdChip = tester.widget<ChoiceChip>(
        find.widgetWithText(ChoiceChip, 'USD'),
      );
      expect(usdChip.onSelected, isNull);

      await disposeWidgetTree(tester);
    });

    testWidgets('shows module descriptions and Recommended badges for space kind',
        (tester) async {
      await tester.pumpWidget(
        wrap(
          CreateSpaceSheet(
            spaceRepository: spaceRepo,
            personRepository: personRepo,
            sheetRepository: sheetRepo,
            preferencesRepository: prefsRepo,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(
        find.byKey(const Key('module_toggle_sheet')),
      );
      await tester.pumpAndSettle();

      // Default kind is Split -> Activity, Balances & Statements are Recommended (3 badges).
      expect(find.text('Recommended'), findsNWidgets(3));
      expect(find.text('Statements'), findsOneWidget);
      expect(
        find.text(
          'Visual per-member expense charts, balance math & shareable reports',
        ),
        findsOneWidget,
      );
      expect(
        find.text('Chanda & upfront pool collection table (feeds Pool fund)'),
        findsOneWidget,
      );
      expect(
        find.text('Pre-trip/event checklist with estimates vs actual spend'),
        findsOneWidget,
      );

      await disposeWidgetTree(tester);
    });

    testWidgets(
        'enables Statements by default for Split and Plan and persists it',
        (tester) async {
      Space? savedSplit;
      Space? savedPlan;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: Builder(
              builder: (context) => Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  FilledButton(
                    onPressed: () async {
                      savedSplit = await showCreateSpaceSheet(
                        context,
                        spaceRepository: spaceRepo,
                        personRepository: personRepo,
                        sheetRepository: sheetRepo,
                        preferencesRepository: prefsRepo,
                      );
                    },
                    child: const Text('New split'),
                  ),
                  FilledButton(
                    onPressed: () async {
                      savedPlan = await showCreateSpaceSheet(
                        context,
                        spaceRepository: spaceRepo,
                        personRepository: personRepo,
                        sheetRepository: sheetRepo,
                        preferencesRepository: prefsRepo,
                      );
                    },
                    child: const Text('New plan'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      // 1. Default kind is Split: Statements toggle is ON with Recommended badge.
      await tester.tap(find.text('New split'));
      await tester.pumpAndSettle();

      final splitStatementsToggle =
          find.byKey(const Key('module_toggle_statements'));
      await tester.ensureVisible(splitStatementsToggle);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<Checkbox>(
              find.descendant(
                of: splitStatementsToggle,
                matching: find.byType(Checkbox),
              ),
            )
            .value,
        isTrue,
      );
      expect(
        find.descendant(
          of: splitStatementsToggle,
          matching: find.text('Recommended'),
        ),
        findsOneWidget,
      );
      expect(find.text('Recommended'), findsNWidgets(3));

      final splitTitle = find.widgetWithText(TextField, 'Name');
      await tester.ensureVisible(splitTitle);
      await tester.enterText(splitTitle, 'Weekend Trip');
      final splitSave = find.widgetWithText(FilledButton, 'Create space');
      await tester.ensureVisible(splitSave);
      await tester.tap(splitSave);
      await tester.pumpAndSettle();

      expect(savedSplit, isNotNull);
      expect(savedSplit!.kind, SpaceKind.split);
      expect(savedSplit!.enabledModules, contains(SpaceModule.statements));

      // 2. Switching to Plan: Statements toggle stays ON with Recommended badge.
      await tester.tap(find.text('New plan'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Plan').first);
      await tester.pumpAndSettle();

      final planStatementsToggle =
          find.byKey(const Key('module_toggle_statements'));
      await tester.ensureVisible(planStatementsToggle);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<Checkbox>(
              find.descendant(
                of: planStatementsToggle,
                matching: find.byType(Checkbox),
              ),
            )
            .value,
        isTrue,
      );
      expect(
        find.descendant(
          of: planStatementsToggle,
          matching: find.text('Recommended'),
        ),
        findsOneWidget,
      );
      expect(find.text('Recommended'), findsNWidgets(3));

      final planTitle = find.widgetWithText(TextField, 'Name');
      await tester.ensureVisible(planTitle);
      await tester.enterText(planTitle, 'Annual Event');
      final planSave = find.widgetWithText(FilledButton, 'Create space');
      await tester.ensureVisible(planSave);
      await tester.tap(planSave);
      await tester.pumpAndSettle();

      expect(savedPlan, isNotNull);
      expect(savedPlan!.kind, SpaceKind.plan);
      expect(savedPlan!.enabledModules, contains(SpaceModule.statements));

      await disposeWidgetTree(tester);
    });

    testWidgets('shows custom self person name on member chip', (tester) async {
      final self = await personRepo.getSelf();
      await personRepo.updatePerson(self.copyWith(name: 'Anish'));

      await tester.pumpWidget(
        wrap(
          CreateSpaceSheet(
            spaceRepository: spaceRepo,
            personRepository: personRepo,
            sheetRepository: sheetRepo,
            preferencesRepository: prefsRepo,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await pumpUntilFound(tester, find.widgetWithText(FilterChip, 'Anish'));
      expect(find.widgetWithText(FilterChip, 'You'), findsNothing);

      await disposeWidgetTree(tester);
    });
  });
}
