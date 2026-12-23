import 'package:equatable/equatable.dart';
import 'package:flutter/foundation.dart' show ValueListenable, ValueNotifier;
import 'package:flutter/material.dart' show ThemeMode;

/// Immutable snapshot of user preferences that UI views can react to.
class UserPreferences extends Equatable {
  static const String defaultCurrency = 'INR';

  final String defaultCurrencyCode;
  final bool trimZeroDecimals;

  const UserPreferences({
    this.defaultCurrencyCode = defaultCurrency,
    this.trimZeroDecimals = true,
  });

  UserPreferences copyWith({
    String? defaultCurrencyCode,
    bool? trimZeroDecimals,
  }) {
    return UserPreferences(
      defaultCurrencyCode: defaultCurrencyCode ?? this.defaultCurrencyCode,
      trimZeroDecimals: trimZeroDecimals ?? this.trimZeroDecimals,
    );
  }

  @override
  List<Object?> get props => [defaultCurrencyCode, trimZeroDecimals];
}

/// Normalizes a currency code to trimmed uppercase, falling back to `'INR'`.
String normalizePreferenceCurrencyCode(String code) {
  final normalized = code.trim().toUpperCase();
  return normalized.isEmpty ? UserPreferences.defaultCurrency : normalized;
}

/// Normalizes a space ID, treating `null` and blank strings as `null`.
String? normalizePreferenceSpaceId(String? spaceId) {
  if (spaceId == null) return null;
  final normalized = spaceId.trim();
  return normalized.isEmpty ? null : normalized;
}

/// Persistence contract for user-configurable app preferences.
abstract interface class PreferencesRepository {
  /// Reactive view of display-affecting preferences ([UserPreferences]).
  ValueListenable<UserPreferences> get preferencesListenable;

  ThemeMode getThemeMode();
  Future<void> setThemeMode(ThemeMode mode);

  String getDefaultCurrencyCode();
  Future<void> setDefaultCurrencyCode(String code);

  bool getTrimZeroDecimals();
  Future<void> setTrimZeroDecimals(bool trim);

  String? getLastUsedSpaceId();
  Future<void> setLastUsedSpaceId(String? spaceId);

  bool getHasCompletedNameSetup();
  Future<void> setHasCompletedNameSetup(bool completed);
}

/// In-memory [PreferencesRepository] for fast unit and widget tests.
class InMemoryPreferencesRepository implements PreferencesRepository {
  ThemeMode _themeMode;
  String _defaultCurrencyCode;
  bool _trimZeroDecimals;
  String? _lastUsedSpaceId;
  bool _hasCompletedNameSetup;
  late final ValueNotifier<UserPreferences> _preferencesNotifier;

  InMemoryPreferencesRepository({
    ThemeMode themeMode = ThemeMode.system,
    String defaultCurrencyCode = UserPreferences.defaultCurrency,
    bool trimZeroDecimals = true,
    String? lastUsedSpaceId,
    bool hasCompletedNameSetup = true,
  }) : _themeMode = themeMode,
       _defaultCurrencyCode =
           normalizePreferenceCurrencyCode(defaultCurrencyCode),
       _trimZeroDecimals = trimZeroDecimals,
       _lastUsedSpaceId = normalizePreferenceSpaceId(lastUsedSpaceId),
       _hasCompletedNameSetup = hasCompletedNameSetup {
    _preferencesNotifier = ValueNotifier<UserPreferences>(
      UserPreferences(
        defaultCurrencyCode: _defaultCurrencyCode,
        trimZeroDecimals: _trimZeroDecimals,
      ),
    );
  }

  @override
  ValueListenable<UserPreferences> get preferencesListenable =>
      _preferencesNotifier;

  @override
  ThemeMode getThemeMode() => _themeMode;

  @override
  Future<void> setThemeMode(ThemeMode mode) async {
    _themeMode = mode;
  }

  @override
  String getDefaultCurrencyCode() => _defaultCurrencyCode;

  @override
  Future<void> setDefaultCurrencyCode(String code) async {
    final normalized = normalizePreferenceCurrencyCode(code);
    _defaultCurrencyCode = normalized;
    _preferencesNotifier.value = _preferencesNotifier.value.copyWith(
      defaultCurrencyCode: normalized,
    );
  }

  @override
  bool getTrimZeroDecimals() => _trimZeroDecimals;

  @override
  Future<void> setTrimZeroDecimals(bool trim) async {
    _trimZeroDecimals = trim;
    _preferencesNotifier.value = _preferencesNotifier.value.copyWith(
      trimZeroDecimals: trim,
    );
  }

  @override
  String? getLastUsedSpaceId() => _lastUsedSpaceId;

  @override
  Future<void> setLastUsedSpaceId(String? spaceId) async {
    _lastUsedSpaceId = normalizePreferenceSpaceId(spaceId);
  }

  @override
  bool getHasCompletedNameSetup() => _hasCompletedNameSetup;

  @override
  Future<void> setHasCompletedNameSetup(bool completed) async {
    _hasCompletedNameSetup = completed;
  }
}
