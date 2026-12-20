import 'package:collections/core/sync/sync_types.dart';
import 'package:equatable/equatable.dart';

import 'enums.dart';
import 'model_helpers.dart';

class Space extends Equatable {
  final String id;
  final String title;
  final String description;
  final SpaceKind kind;
  final String currencyCode;
  final String iconKey;
  final String colorKey;
  final int? targetMinor;
  final int? perMemberTargetMinor;
  final int dateMs;
  final Set<SpaceModule> enabledModules;
  final bool isLocked;
  final bool isArchived;
  final bool isPinned;
  final bool isDefaultPersonal;
  final SyncMetadata sync;

  Space({
    required this.id,
    required this.title,
    this.description = '',
    required this.kind,
    this.currencyCode = 'INR',
    this.iconKey = '',
    this.colorKey = '',
    this.targetMinor,
    this.perMemberTargetMinor,
    required this.dateMs,
    Set<SpaceModule>? enabledModules,
    this.isLocked = false,
    this.isArchived = false,
    this.isPinned = false,
    this.isDefaultPersonal = false,
    required this.sync,
  }) : enabledModules = Set.unmodifiable(enabledModules ?? kind.defaultModules);

  Space copyWith({
    String? id,
    String? title,
    String? description,
    SpaceKind? kind,
    String? currencyCode,
    String? iconKey,
    String? colorKey,
    Object? targetMinor = modelUnset,
    Object? perMemberTargetMinor = modelUnset,
    int? dateMs,
    Set<SpaceModule>? enabledModules,
    bool? isLocked,
    bool? isArchived,
    bool? isPinned,
    bool? isDefaultPersonal,
    SyncMetadata? sync,
  }) {
    return Space(
      id: id ?? this.id,
      title: title ?? this.title,
      description: description ?? this.description,
      kind: kind ?? this.kind,
      currencyCode: currencyCode ?? this.currencyCode,
      iconKey: iconKey ?? this.iconKey,
      colorKey: colorKey ?? this.colorKey,
      targetMinor: resolveNullable<int>(targetMinor, this.targetMinor),
      perMemberTargetMinor: resolveNullable<int>(
        perMemberTargetMinor,
        this.perMemberTargetMinor,
      ),
      dateMs: dateMs ?? this.dateMs,
      enabledModules: enabledModules ?? this.enabledModules,
      isLocked: isLocked ?? this.isLocked,
      isArchived: isArchived ?? this.isArchived,
      isPinned: isPinned ?? this.isPinned,
      isDefaultPersonal: isDefaultPersonal ?? this.isDefaultPersonal,
      sync: sync ?? this.sync,
    );
  }

  Map<String, Object?> toJson() {
    final sortedModules = enabledModules.map((m) => m.name).toList()..sort();
    return {
      'id': id,
      'title': title,
      'description': description,
      'kind': kind.name,
      'currencyCode': currencyCode,
      'iconKey': iconKey,
      'colorKey': colorKey,
      'targetMinor': targetMinor,
      'perMemberTargetMinor': perMemberTargetMinor,
      'dateMs': dateMs,
      'enabledModules': sortedModules,
      'isLocked': isLocked,
      'isArchived': isArchived,
      'isPinned': isPinned,
      'isDefaultPersonal': isDefaultPersonal,
      ...sync.toJson(),
    };
  }

  factory Space.fromJson(Map<String, Object?> json) {
    final kind = enumFromName(
      SpaceKind.values,
      json['kind'],
      SpaceKind.personal,
    );
    final rawCurrency = jsonString(json, 'currencyCode', 'INR').trim();
    return Space(
      id: jsonString(json, 'id'),
      title: jsonString(json, 'title'),
      description: jsonString(json, 'description'),
      kind: kind,
      currencyCode: rawCurrency.isEmpty ? 'INR' : rawCurrency,
      iconKey: jsonString(json, 'iconKey'),
      colorKey: jsonString(json, 'colorKey'),
      targetMinor: jsonNullableInt(json, 'targetMinor'),
      perMemberTargetMinor: jsonNullableInt(json, 'perMemberTargetMinor'),
      dateMs: jsonInt(json, 'dateMs'),
      enabledModules: _parseModules(json['enabledModules'], kind),
      isLocked: jsonBool(json, 'isLocked'),
      isArchived: jsonBool(json, 'isArchived'),
      isPinned: jsonBool(json, 'isPinned'),
      isDefaultPersonal: jsonBool(json, 'isDefaultPersonal'),
      sync: SyncMetadata.fromJson(json),
    );
  }

