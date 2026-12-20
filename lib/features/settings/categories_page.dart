import 'dart:async';

import 'package:collections/core/di/service_locator.dart';
import 'package:collections/core/domain/domain.dart';
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/repositories/repositories.dart';
import 'package:collections/core/sync/sync_types.dart';
import 'package:collections/design/design.dart';
import 'package:flutter/material.dart';

const List<String> _categoryIconKeys = [
  'restaurant',
  'shopping_basket',
  'shopping_bag',
  'local_cafe',
  'directions_car',
  'flight',
  'hotel',
  'receipt_long',
  'home',
  'movie',
  'sports_esports',
  'favorite',
  'medical_services',
  'celebration',
  'autorenew',
  'payments',
  'card_giftcard',
  'savings',
  'work',
  'school',
  'pets',
  'wallet',
  'category',
  'folder',
];

String _categoryKindLabel(CategoryKind kind) => switch (kind) {
      CategoryKind.expense => 'Expense',
      CategoryKind.income => 'Income',
      CategoryKind.both => 'Both',
    };

enum _CategoryFilter {
  all,
  expense,
  income,
  both;

  bool matches(Category category) => switch (this) {
        _CategoryFilter.all => true,
        _CategoryFilter.expense => category.kind == CategoryKind.expense,
        _CategoryFilter.income => category.kind == CategoryKind.income,
        _CategoryFilter.both => category.kind == CategoryKind.both,
      };
}

/// Opens a modal bottom sheet to create or edit a [Category].
///
/// Returns the saved [Category], or `null` if dismissed or deleted.
Future<Category?> showCategoryFormSheet(
  BuildContext context, {
  Category? existing,
  required CategoryRepository categoryRepo,
  int nextPosition = 0,
}) {
  return showModalBottomSheet<Category>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _CategoryFormSheet(
      existing: existing,
      categoryRepo: categoryRepo,
      nextPosition: nextPosition,
    ),
  );
}

/// Full-screen category management view for creating, editing, filtering, and
/// deleting custom categories.
class CategoriesPage extends StatefulWidget {
  final CategoryRepository? categoryRepository;

  const CategoriesPage({super.key, this.categoryRepository});

  @override
  State<CategoriesPage> createState() => _CategoriesPageState();
}

class _CategoriesPageState extends State<CategoriesPage> {
  static const List<SegmentOption<_CategoryFilter>> _filterOptions = [
    SegmentOption(value: _CategoryFilter.all, label: 'All'),
    SegmentOption(value: _CategoryFilter.expense, label: 'Expense'),
    SegmentOption(value: _CategoryFilter.income, label: 'Income'),
    SegmentOption(value: _CategoryFilter.both, label: 'Both'),
  ];

  late CategoryRepository _categoryRepo;
  StreamSubscription<List<Category>>? _categoriesSub;

  List<Category> _categories = const [];
  _CategoryFilter _filter = _CategoryFilter.all;
  bool _loading = true;
  bool _confirmingDelete = false;
  String? _loadError;

  @override
  void initState() {
    super.initState();
    _categoryRepo = widget.categoryRepository ?? sl<CategoryRepository>();
    _subscribe();
  }

