import 'package:flutter/material.dart' show ThemeMode;
import 'package:shared_preferences/shared_preferences.dart';

import 'preferences_repository.dart';

/// [SharedPreferences]-backed implementation of [PreferencesRepository].
class SharedPreferencesRepository implements PreferencesRepository {
  static const String themeModeKey = 'pref_theme_mode';
  static const String defaultCurrencyKey = 'pref_default_currency';
  static const String trimZeroDecimalsKey = 'pref_trim_zero_decimals';
  static const String lastUsedSpaceIdKey = 'pref_last_used_space_id';

  static const ThemeMode _defaultThemeMode = ThemeMode.system;
  static const String _defaultCurrencyCode = 'INR';
  static const bool _defaultTrimZeroDecimals = true;

  final SharedPreferences _prefs;

  SharedPreferencesRepository(this._prefs);

  @override
  ThemeMode getThemeMode() {
    final raw = _prefs.get(themeModeKey);
    if (raw is! String) return _defaultThemeMode;
    return switch (raw.trim().toLowerCase()) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      'system' => ThemeMode.system,
      _ => _defaultThemeMode,
    };
  }

  @override
  Future<void> setThemeMode(ThemeMode mode) async {
    await _prefs.setString(themeModeKey, switch (mode) {
      ThemeMode.light => 'light',
      ThemeMode.dark => 'dark',
      ThemeMode.system => 'system',
    });
  }

  @override
  String getDefaultCurrencyCode() {
    final raw = _prefs.get(defaultCurrencyKey);
    if (raw is! String) return _defaultCurrencyCode;
    final normalized = raw.trim().toUpperCase();
    return normalized.isEmpty ? _defaultCurrencyCode : normalized;
  }

  @override
  Future<void> setDefaultCurrencyCode(String code) async {
    await _prefs.setString(defaultCurrencyKey, code.trim().toUpperCase());
  }

  @override
  bool getTrimZeroDecimals() {
    final raw = _prefs.get(trimZeroDecimalsKey);
    if (raw is bool) return raw;
    return _defaultTrimZeroDecimals;
  }

  @override
  Future<void> setTrimZeroDecimals(bool trim) async {
    await _prefs.setBool(trimZeroDecimalsKey, trim);
  }

  @override
  String? getLastUsedSpaceId() {
    final raw = _prefs.get(lastUsedSpaceIdKey);
    if (raw is! String || raw.trim().isEmpty) return null;
    return raw;
  }

  @override
  Future<void> setLastUsedSpaceId(String? spaceId) async {
    if (spaceId == null) {
      await _prefs.remove(lastUsedSpaceIdKey);
      return;
    }
    await _prefs.setString(lastUsedSpaceIdKey, spaceId);
  }
}
