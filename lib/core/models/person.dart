import 'package:collections/core/sync/sync_types.dart';
import 'package:equatable/equatable.dart';

import 'model_helpers.dart';

class Person extends Equatable {
  final String id;
  final String name;
  final String? phone;
  final String? upiId;
  final String? note;
  final bool isSelf;
  final String avatarColorKey;
  final SyncMetadata sync;

  const Person({
    required this.id,
    required this.name,
    this.phone,
    this.upiId,
    this.note,
    this.isSelf = false,
    this.avatarColorKey = '',
    required this.sync,
  });

  Person copyWith({
    String? id,
    String? name,
    Object? phone = modelUnset,
    Object? upiId = modelUnset,
    Object? note = modelUnset,
    bool? isSelf,
    String? avatarColorKey,
    SyncMetadata? sync,
  }) {
    return Person(
      id: id ?? this.id,
      name: name ?? this.name,
      phone: resolveNullable<String>(phone, this.phone),
      upiId: resolveNullable<String>(upiId, this.upiId),
      note: resolveNullable<String>(note, this.note),
      isSelf: isSelf ?? this.isSelf,
      avatarColorKey: avatarColorKey ?? this.avatarColorKey,
      sync: sync ?? this.sync,
    );
  }

  Map<String, Object?> toJson() {
    return {
      'id': id,
      'name': name,
      'phone': phone,
      'upiId': upiId,
      'note': note,
      'isSelf': isSelf,
      'avatarColorKey': avatarColorKey,
      ...sync.toJson(),
    };
  }

  factory Person.fromJson(Map<String, Object?> json) {
    return Person(
      id: jsonString(json, 'id'),
      name: jsonString(json, 'name'),
      phone: jsonNullableString(json, 'phone'),
      upiId: jsonNullableString(json, 'upiId'),
      note: jsonNullableString(json, 'note'),
      isSelf: jsonBool(json, 'isSelf'),
      avatarColorKey: jsonString(json, 'avatarColorKey'),
      sync: SyncMetadata.fromJson(json),
    );
  }

  @override
  List<Object?> get props => [
    id,
    name,
    phone,
    upiId,
    note,
    isSelf,
    avatarColorKey,
    sync,
  ];
}

class PersonSpaceBalance extends Equatable {
  final String spaceId;
  final String spaceTitle;
  final int netMinor;

  const PersonSpaceBalance({
    required this.spaceId,
    required this.spaceTitle,
    required this.netMinor,
  });

  PersonSpaceBalance copyWith({
    String? spaceId,
    String? spaceTitle,
    int? netMinor,
  }) {
    return PersonSpaceBalance(
      spaceId: spaceId ?? this.spaceId,
      spaceTitle: spaceTitle ?? this.spaceTitle,
      netMinor: netMinor ?? this.netMinor,
    );
  }

  Map<String, Object?> toJson() {
    return {'spaceId': spaceId, 'spaceTitle': spaceTitle, 'netMinor': netMinor};
  }

  factory PersonSpaceBalance.fromJson(Map<String, Object?> json) {
    return PersonSpaceBalance(
      spaceId: jsonString(json, 'spaceId'),
      spaceTitle: jsonString(json, 'spaceTitle'),
      netMinor: jsonInt(json, 'netMinor'),
    );
  }

  @override
  List<Object?> get props => [spaceId, spaceTitle, netMinor];
}

class PersonCrossSpaceBalance extends Equatable {
  final Person person;
  final int totalNetMinor;
  final List<PersonSpaceBalance> breakdown;

  const PersonCrossSpaceBalance({
    required this.person,
    required this.totalNetMinor,
    this.breakdown = const [],
  });

  PersonCrossSpaceBalance copyWith({
    Person? person,
    int? totalNetMinor,
    List<PersonSpaceBalance>? breakdown,
  }) {
    return PersonCrossSpaceBalance(
      person: person ?? this.person,
      totalNetMinor: totalNetMinor ?? this.totalNetMinor,
      breakdown: breakdown ?? this.breakdown,
    );
  }

  @override
  List<Object?> get props => [person, totalNetMinor, breakdown];
}
