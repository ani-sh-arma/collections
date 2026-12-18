import 'package:flutter/material.dart' show ThemeMode;

/// Persistence contract for user-configurable app preferences.
abstract interface class PreferencesRepository {
  ThemeMode getThemeMode();
  Future<void> setThemeMode(ThemeMode mode);

  String getDefaultCurrencyCode();
  Future<void> setDefaultCurrencyCode(String code);

  bool getTrimZeroDecimals();
  Future<void> setTrimZeroDecimals(bool trim);

  String? getLastUsedSpaceId();
  Future<void> setLastUsedSpaceId(String? spaceId);
}

/// In-memory [PreferencesRepository] for fast unit and widget tests.
class InMemoryPreferencesRepository implements PreferencesRepository {
  ThemeMode _themeMode;
  String _defaultCurrencyCode;
  bool _trimZeroDecimals;
  String? _lastUsedSpaceId;

  InMemoryPreferencesRepository({
    ThemeMode themeMode = ThemeMode.system,
    String defaultCurrencyCode = 'INR',
    bool trimZeroDecimals = true,
    String? lastUsedSpaceId,
  }) : _themeMode = themeMode,
       _defaultCurrencyCode = _normalizeCurrencyCode(defaultCurrencyCode),
       _trimZeroDecimals = trimZeroDecimals,
       _lastUsedSpaceId = lastUsedSpaceId;

  static String _normalizeCurrencyCode(String code) {
    final normalized = code.trim().toUpperCase();
    return normalized.isEmpty ? 'INR' : normalized;
  }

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
    _defaultCurrencyCode = _normalizeCurrencyCode(code);
  }

  @override
  bool getTrimZeroDecimals() => _trimZeroDecimals;

  @override
  Future<void> setTrimZeroDecimals(bool trim) async {
    _trimZeroDecimals = trim;
  }

  @override
  String? getLastUsedSpaceId() => _lastUsedSpaceId;

  @override
  Future<void> setLastUsedSpaceId(String? spaceId) async {
    _lastUsedSpaceId = spaceId;
  }
}
