import 'dart:io';

import 'package:collections/core/domain/exceptions.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'indexes.dart';
import 'migrations/migration_v1_to_v2.dart';
import 'seed.dart';
import 'tables/tables.dart';

part 'database.g.dart';

@DriftDatabase(
  tables: [
    Spaces,
    People,
    SpaceMembers,
    Categories,
    Transactions,
    TransactionPayments,
    TransactionSplits,
    Settlements,
    PlanItems,
    Budgets,
    SheetColumns,
    SheetRows,
    SheetCells,
    SyncOutbox,
    SyncState,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase([QueryExecutor? executor]) : super(executor ?? _openConnection());

  @override
  int get schemaVersion => 2;

  @override
  MigrationStrategy get migration {
    return MigrationStrategy(
      onCreate: (Migrator m) async {
        await m.createAll();
        await createDatabaseIndexes(this);
        await seedInitialData(this);
      },
      onUpgrade: (Migrator m, int from, int to) async {
        if (from < 2) {
          await customStatement('PRAGMA foreign_keys = OFF;');
          try {
            await migrateV1ToV2(this, m);
          } finally {
            await customStatement('PRAGMA foreign_keys = ON;');
          }

          final fkViolations =
              await customSelect('PRAGMA foreign_key_check;').get();
          if (fkViolations.isNotEmpty) {
            throw DatabaseInitializationException(
              'Foreign key integrity check failed after v1->v2 migration '
              '(${fkViolations.length} violation(s)).',
            );
          }
        }
      },
      beforeOpen: (OpeningDetails details) async {
        await customStatement('PRAGMA foreign_keys = ON;');
        await customStatement('PRAGMA journal_mode = WAL;');
        await customStatement('PRAGMA busy_timeout = 5000;');
      },
    );
  }
}

LazyDatabase _openConnection() {
  return LazyDatabase(() async {
    final dir = await getApplicationDocumentsDirectory();
    final file = File(p.join(dir.path, 'collections.db'));
    return NativeDatabase.createInBackground(file);
  });
}
