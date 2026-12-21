import 'dart:io';

import 'package:collections/core/database/database.dart';
import 'package:collections/core/database/seed.dart';
import 'package:collections/core/models/enums.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart' as sql;

import '../../helpers/sqlite_test_helper.dart';

void main() {
  ensureTestSqliteLoaded();

  group('AppDatabase schema', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('collections_schema_');
    });

    tearDown(() {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('uses dedicated collections_v2.db filename distinct from v1', () {
      expect(AppDatabase.databaseFileName, 'collections_v2.db');
      expect(AppDatabase.databaseFileName, isNot('collections.db'));
    });

    test('creates fresh v2 tables, sets user_version=1, seeds data, passes FK check', () async {
      final dbFile = File('${tempDir.path}/${AppDatabase.databaseFileName}');
      final db = AppDatabase(NativeDatabase(dbFile));
      addTearDown(db.close);

      final ping = await db.customSelect('SELECT 1 AS ok;').getSingle();
      expect(ping.read<int>('ok'), 1);

      final versionRow =
          await db.customSelect('PRAGMA user_version;').getSingle();
      expect(versionRow.read<int>('user_version'), 1);

      final tables = await db
          .customSelect(
            "SELECT name FROM sqlite_master WHERE type = 'table' "
            "AND name NOT LIKE 'sqlite_%';",
          )
          .get();
      final tableNames = tables.map((r) => r.read<String>('name')).toSet();

      for (final expectedTable in const [
        'spaces',
        'people',
        'space_members',
        'categories',
        'transactions',
        'transaction_payments',
        'transaction_splits',
        'settlements',
        'plan_items',
        'budgets',
        'sheet_columns',
        'sheet_rows',
        'sheet_cells',
        'sync_outbox',
        'sync_state',
      ]) {
        expect(tableNames, contains(expectedTable));
      }

      final people = await db.select(db.people).get();
      expect(people, hasLength(1));
      expect(people.single.id, selfPersonId);
      expect(people.single.isSelf, isTrue);

      final categories = await db.select(db.categories).get();
      expect(categories, hasLength(14));
      expect(categories.every((c) => c.isSystem), isTrue);

      final spaces = await db.select(db.spaces).get();
      expect(spaces, hasLength(1));
      expect(spaces.single.id, defaultPersonalSpaceId);
      expect(spaces.single.isDefaultPersonal, isTrue);

      final members = await db.select(db.spaceMembers).get();
      expect(members, hasLength(1));
      expect(members.single.spaceId, defaultPersonalSpaceId);
      expect(members.single.personId, selfPersonId);
      expect(members.single.role, MemberRole.owner.name);

      final fkViolations =
          await db.customSelect('PRAGMA foreign_key_check;').get();
      expect(fkViolations, isEmpty);
    });

    test('leaves legacy collections.db completely untouched', () async {
      final legacyFile = File('${tempDir.path}/collections.db');
      final rawLegacy = sql.sqlite3.open(legacyFile.path);
      try {
        rawLegacy.execute('''
          CREATE TABLE events (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            name TEXT NOT NULL
          );
          INSERT INTO events (name) VALUES ('Legacy Event');
          PRAGMA user_version = 1;
        ''');
      } finally {
        rawLegacy.dispose();
      }
      final legacyBytesBefore = legacyFile.readAsBytesSync();

      final v2File = File('${tempDir.path}/${AppDatabase.databaseFileName}');
      final db = AppDatabase(NativeDatabase(v2File));
      await db.customSelect('SELECT 1 AS ok;').getSingle();
      await db.close();

      expect(legacyFile.existsSync(), isTrue);
      expect(legacyFile.readAsBytesSync(), orderedEquals(legacyBytesBefore));

      final verifyLegacy = sql.sqlite3.open(legacyFile.path);
      try {
        final rows = verifyLegacy.select('SELECT name FROM events;');
        expect(rows, hasLength(1));
        expect(rows.single['name'], 'Legacy Event');
        final version = verifyLegacy.select('PRAGMA user_version;');
        expect(version.single['user_version'], 1);
      } finally {
        verifyLegacy.dispose();
      }
    });
  });
}
