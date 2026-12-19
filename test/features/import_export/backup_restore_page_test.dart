import 'dart:convert';
import 'dart:io';

import 'package:collections/core/database/database.dart';
import 'package:collections/core/database/drift_device_identity_provider.dart';
import 'package:collections/core/database/drift_sync_outbox_writer.dart';
import 'package:collections/core/database/seed.dart' show selfPersonId;
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/repositories/drift/drift_backup_repository.dart';
import 'package:collections/core/repositories/drift/drift_person_repository.dart';
import 'package:collections/core/repositories/drift/drift_sheet_repository.dart';
import 'package:collections/core/repositories/drift/drift_space_repository.dart';
import 'package:collections/core/sync/sync_types.dart';
import 'package:collections/design/design.dart';
import 'package:collections/features/import_export/import_export.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../../helpers/sqlite_test_helper.dart';

typedef _CapturedShare = ({
  String content,
  String fileName,
  String? text,
  String? subject,
  Rect? sharePositionOrigin,
});

void main() {
  ensureTestSqliteLoaded();

  late AppDatabase db;
  late DriftBackupRepository backupRepo;
  late DriftSpaceRepository spaceRepo;
  late DriftPersonRepository personRepo;
  late DriftSheetRepository sheetRepo;
  late Directory backupsDir;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    final outbox = DriftSyncOutboxWriter(db);
    final deviceId = DriftDeviceIdentityProvider(db);
    backupRepo = DriftBackupRepository(db, deviceId);
    spaceRepo = DriftSpaceRepository(db, outbox, deviceId);
    personRepo = DriftPersonRepository(db, outbox, deviceId);
    sheetRepo = DriftSheetRepository(db, outbox, deviceId);
    backupsDir = await Directory.systemTemp.createTemp('collections_backup_');

    // Trigger DB initialization + default seed.
    await personRepo.getSelf();
  });

  tearDown(() async {
    await db.close();
    if (await backupsDir.exists()) {
      await backupsDir.delete(recursive: true);
    }
  });

  Widget wrap(Widget child) {
    return MaterialApp(
      theme: AppTheme.light,
      home: child,
    );
  }

  Future<void> pumpUntilFound(
    WidgetTester tester,
    Finder finder, {
    int maxTicks = 40,
  }) async {
    for (var i = 0; i < maxTicks; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump(const Duration(milliseconds: 50));
      if (finder.evaluate().isNotEmpty) return;
    }
  }

  Future<void> drainAsync(WidgetTester tester, [int ms = 120]) async {
    await tester.runAsync(
      () => Future<void>.delayed(Duration(milliseconds: ms)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }

  Future<void> scrollToAndTap(WidgetTester tester, Finder finder) async {
    await tester.scrollUntilVisible(
      finder,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
  }

  Future<Space> createSpace({
    required String id,
    required String title,
    SpaceKind kind = SpaceKind.personal,
  }) {
    final now = DateTime.now().millisecondsSinceEpoch;
    return spaceRepo.createSpace(
      Space(
        id: id,
        title: title,
        description: '',
        kind: kind,
        currencyCode: 'INR',
        iconKey: 'wallet',
        colorKey: 'cobalt',
        dateMs: now,
        enabledModules: kind.defaultModules,
        sync: SyncMetadata.initial(nowMs: now),
      ),
    );
  }

  String buildV2BackupJson({
    required String spaceId,
    required String spaceTitle,
  }) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final sync = SyncMetadata.initial(nowMs: now);
    final snapshot = ExportSnapshot(
      version: '2.0.0',
      schemaVersion: 2,
      exportedAtMs: now,
      spaces: [
        Space(
          id: spaceId,
          title: spaceTitle,
          description: 'Imported space',
          kind: SpaceKind.personal,
          currencyCode: 'INR',
          iconKey: 'wallet',
          colorKey: 'jade',
          dateMs: now,
          enabledModules: SpaceKind.personal.defaultModules,
          sync: sync,
        ),
      ],
      people: [
        Person(
          id: selfPersonId,
          name: 'You',
          avatarColorKey: 'cobalt',
          isSelf: true,
          sync: sync,
        ),
      ],
      transactions: [
        LedgerTransaction(
          id: 'tx_imported_1',
          spaceId: spaceId,
          title: 'Train ticket',
          type: TransactionType.expense,
          amountMinor: 120000,
          currencyCode: 'INR',
          paymentMethod: PaymentMethod.upi,
          splitMode: SplitMode.none,
          occurredAtMs: now,
          sync: sync,
        ),
      ],
      payments: [
        TransactionPayment(
          id: 'pay_imported_1',
          transactionId: 'tx_imported_1',
          personId: selfPersonId,
          amountMinor: 120000,
          sync: sync,
        ),
      ],
    );
    return const JsonEncoder.withIndent('  ').convert(snapshot.toJson());
  }

  String buildLegacyV1BackupJson() {
    final now = DateTime.now().millisecondsSinceEpoch;
    return jsonEncode({
      'version': '1.0.0',
      'exportedAt': now,
      'events': [
        {
          'event': {
            'id': 'legacy_event_1',
            'title': 'Legacy Society Fund',
            'description': 'Migrated from v1',
            'date': now,
            'createdAt': now,
            'updatedAt': now,
            'locked': false,
            'gradientColorA': '#065F46',
          },
          'columns': [
            {
              'id': 'col_serial',
              'key': 'serial',
              'label': 'No.',
              'type': 'serial',
              'position': 0,
              'fixed': true,
            },
            {
              'id': 'col_room',
              'key': 'room',
              'label': 'Flat',
              'type': 'text',
              'position': 1,
              'fixed': false,
            },
            {
              'id': 'col_amount',
              'key': 'amount',
              'label': 'Amount',
              'type': 'currency',
              'position': 2,
              'fixed': false,
            },
            {
              'id': 'col_action',
              'key': 'action',
              'label': 'Action',
              'type': 'action',
              'position': 3,
              'fixed': false,
            },
          ],
          'rows': [
            {
              'id': 'row_1',
              'position': 1,
              'createdAt': now,
              'updatedAt': now,
            },
            {
              'id': 'row_2',
              'position': 2,
              'createdAt': now,
              'updatedAt': now,
            },
          ],
          'cells': [
            {
              'id': 'cell_r1_room',
              'rowId': 'row_1',
              'columnId': 'col_room',
              'valueText': 'A-101',
            },
            {
              'id': 'cell_r1_amt',
              'rowId': 'row_1',
              'columnId': 'col_amount',
              'valueNumber': 500,
            },
            {
              'id': 'cell_r2_room',
              'rowId': 'row_2',
              'columnId': 'col_room',
              'valueText': 'A-102',
            },
          ],
        },
      ],
    });
  }

  group('BackupRestorePage', () {
    testWidgets(
      'saves a local backup file to disk and displays it in Local backups list',
      (tester) async {
        await createSpace(id: 'space_save_test', title: 'Monthly bills');

        await tester.pumpWidget(
          wrap(
            BackupRestorePage(
              backupRepository: backupRepo,
              localBackupsDirectory: backupsDir,
              pickBackupJson: () async => null,
              shareFile: ({
                required content,
                required fileName,
                text,
                subject,
                sharePositionOrigin,
              }) async {},
            ),
          ),
        );

        await pumpUntilFound(tester, find.text('No local backups yet'));

        await tester.tap(find.text('Save local backup'));
        await drainAsync(tester, 200);
        await pumpUntilFound(tester, find.text('Restore'));

        final files = await tester.runAsync(
          () => backupsDir
              .list()
              .where((e) => e is File && e.path.endsWith('.json'))
              .cast<File>()
              .toList(),
        );
        expect(files, isNotNull);
        expect(files!.length, 1);

        final fileName = p.basename(files.single.path);
        expect(find.text(fileName), findsOneWidget);
        await pumpUntilFound(tester, find.text('Saved backup $fileName'));
        expect(find.text('Saved backup $fileName'), findsOneWidget);

        final decoded =
            jsonDecode(await tester.runAsync(() => files.single.readAsString()) ?? '')
                as Map<String, Object?>;
        expect(decoded['schemaVersion'], 2);
        expect(find.text('No local backups yet'), findsNothing);
      },
    );

    testWidgets(
      'export and share JSON invokes shareFile with valid v2 JSON and .json filename',
      (tester) async {
        await createSpace(id: 'space_share_test', title: 'Weekend trip');

        _CapturedShare? captured;
        await tester.pumpWidget(
          wrap(
            BackupRestorePage(
              backupRepository: backupRepo,
              localBackupsDirectory: backupsDir,
              pickBackupJson: () async => null,
              shareFile: ({
                required content,
                required fileName,
                text,
                subject,
                sharePositionOrigin,
              }) async {
                captured = (
                  content: content,
                  fileName: fileName,
                  text: text,
                  subject: subject,
                  sharePositionOrigin: sharePositionOrigin,
                );
              },
            ),
          ),
        );

        await pumpUntilFound(tester, find.text('Export & share JSON'));
        await tester.tap(find.text('Export & share JSON'));
        await drainAsync(tester, 200);

        expect(captured, isNotNull);
        expect(captured!.fileName, endsWith('.json'));
        expect(captured!.sharePositionOrigin, isNotNull);

        final decoded = jsonDecode(captured!.content) as Map<String, Object?>;
        expect(decoded['schemaVersion'], 2);
        final spaces = decoded['spaces'] as List<Object?>;
        expect(
          spaces.cast<Map<String, Object?>>().any(
            (s) => s['title'] == 'Weekend trip',
          ),
          isTrue,
        );
      },
    );

    testWidgets(
      'imports a v2 JSON file in Merge mode showing preview counts',
      (tester) async {
        await createSpace(id: 'space_existing', title: 'Existing space');
        final v2Json = buildV2BackupJson(
          spaceId: 'space_merged_in',
          spaceTitle: 'Merged Trip',
        );

        await tester.pumpWidget(
          wrap(
            BackupRestorePage(
              backupRepository: backupRepo,
              localBackupsDirectory: backupsDir,
              pickBackupJson: () async => v2Json,
              shareFile: ({
                required content,
                required fileName,
                text,
                subject,
                sharePositionOrigin,
              }) async {},
            ),
          ),
        );

        await pumpUntilFound(tester, find.text('No local backups yet'));
        await tester.tap(find.text('Import JSON file'));
        await pumpUntilFound(tester, find.text('Import backup'));
        await tester.pumpAndSettle();

        expect(find.text('Collections backup (v2.0.0)'), findsOneWidget);
        expect(find.text('Spaces'), findsOneWidget);
        expect(find.text('Transactions'), findsOneWidget);
        expect(find.text('Merge backup'), findsOneWidget);

        await tester.ensureVisible(find.text('Merge backup'));
        await tester.tap(find.text('Merge backup'));
        await drainAsync(tester, 250);
        await pumpUntilFound(
          tester,
          find.text('Imported 1 space, 1 transaction, 0 sheet rows.'),
        );

        final allSpaces = await tester.runAsync(
          () => spaceRepo.watchSpaces(includeArchived: true).first,
        );
        final titles = {for (final s in allSpaces!) s.title};
        expect(titles, containsAll(['Existing space', 'Merged Trip']));
      },
    );

    testWidgets(
      'imports a legacy v1 JSON file with conversion notice into Collection space and sheet rows',
      (tester) async {
        final legacyJson = buildLegacyV1BackupJson();

        await tester.pumpWidget(
          wrap(
            BackupRestorePage(
              backupRepository: backupRepo,
              localBackupsDirectory: backupsDir,
              pickBackupJson: () async => legacyJson,
              shareFile: ({
                required content,
                required fileName,
                text,
                subject,
                sharePositionOrigin,
              }) async {},
            ),
          ),
        );

        await pumpUntilFound(tester, find.text('No local backups yet'));
        await tester.tap(find.text('Import JSON file'));
        await pumpUntilFound(tester, find.text('Import backup'));
        await tester.pumpAndSettle();

        expect(
          find.text('Legacy v1 backup (v1.0.0) — will be converted to v2'),
          findsOneWidget,
        );

        await tester.ensureVisible(find.text('Merge backup'));
        await tester.tap(find.text('Merge backup'));
        await drainAsync(tester, 250);
        await pumpUntilFound(
          tester,
          find.text('Imported 1 space, 0 transactions, 2 sheet rows.'),
        );

        final importedSpace = await tester.runAsync(
          () => spaceRepo.getSpaceById('legacy_event_1'),
        );
        expect(importedSpace, isNotNull);
        expect(importedSpace!.kind, SpaceKind.collection);
        expect(importedSpace.title, 'Legacy Society Fund');

        final sheet = await tester.runAsync(
          () => sheetRepo.watchSheet('legacy_event_1').first,
        );
        expect(sheet, isNotNull);
        expect(sheet!.rows.length, 2);
        expect(sheet.columns.any((c) => c.key == 'action'), isFalse);
      },
    );

    testWidgets(
      'restores from a local backup in Replace all mode replacing existing data',
      (tester) async {
        final originalJson = buildV2BackupJson(
          spaceId: 'space_restore_target',
          spaceTitle: 'Restored Space',
        );
        await tester.runAsync(() async {
          final file = File(p.join(backupsDir.path, 'snapshot_one.json'));
          await file.writeAsString(originalJson);
        });
        await createSpace(id: 'space_to_wipe', title: 'Temporary Space');

        await tester.pumpWidget(
          wrap(
            BackupRestorePage(
              backupRepository: backupRepo,
              localBackupsDirectory: backupsDir,
              pickBackupJson: () async => null,
              shareFile: ({
                required content,
                required fileName,
                text,
                subject,
                sharePositionOrigin,
              }) async {},
            ),
          ),
        );

        await pumpUntilFound(tester, find.text('snapshot_one.json'));
        await scrollToAndTap(tester, find.text('Restore'));
        await pumpUntilFound(tester, find.text('Import backup'));
        await tester.pumpAndSettle();

        expect(find.text('snapshot_one.json'), findsWidgets);

        await tester.ensureVisible(find.text('Replace all data'));
        await tester.tap(find.text('Replace all data'));
        await tester.pumpAndSettle();

        final replaceButton = find.widgetWithText(
          FilledButton,
          'Replace all data',
        );
        await tester.ensureVisible(replaceButton);
        await tester.tap(replaceButton);
        await drainAsync(tester, 250);
        await pumpUntilFound(
          tester,
          find.text('Imported 1 space, 1 transaction, 0 sheet rows.'),
        );

        final allSpaces = await tester.runAsync(
          () => spaceRepo.watchSpaces(includeArchived: true).first,
        );
        final titles = {for (final s in allSpaces!) s.title};
        expect(titles, contains('Restored Space'));
        expect(titles, isNot(contains('Temporary Space')));
      },
    );

    testWidgets(
      'deletes a local backup from disk and removes it from the list',
      (tester) async {
        final backupFile = File(p.join(backupsDir.path, 'old_backup.json'));
        await tester.runAsync(() => backupFile.writeAsString('{}'));

        await tester.pumpWidget(
          wrap(
            BackupRestorePage(
              backupRepository: backupRepo,
              localBackupsDirectory: backupsDir,
              pickBackupJson: () async => null,
              shareFile: ({
                required content,
                required fileName,
                text,
                subject,
                sharePositionOrigin,
              }) async {},
            ),
          ),
        );

        await pumpUntilFound(tester, find.text('old_backup.json'));
        await scrollToAndTap(tester, find.byTooltip('Delete backup'));
        await pumpUntilFound(tester, find.text('Delete local backup?'));
        await tester.pumpAndSettle();

        await tester.tap(find.widgetWithText(TextButton, 'Delete'));
        await drainAsync(tester, 200);
        await pumpUntilFound(tester, find.text('No local backups yet'));

        expect(await tester.runAsync(() => backupFile.exists()), isFalse);
        expect(find.text('old_backup.json'), findsNothing);
        await pumpUntilFound(tester, find.text('Deleted old_backup.json'));
        expect(find.text('Deleted old_backup.json'), findsOneWidget);
      },
    );

    testWidgets(
      'shows friendly error SnackBar when importing malformed JSON',
      (tester) async {
        await tester.pumpWidget(
          wrap(
            BackupRestorePage(
              backupRepository: backupRepo,
              localBackupsDirectory: backupsDir,
              pickBackupJson: () async => '{not valid json',
              shareFile: ({
                required content,
                required fileName,
                text,
                subject,
                sharePositionOrigin,
              }) async {},
            ),
          ),
        );

        await pumpUntilFound(tester, find.text('Import JSON file'));
        await tester.tap(find.text('Import JSON file'));
        await drainAsync(tester, 150);
        await pumpUntilFound(
          tester,
          find.textContaining('Backup file is not valid JSON'),
        );

        expect(
          find.textContaining('Backup file is not valid JSON'),
          findsOneWidget,
        );
        expect(find.byType(BottomSheet), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
