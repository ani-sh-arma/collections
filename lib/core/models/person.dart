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
  final String currencyCode;

  const PersonSpaceBalance({
    required this.spaceId,
    required this.spaceTitle,
    required this.netMinor,
    this.currencyCode = 'INR',
  });

  PersonSpaceBalance copyWith({
    String? spaceId,
    String? spaceTitle,
    int? netMinor,
    String? currencyCode,
  }) {
    return PersonSpaceBalance(
      spaceId: spaceId ?? this.spaceId,
      spaceTitle: spaceTitle ?? this.spaceTitle,
      netMinor: netMinor ?? this.netMinor,
      currencyCode: currencyCode ?? this.currencyCode,
    );
  }

  Map<String, Object?> toJson() {
    return {
      'spaceId': spaceId,
      'spaceTitle': spaceTitle,
      'netMinor': netMinor,
      'currencyCode': currencyCode,
    };
  }

  factory PersonSpaceBalance.fromJson(Map<String, Object?> json) {
    final rawCurrency = jsonString(json, 'currencyCode', 'INR').trim().toUpperCase();
    return PersonSpaceBalance(
      spaceId: jsonString(json, 'spaceId'),
      spaceTitle: jsonString(json, 'spaceTitle'),
      netMinor: jsonInt(json, 'netMinor'),
      currencyCode: rawCurrency.isEmpty ? 'INR' : rawCurrency,
    );
  }

  @override
  List<Object?> get props => [spaceId, spaceTitle, netMinor, currencyCode];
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

  /// Non-zero net balances summed per normalized ISO currency code, sorted
  /// alphabetically by currency code.
  Map<String, int> get totalsByCurrencyMinor {
    final sums = <String, int>{};
    for (final item in breakdown) {
      final raw = item.currencyCode.trim().toUpperCase();
      final code = raw.isEmpty ? 'INR' : raw;
      sums[code] = (sums[code] ?? 0) + item.netMinor;
    }
    final nonZeroKeys = sums.entries
        .where((e) => e.value != 0)
        .map((e) => e.key)
        .toList()
      ..sort();
    return {for (final k in nonZeroKeys) k: sums[k]!};
  }

  /// Whether all per-currency net balances are zero.
  bool get isSettled => totalsByCurrencyMinor.isEmpty;

  /// Whether this person has non-zero balances across more than one currency.
  bool get hasMultipleCurrencies => totalsByCurrencyMinor.length > 1;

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
