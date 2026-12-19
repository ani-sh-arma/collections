import 'dart:async';

import 'package:collections/app/router.dart';
import 'package:collections/app/theme_cubit.dart';
import 'package:collections/core/di/service_locator.dart';
import 'package:collections/core/domain/domain.dart';
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/repositories/repositories.dart';
import 'package:collections/core/sync/sync_engine.dart';
import 'package:collections/core/sync/sync_types.dart';
import 'package:collections/design/design.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'categories_page.dart';
import 'self_profile_sheet.dart';

class _CurrencyOption {
  final String code;
  final String name;

  const _CurrencyOption(this.code, this.name);
}

const List<_CurrencyOption> _curatedCurrencies = [
  _CurrencyOption('INR', 'Indian rupee'),
  _CurrencyOption('USD', 'US dollar'),
  _CurrencyOption('EUR', 'Euro'),
  _CurrencyOption('GBP', 'British pound'),
  _CurrencyOption('JPY', 'Japanese yen'),
  _CurrencyOption('AED', 'UAE dirham'),
  _CurrencyOption('SGD', 'Singapore dollar'),
  _CurrencyOption('AUD', 'Australian dollar'),
  _CurrencyOption('CAD', 'Canadian dollar'),
];

String _currencyDisplayLabel(String code) {
  final info = CurrencyInfo.of(code);
  final symbol = info.symbol.trim();
  if (symbol == info.code) {
    return info.code;
  }
  return '${info.code} ($symbol)';
}

/// Full Settings screen covering appearance, user profile, currency formatting,
/// categories, backup and restore, trash, and storage status.
class SettingsPage extends StatefulWidget {
  final PreferencesRepository? preferencesRepository;
  final PersonRepository? personRepository;
  final CategoryRepository? categoryRepository;
  final SpaceRepository? spaceRepository;
  final TransactionRepository? transactionRepository;
  final SyncEngine? syncEngine;
  final VoidCallback? onOpenBackupRestore;
  final VoidCallback? onOpenTrash;

  const SettingsPage({
    super.key,
    this.preferencesRepository,
    this.personRepository,
    this.categoryRepository,
    this.spaceRepository,
    this.transactionRepository,
    this.syncEngine,
    this.onOpenBackupRestore,
    this.onOpenTrash,
  });

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  static const List<SegmentOption<ThemeMode>> _themeOptions = [
    SegmentOption(value: ThemeMode.system, label: 'System'),
    SegmentOption(value: ThemeMode.light, label: 'Light'),
    SegmentOption(value: ThemeMode.dark, label: 'Dark'),
  ];

  late PreferencesRepository _prefsRepo;
  late PersonRepository _personRepo;
  late CategoryRepository _categoryRepo;
  late SpaceRepository _spaceRepo;
  late TransactionRepository _transactionRepo;
  late SyncEngine _syncEngine;

  StreamSubscription<List<Person>>? _peopleSub;
  StreamSubscription<List<Category>>? _categoriesSub;
  StreamSubscription<List<Space>>? _trashedSpacesSub;
  StreamSubscription<List<LedgerTransaction>>? _trashedTransactionsSub;
  StreamSubscription<SyncConnectionState>? _syncStatusSub;

  late String _currencyCode;
  late bool _trimZeroDecimals;
  Person? _self;
  int _categoryCount = 0;
  int _trashedSpaceCount = 0;
  int _trashedTransactionCount = 0;
  SyncConnectionState _syncState = SyncConnectionState.offline;

  @override
  void initState() {
    super.initState();
    _resolveDependencies();
    _currencyCode = _prefsRepo.getDefaultCurrencyCode().toUpperCase();
    _trimZeroDecimals = _prefsRepo.getTrimZeroDecimals();
    _subscribe();
  }

