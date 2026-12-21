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

  group('AppDatabase v1 -> v2 upgrade', () {
    late Directory tempDir;
    late File dbFile;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('collections_upgrade_');
      dbFile = File('${tempDir.path}/collections.db');
    });

    tearDown(() {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('resets legacy v1 schema to a clean, seeded v2 database', () async {
      // Create a pre-existing v1 database with legacy tables and sample rows.
      final rawDb = sql.sqlite3.open(dbFile.path);
      try {
        rawDb.execute('''
          CREATE TABLE events (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            name TEXT NOT NULL
          );
          CREATE TABLE columns (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            event_id INTEGER NOT NULL,
            title TEXT NOT NULL
          );
          CREATE TABLE rows (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            event_id INTEGER NOT NULL
          );
          CREATE TABLE cells (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            row_id INTEGER NOT NULL,
            column_id INTEGER NOT NULL,
            value TEXT
          );
          CREATE TABLE event_totals (
            event_id INTEGER PRIMARY KEY,
            total REAL NOT NULL
          );
          INSERT INTO events (name) VALUES ('Legacy Event');
          INSERT INTO columns (event_id, title) VALUES (1, 'Amount');
          INSERT INTO rows (event_id) VALUES (1);
          INSERT INTO cells (row_id, column_id, value) VALUES (1, 1, '100');
          INSERT INTO event_totals (event_id, total) VALUES (1, 100.0);
          PRAGMA user_version = 1;
        ''');
      } finally {
        rawDb.dispose();
      }

      final db = AppDatabase(NativeDatabase(dbFile));
      addTearDown(db.close);

      // Opening and querying triggers onUpgrade without error.
      final ping = await db.customSelect('SELECT 1 AS ok;').getSingle();
      expect(ping.read<int>('ok'), 1);

      // Schema version is bumped to 2.
      final versionRow =
          await db.customSelect('PRAGMA user_version;').getSingle();
      expect(versionRow.read<int>('user_version'), 2);

      // Legacy v1 tables no longer exist.
      final tables = await db
          .customSelect(
            "SELECT name FROM sqlite_master WHERE type = 'table' "
            "AND name NOT LIKE 'sqlite_%';",
          )
          .get();
      final tableNames = tables.map((r) => r.read<String>('name')).toSet();

      for (final legacyTable in const [
        'events',
        'columns',
        'rows',
        'cells',
        'event_totals',
      ]) {
        expect(tableNames, isNot(contains(legacyTable)));
      }

      // Fresh v2 tables exist.
      for (final v2Table in const [
        'spaces',
        'people',
        'space_members',
        'categories',
      ]) {
        expect(tableNames, contains(v2Table));
      }

      // seedInitialData populated self person, 14 system categories, and
      // default Personal space with owner membership.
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

      // No foreign key violations.
      final fkViolations =
          await db.customSelect('PRAGMA foreign_key_check;').get();
      expect(fkViolations, isEmpty);
    });
  });
}
