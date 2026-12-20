import 'package:collections/app/router.dart';
import 'package:collections/core/di/service_locator.dart';
import 'package:collections/core/domain/exceptions.dart';
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/repositories/repositories.dart';
import 'package:collections/design/design.dart';
import 'package:collections/features/common/confirm_delete_dialog.dart';
import 'package:collections/features/common/enum_labels.dart';
import 'package:collections/features/common/space_summary_tile.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../cubit/spaces_cubit.dart';
import '../cubit/spaces_state.dart';
import '../widgets/create_space_sheet.dart';

/// Primary Spaces tab showing searchable, filterable space summaries.
class SpacesTab extends StatelessWidget {
  final SpaceRepository? spaceRepository;
  final ValueChanged<String>? onOpenSpace;
  final bool trimZeroDecimals;

  const SpacesTab({
    super.key,
    this.spaceRepository,
    this.onOpenSpace,
    this.trimZeroDecimals = true,
  });

  @override
  Widget build(BuildContext context) {
    return BlocProvider<SpacesCubit>(
      create: (_) => SpacesCubit(spaceRepository ?? sl<SpaceRepository>()),
      child: _SpacesTabView(
        onOpenSpace: onOpenSpace,
        trimZeroDecimals: trimZeroDecimals,
      ),
    );
  }
}

class _SpacesTabView extends StatefulWidget {
  final ValueChanged<String>? onOpenSpace;
  final bool trimZeroDecimals;

  const _SpacesTabView({
    this.onOpenSpace,
    required this.trimZeroDecimals,
  });

  @override
  State<_SpacesTabView> createState() => _SpacesTabViewState();
}

class _SpacesTabViewState extends State<_SpacesTabView> {
  final TextEditingController _searchController = TextEditingController();

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _openSpace(String spaceId) {
    final handler = widget.onOpenSpace;
    if (handler != null) {
      handler(spaceId);
      return;
    }
    Navigator.of(context).pushNamed(AppRoutes.spaceDetail, arguments: spaceId);
  }