  void _resolveDependencies() {
    _prefsRepo = widget.preferencesRepository ?? sl<PreferencesRepository>();
    _personRepo = widget.personRepository ?? sl<PersonRepository>();
    _categoryRepo = widget.categoryRepository ?? sl<CategoryRepository>();
    _spaceRepo = widget.spaceRepository ?? sl<SpaceRepository>();
    _transactionRepo =
        widget.transactionRepository ?? sl<TransactionRepository>();
    _syncEngine = widget.syncEngine ??
        (sl.isRegistered<SyncEngine>()
            ? sl<SyncEngine>()
            : const NoOpSyncEngine());
  }

  void _subscribe() {
    _peopleSub?.cancel();
    _categoriesSub?.cancel();
    _trashedSpacesSub?.cancel();
    _trashedTransactionsSub?.cancel();
    _syncStatusSub?.cancel();

    _peopleSub = _personRepo.watchPeople().listen(
      (people) {
        if (!mounted) return;
        final self = people.where((p) => p.isSelf).firstOrNull;
        setState(() => _self = self);
      },
      onError: (_) {},
    );

    _categoriesSub = _categoryRepo.watchCategories().listen(
      (categories) {
        if (!mounted) return;
        setState(() => _categoryCount = categories.length);
      },
      onError: (_) {},
    );

    _trashedSpacesSub = _spaceRepo.watchTrashedSpaces().listen(
      (spaces) {
        if (!mounted) return;
        setState(() => _trashedSpaceCount = spaces.length);
      },
      onError: (_) {},
    );

    _trashedTransactionsSub =
        _transactionRepo.watchTrashedTransactions().listen(
      (transactions) {
        if (!mounted) return;
        setState(() => _trashedTransactionCount = transactions.length);
      },
      onError: (_) {},
    );

    _syncStatusSub = _syncEngine.watchStatus().listen(
      (status) {
        if (!mounted) return;
        setState(() => _syncState = status);
      },
      onError: (_) {},
    );
  }

  @override
  void didUpdateWidget(covariant SettingsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final depsChanged =
        oldWidget.preferencesRepository != widget.preferencesRepository ||
        oldWidget.personRepository != widget.personRepository ||
        oldWidget.categoryRepository != widget.categoryRepository ||
        oldWidget.spaceRepository != widget.spaceRepository ||
        oldWidget.transactionRepository != widget.transactionRepository ||
        oldWidget.syncEngine != widget.syncEngine;
    if (depsChanged) {
      _resolveDependencies();
      _currencyCode = _prefsRepo.getDefaultCurrencyCode().toUpperCase();
      _trimZeroDecimals = _prefsRepo.getTrimZeroDecimals();
      _subscribe();
    }
  }

  @override
  void dispose() {
    _peopleSub?.cancel();
    _categoriesSub?.cancel();
    _trashedSpacesSub?.cancel();
    _trashedTransactionsSub?.cancel();
    _syncStatusSub?.cancel();
    super.dispose();
  }

  int get _trashedTotal => _trashedSpaceCount + _trashedTransactionCount;

  String get _storageModeLabel => switch (_syncState) {
        SyncConnectionState.offline => 'Offline-first (local only)',
        SyncConnectionState.connecting => 'Connecting',
        SyncConnectionState.connected => 'Connected',
        SyncConnectionState.syncing => 'Syncing',
        SyncConnectionState.error => 'Sync unavailable',
      };

  Color _storageStatusColor(AppPalette palette) => switch (_syncState) {
        SyncConnectionState.offline => palette.inkMuted,
        SyncConnectionState.connecting => palette.planned,
        SyncConnectionState.connected => palette.inflow,
        SyncConnectionState.syncing => palette.planned,
        SyncConnectionState.error => palette.outflow,
      };

