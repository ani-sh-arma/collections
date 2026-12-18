import 'package:flutter/material.dart';

import '../../app/router.dart';
import '../../design/design.dart';
import 'tab_placeholders.dart';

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

  void _onDestinationSelected(int index) {
    if (index == _selectedIndex) return;
    AppHaptics.selection();
    setState(() => _selectedIndex = index);
  }

  void _onQuickAdd() {
    AppHaptics.light();
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(content: Text('Quick add opens in the next update.')),
      );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;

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
          children: const [
            OverviewPlaceholderTab(),
            SpacesPlaceholderTab(),
            PeoplePlaceholderTab(),
          ],
        ),
        floatingActionButton: FloatingActionButton(
          onPressed: _onQuickAdd,
          tooltip: 'Add expense',
          child: const Icon(Icons.add_rounded),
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
