import 'package:drift/drift.dart';

import '../database.dart';
import '../indexes.dart';
import '../seed.dart';

/// Losslessly migrates schema v1 (`events`, `columns`, `rows`, `cells`,
/// `event_totals`) to schema v2 (`spaces`, `sheet_columns`, `sheet_rows`,
/// `sheet_cells`, `space_members`, plus new v2 modules).
Future<void> migrateV1ToV2(AppDatabase db, Migrator m) async {
  final nowMs = DateTime.now().millisecondsSinceEpoch;

  // 1. Create all v2 tables (none collide with v1 table names).
  await m.createAll();
  await createDatabaseIndexes(db);

  // 2. Seed initial data first so `person_self` exists before linking owners.
  await seedInitialData(db, nowMs: nowMs);

  // 3. Check whether legacy `events` table exists before copying legacy rows.
  final legacyEventsTable = await db
      .customSelect(
        "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'events';",
      )
      .get();

  if (legacyEventsTable.isNotEmpty) {
    await db.customStatement('''
      INSERT OR IGNORE INTO spaces (
        id,
        title,
        description,
        kind,
        currency_code,
        icon_key,
        color_key,
        date,
        enabled_modules,
        is_locked,
        is_archived,
        is_pinned,
        is_default_personal,
        version,
        sync_status,
        created_at,
        updated_at
      )
      SELECT
        id,
        title,
        COALESCE(description, ''),
        'collection',
        'INR',
        'table',
        'cobalt',
        date,
        'sheet',
        COALESCE(locked, 0),
        0,
        0,
        0,
        1,
        'pending',
        COALESCE(created_at, $nowMs),
        COALESCE(updated_at, $nowMs)
      FROM events;
    ''');

    await db.customStatement('''
      INSERT OR IGNORE INTO sheet_columns (
        id,
        space_id,
        key,
        label,
        type,
        position,
        is_fixed,
        is_summed,
        version,
        sync_status,
        created_at,
        updated_at
      )
      SELECT
        c.id,
        c.event_id,
        c.key,
        c.label,
        CASE WHEN c.key = 'amount' THEN 'currency' ELSE c.type END,
        c.position,
        COALESCE(c.fixed, 0),
        CASE WHEN c.key = 'amount' THEN 1 ELSE 0 END,
        1,
        'pending',
        COALESCE(e.created_at, $nowMs),
        COALESCE(e.updated_at, $nowMs)
      FROM columns c
      INNER JOIN events e ON e.id = c.event_id
      WHERE c.type != 'action' AND c.key != 'addcol';
    ''');

    await db.customStatement('''
      INSERT OR IGNORE INTO sheet_rows (
        id,
        space_id,
        position,
        payment_status,
        version,
        sync_status,
        created_at,
        updated_at
      )
      SELECT
        r.id,
        r.event_id,
        r.position,
        'unpaid',
        1,
        'pending',
        COALESCE(r.created_at, $nowMs),
        COALESCE(r.updated_at, $nowMs)
      FROM rows r
      INNER JOIN events e ON e.id = r.event_id;
    ''');

    await db.customStatement('''
      INSERT OR IGNORE INTO sheet_cells (
        id,
        row_id,
        column_id,
        value_text,
        value_number,
        value_minor,
        value_bool,
        version,
        sync_status,
        created_at,
        updated_at
      )
      SELECT
        cells.id,
        cells.row_id,
        cells.column_id,
        cells.value_text,
        CASE WHEN c.type = 'currency' THEN NULL ELSE cells.value_number END,
        CASE
          WHEN c.type = 'currency' AND cells.value_number IS NOT NULL
            THEN CAST(ROUND(cells.value_number * 100.0) AS INTEGER)
          ELSE NULL
        END,
        cells.value_bool,
        1,
        'pending',
        COALESCE(r.created_at, $nowMs),
        COALESCE(r.updated_at, $nowMs)
      FROM cells
      INNER JOIN (
        SELECT MAX(rowid) AS max_rowid
        FROM cells
        GROUP BY row_id, column_id
      ) dedup ON dedup.max_rowid = cells.rowid
      INNER JOIN sheet_rows r ON r.id = cells.row_id
      INNER JOIN sheet_columns c ON c.id = cells.column_id;
    ''');

    await db.customStatement('''
      INSERT OR IGNORE INTO space_members (
        id,
        space_id,
        person_id,
        role,
        joined_at,
        version,
        sync_status,
        created_at,
        updated_at
      )
      SELECT
        'member_' || e.id || '_self',
        e.id,
        '$selfPersonId',
        'owner',
        COALESCE(e.created_at, $nowMs),
        1,
        'pending',
        COALESCE(e.created_at, $nowMs),
        COALESCE(e.updated_at, $nowMs)
      FROM events e
      INNER JOIN spaces s ON s.id = e.id
      WHERE NOT EXISTS (
        SELECT 1
        FROM space_members sm
        WHERE sm.space_id = e.id AND sm.person_id = '$selfPersonId'
      );
    ''');
  }

  // 4. Drop legacy tables in reverse foreign-key dependency order.
  await db.customStatement('DROP TABLE IF EXISTS cells;');
  await db.customStatement('DROP TABLE IF EXISTS rows;');
  await db.customStatement('DROP TABLE IF EXISTS columns;');
  await db.customStatement('DROP TABLE IF EXISTS event_totals;');
  await db.customStatement('DROP TABLE IF EXISTS events;');
}
