import 'package:collections/core/models/enums.dart';
import 'package:drift/drift.dart';

import 'database.dart';

const String selfPersonId = 'person_self';
const String defaultPersonalSpaceId = 'space_personal_default';

const List<_CategorySeed> _defaultCategories = [
  _CategorySeed(
    id: 'cat_food',
    name: 'Food & Dining',
    iconKey: 'restaurant',
    colorKey: 'amber',
    kind: 'expense',
    position: 0,
  ),
  _CategorySeed(
    id: 'cat_travel',
    name: 'Travel',
    iconKey: 'flight',
    colorKey: 'cobalt',
    kind: 'expense',
    position: 1,
  ),
  _CategorySeed(
    id: 'cat_stay',
    name: 'Stay',
    iconKey: 'hotel',
    colorKey: 'indigo',
    kind: 'expense',
    position: 2,
  ),
  _CategorySeed(
    id: 'cat_groceries',
    name: 'Groceries',
    iconKey: 'shopping_basket',
    colorKey: 'emerald',
    kind: 'expense',
    position: 3,
  ),
  _CategorySeed(
    id: 'cat_bills',
    name: 'Bills & Utilities',
    iconKey: 'receipt_long',
    colorKey: 'slate',
    kind: 'expense',
    position: 4,
  ),
  _CategorySeed(
    id: 'cat_shopping',
    name: 'Shopping',
    iconKey: 'shopping_bag',
    colorKey: 'rose',
    kind: 'expense',
    position: 5,
  ),
  _CategorySeed(
    id: 'cat_entertainment',
    name: 'Entertainment',
    iconKey: 'movie',
    colorKey: 'violet',
    kind: 'expense',
    position: 6,
  ),
  _CategorySeed(
    id: 'cat_health',
    name: 'Health',
    iconKey: 'favorite',
    colorKey: 'crimson',
    kind: 'expense',
    position: 7,
  ),
  _CategorySeed(
    id: 'cat_transport',
    name: 'Transport',
    iconKey: 'directions_car',
    colorKey: 'teal',
    kind: 'expense',
    position: 8,
  ),
  _CategorySeed(
    id: 'cat_subscriptions',
    name: 'Subscriptions',
    iconKey: 'autorenew',
    colorKey: 'cyan',
    kind: 'expense',
    position: 9,
  ),
  _CategorySeed(
    id: 'cat_event',
    name: 'Events & Chanda',
    iconKey: 'celebration',
    colorKey: 'gold',
    kind: 'both',
    position: 10,
  ),
  _CategorySeed(
    id: 'cat_salary',
    name: 'Salary & Income',
    iconKey: 'payments',
    colorKey: 'emerald',
    kind: 'income',
    position: 11,
  ),
  _CategorySeed(
    id: 'cat_gift',
    name: 'Gifts',
    iconKey: 'card_giftcard',
    colorKey: 'pink',
    kind: 'both',
    position: 12,
  ),
  _CategorySeed(
    id: 'cat_other',
    name: 'Other',
    iconKey: 'category',
    colorKey: 'slate',
    kind: 'both',
    position: 13,
  ),
];

