import 'package:drift/drift.dart';

import 'mixins.dart';
import 'spaces_tables.dart';

@DataClassName('SheetColumnDbRow')
class SheetColumns extends Table with SyncableColumns {
  TextColumn get id => text()();
  TextColumn get spaceId =>
      text().references(Spaces, #id, onDelete: KeyAction.cascade)();
  TextColumn get key => text()();
  TextColumn get label => text()();
  TextColumn get type => text()();
  TextColumn get optionsJson => text().nullable()();
  IntColumn get position => integer()();
  BoolColumn get isFixed => boolean().withDefault(const Constant(false))();
  BoolColumn get isSummed => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('SheetRowDbRow')
class SheetRows extends Table with SyncableColumns {
  TextColumn get id => text()();
  TextColumn get spaceId =>
      text().references(Spaces, #id, onDelete: KeyAction.cascade)();
  TextColumn get personId =>
      text().nullable().references(People, #id, onDelete: KeyAction.setNull)();
  IntColumn get position => integer()();
  TextColumn get paymentStatus => text().withDefault(const Constant('unpaid'))();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('SheetCellDbRow')
class SheetCells extends Table with SyncableColumns {
  TextColumn get id => text()();
  TextColumn get rowId =>
      text().references(SheetRows, #id, onDelete: KeyAction.cascade)();
  TextColumn get columnId =>
      text().references(SheetColumns, #id, onDelete: KeyAction.cascade)();
  TextColumn get valueText => text().nullable()();
  RealColumn get valueNumber => real().nullable()();
  IntColumn get valueMinor => integer().nullable()();
  BoolColumn get valueBool => boolean().nullable()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  List<Set<Column>> get uniqueKeys => [
        {rowId, columnId},
      ];
}
