import 'package:flutter/material.dart' show ThemeMode;
import 'package:flutter_bloc/flutter_bloc.dart';

import '../core/repositories/preferences_repository.dart';

/// Holds and persists the active [ThemeMode].
class ThemeCubit extends Cubit<ThemeMode> {
  final PreferencesRepository _prefs;

  ThemeCubit(this._prefs) : super(_prefs.getThemeMode());

  Future<void> setThemeMode(ThemeMode mode) async {
    if (state != mode) {
      emit(mode);
    }
    await _prefs.setThemeMode(mode);
  }
}
