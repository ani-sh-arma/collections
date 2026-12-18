import 'package:collections/core/sync/sync_types.dart';
import 'package:equatable/equatable.dart';

import 'enums.dart';
import 'model_helpers.dart';

class Settlement extends Equatable {
  final String id;
  final String spaceId;
  final String fromPersonId;
  final String toPersonId;
  final int amountMinor;
  final PaymentMethod paymentMethod;
  final String? note;
  final int settledAtMs;
  final SyncMetadata sync;

  const Settlement({
    required this.id,
    required this.spaceId,
    required this.fromPersonId,
    required this.toPersonId,
    required this.amountMinor,
    this.paymentMethod = PaymentMethod.upi,
    this.note,
    required this.settledAtMs,
    required this.sync,
  });

  Settlement copyWith({
    String? id,
    String? spaceId,
    String? fromPersonId,
    String? toPersonId,
    int? amountMinor,
    PaymentMethod? paymentMethod,
    Object? note = modelUnset,
    int? settledAtMs,
    SyncMetadata? sync,
  }) {
    return Settlement(
      id: id ?? this.id,
      spaceId: spaceId ?? this.spaceId,
      fromPersonId: fromPersonId ?? this.fromPersonId,
      toPersonId: toPersonId ?? this.toPersonId,
      amountMinor: amountMinor ?? this.amountMinor,
      paymentMethod: paymentMethod ?? this.paymentMethod,
      note: resolveNullable<String>(note, this.note),
      settledAtMs: settledAtMs ?? this.settledAtMs,
      sync: sync ?? this.sync,
    );
  }

  Map<String, Object?> toJson() {
    return {
      'id': id,
      'spaceId': spaceId,
      'fromPersonId': fromPersonId,
      'toPersonId': toPersonId,
      'amountMinor': amountMinor,
      'paymentMethod': paymentMethod.name,
      'note': note,
      'settledAtMs': settledAtMs,
      ...sync.toJson(),
    };
  }

  factory Settlement.fromJson(Map<String, Object?> json) {
    return Settlement(
      id: jsonString(json, 'id'),
      spaceId: jsonString(json, 'spaceId'),
      fromPersonId: jsonString(json, 'fromPersonId'),
      toPersonId: jsonString(json, 'toPersonId'),
      amountMinor: jsonInt(json, 'amountMinor'),
      paymentMethod: enumFromName(
        PaymentMethod.values,
        json['paymentMethod'],
        PaymentMethod.upi,
      ),
      note: jsonNullableString(json, 'note'),
      settledAtMs: jsonInt(json, 'settledAtMs'),
      sync: SyncMetadata.fromJson(json),
    );
  }

  @override
  List<Object?> get props => [
    id,
    spaceId,
    fromPersonId,
    toPersonId,
    amountMinor,
    paymentMethod,
    note,
    settledAtMs,
    sync,
  ];
}
