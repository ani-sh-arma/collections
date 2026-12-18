import 'package:drift/drift.dart';

import 'mixins.dart';

@DataClassName('SpaceDbRow')
class Spaces extends Table with SyncableColumns {
  TextColumn get id => text()();
  TextColumn get title => text()();
  TextColumn get description => text()();
  TextColumn get kind => text()();
  TextColumn get currencyCode => text().withDefault(const Constant('INR'))();
  TextColumn get iconKey => text().withDefault(const Constant('folder'))();
  TextColumn get colorKey => text().withDefault(const Constant('cobalt'))();
  IntColumn get targetMinor => integer().nullable()();
  IntColumn get perMemberTargetMinor => integer().nullable()();
  IntColumn get date => integer()();
  TextColumn get enabledModules => text()();
  BoolColumn get isLocked => boolean().withDefault(const Constant(false))();
  BoolColumn get isArchived => boolean().withDefault(const Constant(false))();
  BoolColumn get isPinned => boolean().withDefault(const Constant(false))();
  BoolColumn get isDefaultPersonal =>
      boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('PersonDbRow')
class People extends Table with SyncableColumns {
  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get phone => text().nullable()();
  TextColumn get upiId => text().nullable()();
  TextColumn get note => text().nullable()();
  BoolColumn get isSelf => boolean().withDefault(const Constant(false))();
  TextColumn get avatarColorKey =>
      text().withDefault(const Constant('cobalt'))();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('SpaceMemberDbRow')
class SpaceMembers extends Table with SyncableColumns {
  TextColumn get id => text()();
  TextColumn get spaceId =>
      text().references(Spaces, #id, onDelete: KeyAction.cascade)();
  TextColumn get personId =>
      text().references(People, #id, onDelete: KeyAction.cascade)();
  TextColumn get role => text().withDefault(const Constant('member'))();
  IntColumn get joinedAt => integer()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  List<Set<Column>> get uniqueKeys => [
        {spaceId, personId},
      ];
}

@DataClassName('CategoryDbRow')
class Categories extends Table with SyncableColumns {
  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get iconKey => text()();
  TextColumn get colorKey => text()();
  TextColumn get kind => text().withDefault(const Constant('expense'))();
  BoolColumn get isSystem => boolean().withDefault(const Constant(false))();
  IntColumn get position => integer().withDefault(const Constant(0))();

  @override
  Set<Column> get primaryKey => {id};
}
