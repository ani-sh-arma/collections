import 'dart:io';

import 'package:collections/core/database/database.dart';
import 'package:collections/core/database/seed.dart';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' as sqlite3;

import '../../helpers/sqlite_test_helper.dart';

void main() {
  ensureTestSqliteLoaded();

  test('migrates v1 SQLite database losslessly to v2', () async {
    final dir = Directory.systemTemp.createTempSync('collections_v1_v2_test_');
    addTearDown(() => dir.deleteSync(recursive: true));

    final dbFile = File(p.join(dir.path, 'legacy_v1.db'));
    final rawDb = sqlite3.sqlite3.open(dbFile.path);
    try {
      rawDb.execute('''
        CREATE TABLE events (
          id TEXT NOT NULL PRIMARY KEY,
          title TEXT NOT NULL,
          description TEXT NOT NULL,
          date INTEGER NOT NULL,
          locked INTEGER NOT NULL DEFAULT 0,
          gradient_color_a TEXT NOT NULL,
          gradient_color_b TEXT NOT NULL,
          created_at INTEGER NOT NULL,
          updated_at INTEGER NOT NULL
        );
      ''');
      rawDb.execute('''
        CREATE TABLE columns (
          id TEXT NOT NULL PRIMARY KEY,
          event_id TEXT NOT NULL REFERENCES events(id) ON DELETE CASCADE,
          key TEXT NOT NULL,
          label TEXT NOT NULL,
          type TEXT NOT NULL,
          position INTEGER NOT NULL,
          fixed INTEGER NOT NULL DEFAULT 0
        );
      ''');
      rawDb.execute('''
        CREATE TABLE rows (
          id TEXT NOT NULL PRIMARY KEY,
          event_id TEXT NOT NULL REFERENCES events(id) ON DELETE CASCADE,
          position INTEGER NOT NULL,
          created_at INTEGER NOT NULL,
          updated_at INTEGER NOT NULL
        );
      ''');
      rawDb.execute('''
        CREATE TABLE cells (
          id TEXT NOT NULL PRIMARY KEY,
          row_id TEXT NOT NULL REFERENCES rows(id) ON DELETE CASCADE,
          column_id TEXT NOT NULL REFERENCES columns(id) ON DELETE CASCADE,
          value_text TEXT NULL,
          value_number REAL NULL,
          value_bool INTEGER NULL
        );
      ''');
      rawDb.execute('''
        CREATE TABLE event_totals (
          event_id TEXT NOT NULL PRIMARY KEY REFERENCES events(id) ON DELETE CASCADE,
          online_total REAL NOT NULL DEFAULT 0.0,
          offline_total REAL NOT NULL DEFAULT 0.0,
          grand_total REAL NOT NULL DEFAULT 0.0,
          updated_at INTEGER NOT NULL
        );
      ''');
      rawDb.execute('PRAGMA user_version = 1;');

      rawDb.execute('''
        INSERT INTO events (
          id, title, description, date, locked,
          gradient_color_a, gradient_color_b, created_at, updated_at
        ) VALUES (
          'ev_1', 'Ganesh Chanda', 'Society collection', 1700000000000, 1,
          '#1E3A8A', '#0F172A', 1700000001000, 1700000002000
        );
      ''');

      rawDb.execute('''
        INSERT INTO columns (id, event_id, key, label, type, position, fixed) VALUES
          ('col_serial', 'ev_1', 'serial', 'No.', 'serial', 0, 1),
          ('col_room', 'ev_1', 'room', 'Room', 'text', 1, 1),
          ('col_amount', 'ev_1', 'amount', 'Amount', 'number', 2, 1),
          ('col_online', 'ev_1', 'online', 'Online', 'boolean', 3, 1),
          ('col_addcol', 'ev_1', 'addcol', '+', 'action', 4, 1);
      ''');

      rawDb.execute('''
        INSERT INTO rows (id, event_id, position, created_at, updated_at) VALUES
          ('row_1', 'ev_1', 1, 1700000003000, 1700000004000),
          ('row_2', 'ev_1', 2, 1700000005000, 1700000006000);
      ''');

      // Duplicate (row_1, col_room) pair: second insert has higher rowid and must win.
      rawDb.execute('''
        INSERT INTO cells (id, row_id, column_id, value_text, value_number, value_bool) VALUES
          ('cell_room_old', 'row_1', 'col_room', 'Old Room', NULL, NULL),
          ('cell_room_latest', 'row_1', 'col_room', '101', NULL, NULL),
          ('cell_amount_r1', 'row_1', 'col_amount', NULL, 123.45, NULL),
          ('cell_online_r1', 'row_1', 'col_online', NULL, NULL, 1),
          ('cell_room_r2', 'row_2', 'col_room', '102', NULL, NULL),
          ('cell_orphan', 'missing_row', 'col_room', 'Orphaned', NULL, NULL);
      ''');

      rawDb.execute('''
        INSERT INTO event_totals (event_id, online_total, offline_total, grand_total, updated_at)
        VALUES ('ev_1', 123.45, 0.0, 123.45, 1700000007000);
      ''');
    } finally {
      rawDb.dispose();
    }

    final db = AppDatabase(NativeDatabase(dbFile));
    addTearDown(db.close);

    final userVersionRow = await db.customSelect('PRAGMA user_version;').getSingle();
    expect(userVersionRow.data['user_version'], 2);

    final fkRow = await db.customSelect('PRAGMA foreign_keys;').getSingle();
    expect(fkRow.data['foreign_keys'], 1);

    final legacyTables = await db
        .customSelect(
          "SELECT name FROM sqlite_master WHERE type = 'table' AND name IN "
          "('events', 'columns', 'rows', 'cells', 'event_totals');",
        )
        .get();
    expect(legacyTables, isEmpty);

    // Seeded self person, 14 system categories, and default personal space.
    final selfPerson = await (db.select(
      db.people,
    )..where((t) => t.id.equals(selfPersonId))).getSingleOrNull();
    expect(selfPerson, isNotNull);
    expect(selfPerson!.name, 'You');
    expect(selfPerson.isSelf, isTrue);

    final systemCategories = await (db.select(
      db.categories,
    )..where((t) => t.isSystem.equals(true))).get();
    expect(systemCategories, hasLength(14));

    final personalSpace = await (db.select(
      db.spaces,
    )..where((t) => t.id.equals(defaultPersonalSpaceId))).getSingleOrNull();
    expect(personalSpace, isNotNull);
    expect(personalSpace!.isDefaultPersonal, isTrue);

    // Migrated collection space + owner membership.
    final migratedSpace = await (db.select(
      db.spaces,
    )..where((t) => t.id.equals('ev_1'))).getSingleOrNull();
    expect(migratedSpace, isNotNull);
    expect(migratedSpace!.title, 'Ganesh Chanda');
    expect(migratedSpace.description, 'Society collection');
    expect(migratedSpace.kind, 'collection');
    expect(migratedSpace.isLocked, isTrue);

    final ownerMembership = await (db.select(db.spaceMembers)
          ..where(
            (t) =>
                t.spaceId.equals('ev_1') & t.personId.equals(selfPersonId),
          ))
        .getSingleOrNull();
    expect(ownerMembership, isNotNull);
    expect(ownerMembership!.role, 'owner');

    // Sheet columns: 4 migrated columns (addcol/action omitted).
    final sheetCols = await (db.select(
      db.sheetColumns,
    )..where((t) => t.spaceId.equals('ev_1'))).get();
    expect(sheetCols, hasLength(4));
    expect(sheetCols.any((c) => c.key == 'addcol'), isFalse);
    expect(sheetCols.any((c) => c.type == 'action'), isFalse);

    final amountCol = sheetCols.singleWhere((c) => c.key == 'amount');
    expect(amountCol.type, 'currency');
    expect(amountCol.isSummed, isTrue);

    // Sheet rows: 2 migrated rows.
    final sheetRows = await (db.select(
      db.sheetRows,
    )..where((t) => t.spaceId.equals('ev_1'))).get();
    expect(sheetRows, hasLength(2));

    // Sheet cells: deduplicated keeping latest rowid, orphan dropped, currency converted.
    final sheetCells = await db.select(db.sheetCells).get();
    expect(sheetCells, hasLength(4));
    expect(sheetCells.any((c) => c.id == 'cell_orphan'), isFalse);
    expect(sheetCells.any((c) => c.id == 'cell_room_old'), isFalse);

    final dedupRoomCell = sheetCells.singleWhere(
      (c) => c.rowId == 'row_1' && c.columnId == 'col_room',
    );
    expect(dedupRoomCell.id, 'cell_room_latest');
    expect(dedupRoomCell.valueText, '101');

    final amountCell = sheetCells.singleWhere(
      (c) => c.rowId == 'row_1' && c.columnId == 'col_amount',
    );
    expect(amountCell.valueMinor, 12345);
    expect(amountCell.valueNumber, isNull);

    final onlineCell = sheetCells.singleWhere(
      (c) => c.rowId == 'row_1' && c.columnId == 'col_online',
    );
    expect(onlineCell.valueBool, isTrue);
  });
}