  static Set<SpaceModule> _parseModules(Object? raw, SpaceKind kind) {
    if (raw is String) {
      return decodeModules(raw);
    }
    if (raw is Iterable) {
      final result = <SpaceModule>{};
      for (final item in raw) {
        if (item is String) {
          for (final module in SpaceModule.values) {
            if (module.name == item) {
              result.add(module);
              break;
            }
          }
        }
      }
      return result;
    }
    return kind.defaultModules;
  }

  @override
  List<Object?> get props => [
    id,
    title,
    description,
    kind,
    currencyCode,
    iconKey,
    colorKey,
    targetMinor,
    perMemberTargetMinor,
    dateMs,
    enabledModules,
    isLocked,
    isArchived,
    isPinned,
    isDefaultPersonal,
    sync,
  ];
}

class SpaceMember extends Equatable {
  final String id;
  final String spaceId;
  final String personId;
  final MemberRole role;
  final int joinedAtMs;
  final SyncMetadata sync;

  const SpaceMember({
    required this.id,
    required this.spaceId,
    required this.personId,
    this.role = MemberRole.member,
    required this.joinedAtMs,
    required this.sync,
  });

  SpaceMember copyWith({
    String? id,
    String? spaceId,
    String? personId,
    MemberRole? role,
    int? joinedAtMs,
    SyncMetadata? sync,
  }) {
    return SpaceMember(
      id: id ?? this.id,
      spaceId: spaceId ?? this.spaceId,
      personId: personId ?? this.personId,
      role: role ?? this.role,
      joinedAtMs: joinedAtMs ?? this.joinedAtMs,
      sync: sync ?? this.sync,
    );
  }

  Map<String, Object?> toJson() {
    return {
      'id': id,
      'spaceId': spaceId,
      'personId': personId,
      'role': role.name,
      'joinedAtMs': joinedAtMs,
      ...sync.toJson(),
    };
  }

  factory SpaceMember.fromJson(Map<String, Object?> json) {
    return SpaceMember(
      id: jsonString(json, 'id'),
      spaceId: jsonString(json, 'spaceId'),
      personId: jsonString(json, 'personId'),
      role: enumFromName(MemberRole.values, json['role'], MemberRole.member),
      joinedAtMs: jsonInt(json, 'joinedAtMs'),
      sync: SyncMetadata.fromJson(json),
    );
  }

  @override
  List<Object?> get props => [id, spaceId, personId, role, joinedAtMs, sync];
}

class SpaceSummary extends Equatable {
  final Space space;
  final int totalSpentMinor;
  final int totalCollectedMinor;
  final int userNetMinor;
  final int memberCount;
  final int paidRowCount;
  final int totalRowCount;

  const SpaceSummary({
    required this.space,
    this.totalSpentMinor = 0,
    this.totalCollectedMinor = 0,
    this.userNetMinor = 0,
    this.memberCount = 0,
    this.paidRowCount = 0,
    this.totalRowCount = 0,
  });

  SpaceSummary copyWith({
    Space? space,
    int? totalSpentMinor,
    int? totalCollectedMinor,
    int? userNetMinor,
    int? memberCount,
    int? paidRowCount,
    int? totalRowCount,
  }) {
    return SpaceSummary(
      space: space ?? this.space,
      totalSpentMinor: totalSpentMinor ?? this.totalSpentMinor,
      totalCollectedMinor: totalCollectedMinor ?? this.totalCollectedMinor,
      userNetMinor: userNetMinor ?? this.userNetMinor,
      memberCount: memberCount ?? this.memberCount,
      paidRowCount: paidRowCount ?? this.paidRowCount,
      totalRowCount: totalRowCount ?? this.totalRowCount,
    );
  }

  @override
  List<Object?> get props => [
    space,
    totalSpentMinor,
    totalCollectedMinor,
    userNetMinor,
    memberCount,
    paidRowCount,
    totalRowCount,
  ];
}
