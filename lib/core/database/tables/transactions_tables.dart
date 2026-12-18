import 'package:drift/drift.dart';

import 'mixins.dart';
import 'planning_tables.dart';
import 'spaces_tables.dart';

@DataClassName('TransactionDbRow')
class Transactions extends Table with SyncableColumns {
  TextColumn get id => text()();
  TextColumn get spaceId =>
      text().references(Spaces, #id, onDelete: KeyAction.cascade)();
  TextColumn get title => text()();
  TextColumn get note => text().nullable()();
  TextColumn get type => text()();
  IntColumn get amountMinor => integer()();
  TextColumn get currencyCode => text().withDefault(const Constant('INR'))();
  TextColumn get paymentMethod => text().withDefault(const Constant('upi'))();
  TextColumn get splitMode => text().withDefault(const Constant('none'))();
  TextColumn get categoryId => text()
      .nullable()
      .references(Categories, #id, onDelete: KeyAction.setNull)();
  TextColumn get planItemId => text()
      .nullable()
      .references(PlanItems, #id, onDelete: KeyAction.setNull)();
  IntColumn get occurredAt => integer()();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('TransactionPaymentDbRow')
class TransactionPayments extends Table with SyncableColumns {
  TextColumn get id => text()();
  TextColumn get transactionId =>
      text().references(Transactions, #id, onDelete: KeyAction.cascade)();
  TextColumn get personId =>
      text().references(People, #id, onDelete: KeyAction.cascade)();
  IntColumn get amountMinor => integer()();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('TransactionSplitDbRow')
class TransactionSplits extends Table with SyncableColumns {
  TextColumn get id => text()();
  TextColumn get transactionId =>
      text().references(Transactions, #id, onDelete: KeyAction.cascade)();
  TextColumn get personId =>
      text().references(People, #id, onDelete: KeyAction.cascade)();
  IntColumn get shareMinor => integer()();
  IntColumn get inputValue => integer().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('SettlementDbRow')
class Settlements extends Table with SyncableColumns {
  TextColumn get id => text()();
  TextColumn get spaceId =>
      text().references(Spaces, #id, onDelete: KeyAction.cascade)();
  TextColumn get fromPersonId =>
      text().references(People, #id, onDelete: KeyAction.cascade)();
  TextColumn get toPersonId =>
      text().references(People, #id, onDelete: KeyAction.cascade)();
  IntColumn get amountMinor => integer()();
  TextColumn get paymentMethod => text().withDefault(const Constant('upi'))();
  TextColumn get note => text().nullable()();
  IntColumn get settledAt => integer()();

  @override
  Set<Column> get primaryKey => {id};
}