  Future<void> _showSpaceActions(Space space) async {
    final cubit = context.read<SpacesCubit>();
    final messenger = ScaffoldMessenger.of(context);
    final palette = context.palette;

    void showActionError(String fallback, Object error) {
      if (!mounted) return;
      final message = error is DomainValidationException
          ? error.message
          : error is SpaceLockedException
              ? 'Unlock this space before making changes.'
              : fallback;
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text(message),
        ),
      );
    }

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetContext) {
        return SafeArea(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.lg,
                    AppSpacing.xs,
                    AppSpacing.lg,
                    AppSpacing.md,
                  ),
                  child: Row(
                    children: [
                      SpaceBadge(
                        iconKey: space.iconKey,
                        colorKey: space.colorKey,
                        size: 36,
                        iconSize: 18,
                      ),
                      const SizedBox(width: AppSpacing.md),
                      Expanded(
                        child: Text(
                          space.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(sheetContext).textTheme.titleMedium,
                        ),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: Icon(
                    space.isPinned
                        ? Icons.push_pin_rounded
                        : Icons.push_pin_outlined,
                  ),
                  title: Text(space.isPinned ? 'Unpin' : 'Pin'),
                  onTap: () async {
                    Navigator.of(sheetContext).pop();
                    try {
                      await cubit.togglePin(space);
                    } catch (e) {
                      showActionError('Could not update pin state.', e);
                    }
                  },
                ),
                ListTile(
                  leading: Icon(
                    space.isLocked
                        ? Icons.lock_open_rounded
                        : Icons.lock_outline_rounded,
                  ),
                  title: Text(space.isLocked ? 'Unlock' : 'Lock'),
                  onTap: () async {
                    Navigator.of(sheetContext).pop();
                    try {
                      await cubit.toggleLock(space);
                    } catch (e) {
                      showActionError('Could not update lock state.', e);
                    }
                  },
                ),
                if (!space.isDefaultPersonal)
                  ListTile(
                    leading: Icon(
                      space.isArchived
                          ? Icons.unarchive_outlined
                          : Icons.archive_outlined,
                    ),
                    title: Text(space.isArchived ? 'Unarchive' : 'Archive'),
                    onTap: () async {
                      Navigator.of(sheetContext).pop();
                      try {
                        await cubit.toggleArchive(space);
                      } catch (e) {
                        showActionError('Could not update archive state.', e);
                      }
                    },
                  ),
                ListTile(
                  leading: const Icon(Icons.edit_outlined),
                  title: const Text('Edit details'),
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    showCreateSpaceSheet(context, existing: space);
                  },
                ),
                if (!space.isDefaultPersonal)
                  ListTile(
                    leading: Icon(
                      Icons.delete_outline_rounded,
                      color: palette.outflow,
                    ),
                    title: Text(
                      'Move to Trash',
                      style: TextStyle(color: palette.outflow),
                    ),
                    onTap: () async {
                      Navigator.of(sheetContext).pop();
                      if (!mounted) return;
                      final confirmed = await showConfirmDeleteDialog(
                        context,
                        title: 'Move "${space.title}" to Trash?',
                        message: 'You can restore this space later from Trash.',
                        confirmLabel: 'Move to Trash',
                      );
                      if (!confirmed || !mounted) return;
                      await _softDeleteWithUndo(space);
                    },
                  ),
                const SizedBox(height: AppSpacing.sm),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _softDeleteWithUndo(Space space) async {
    final cubit = context.read<SpacesCubit>();
    final messenger = ScaffoldMessenger.of(context);
    try {
      await cubit.softDelete(space.id);
      if (!mounted) return;
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text('Moved "${space.title}" to Trash'),
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () {
              cubit.restore(space.id);
            },
          ),
        ),
      );
    } on SpaceLockedException {
      if (!mounted) return;
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(
        const SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text('Unlock this space before moving it to Trash.'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<SpacesCubit>();

    return BlocBuilder<SpacesCubit, SpacesState>(
      builder: (context, state) {
        final filtered = state.filteredSummaries;

        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                AppSpacing.md,
                AppSpacing.lg,
                AppSpacing.sm,
              ),
              child: TextField(
                controller: _searchController,
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  hintText: 'Search spaces',
                  prefixIcon: const Icon(Icons.search_rounded),
                  suffixIcon: state.searchQuery.isNotEmpty
                      ? IconButton(
                          tooltip: 'Clear search',
                          icon: const Icon(Icons.close_rounded),
                          onPressed: () {
                            _searchController.clear();
                            cubit.setSearchQuery('');
                          },
                        )
                      : null,
                ),
                onChanged: cubit.setSearchQuery,
              ),
            ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.lg,
                vertical: AppSpacing.xs,
              ),
              child: Row(
                children: [
                  FilterChip(
                    label: const Text('All'),
                    selected: state.selectedKind == null,
                    onSelected: (_) => cubit.setKindFilter(null),
                  ),
                  for (final kind in SpaceKind.values) ...[
                    const SizedBox(width: AppSpacing.sm),
                    FilterChip(
                      label: Text(kind.pluralLabel),
                      selected: state.selectedKind == kind,
                      onSelected: (_) => cubit.setKindFilter(kind),
                    ),
                  ],
                  const SizedBox(width: AppSpacing.sm),
                  FilterChip(
                    label: const Text('Archived'),
                    selected: state.showArchived,
                    onSelected: (_) => cubit.toggleShowArchived(),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.xs),
            Expanded(
              child: _buildBody(context, state, filtered),
            ),
          ],
        );
      },
    );
  }

  Widget _buildBody(
    BuildContext context,
    SpacesState state,
    List<SpaceSummary> filtered,
  ) {
    final cubit = context.read<SpacesCubit>();

    if (state.status == SpacesStatus.failure && state.summaries.isEmpty) {
      return ErrorRecoveryView(
        title: 'Could not load spaces',
        message: state.errorMessage,
        onRetry: cubit.retry,
      );
    }

    if (state.status == SpacesStatus.initial && state.summaries.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }

    if (filtered.isEmpty) {
      final hasActiveFilters = state.searchQuery.trim().isNotEmpty ||
          state.selectedKind != null ||
          state.showArchived;
      final hasAny = state.summaries.isNotEmpty;
      return EmptyStateView(
        icon: hasActiveFilters || hasAny
            ? Icons.search_off_rounded
            : Icons.workspaces_outline,
        title: hasActiveFilters || hasAny
            ? 'No matching spaces'
            : 'No spaces yet',
        message: hasActiveFilters
            ? 'Try a different search or clear your active filters.'
            : hasAny
                ? 'Try a different search or filter, or create a new space.'
                : 'Create a space to track spending, splits, collections, or plans.',
        actionLabel: hasActiveFilters ? 'Clear filters' : 'Create space',
        onAction: hasActiveFilters
            ? () {
                _searchController.clear();
                cubit.setSearchQuery('');
                cubit.setKindFilter(null);
                if (state.showArchived) {
                  cubit.toggleShowArchived();
                }
              }
            : () => showCreateSpaceSheet(context),
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.only(bottom: 96),
      itemCount: filtered.length,
      separatorBuilder: (_, __) => const Divider(
        height: 1,
        indent: AppSpacing.lg,
      ),
      itemBuilder: (context, index) {
        final summary = filtered[index];
        return SpaceSummaryTile(
          summary: summary,
          trimZeroDecimals: widget.trimZeroDecimals,
          onTap: () => _openSpace(summary.space.id),
          onLongPress: () => _showSpaceActions(summary.space),
          onMoreTap: () => _showSpaceActions(summary.space),
        );
      },
    );
  }
}
