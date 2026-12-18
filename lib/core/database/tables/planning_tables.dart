import 'package:drift/drift.dart';

import 'mixins.dart';
import 'spaces_tables.dart';

@DataClassName('PlanItemDbRow')
class PlanItems extends Table with SyncableColumns {
  TextColumn get id => text()();
  TextColumn get spaceId =>
      text().references(Spaces, #id, onDelete: KeyAction.cascade)();
  TextColumn get title => text()();
  TextColumn get note => text().nullable()();
  TextColumn get categoryId => text()
      .nullable()
      .references(Categories, #id, onDelete: KeyAction.setNull)();
  TextColumn get ownerPersonId =>
      text().nullable().references(People, #id, onDelete: KeyAction.setNull)();
  IntColumn get estimatedMinor => integer().withDefault(const Constant(0))();
  TextColumn get status => text().withDefault(const Constant('planned'))();
  IntColumn get position => integer().withDefault(const Constant(0))();
  IntColumn get dueAt => integer().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('BudgetDbRow')
class Budgets extends Table with SyncableColumns {
  TextColumn get id => text()();
  TextColumn get spaceId =>
      text().references(Spaces, #id, onDelete: KeyAction.cascade)();
  TextColumn get categoryId => text()
      .nullable()
      .references(Categories, #id, onDelete: KeyAction.cascade)();
  IntColumn get limitMinor => integer()();
  TextColumn get period => text().withDefault(const Constant('monthly'))();
  TextColumn get monthKey => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}