  @override
  void didUpdateWidget(covariant CategoriesPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.categoryRepository != widget.categoryRepository) {
      _categoryRepo = widget.categoryRepository ?? sl<CategoryRepository>();
      _loading = true;
      _loadError = null;
      _subscribe();
    }
  }

  void _subscribe() {
    _categoriesSub?.cancel();
    _categoriesSub = _categoryRepo.watchCategories().listen(
      (categories) {
        if (!mounted) return;
        setState(() {
          _categories = categories;
          _loading = false;
          _loadError = null;
        });
      },
      onError: (_) {
        if (!mounted) return;
        setState(() {
          _loading = false;
          _loadError = 'Could not load categories. Please try again.';
        });
      },
    );
  }

  @override
  void dispose() {
    _categoriesSub?.cancel();
    super.dispose();
  }

  int get _nextPosition {
    if (_categories.isEmpty) return 0;
    var maxPos = _categories.first.position;
    for (final category in _categories) {
      if (category.position > maxPos) {
        maxPos = category.position;
      }
    }
    return maxPos + 1;
  }

  Future<void> _openCreateSheet() async {
    await showCategoryFormSheet(
      context,
      categoryRepo: _categoryRepo,
      nextPosition: _nextPosition,
    );
  }

  Future<void> _openEditSheet(Category category) async {
    await showCategoryFormSheet(
      context,
      existing: category,
      categoryRepo: _categoryRepo,
      nextPosition: _nextPosition,
    );
  }

  Future<void> _confirmDelete(Category category) async {
    if (_confirmingDelete) return;
    _confirmingDelete = true;
    final bool? confirmed;
    try {
      confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Delete category'),
          content: Text(
            'Delete "${category.name}"? Existing transactions keep their recorded details.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: context.palette.outflow,
                foregroundColor: context.palette.onOutflow,
              ),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Delete'),
            ),
          ],
        ),
      );
    } finally {
      _confirmingDelete = false;
    }

    if (confirmed != true || !mounted) return;

    try {
      await _categoryRepo.softDeleteCategory(category.id);
      AppHaptics.medium();
    } on DomainValidationException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message)),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Could not delete category. Please try again.'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final filtered = _categories.where(_filter.matches).toList();

    return Scaffold(
      appBar: AppBar(title: const Text('Categories')),
      floatingActionButton: FloatingActionButton(
        tooltip: 'Add category',
        onPressed: _openCreateSheet,
        child: const Icon(Icons.add_rounded),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.sm,
              AppSpacing.lg,
              AppSpacing.md,
            ),
            child: SlidingSegmentedControl<_CategoryFilter>(
              options: _filterOptions,
              selected: _filter,
              onChanged: (value) => setState(() => _filter = value),
            ),
          ),
          Expanded(
            child: _buildBody(palette, filtered),
          ),
        ],
      ),
    );
  }

  Widget _buildBody(AppPalette palette, List<Category> filtered) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_loadError != null) {
      return ErrorRecoveryView(
        title: 'Categories unavailable',
        message: _loadError!,
        onRetry: () {
          setState(() {
            _loading = true;
            _loadError = null;
          });
          _subscribe();
        },
      );
    }

    if (filtered.isEmpty) {
      return EmptyStateView(
        icon: Icons.category_outlined,
        title: _filter == _CategoryFilter.all
            ? 'No categories yet'
            : 'No matching categories',
        message: _filter == _CategoryFilter.all
            ? 'Create categories to organize expenses and income across your spaces.'
            : 'Try another filter or add a new category.',
        actionLabel: 'Add category',
        onAction: _openCreateSheet,
      );
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.xs,
        AppSpacing.lg,
        96,
      ),
      children: [
        Material(
          color: palette.surface,
          shape: RoundedRectangleBorder(
            borderRadius: AppRadii.lgBorder,
            side: BorderSide(color: palette.hairline, width: 1),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (var i = 0; i < filtered.length; i++) ...[
                _CategoryRow(
                  category: filtered[i],
                  onTap: () => _openEditSheet(filtered[i]),
                  onDelete: filtered[i].isSystem
                      ? null
                      : () => _confirmDelete(filtered[i]),
                ),
                if (i < filtered.length - 1)
                  Divider(
                    height: 1,
                    thickness: 1,
                    indent: AppSpacing.lg + 36 + AppSpacing.md,
                    color: palette.hairline,
                  ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _CategoryRow extends StatelessWidget {
  final Category category;
  final VoidCallback onTap;
  final VoidCallback? onDelete;

  const _CategoryRow({
    required this.category,
    required this.onTap,
    this.onDelete,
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
            SpaceBadge(
              iconKey: category.iconKey,
              colorKey: category.colorKey,
              size: 36,
              iconSize: 18,
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          category.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.bodyLarge?.copyWith(
                            fontWeight: FontWeight.w500,
                            color: palette.inkPrimary,
                          ),
                        ),
                      ),
                      if (category.isSystem) ...[
                        const SizedBox(width: AppSpacing.sm),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.sm,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: palette.surfaceRaised,
                            borderRadius: AppRadii.pillBorder,
                            border: Border.all(
                              color: palette.hairline,
                              width: 1,
                            ),
                          ),
                          child: Text(
                            'Default',
                            style: textTheme.labelSmall?.copyWith(
                              color: palette.inkSecondary,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    _categoryKindLabel(category.kind),
                    style: textTheme.bodySmall?.copyWith(
                      color: palette.inkSecondary,
                    ),
                  ),
                ],
              ),
            ),
            if (onDelete != null)
              IconButton(
                tooltip: 'Delete category',
                icon: Icon(
                  Icons.delete_outline_rounded,
                  size: 20,
                  color: palette.inkMuted,
                ),
                onPressed: onDelete,
              )
            else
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

class _CategoryFormSheet extends StatefulWidget {
  final Category? existing;
  final CategoryRepository categoryRepo;
  final int nextPosition;

  const _CategoryFormSheet({
    this.existing,
    required this.categoryRepo,
    required this.nextPosition,
  });

  @override
  State<_CategoryFormSheet> createState() => _CategoryFormSheetState();
}

class _CategoryFormSheetState extends State<_CategoryFormSheet> {
  late final TextEditingController _nameController;
  late CategoryKind _kind;
  late String _iconKey;
  late String _colorKey;

  bool _saving = false;
  String? _nameError;
  String? _submitError;

  bool get _isEditing => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _nameController = TextEditingController(text: existing?.name ?? '');
    _kind = existing?.kind ?? CategoryKind.expense;
    _iconKey = (existing != null && existing.iconKey.isNotEmpty)
        ? existing.iconKey
        : _categoryIconKeys.first;

    final rawColor = existing?.colorKey.trim().toLowerCase() ?? '';
    _colorKey = SpaceTint.canonicalKeys.contains(rawColor)
        ? rawColor
        : SpaceTint.canonicalKeys.first;
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  List<String> get _iconChoices {
    if (_categoryIconKeys.contains(_iconKey)) {
      return _categoryIconKeys;
    }
    return [_iconKey, ..._categoryIconKeys];
  }

  Future<void> _save() async {
    if (_saving) return;

    final name = _nameController.text.trim();
    if (name.isEmpty) {
      setState(() {
        _nameError = 'Enter a category name';
        _submitError = null;
      });
      return;
    }

    setState(() {
      _saving = true;
      _nameError = null;
      _submitError = null;
    });

    try {
      final Category saved;
      final existing = widget.existing;
      if (existing != null) {
        final updated = existing.copyWith(
          name: name,
          kind: _kind,
          iconKey: _iconKey,
          colorKey: _colorKey,
        );
        saved = await widget.categoryRepo.updateCategory(updated);
      } else {
        final now = DateTime.now().millisecondsSinceEpoch;
        final created = Category(
          id: '',
          name: name,
          iconKey: _iconKey,
          colorKey: _colorKey,
          kind: _kind,
          isSystem: false,
          position: widget.nextPosition,
          sync: SyncMetadata.initial(nowMs: now),
        );
        saved = await widget.categoryRepo.createCategory(created);
      }

      AppHaptics.medium();
      if (!mounted) return;
      Navigator.of(context).pop(saved);
    } on DomainValidationException catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _submitError = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _submitError = _isEditing
            ? 'Could not save category. Please try again.'
            : 'Could not create category. Please try again.';
      });
    }
  }

  Future<void> _delete() async {
    final existing = widget.existing;
    if (existing == null || existing.isSystem || _saving) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete category'),
        content: Text(
          'Delete "${existing.name}"? Existing transactions keep their recorded details.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: context.palette.outflow,
              foregroundColor: context.palette.onOutflow,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    setState(() {
      _saving = true;
      _submitError = null;
    });

    try {
      await widget.categoryRepo.softDeleteCategory(existing.id);
      AppHaptics.medium();
      if (!mounted) return;
      Navigator.of(context).pop(null);
    } on DomainValidationException catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _submitError = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _submitError = 'Could not delete category. Please try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final textTheme = Theme.of(context).textTheme;
    final viewInsets = MediaQuery.viewInsetsOf(context);
    final isSystem = widget.existing?.isSystem ?? false;

    return Padding(
      padding: EdgeInsets.only(bottom: viewInsets.bottom),
      child: SingleChildScrollView(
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
            Row(
              children: [
                SpaceBadge(
                  iconKey: _iconKey,
                  colorKey: _colorKey,
                  size: 40,
                  iconSize: 20,
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Text(
                    _isEditing ? 'Edit category' : 'New category',
                    style: textTheme.titleLarge,
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.lg),
            TextField(
              controller: _nameController,
              textCapitalization: TextCapitalization.sentences,
              textInputAction: TextInputAction.done,
              decoration: InputDecoration(
                labelText: 'Name',
                hintText: 'Coffee, Rent, Bonus',
                errorText: _nameError,
              ),
              onChanged: (_) {
                if (_nameError != null) {
                  setState(() => _nameError = null);
                }
              },
              onSubmitted: (_) => _save(),
            ),
            const SizedBox(height: AppSpacing.lg),
            Text(
              'Type',
              style: textTheme.titleSmall?.copyWith(
                color: palette.inkSecondary,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: [
                for (final kind in CategoryKind.values)
                  ChoiceChip(
                    label: Text(_categoryKindLabel(kind)),
                    selected: _kind == kind,
                    onSelected: (_) {
                      AppHaptics.selection();
                      setState(() => _kind = kind);
                    },
                  ),
              ],
            ),
            const SizedBox(height: AppSpacing.lg),
            Text(
              'Icon',
              style: textTheme.titleSmall?.copyWith(
                color: palette.inkSecondary,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: [
                for (final key in _iconChoices)
                  _CategoryIconTile(
                    iconKey: key,
                    colorKey: _colorKey,
                    selected: _iconKey == key,
                    onTap: () {
                      AppHaptics.selection();
                      setState(() => _iconKey = key);
                    },
                  ),
              ],
            ),
            const SizedBox(height: AppSpacing.lg),
            Text(
              'Color',
              style: textTheme.titleSmall?.copyWith(
                color: palette.inkSecondary,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: AppSpacing.md,
              runSpacing: AppSpacing.sm,
              children: [
                for (final key in SpaceTint.canonicalKeys)
                  _CategoryColorSwatch(
                    colorKey: key,
                    selected: _colorKey == key,
                    onTap: () {
                      AppHaptics.selection();
                      setState(() => _colorKey = key);
                    },
                  ),
              ],
            ),
            if (isSystem) ...[
              const SizedBox(height: AppSpacing.lg),
              Text(
                'Default categories can be renamed or recolored, but not deleted.',
                style: textTheme.bodySmall?.copyWith(color: palette.inkMuted),
              ),
            ],
            if (_submitError != null) ...[
              const SizedBox(height: AppSpacing.lg),
              Container(
                padding: const EdgeInsets.all(AppSpacing.md),
                decoration: BoxDecoration(
                  color: palette.outflowSubtle,
                  borderRadius: AppRadii.mdBorder,
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.error_outline_rounded,
                      size: 18,
                      color: palette.outflow,
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Text(
                        _submitError!,
                        style: textTheme.bodySmall?.copyWith(
                          color: palette.outflow,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: AppSpacing.xl),
            FilledButton(
              onPressed: _saving ? null : _save,
              child: Text(
                _saving
                    ? 'Saving...'
                    : (_isEditing ? 'Save changes' : 'Add category'),
              ),
            ),
            if (_isEditing && !isSystem) ...[
              const SizedBox(height: AppSpacing.sm),
              TextButton.icon(
                style: TextButton.styleFrom(foregroundColor: palette.outflow),
                onPressed: _saving ? null : _delete,
                icon: const Icon(Icons.delete_outline_rounded, size: 18),
                label: const Text('Delete category'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _CategoryIconTile extends StatelessWidget {
  final String iconKey;
  final String colorKey;
  final bool selected;
  final VoidCallback onTap;

  const _CategoryIconTile({
    required this.iconKey,
    required this.colorKey,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final tint = palette.tintFor(colorKey);

    return TactilePressable(
      onTap: onTap,
      borderRadius: AppRadii.mdBorder,
      child: Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          color: selected ? tint.subtleFill : palette.surfaceRaised,
          borderRadius: AppRadii.mdBorder,
          border: Border.all(
            color: selected ? tint.foreground : palette.hairline,
            width: selected ? 1.5 : 1,
          ),
        ),
        alignment: Alignment.center,
        child: Icon(
          AppIcons.forKey(iconKey),
          size: 20,
          color: selected ? tint.foreground : palette.inkSecondary,
        ),
      ),
    );
  }
}

class _CategoryColorSwatch extends StatelessWidget {
  final String colorKey;
  final bool selected;
  final VoidCallback onTap;

  const _CategoryColorSwatch({
    required this.colorKey,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final color = palette.tintFor(colorKey).foreground;
    final checkColor =
        ThemeData.estimateBrightnessForColor(color) == Brightness.dark
            ? Colors.white
            : Colors.black;

    return Semantics(
      button: true,
      selected: selected,
      label: 'Color $colorKey',
      child: TactilePressable(
        onTap: onTap,
        borderRadius: AppRadii.pillBorder,
        child: SizedBox(
          width: 44,
          height: 44,
          child: Center(
            child: Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: color,
                shape: BoxShape.circle,
                border: selected
                    ? Border.all(color: palette.inkPrimary, width: 2)
                    : null,
              ),
              alignment: Alignment.center,
              child: selected
                  ? Icon(Icons.check_rounded, size: 18, color: checkColor)
                  : null,
            ),
          ),
        ),
      ),
    );
  }
}
