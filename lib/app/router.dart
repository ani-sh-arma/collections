import 'package:flutter/material.dart';

import '../design/design.dart';
import '../features/import_export/import_export.dart';
import '../features/people/people.dart';
import '../features/settings/settings.dart';
import '../features/shell/app_shell.dart';
import '../features/space_detail/space_detail.dart';
import '../features/trash/trash.dart';

/// Named route constants for the application.
class AppRoutes {
  const AppRoutes._();

  static const String home = '/';
  static const String settings = '/settings';
  static const String trash = '/trash';
  static const String backupRestore = '/backup-restore';
  static const String spaceDetail = '/space';
  static const String personDetail = '/person';
}

/// Central route factory returning shared-axis transitions.
class AppRouter {
  const AppRouter._();

  static Route<dynamic> onGenerateRoute(RouteSettings settings) {
    switch (settings.name) {
      case AppRoutes.home:
        return SharedAxisRoute<void>(
          settings: settings,
          builder: (_) => const AppShell(),
        );
      case AppRoutes.settings:
        return SharedAxisRoute<void>(
          settings: settings,
          direction: SharedAxisDirection.horizontal,
          builder: (_) => const SettingsPage(),
        );
      case AppRoutes.trash:
        return SharedAxisRoute<void>(
          settings: settings,
          direction: SharedAxisDirection.horizontal,
          builder: (_) => const TrashPage(),
        );
      case AppRoutes.backupRestore:
        return SharedAxisRoute<void>(
          settings: settings,
          direction: SharedAxisDirection.horizontal,
          builder: (_) => const BackupRestorePage(),
        );
      case AppRoutes.spaceDetail:
        final args = settings.arguments;
        if (args is String && args.isNotEmpty) {
          return SharedAxisRoute<void>(
            settings: settings,
            direction: SharedAxisDirection.horizontal,
            builder: (_) => SpaceDetailPage(spaceId: args),
          );
        }
        return _notFoundRoute(settings);
      case AppRoutes.personDetail:
        final args = settings.arguments;
        if (args is String && args.isNotEmpty) {
          return SharedAxisRoute<void>(
            settings: settings,
            direction: SharedAxisDirection.horizontal,
            builder: (_) => PersonDetailPage(personId: args),
          );
        }
        return _notFoundRoute(settings);
      default:
        return _notFoundRoute(settings);
    }
  }

  static Route<void> _notFoundRoute(RouteSettings settings) {
    return SharedAxisRoute<void>(
      settings: settings,
      builder: (_) => Scaffold(
        appBar: AppBar(),
        body: const EmptyStateView(
          icon: Icons.explore_off_rounded,
          title: 'Page not found',
          message: 'The requested screen is not available yet.',
        ),
      ),
    );
  }
}
