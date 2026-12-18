import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../app/router.dart';
import '../../app/theme_cubit.dart';
import '../../design/design.dart';

/// Placeholder view for the Overview tab.
class OverviewPlaceholderTab extends StatelessWidget {
  const OverviewPlaceholderTab({super.key});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.xxl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const EmptyStateView(
              icon: Icons.home_outlined,
              title: 'Overview is on the way',
              message:
                  'Your unified monthly summary and recent activity will appear here.',
            ),
            OutlinedButton.icon(
              onPressed: () =>
                  Navigator.of(context).pushNamed(AppRoutes.legacyEvents),
              icon: const Icon(Icons.folder_open_outlined, size: 18),
              label: const Text('Open existing collections'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Placeholder view for the Spaces tab.
class SpacesPlaceholderTab extends StatelessWidget {
  const SpacesPlaceholderTab({super.key});

  @override
  Widget build(BuildContext context) {
    return EmptyStateView(
      icon: Icons.layers_outlined,
      title: 'Spaces are on the way',
      message:
          'Organize personal expenses, shared splits, group collections, and plans in one place.',
      actionLabel: 'Open existing collections',
      onAction: () => Navigator.of(context).pushNamed(AppRoutes.legacyEvents),
    );
  }
}

/// Placeholder view for the People tab.
class PeoplePlaceholderTab extends StatelessWidget {
  const PeoplePlaceholderTab({super.key});

  @override
  Widget build(BuildContext context) {
    return const EmptyStateView(
      icon: Icons.people_outline_rounded,
      title: 'People is on the way',
      message:
          'Track cross-space balances and 1-on-1 IOUs with the people you share expenses with.',
    );
  }
}

/// Temporary Settings screen with a live, persisted theme mode switcher.
class SettingsPlaceholderPage extends StatelessWidget {
  const SettingsPlaceholderPage({super.key});

  static const List<SegmentOption<ThemeMode>> _themeOptions = [
    SegmentOption(value: ThemeMode.system, label: 'System'),
    SegmentOption(value: ThemeMode.light, label: 'Light'),
    SegmentOption(value: ThemeMode.dark, label: 'Dark'),
  ];

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final textTheme = Theme.of(context).textTheme;
    final themeMode = context.watch<ThemeCubit>().state;

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.all(AppSpacing.lg),
        children: [
          Text(
            'Appearance',
            style: textTheme.titleSmall?.copyWith(color: palette.inkSecondary),
          ),
          const SizedBox(height: AppSpacing.sm),
          SlidingSegmentedControl<ThemeMode>(
            options: _themeOptions,
            selected: themeMode,
            onChanged: (mode) => context.read<ThemeCubit>().setThemeMode(mode),
          ),
          const SizedBox(height: AppSpacing.xl),
          Container(
            padding: const EdgeInsets.all(AppSpacing.lg),
            decoration: BoxDecoration(
              color: palette.surface,
              borderRadius: AppRadii.lgBorder,
              border: Border.all(color: palette.hairline, width: 1),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.info_outline_rounded,
                  size: 18,
                  color: palette.inkMuted,
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Text(
                    'Currency, categories, backup and restore, and Trash arrive in a later update.',
                    style: textTheme.bodyMedium?.copyWith(
                      color: palette.inkSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
