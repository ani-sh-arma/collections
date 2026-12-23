import 'package:flutter/foundation.dart' show ValueListenable, ValueNotifier;
import 'package:flutter/material.dart' show ThemeMode;
import 'package:shared_preferences/shared_preferences.dart';

import 'preferences_repository.dart';

/// [SharedPreferences]-backed implementation of [PreferencesRepository].
class SharedPreferencesRepository implements PreferencesRepository {
  static const String themeModeKey = 'pref_theme_mode';
  static const String defaultCurrencyKey = 'pref_default_currency';
  static const String trimZeroDecimalsKey = 'pref_trim_zero_decimals';
  static const String lastUsedSpaceIdKey = 'pref_last_used_space_id';
  static const String hasCompletedNameSetupKey = 'pref_has_completed_name_setup';

  static const ThemeMode _defaultThemeMode = ThemeMode.system;
  static const bool _defaultTrimZeroDecimals = true;

  final SharedPreferences _prefs;
  late final ValueNotifier<UserPreferences> _preferencesNotifier;

  SharedPreferencesRepository(this._prefs) {
    _preferencesNotifier = ValueNotifier<UserPreferences>(
      UserPreferences(
        defaultCurrencyCode: getDefaultCurrencyCode(),
        trimZeroDecimals: getTrimZeroDecimals(),
      ),
    );
  }

  @override
  ValueListenable<UserPreferences> get preferencesListenable =>
      _preferencesNotifier;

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
    if (raw is! String) return UserPreferences.defaultCurrency;
    return normalizePreferenceCurrencyCode(raw);
  }

  @override
  Future<void> setDefaultCurrencyCode(String code) async {
    final normalized = normalizePreferenceCurrencyCode(code);
    await _prefs.setString(defaultCurrencyKey, normalized);
    _preferencesNotifier.value = _preferencesNotifier.value.copyWith(
      defaultCurrencyCode: normalized,
    );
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
    _preferencesNotifier.value = _preferencesNotifier.value.copyWith(
      trimZeroDecimals: trim,
    );
  }

  @override
  String? getLastUsedSpaceId() {
    final raw = _prefs.get(lastUsedSpaceIdKey);
    if (raw is! String) return null;
    return normalizePreferenceSpaceId(raw);
  }

  @override
  Future<void> setLastUsedSpaceId(String? spaceId) async {
    final normalized = normalizePreferenceSpaceId(spaceId);
    if (normalized == null) {
      await _prefs.remove(lastUsedSpaceIdKey);
      return;
    }
    await _prefs.setString(lastUsedSpaceIdKey, normalized);
  }

  @override
  bool getHasCompletedNameSetup() {
    final raw = _prefs.get(hasCompletedNameSetupKey);
    return raw is bool ? raw : false;
  }

  @override
  Future<void> setHasCompletedNameSetup(bool completed) async {
    await _prefs.setBool(hasCompletedNameSetupKey, completed);
  }
}
