import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../app/theme_cubit.dart';
import '../../design/design.dart';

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
