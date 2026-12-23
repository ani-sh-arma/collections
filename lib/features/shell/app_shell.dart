import 'package:flutter/material.dart';

import '../../app/router.dart';
import '../../core/di/service_locator.dart';
import '../../core/repositories/person_repository.dart';
import '../../core/repositories/preferences_repository.dart';
import '../../design/design.dart';
import '../common/self_display_name.dart';
import '../onboarding/name_setup_sheet.dart';
import '../overview/overview.dart';
import '../people/people.dart';
import '../quick_add/quick_add.dart';
import '../spaces/spaces.dart';

/// Root 3-tab application shell hosting Overview, Spaces, and People.
class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  static const List<String> _titles = [
    'Collections',
    'Spaces',
    'People',
  ];

  int _selectedIndex = 0;
  bool _checkedNameSetup = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybePromptNameSetup());
  }

  Future<void> _maybePromptNameSetup() async {
    if (!mounted || _checkedNameSetup) return;
    _checkedNameSetup = true;

    if (!sl.isRegistered<PreferencesRepository>() ||
        !sl.isRegistered<PersonRepository>()) {
      return;
    }

    final prefs = sl<PreferencesRepository>();
    final personRepo = sl<PersonRepository>();
    if (prefs.getHasCompletedNameSetup()) return;

    try {
      final self = await personRepo.getSelf();
      if (!mounted) return;

      if (!isDefaultSelfName(self.name)) {
        await prefs.setHasCompletedNameSetup(true);
        return;
      }

      await showNameSetupSheet(
        context,
        self: self,
        personRepo: personRepo,
        preferencesRepo: prefs,
      );
    } catch (_) {
      // Ignore storage failures during startup prompt; user can edit profile
      // anytime from Settings.
    }
  }

  void _onDestinationSelected(int index) {
    if (index == _selectedIndex) return;
    AppHaptics.selection();
    setState(() => _selectedIndex = index);
  }

  void _onFabPressed() {
    AppHaptics.light();
    switch (_selectedIndex) {
      case 0:
        showQuickAddExpenseSheet(context);
      case 1:
        showCreateSpaceSheet(context);
      case 2:
        showPersonFormSheet(context);
    }
  }

  String get _fabTooltip => switch (_selectedIndex) {
        0 => 'Add expense',
        1 => 'New space',
        _ => 'Add person',
      };

  IconData get _fabIcon => switch (_selectedIndex) {
        2 => Icons.person_add_alt_1_rounded,
        _ => Icons.add_rounded,
      };

  @override
  Widget build(BuildContext context) {
    if (!sl.isRegistered<PreferencesRepository>()) {
      return _buildShell(context, const UserPreferences());
    }
    return ValueListenableBuilder<UserPreferences>(
      valueListenable: sl<PreferencesRepository>().preferencesListenable,
      builder: (context, prefs, _) => _buildShell(context, prefs),
    );
  }

  Widget _buildShell(BuildContext context, UserPreferences prefs) {
    final palette = context.palette;
    final trimZeroDecimals = prefs.trimZeroDecimals;
    final fabIcon = _fabIcon;

    return PopScope(
      canPop: _selectedIndex == 0,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && _selectedIndex != 0) {
          setState(() => _selectedIndex = 0);
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(_titles[_selectedIndex]),
          actions: [
            IconButton(
              icon: const Icon(Icons.settings_outlined),
              tooltip: 'Settings',
              onPressed: () =>
                  Navigator.of(context).pushNamed(AppRoutes.settings),
            ),
          ],
        ),
        body: IndexedStack(
          index: _selectedIndex,
          children: [
            OverviewTab(
              onSeeAllSpaces: () => _onDestinationSelected(1),
              onOpenPeople: () => _onDestinationSelected(2),
              trimZeroDecimals: trimZeroDecimals,
            ),
            SpacesTab(trimZeroDecimals: trimZeroDecimals),
            const PeopleTab(),
          ],
        ),
        floatingActionButton: FloatingActionButton(
          onPressed: _onFabPressed,
          tooltip: _fabTooltip,
          child: AnimatedSwitcher(
            duration: AppMotion.effective(context, AppMotion.fast),
            child: Icon(
              fabIcon,
              key: ValueKey(fabIcon),
            ),
          ),
        ),
        bottomNavigationBar: DecoratedBox(
          decoration: BoxDecoration(
            border: Border(
              top: BorderSide(color: palette.hairline, width: 1),
            ),
          ),
          child: NavigationBar(
            selectedIndex: _selectedIndex,
            onDestinationSelected: _onDestinationSelected,
            destinations: const [
              NavigationDestination(
                icon: Icon(Icons.home_outlined),
                selectedIcon: Icon(Icons.home_rounded),
                label: 'Overview',
              ),
              NavigationDestination(
                icon: Icon(Icons.layers_outlined),
                selectedIcon: Icon(Icons.layers_rounded),
                label: 'Spaces',
              ),
              NavigationDestination(
                icon: Icon(Icons.people_outline_rounded),
                selectedIcon: Icon(Icons.people_rounded),
                label: 'People',
              ),
            ],
          ),
        ),
      ),
    );
  }
}
