import 'package:collections/app/theme_cubit.dart';
import 'package:collections/core/repositories/preferences_repository.dart';
import 'package:collections/core/repositories/shared_preferences_repository.dart';
import 'package:flutter/material.dart' show ThemeMode;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('SharedPreferencesRepository', () {
    test('returns defaults when no keys are stored', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final repo = SharedPreferencesRepository(prefs);

      expect(repo.getThemeMode(), ThemeMode.system);
      expect(repo.getDefaultCurrencyCode(), 'INR');
      expect(repo.getTrimZeroDecimals(), isTrue);
      expect(repo.getLastUsedSpaceId(), isNull);
      expect(repo.getHasCompletedNameSetup(), isFalse);
    });

    test('persists and reads back valid values using expected keys', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final repo = SharedPreferencesRepository(prefs);

      await repo.setThemeMode(ThemeMode.dark);
      await repo.setDefaultCurrencyCode('  usd ');
      await repo.setTrimZeroDecimals(false);
      await repo.setLastUsedSpaceId('space-123');
      await repo.setHasCompletedNameSetup(true);

      expect(prefs.getString('pref_theme_mode'), 'dark');
      expect(prefs.getString('pref_default_currency'), 'USD');
      expect(prefs.getBool('pref_trim_zero_decimals'), isFalse);
      expect(prefs.getString('pref_last_used_space_id'), 'space-123');
      expect(prefs.getBool('pref_has_completed_name_setup'), isTrue);

      expect(repo.getThemeMode(), ThemeMode.dark);
      expect(repo.getDefaultCurrencyCode(), 'USD');
      expect(repo.getTrimZeroDecimals(), isFalse);
      expect(repo.getLastUsedSpaceId(), 'space-123');
      expect(repo.getHasCompletedNameSetup(), isTrue);

      await repo.setThemeMode(ThemeMode.light);
      expect(prefs.getString('pref_theme_mode'), 'light');
      expect(repo.getThemeMode(), ThemeMode.light);

      await repo.setThemeMode(ThemeMode.system);
      expect(prefs.getString('pref_theme_mode'), 'system');
      expect(repo.getThemeMode(), ThemeMode.system);
    });

    test('removes last used space key when set to null or blank', () async {
      SharedPreferences.setMockInitialValues({
        'pref_last_used_space_id': 'space-abc',
      });
      final prefs = await SharedPreferences.getInstance();
      final repo = SharedPreferencesRepository(prefs);

      expect(repo.getLastUsedSpaceId(), 'space-abc');

      await repo.setLastUsedSpaceId(null);

      expect(prefs.containsKey('pref_last_used_space_id'), isFalse);
      expect(repo.getLastUsedSpaceId(), isNull);

      await repo.setLastUsedSpaceId('  space-xyz  ');
      expect(prefs.getString('pref_last_used_space_id'), 'space-xyz');
      expect(repo.getLastUsedSpaceId(), 'space-xyz');

      await repo.setLastUsedSpaceId('   ');
      expect(prefs.containsKey('pref_last_used_space_id'), isFalse);
      expect(repo.getLastUsedSpaceId(), isNull);
    });

    test('normalizes blank currency code to INR on write and notifies listeners', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final repo = SharedPreferencesRepository(prefs);

      final snapshots = <UserPreferences>[];
      void listener() => snapshots.add(repo.preferencesListenable.value);
      repo.preferencesListenable.addListener(listener);
      addTearDown(() => repo.preferencesListenable.removeListener(listener));

      expect(
        repo.preferencesListenable.value,
        const UserPreferences(
          defaultCurrencyCode: 'INR',
          trimZeroDecimals: true,
        ),
      );

      await repo.setDefaultCurrencyCode('  eur ');
      await repo.setDefaultCurrencyCode('   ');
      expect(prefs.getString('pref_default_currency'), 'INR');
      expect(repo.getDefaultCurrencyCode(), 'INR');

      await repo.setTrimZeroDecimals(false);
      expect(snapshots, const [
        UserPreferences(defaultCurrencyCode: 'EUR', trimZeroDecimals: true),
        UserPreferences(defaultCurrencyCode: 'INR', trimZeroDecimals: true),
        UserPreferences(defaultCurrencyCode: 'INR', trimZeroDecimals: false),
      ]);
    });

    test('falls back to defaults for malformed string values', () async {
      SharedPreferences.setMockInitialValues({
        'pref_theme_mode': 'sepia',
        'pref_default_currency': '   ',
        'pref_last_used_space_id': '   ',
      });
      final prefs = await SharedPreferences.getInstance();
      final repo = SharedPreferencesRepository(prefs);

      expect(repo.getThemeMode(), ThemeMode.system);
      expect(repo.getDefaultCurrencyCode(), 'INR');
      expect(repo.getLastUsedSpaceId(), isNull);
    });

    test('falls back to defaults for malformed value types', () async {
      SharedPreferences.setMockInitialValues({
        'pref_theme_mode': 42,
        'pref_default_currency': true,
        'pref_trim_zero_decimals': 'yes',
        'pref_last_used_space_id': 99,
        'pref_has_completed_name_setup': 'yes',
      });
      final prefs = await SharedPreferences.getInstance();
      final repo = SharedPreferencesRepository(prefs);

      expect(repo.getThemeMode(), ThemeMode.system);
      expect(repo.getDefaultCurrencyCode(), 'INR');
      expect(repo.getTrimZeroDecimals(), isTrue);
      expect(repo.getLastUsedSpaceId(), isNull);
      expect(repo.getHasCompletedNameSetup(), isFalse);
    });

    test('normalizes stored lowercase currency codes on read', () async {
      SharedPreferences.setMockInitialValues({
        'pref_default_currency': ' eur ',
        'pref_theme_mode': ' DARK ',
      });
      final prefs = await SharedPreferences.getInstance();
      final repo = SharedPreferencesRepository(prefs);

      expect(repo.getDefaultCurrencyCode(), 'EUR');
      expect(repo.getThemeMode(), ThemeMode.dark);
    });
  });

  group('InMemoryPreferencesRepository', () {
    test('uses expected defaults and updates values in memory', () async {
      final repo = InMemoryPreferencesRepository();

      expect(repo.getThemeMode(), ThemeMode.system);
      expect(repo.getDefaultCurrencyCode(), 'INR');
      expect(repo.getTrimZeroDecimals(), isTrue);
      expect(repo.getLastUsedSpaceId(), isNull);
      expect(repo.getHasCompletedNameSetup(), isTrue);

      await repo.setThemeMode(ThemeMode.light);
      await repo.setDefaultCurrencyCode('  gbp ');
      await repo.setTrimZeroDecimals(false);
      await repo.setLastUsedSpaceId('space-1');
      await repo.setHasCompletedNameSetup(false);

      expect(repo.getThemeMode(), ThemeMode.light);
      expect(repo.getDefaultCurrencyCode(), 'GBP');
      expect(repo.getTrimZeroDecimals(), isFalse);
      expect(repo.getLastUsedSpaceId(), 'space-1');
      expect(repo.getHasCompletedNameSetup(), isFalse);

      await repo.setLastUsedSpaceId(null);
      expect(repo.getLastUsedSpaceId(), isNull);
    });

    test('falls back to INR when currency code is blank and notifies listeners', () async {
      final repo = InMemoryPreferencesRepository(
        defaultCurrencyCode: '  ',
        lastUsedSpaceId: '   ',
      );
      expect(repo.getDefaultCurrencyCode(), 'INR');
      expect(repo.getLastUsedSpaceId(), isNull);

      final snapshots = <UserPreferences>[];
      void listener() => snapshots.add(repo.preferencesListenable.value);
      repo.preferencesListenable.addListener(listener);
      addTearDown(() => repo.preferencesListenable.removeListener(listener));

      await repo.setDefaultCurrencyCode('eur');
      await repo.setDefaultCurrencyCode('   ');
      await repo.setTrimZeroDecimals(false);
      await repo.setLastUsedSpaceId('  space-2  ');
      expect(repo.getLastUsedSpaceId(), 'space-2');
      await repo.setLastUsedSpaceId('   ');

      expect(repo.getDefaultCurrencyCode(), 'INR');
      expect(repo.getLastUsedSpaceId(), isNull);
      expect(snapshots, const [
        UserPreferences(defaultCurrencyCode: 'EUR', trimZeroDecimals: true),
        UserPreferences(defaultCurrencyCode: 'INR', trimZeroDecimals: true),
        UserPreferences(defaultCurrencyCode: 'INR', trimZeroDecimals: false),
      ]);
    });

    test('accepts custom initial values', () async {
      final repo = InMemoryPreferencesRepository(
        themeMode: ThemeMode.dark,
        defaultCurrencyCode: 'usd',
        trimZeroDecimals: false,
        lastUsedSpaceId: 'space-init',
        hasCompletedNameSetup: false,
      );

      expect(repo.getThemeMode(), ThemeMode.dark);
      expect(repo.getDefaultCurrencyCode(), 'USD');
      expect(repo.getTrimZeroDecimals(), isFalse);
      expect(repo.getLastUsedSpaceId(), 'space-init');
      expect(repo.getHasCompletedNameSetup(), isFalse);

      await repo.setHasCompletedNameSetup(true);
      expect(repo.getHasCompletedNameSetup(), isTrue);
    });
  });

  group('ThemeCubit', () {
    test('initializes from repository theme mode', () {
      final repo = InMemoryPreferencesRepository(themeMode: ThemeMode.dark);
      final cubit = ThemeCubit(repo);
      addTearDown(cubit.close);

      expect(cubit.state, ThemeMode.dark);
    });

    test('emits immediately on change, skips duplicate emissions, and persists', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final repo = SharedPreferencesRepository(prefs);
      final cubit = ThemeCubit(repo);
      addTearDown(cubit.close);

      final emissions = <ThemeMode>[];
      final sub = cubit.stream.listen(emissions.add);
      addTearDown(sub.cancel);

      expect(cubit.state, ThemeMode.system);

      final darkFuture = cubit.setThemeMode(ThemeMode.dark);
      // Emits synchronously before awaiting persistence.
      expect(cubit.state, ThemeMode.dark);
      await darkFuture;
      expect(repo.getThemeMode(), ThemeMode.dark);
      expect(prefs.getString('pref_theme_mode'), 'dark');

      await cubit.setThemeMode(ThemeMode.dark);
      await cubit.setThemeMode(ThemeMode.light);
      await pumpEventQueue();

      expect(emissions, [ThemeMode.dark, ThemeMode.light]);
      expect(repo.getThemeMode(), ThemeMode.light);
      expect(prefs.getString('pref_theme_mode'), 'light');
    });
  });
}