  Future<void> _openSelfProfile() async {
    Person? self = _self;
    if (self == null) {
      try {
        self = await _personRepo.getSelf();
      } catch (_) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not load your profile.')),
        );
        return;
      }
    }
    if (!mounted) return;

    final updated = await showSelfProfileSheet(
      context,
      self: self,
      personRepo: _personRepo,
    );
    if (updated != null && mounted) {
      setState(() => _self = updated);
    }
  }

  Future<void> _openCurrencyPicker() async {
    final selected = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetContext) => _CurrencyPickerSheet(
        selectedCode: _currencyCode,
        trimZeroDecimals: _trimZeroDecimals,
      ),
    );
    if (selected == null || selected == _currencyCode) return;

    await _prefsRepo.setDefaultCurrencyCode(selected);
    AppHaptics.selection();
    if (!mounted) return;
    setState(() => _currencyCode = selected.toUpperCase());
  }

  Future<void> _setTrimZeroDecimals(bool trim) async {
    setState(() => _trimZeroDecimals = trim);
    AppHaptics.selection();
    await _prefsRepo.setTrimZeroDecimals(trim);
  }

  void _openCategories() {
    Navigator.of(context).push(
      SharedAxisRoute<void>(
        builder: (_) => CategoriesPage(categoryRepository: _categoryRepo),
      ),
    );
  }

  void _openBackupRestore() {
    if (widget.onOpenBackupRestore != null) {
      widget.onOpenBackupRestore!();
      return;
    }
    Navigator.of(context).pushNamed(AppRoutes.backupRestore);
  }

  void _openTrash() {
    if (widget.onOpenTrash != null) {
      widget.onOpenTrash!();
      return;
    }
    Navigator.of(context).pushNamed(AppRoutes.trash);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final textTheme = Theme.of(context).textTheme;
    final themeMode = context.watch<ThemeCubit>().state;
    final formattedSample = Money.fromMajor(1250, _currencyCode).format(
      trimZeroDecimals: _trimZeroDecimals,
    );
    final upi = _self?.upiId?.trim() ?? '';

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.lg,
          AppSpacing.md,
          AppSpacing.lg,
          AppSpacing.xxxl,
        ),
        children: [
          const _SettingsSectionLabel(label: 'Appearance'),
          const SizedBox(height: AppSpacing.sm),
          SlidingSegmentedControl<ThemeMode>(
            options: _themeOptions,
            selected: themeMode,
            onChanged: (mode) => context.read<ThemeCubit>().setThemeMode(mode),
          ),
          const SizedBox(height: AppSpacing.xl),
          const _SettingsSectionLabel(label: 'Your profile'),
          const SizedBox(height: AppSpacing.sm),
          _SettingsGroupCard(
            children: [
              InkWell(
                onTap: _openSelfProfile,
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.lg),
                  child: Row(
                    children: [
                      PersonAvatar(
                        name: _self?.name ?? 'You',
                        colorKey: _self?.avatarColorKey,
                        isSelf: true,
                        size: 44,
                      ),
                      const SizedBox(width: AppSpacing.md),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _self?.name ?? 'You',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.bodyLarge?.copyWith(
                                fontWeight: FontWeight.w600,
                                color: palette.inkPrimary,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              upi.isNotEmpty
                                  ? upi
                                  : 'Add your UPI ID for settlements',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.bodySmall?.copyWith(
                                color: upi.isNotEmpty
                                    ? palette.inkSecondary
                                    : palette.inkMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 20,
                        color: palette.inkMuted,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xl),
          const _SettingsSectionLabel(label: 'Currency and formatting'),
          const SizedBox(height: AppSpacing.sm),
          _SettingsGroupCard(
            children: [
              _SettingsNavRow(
                icon: Icons.currency_exchange_rounded,
                title: 'Default currency',
                subtitle: 'Used for new spaces and totals',
                trailingText: _currencyDisplayLabel(_currencyCode),
                onTap: _openCurrencyPicker,
              ),
              SwitchListTile(
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.lg,
                  vertical: AppSpacing.xs,
                ),
                secondary: Icon(
                  Icons.pin_outlined,
                  size: 20,
                  color: palette.inkSecondary,
                ),
                title: Text(
                  'Hide .00 on whole amounts',
                  style: textTheme.bodyLarge?.copyWith(
                    fontWeight: FontWeight.w500,
                    color: palette.inkPrimary,
                  ),
                ),
                subtitle: Text(
                  'Preview: $formattedSample',
                  style: textTheme.bodySmall
                      ?.copyWith(color: palette.inkSecondary)
                      .tabular,
                ),
                value: _trimZeroDecimals,
                onChanged: _setTrimZeroDecimals,
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xl),
          const _SettingsSectionLabel(label: 'Ledger'),
          const SizedBox(height: AppSpacing.sm),
          _SettingsGroupCard(
            children: [
              _SettingsNavRow(
                icon: Icons.category_outlined,
                title: 'Categories',
                subtitle: 'Manage expense and income categories',
                trailingText: _categoryCount > 0 ? '$_categoryCount' : null,
                onTap: _openCategories,
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xl),
          const _SettingsSectionLabel(label: 'Data and storage'),
          const SizedBox(height: AppSpacing.sm),
          _SettingsGroupCard(
            children: [
              _SettingsNavRow(
                icon: Icons.save_alt_rounded,
                title: 'Backup and restore',
                subtitle: 'Export JSON, restore backups, or import v1 files',
                onTap: _openBackupRestore,
              ),
              _SettingsNavRow(
                icon: Icons.delete_outline_rounded,
                title: 'Trash',
                subtitle: 'Restore or permanently remove deleted items',
                badgeCount: _trashedTotal,
                badgeKey: const ValueKey('trash_count_badge'),
                onTap: _openTrash,
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xl),
          const _SettingsSectionLabel(label: 'About'),
          const SizedBox(height: AppSpacing.sm),
          _SettingsGroupCard(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.lg,
                  vertical: AppSpacing.md,
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.storage_outlined,
                      size: 20,
                      color: palette.inkSecondary,
                    ),
                    const SizedBox(width: AppSpacing.md),
                    Expanded(
                      child: Text(
                        'Storage mode',
                        style: textTheme.bodyLarge?.copyWith(
                          fontWeight: FontWeight.w500,
                          color: palette.inkPrimary,
                        ),
                      ),
                    ),
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: _storageStatusColor(palette),
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Flexible(
                      child: Text(
                        _storageModeLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.bodySmall?.copyWith(
                          color: palette.inkSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.lg,
                  vertical: AppSpacing.md,
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.info_outline_rounded,
                      size: 20,
                      color: palette.inkSecondary,
                    ),
                    const SizedBox(width: AppSpacing.md),
                    Expanded(
                      child: Text(
                        'App version',
                        style: textTheme.bodyLarge?.copyWith(
                          fontWeight: FontWeight.w500,
                          color: palette.inkPrimary,
                        ),
                      ),
                    ),
                    Text(
                      'Collections 1.0.0',
                      style: textTheme.bodySmall
                          ?.copyWith(color: palette.inkSecondary)
                          .tabular,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SettingsSectionLabel extends StatelessWidget {
  final String label;

  const _SettingsSectionLabel({required this.label});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
      child: Text(
        label,
        style: Theme.of(context).textTheme.titleSmall?.copyWith(
              color: context.palette.inkSecondary,
            ),
      ),
    );
  }
}

class _SettingsGroupCard extends StatelessWidget {
  final List<Widget> children;

  const _SettingsGroupCard({required this.children});

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;

    return Material(
      color: palette.surface,
      shape: RoundedRectangleBorder(
        borderRadius: AppRadii.lgBorder,
        side: BorderSide(color: palette.hairline, width: 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < children.length; i++) ...[
            children[i],
            if (i < children.length - 1)
              Divider(
                height: 1,
                thickness: 1,
                color: palette.hairline,
              ),
          ],
        ],
      ),
    );
  }
}

class _SettingsNavRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final String? trailingText;
  final int badgeCount;
  final Key? badgeKey;
  final VoidCallback onTap;

  const _SettingsNavRow({
    required this.icon,
    required this.title,
    this.subtitle,
    this.trailingText,
    this.badgeCount = 0,
    this.badgeKey,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final textTheme = Theme.of(context).textTheme;

    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.lg,
          vertical: AppSpacing.md,
        ),
        child: Row(
          children: [
            Icon(icon, size: 20, color: palette.inkSecondary),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: textTheme.bodyLarge?.copyWith(
                      fontWeight: FontWeight.w500,
                      color: palette.inkPrimary,
                    ),
                  ),
                  if (subtitle != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle!,
                      style: textTheme.bodySmall?.copyWith(
                        color: palette.inkSecondary,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (badgeCount > 0) ...[
              const SizedBox(width: AppSpacing.sm),
              Container(
                key: badgeKey,
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.sm,
                  vertical: 2,
                ),
                decoration: BoxDecoration(
                  color: palette.surfaceRaised,
                  borderRadius: AppRadii.pillBorder,
                  border: Border.all(color: palette.hairline, width: 1),
                ),
                child: Text(
                  '$badgeCount',
                  style: textTheme.labelSmall
                      ?.copyWith(
                        color: palette.inkPrimary,
                        fontWeight: FontWeight.w600,
                      )
                      .tabular,
                ),
              ),
            ] else if (trailingText != null) ...[
              const SizedBox(width: AppSpacing.sm),
              Text(
                trailingText!,
                style: textTheme.bodySmall
                    ?.copyWith(color: palette.inkSecondary)
                    .tabular,
              ),
            ],
            const SizedBox(width: AppSpacing.xs),
            Icon(
              Icons.chevron_right_rounded,
              size: 20,
              color: palette.inkMuted,
            ),
          ],
        ),
      ),
    );
  }
}

class _CurrencyPickerSheet extends StatelessWidget {
  final String selectedCode;
  final bool trimZeroDecimals;

  const _CurrencyPickerSheet({
    required this.selectedCode,
    required this.trimZeroDecimals,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final textTheme = Theme.of(context).textTheme;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.xs,
        AppSpacing.lg,
        AppSpacing.xxl,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Default currency', style: textTheme.titleLarge),
          const SizedBox(height: AppSpacing.xs),
          Text(
            'Choose the currency used when creating new spaces.',
            style: textTheme.bodySmall?.copyWith(color: palette.inkSecondary),
          ),
          const SizedBox(height: AppSpacing.lg),
          Material(
            color: palette.surface,
            shape: RoundedRectangleBorder(
              borderRadius: AppRadii.lgBorder,
              side: BorderSide(color: palette.hairline, width: 1),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (var i = 0; i < _curatedCurrencies.length; i++) ...[
                  _CurrencyPickerRow(
                    option: _curatedCurrencies[i],
                    selected: _curatedCurrencies[i].code == selectedCode,
                    trimZeroDecimals: trimZeroDecimals,
                    onTap: () => Navigator.of(context)
                        .pop(_curatedCurrencies[i].code),
                  ),
                  if (i < _curatedCurrencies.length - 1)
                    Divider(
                      height: 1,
                      thickness: 1,
                      color: palette.hairline,
                    ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CurrencyPickerRow extends StatelessWidget {
  final _CurrencyOption option;
  final bool selected;
  final bool trimZeroDecimals;
  final VoidCallback onTap;

  const _CurrencyPickerRow({
    required this.option,
    required this.selected,
    required this.trimZeroDecimals,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final textTheme = Theme.of(context).textTheme;
    final sample = Money.fromMajor(1250, option.code).format(
      trimZeroDecimals: trimZeroDecimals,
    );

    return InkWell(
      onTap: onTap,
      child: Container(
        color: selected ? palette.accentSubtle : null,
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.lg,
          vertical: AppSpacing.md,
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _currencyDisplayLabel(option.code),
                    style: textTheme.bodyLarge?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: palette.inkPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    option.name,
                    style: textTheme.bodySmall?.copyWith(
                      color: palette.inkSecondary,
                    ),
                  ),
                ],
              ),
            ),
            Text(
              sample,
              style: AppTypography.amountSmall(palette).copyWith(
                color: selected ? palette.accent : palette.inkSecondary,
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            SizedBox(
              width: 20,
              child: selected
                  ? Icon(
                      Icons.check_rounded,
                      size: 18,
                      color: palette.accent,
                    )
                  : null,
            ),
          ],
        ),
      ),
    );
  }
}
