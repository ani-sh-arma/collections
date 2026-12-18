import 'package:collections/core/sync/sync_types.dart';
import 'package:equatable/equatable.dart';

import 'enums.dart';
import 'model_helpers.dart';

class Category extends Equatable {
  final String id;
  final String name;
  final String iconKey;
  final String colorKey;
  final CategoryKind kind;
  final bool isSystem;
  final int position;
  final SyncMetadata sync;

  const Category({
    required this.id,
    required this.name,
    this.iconKey = '',
    this.colorKey = '',
    this.kind = CategoryKind.expense,
    this.isSystem = false,
    this.position = 0,
    required this.sync,
  });

  Category copyWith({
    String? id,
    String? name,
    String? iconKey,
    String? colorKey,
    CategoryKind? kind,
    bool? isSystem,
    int? position,
    SyncMetadata? sync,
  }) {
    return Category(
      id: id ?? this.id,
      name: name ?? this.name,
      iconKey: iconKey ?? this.iconKey,
      colorKey: colorKey ?? this.colorKey,
      kind: kind ?? this.kind,
      isSystem: isSystem ?? this.isSystem,
      position: position ?? this.position,
      sync: sync ?? this.sync,
    );
  }

  Map<String, Object?> toJson() {
    return {
      'id': id,
      'name': name,
      'iconKey': iconKey,
      'colorKey': colorKey,
      'kind': kind.name,
      'isSystem': isSystem,
      'position': position,
      ...sync.toJson(),
    };
  }

  factory Category.fromJson(Map<String, Object?> json) {
    return Category(
      id: jsonString(json, 'id'),
      name: jsonString(json, 'name'),
      iconKey: jsonString(json, 'iconKey'),
      colorKey: jsonString(json, 'colorKey'),
      kind: enumFromName(
        CategoryKind.values,
        json['kind'],
        CategoryKind.expense,
      ),
      isSystem: jsonBool(json, 'isSystem'),
      position: jsonInt(json, 'position'),
      sync: SyncMetadata.fromJson(json),
    );
  }

  @override
  List<Object?> get props => [
    id,
    name,
    iconKey,
    colorKey,
    kind,
    isSystem,
    position,
    sync,
  ];
}
