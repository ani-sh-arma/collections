/// Shared internal helpers for v2 Equatable models.
library;

/// Sentinel object used in `copyWith` methods so nullable fields can be
/// explicitly cleared to `null`.
const Object modelUnset = Object();

/// Resolves a nullable `copyWith` parameter against its current field value.
T? resolveNullable<T>(Object? value, T? current) {
  return identical(value, modelUnset) ? current : value as T?;
}

String jsonString(
  Map<String, Object?> json,
  String key, [
  String fallback = '',
]) {
  final value = json[key];
  return value is String ? value : fallback;
}

String? jsonNullableString(Map<String, Object?> json, String key) {
  final value = json[key];
  return value is String ? value : null;
}

int jsonInt(Map<String, Object?> json, String key, [int fallback = 0]) {
  final value = json[key];
  if (value is int) return value;
  if (value is num && value.isFinite) return value.toInt();
  return fallback;
}

int? jsonNullableInt(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value is int) return value;
  if (value is num && value.isFinite) return value.toInt();
  return null;
}

double? jsonNullableDouble(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value is double) return value;
  if (value is num) return value.toDouble();
  return null;
}

bool jsonBool(Map<String, Object?> json, String key, [bool fallback = false]) {
  final value = json[key];
  return value is bool ? value : fallback;
}

bool? jsonNullableBool(Map<String, Object?> json, String key) {
  final value = json[key];
  return value is bool ? value : null;
}

List<String> jsonStringList(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value is! Iterable) return const [];
  return [
    for (final item in value)
      if (item is String) item,
  ];
}

Map<String, Object?> jsonObjectMap(Object? raw) {
  if (raw is Map<String, Object?>) return raw;
  if (raw is Map) {
    return {
      for (final entry in raw.entries)
        if (entry.key is String) entry.key as String: entry.value,
    };
  }
  return const {};
}

List<T> jsonObjectList<T>(
  Map<String, Object?> json,
  String key,
  T Function(Map<String, Object?>) fromJson,
) {
  final value = json[key];
  if (value is! Iterable) return const [];
  return [
    for (final item in value)
      if (item is Map) fromJson(jsonObjectMap(item)),
  ];
}

Map<String, int> jsonStringIntMap(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value is! Map) return const {};
  final result = <String, int>{};
  for (final entry in value.entries) {
    final k = entry.key;
    final v = entry.value;
    if (k is String && v is num && v.isFinite) {
      result[k] = v.toInt();
    }
  }
  return result;
}
