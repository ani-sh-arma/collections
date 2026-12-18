import 'package:collections/core/sync/sync_types.dart';
import 'package:equatable/equatable.dart';

import 'enums.dart';
import 'model_helpers.dart';

class PlanItem extends Equatable {
  final String id;
  final String spaceId;
  final String title;
  final String? note;
  final String? categoryId;
  final String? ownerPersonId;
  final int estimatedMinor;
  final PlanItemStatus status;
  final int position;
  final int? dueAtMs;
  final SyncMetadata sync;

  const PlanItem({
    required this.id,
    required this.spaceId,
    required this.title,
    this.note,
    this.categoryId,
    this.ownerPersonId,
    this.estimatedMinor = 0,
    this.status = PlanItemStatus.planned,
    this.position = 0,
    this.dueAtMs,
    required this.sync,
  });

  PlanItem copyWith({
    String? id,
    String? spaceId,
    String? title,
    Object? note = modelUnset,
    Object? categoryId = modelUnset,
    Object? ownerPersonId = modelUnset,
    int? estimatedMinor,
    PlanItemStatus? status,
    int? position,
    Object? dueAtMs = modelUnset,
    SyncMetadata? sync,
  }) {
    return PlanItem(
      id: id ?? this.id,
      spaceId: spaceId ?? this.spaceId,
      title: title ?? this.title,
      note: resolveNullable<String>(note, this.note),
      categoryId: resolveNullable<String>(categoryId, this.categoryId),
      ownerPersonId: resolveNullable<String>(ownerPersonId, this.ownerPersonId),
      estimatedMinor: estimatedMinor ?? this.estimatedMinor,
      status: status ?? this.status,
      position: position ?? this.position,
      dueAtMs: resolveNullable<int>(dueAtMs, this.dueAtMs),
      sync: sync ?? this.sync,
    );
  }

  Map<String, Object?> toJson() {
    return {
      'id': id,
      'spaceId': spaceId,
      'title': title,
      'note': note,
      'categoryId': categoryId,
      'ownerPersonId': ownerPersonId,
      'estimatedMinor': estimatedMinor,
      'status': status.name,
      'position': position,
      'dueAtMs': dueAtMs,
      ...sync.toJson(),
    };
  }

  factory PlanItem.fromJson(Map<String, Object?> json) {
    return PlanItem(
      id: jsonString(json, 'id'),
      spaceId: jsonString(json, 'spaceId'),
      title: jsonString(json, 'title'),
      note: jsonNullableString(json, 'note'),
      categoryId: jsonNullableString(json, 'categoryId'),
      ownerPersonId: jsonNullableString(json, 'ownerPersonId'),
      estimatedMinor: jsonInt(json, 'estimatedMinor'),
      status: enumFromName(
        PlanItemStatus.values,
        json['status'],
        PlanItemStatus.planned,
      ),
      position: jsonInt(json, 'position'),
      dueAtMs: jsonNullableInt(json, 'dueAtMs'),
      sync: SyncMetadata.fromJson(json),
    );
  }

  @override
  List<Object?> get props => [
    id,
    spaceId,
    title,
    note,
    categoryId,
    ownerPersonId,
    estimatedMinor,
    status,
    position,
    dueAtMs,
    sync,
  ];
}

class PlanItemWithActual extends Equatable {
  final PlanItem item;
  final int actualMinor;

  const PlanItemWithActual({required this.item, this.actualMinor = 0});

  int get varianceMinor => item.estimatedMinor - actualMinor;

  PlanItemWithActual copyWith({PlanItem? item, int? actualMinor}) {
    return PlanItemWithActual(
      item: item ?? this.item,
      actualMinor: actualMinor ?? this.actualMinor,
    );
  }

  @override
  List<Object?> get props => [item, actualMinor];
}