/// Idempotently seeds the self person, 14 default system categories,
/// and the default Personal space with owner membership.
Future<void> seedInitialData(AppDatabase db, {int? nowMs}) async {
  final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;

  final existingSelf = await (db.select(db.people)
        ..where((t) => t.isSelf.equals(true) & t.deletedAt.isNull()))
      .getSingleOrNull();

  final resolvedSelfId = existingSelf?.id ?? selfPersonId;
  if (existingSelf == null) {
    final canonicalSelf = await (db.select(db.people)
          ..where((t) => t.id.equals(selfPersonId)))
        .getSingleOrNull();
    if (canonicalSelf != null) {
      await (db.update(db.people)..where((t) => t.id.equals(selfPersonId)))
          .write(
        PeopleCompanion(
          isSelf: const Value(true),
          deletedAt: const Value(null),
          updatedAt: Value(now),
        ),
      );
    } else {
      await db.into(db.people).insert(
            PeopleCompanion.insert(
              id: selfPersonId,
              name: 'You',
              isSelf: const Value(true),
              avatarColorKey: const Value('cobalt'),
              createdAt: now,
              updatedAt: now,
            ),
            mode: InsertMode.insertOrIgnore,
          );
    }
  }

  await db.batch((batch) {
    batch.insertAll(
      db.categories,
      [
        for (final category in _defaultCategories)
          CategoriesCompanion.insert(
            id: category.id,
            name: category.name,
            iconKey: category.iconKey,
            colorKey: category.colorKey,
            kind: Value(category.kind),
            isSystem: const Value(true),
            position: Value(category.position),
            createdAt: now,
            updatedAt: now,
          ),
      ],
      mode: InsertMode.insertOrIgnore,
    );
  });

  final existingPersonalSpace = await (db.select(db.spaces)
        ..where((t) => t.isDefaultPersonal.equals(true) & t.deletedAt.isNull()))
      .getSingleOrNull();

  final resolvedPersonalSpaceId =
      existingPersonalSpace?.id ?? defaultPersonalSpaceId;
  if (existingPersonalSpace == null) {
    final canonicalPersonalSpace = await (db.select(db.spaces)
          ..where((t) => t.id.equals(defaultPersonalSpaceId)))
        .getSingleOrNull();
    if (canonicalPersonalSpace != null) {
      await (db.update(db.spaces)
            ..where((t) => t.id.equals(defaultPersonalSpaceId)))
          .write(
        SpacesCompanion(
          kind: Value(SpaceKind.personal.name),
          isArchived: const Value(false),
          isDefaultPersonal: const Value(true),
          deletedAt: const Value(null),
          updatedAt: Value(now),
        ),
      );
    } else {
      await db.into(db.spaces).insert(
            SpacesCompanion.insert(
              id: defaultPersonalSpaceId,
              title: 'Personal',
              description: 'Personal expenses, budgets, and insights',
              kind: 'personal',
              iconKey: const Value('person'),
              colorKey: const Value('cobalt'),
              date: now,
              enabledModules: 'activity,budgets,insights',
              isPinned: const Value(true),
              isDefaultPersonal: const Value(true),
              createdAt: now,
              updatedAt: now,
            ),
            mode: InsertMode.insertOrIgnore,
          );
    }
  }

  final existingMembership = await (db.select(db.spaceMembers)
        ..where(
          (t) =>
              t.spaceId.equals(resolvedPersonalSpaceId) &
              t.personId.equals(resolvedSelfId),
        ))
      .getSingleOrNull();

  if (existingMembership == null) {
    final canonicalMemberId =
        (resolvedPersonalSpaceId == defaultPersonalSpaceId &&
                resolvedSelfId == selfPersonId)
            ? 'member_personal_self'
            : 'member_${resolvedPersonalSpaceId}_$resolvedSelfId';
    final idTaken = await (db.select(db.spaceMembers)
          ..where((t) => t.id.equals(canonicalMemberId)))
        .getSingleOrNull();
    final memberId = idTaken == null
        ? canonicalMemberId
        : 'member_${resolvedPersonalSpaceId}_${resolvedSelfId}_$now';
    await db.into(db.spaceMembers).insert(
          SpaceMembersCompanion.insert(
            id: memberId,
            spaceId: resolvedPersonalSpaceId,
            personId: resolvedSelfId,
            role: Value(MemberRole.owner.name),
            joinedAt: now,
            createdAt: now,
            updatedAt: now,
          ),
          mode: InsertMode.insertOrIgnore,
        );
  } else if (existingMembership.deletedAt != null ||
      existingMembership.role != MemberRole.owner.name) {
    await (db.update(db.spaceMembers)
          ..where((t) => t.id.equals(existingMembership.id)))
        .write(
      SpaceMembersCompanion(
        role: Value(MemberRole.owner.name),
        deletedAt: const Value(null),
        updatedAt: Value(now),
      ),
    );
  }
}

class _CategorySeed {
  final String id;
  final String name;
  final String iconKey;
  final String colorKey;
  final String kind;
  final int position;

  const _CategorySeed({
    required this.id,
    required this.name,
    required this.iconKey,
    required this.colorKey,
    required this.kind,
    required this.position,
  });
}
