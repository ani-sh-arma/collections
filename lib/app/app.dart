import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../core/di/service_locator.dart';
import '../core/repositories/preferences_repository.dart';
import '../design/design.dart';
import 'router.dart';
import 'theme_cubit.dart';

/// Root widget wiring theming, routing, and storage-initialization recovery.
class CollectionsApp extends StatelessWidget {
  final Object? initError;
  final VoidCallback? onRetryInit;
  final PreferencesRepository? preferencesRepository;

  const CollectionsApp({
    super.key,
    this.initError,
    this.onRetryInit,
    this.preferencesRepository,
  });

  Widget _applyOverlayStyle(BuildContext context, Widget? child) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: AppTheme.overlayStyleFor(Theme.of(context).brightness),
      child: child ?? const SizedBox.shrink(),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (initError != null) {
      return MaterialApp(
        title: 'Collections',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light,
        darkTheme: AppTheme.dark,
        themeMode: ThemeMode.system,
        builder: _applyOverlayStyle,
        home: Scaffold(
          body: ErrorRecoveryView(
            title: 'Could not open storage',
            message: initError.toString(),
            onRetry: onRetryInit,
          ),
        ),
      );
    }

    return BlocProvider<ThemeCubit>(
      create: (_) =>
          ThemeCubit(preferencesRepository ?? sl<PreferencesRepository>()),
      child: BlocBuilder<ThemeCubit, ThemeMode>(
        builder: (context, themeMode) {
          return MaterialApp(
            title: 'Collections',
            debugShowCheckedModeBanner: false,
            theme: AppTheme.light,
            darkTheme: AppTheme.dark,
            themeMode: themeMode,
            initialRoute: AppRoutes.home,
            onGenerateRoute: AppRouter.onGenerateRoute,
            builder: _applyOverlayStyle,
          );
        },
      ),
    );
  }
}
