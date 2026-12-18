import 'package:collections/app/app.dart';
import 'package:collections/core/repositories/preferences_repository.dart';
import 'package:collections/features/shell/tab_placeholders.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'CollectionsApp boots into AppShell with three tabs and Collections title',
    (WidgetTester tester) async {
      final prefs = InMemoryPreferencesRepository();

      await tester.pumpWidget(CollectionsApp(preferencesRepository: prefs));
      await tester.pumpAndSettle();

      expect(find.text('Collections'), findsOneWidget);
      expect(find.text('Overview'), findsOneWidget);
      expect(find.text('Spaces'), findsOneWidget);
      expect(find.text('People'), findsOneWidget);
      expect(find.byType(NavigationBar), findsOneWidget);
    },
  );

  testWidgets('Switching tabs shows Spaces action and People placeholder', (
    WidgetTester tester,
  ) async {
    final prefs = InMemoryPreferencesRepository();

    await tester.pumpWidget(CollectionsApp(preferencesRepository: prefs));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Spaces'));
    await tester.pumpAndSettle();

    expect(find.text('Spaces'), findsNWidgets(2));
    expect(find.text('Open existing collections'), findsOneWidget);

    await tester.tap(find.text('People'));
    await tester.pumpAndSettle();

    expect(find.text('People'), findsNWidgets(2));
    expect(find.text('People is on the way'), findsOneWidget);
  });

  testWidgets(
    'Settings switches theme mode to dark and persists preference',
    (WidgetTester tester) async {
      final prefs = InMemoryPreferencesRepository(themeMode: ThemeMode.system);

      await tester.pumpWidget(CollectionsApp(preferencesRepository: prefs));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Settings'));
      await tester.pumpAndSettle();

      expect(find.byType(SettingsPlaceholderPage), findsOneWidget);
      expect(find.text('Appearance'), findsOneWidget);

      await tester.tap(find.text('Dark'));
      await tester.pumpAndSettle();

      expect(prefs.getThemeMode(), ThemeMode.dark);
      final materialApp = tester.widget<MaterialApp>(find.byType(MaterialApp));
      expect(materialApp.themeMode, ThemeMode.dark);
    },
  );

  testWidgets(
    'CollectionsApp renders ErrorRecoveryView on initError and invokes retry',
    (WidgetTester tester) async {
      var retried = false;

      await tester.pumpWidget(
        CollectionsApp(
          initError: Exception('disk full'),
          onRetryInit: () => retried = true,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Could not open storage'), findsOneWidget);
      expect(find.textContaining('disk full'), findsOneWidget);

      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();

      expect(retried, isTrue);
    },
  );
}
