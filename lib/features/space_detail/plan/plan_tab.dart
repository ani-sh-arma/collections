import 'dart:async';

import 'package:collections/core/domain/domain.dart';
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/repositories/repositories.dart';
import 'package:collections/design/design.dart';
import 'package:collections/features/common/confirm_delete_dialog.dart';
import 'package:collections/features/common/date_labels.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'plan_item_sheet.dart';
import 'plan_summary_formatter.dart';

/// Displays the shared event/project plan with estimates vs actual spend,
/// status filters, drag-reordering, swipe gestures, and quick expense logging.
class PlanTab extends StatefulWidget {
  final Space space;
  final Map<String, Category> categoriesById;
  final Map<String, Person> peopleById;
  final List<Person> members;
  final PlanRepository planRepo;
  final bool trimZeroDecimals;
  final Future<bool?> Function(PlanItem item, {required bool fromPool})?
      onRecordExpense;

  const PlanTab({
    super.key,
    required this.space,
    required this.categoriesById,
    required this.peopleById,
    required this.members,
    required this.planRepo,
    this.trimZeroDecimals = true,
    this.onRecordExpense,
  });

  @override
  State<PlanTab> createState() => _PlanTabState();
}

class _PlanTabState extends State<PlanTab> {
  final TextEditingController _searchController = TextEditingController();
  final Set<String> _dismissedIds = <String>{};

  StreamSubscription<List<PlanItemWithActual>>? _planSub;
  List<PlanItemWithActual> _items = const [];
  PlanItemStatus? _statusFilter;
  String _query = '';
  bool _loading = true;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _searchController.addListener(_onSearchChanged);
    _subscribe();
  }

  @override
  void didUpdateWidget(covariant PlanTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.space.id != widget.space.id ||
        oldWidget.planRepo != widget.planRepo) {
      if (oldWidget.space.id != widget.space.id) {
        _searchController.clear();
        _query = '';
        _statusFilter = null;
      }
      _dismissedIds.clear();
      _loading = true;
      _error = null;
      _subscribe();
    }
  }

  @override
  void dispose() {
    _planSub?.cancel();
    _searchController.removeListener(_onSearchChanged);
    _searchController.dispose();
    super.dispose();
  }

  void _onSearchChanged() {
    final next = _searchController.text;
    if (next == _query) return;
    setState(() => _query = next);
  }

  void _subscribe() {
    _planSub?.cancel();
    _planSub = widget.planRepo.watchPlanItems(widget.space.id).listen(
      (items) {
        if (!mounted) return;
        final activeIds = {for (final entry in items) entry.item.id};
        setState(() {
          _items = items;
          _loading = false;
          _error = null;
          _dismissedIds.removeWhere((id) => !activeIds.contains(id));
        });
      },
      onError: (Object error) {
        if (!mounted) return;
        setState(() {
          _loading = false;
          _error = error;
        });
      },
    );
  }

  List<PlanItemWithActual> _activeItems() {
    return _items
        .where((entry) => !_dismissedIds.contains(entry.item.id))
        .toList(growable: false);
  }

  List<PlanItemWithActual> _visibleItems(List<PlanItemWithActual> active) {
    final needle = _query.trim().toLowerCase();
    return active.where((entry) {
      final item = entry.item;
      if (_statusFilter != null && item.status != _statusFilter) {
        return false;
      }
      if (needle.isEmpty) return true;
      if (item.title.toLowerCase().contains(needle)) return true;
      if (item.note?.toLowerCase().contains(needle) ?? false) return true;
      if (planItemStatusLabel(item.status).toLowerCase().contains(needle)) {
        return true;
      }
      final category = widget.categoriesById[item.categoryId];
      if (category != null && category.name.toLowerCase().contains(needle)) {
        return true;
      }
      final owner = widget.peopleById[item.ownerPersonId];
      if (owner != null && owner.name.toLowerCase().contains(needle)) {
        return true;
      }
      return false;
    }).toList(growable: false);
  }

  void _showSnackBar(String message, {SnackBarAction? action}) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
        action: action,
      ),
    );
  }

  bool get _isReadOnly => widget.space.isLocked || widget.space.isArchived;

  Future<void> _openItemSheet({PlanItemWithActual? existingEntry}) async {
    if (_isReadOnly) {
      _showSnackBar(
        widget.space.isArchived
            ? 'This space is archived (read-only).'
            : 'Unlock this space to edit plan items.',
      );
      return;
    }
    var nextPosition = 0;
    for (final entry in _items) {
      final candidate = entry.item.position + 1;
      if (candidate > nextPosition) {
        nextPosition = candidate;
      }
    }
    await showPlanItemSheet(
      context,
      space: widget.space,
      existing: existingEntry?.item,
      actualMinor: existingEntry?.actualMinor ?? 0,
      categories: widget.categoriesById.values.toList(growable: false),
      members: widget.members,
      peopleById: widget.peopleById,
      planRepo: widget.planRepo,
      nextPosition: nextPosition,
      trimZeroDecimals: widget.trimZeroDecimals,
      onDeleted: (deleted) {
        if (!mounted) return;
        setState(() => _dismissedIds.add(deleted.id));
        _showSnackBar(
          'Plan item deleted',
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () {
              unawaited(_restoreItem(deleted.id));
            },
          ),
        );
      },
    );
  }

  Future<void> _copySummary(List<PlanItemWithActual> active) async {
    final summary = formatSpacePlanSummary(
      space: widget.space,
      items: active,
      peopleById: widget.peopleById,
      trimZeroDecimals: widget.trimZeroDecimals,
    );
    await Clipboard.setData(ClipboardData(text: summary));
    unawaited(AppHaptics.selection());
    _showSnackBar('Plan summary copied');
  }

  Future<void> _handleReorder(
    List<PlanItemWithActual> visible,
    int oldIndex,
    int newIndex,
  ) async {
    if (oldIndex == newIndex) return;
    final reordered = List<PlanItemWithActual>.of(visible);
    final moved = reordered.removeAt(oldIndex);
    reordered.insert(newIndex, moved);
    final orderedIds = [for (final entry in reordered) entry.item.id];
    final dismissedEntries = [
      for (final entry in _items)
        if (_dismissedIds.contains(entry.item.id)) entry,
    ];

    setState(() {
      _items = [...reordered, ...dismissedEntries];
    });

    try {
      await widget.planRepo.reorderPlanItems(widget.space.id, orderedIds);
    } on SpaceLockedException {
      _showSnackBar('Unlock this space to reorder plan items.');
      _subscribe();
    } catch (_) {
      _showSnackBar('Could not reorder plan items.');
      _subscribe();
    }
  }

  Future<void> _advanceStatus(PlanItem item, PlanItemStatus nextStatus) async {
    final previousStatus = item.status;
    unawaited(AppHaptics.medium());
    try {
      await widget.planRepo.updateStatus(item.id, nextStatus);
      if (!mounted) return;
      _showSnackBar(
        '${item.title} marked ${planItemStatusLabel(nextStatus).toLowerCase()}',
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () {
            unawaited(_setStatusQuietly(item.id, previousStatus));
          },
        ),
      );
    } on SpaceLockedException {
      _showSnackBar('Unlock this space to update plan items.');
    } catch (_) {
      _showSnackBar('Could not update status.');
    }
  }

  Future<void> _setStatusQuietly(String itemId, PlanItemStatus status) async {
    try {
      await widget.planRepo.updateStatus(itemId, status);
    } on SpaceLockedException {
      _showSnackBar('Unlock this space to update plan items.');
    } catch (_) {
      _showSnackBar('Could not update status.');
    }
  }

  Future<void> _handleDelete(PlanItem item) async {
    unawaited(AppHaptics.light());
    setState(() => _dismissedIds.add(item.id));

    try {
      await widget.planRepo.softDeletePlanItem(item.id);
      if (!mounted) return;
      _showSnackBar(
        'Plan item deleted',
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () {
            unawaited(_restoreItem(item.id));
          },
        ),
      );
    } on SpaceLockedException {
      if (!mounted) return;
      setState(() => _dismissedIds.remove(item.id));
      _showSnackBar('Unlock this space to edit plan items.');
    } catch (_) {
      if (!mounted) return;
      setState(() => _dismissedIds.remove(item.id));
      _showSnackBar('Could not delete plan item.');
    }
  }

  Future<void> _restoreItem(String itemId) async {
    try {
      await widget.planRepo.restorePlanItem(itemId);
      if (!mounted) return;
      setState(() => _dismissedIds.remove(itemId));
    } on SpaceLockedException {
      _showSnackBar('Unlock this space to restore plan items.');
    } catch (_) {
      _showSnackBar('Could not restore plan item.');
    }
  }

  Future<void> _handleRecordExpense(
    PlanItem item, {
    required bool fromPool,
  }) async {
    final callback = widget.onRecordExpense;
    if (callback == null || _isReadOnly) return;

    final saved = await callback(item, fromPool: fromPool);
    if (!mounted) return;
    if (saved == true && item.status != PlanItemStatus.paid) {
      _showSnackBar(
        'Expense linked to ${item.title}',
        action: SnackBarAction(
          label: 'Mark paid',
          onPressed: () {
            unawaited(_setStatusQuietly(item.id, PlanItemStatus.paid));
          },
        ),
      );
    }
  }

  PlanItemStatus? _nextAdvanceStatus(PlanItemStatus status) => switch (status) {
        PlanItemStatus.planned => PlanItemStatus.booked,
        PlanItemStatus.booked => PlanItemStatus.paid,
        PlanItemStatus.paid || PlanItemStatus.cancelled => null,
      };

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;

    if (_loading) {
      return Center(
        child: CircularProgressIndicator(
          strokeWidth: 2.5,
          color: palette.accent,
        ),
      );
    }

    if (_error != null) {
      return ErrorRecoveryView(
        title: 'Could not load plan',
        message: 'Try again in a moment.',
        onRetry: () {
          setState(() {
            _loading = true;
            _error = null;
          });
          _subscribe();
        },
      );
    }

    final active = _activeItems();
    final visible = _visibleItems(active);
    final showSearch = active.isNotEmpty || _query.isNotEmpty;
    final canReorder = !_isReadOnly &&
        _statusFilter == null &&
        _query.trim().isEmpty &&
        visible.length > 1;

    final header = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.md,
            AppSpacing.lg,
            AppSpacing.sm,
          ),
          child: _PlanSummaryCard(
            space: widget.space,
            items: active,
            memberCount: widget.members.length,
            trimZeroDecimals: widget.trimZeroDecimals,
            onCopySummary: active.isEmpty ? null : () => _copySummary(active),
          ),
        ),
        if (active.isNotEmpty)
          _StatusFilterRow(
            items: active,
            selected: _statusFilter,
            onSelected: (next) {
              unawaited(AppHaptics.selection());
              setState(() => _statusFilter = next);
            },
          ),
        if (showSearch)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.xs,
              AppSpacing.lg,
              AppSpacing.sm,
            ),
            child: TextField(
              key: const ValueKey('plan_search_field'),
              controller: _searchController,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: 'Search plan',
                prefixIcon: const Icon(Icons.search_rounded, size: 20),
                suffixIcon: _query.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Clear search',
                        icon: const Icon(Icons.close_rounded, size: 18),
                        onPressed: () {
                          _searchController.clear();
                          FocusScope.of(context).unfocus();
                        },
                      ),
              ),
            ),
          ),
      ],
    );

    if (active.isEmpty) {
      return CustomScrollView(
        slivers: [
          SliverFillRemaining(
            hasScrollBody: false,
            child: EmptyStateView(
              icon: Icons.event_note_outlined,
              title: 'No plan items yet',
              message: _isReadOnly
                  ? 'This space has no plan items.'
                  : 'Estimate upcoming costs like stay, travel, or venue, assign owners, and log actual expenses in one tap.',
              actionLabel: _isReadOnly ? null : 'Add plan item',
              onAction: _isReadOnly ? null : () => _openItemSheet(),
            ),
          ),
        ],
      );
    }

    if (visible.isEmpty) {
      return CustomScrollView(
        slivers: [
          SliverToBoxAdapter(child: header),
          SliverFillRemaining(
            hasScrollBody: false,
            child: EmptyStateView(
              icon: Icons.search_off_rounded,
              title: 'No matching items',
              message: 'Try clearing the filter or searching something else.',
              actionLabel: 'Reset filters',
              onAction: () {
                _searchController.clear();
                setState(() => _statusFilter = null);
              },
            ),
          ),
        ],
      );
    }

    Widget buildRow(int index) {
      final entry = visible[index];
      final item = entry.item;
      final category = widget.categoriesById[item.categoryId];
      final owner = widget.peopleById[item.ownerPersonId];
      final nextStatus = _nextAdvanceStatus(item.status);

      final card = _PlanItemCard(
        entry: entry,
        currencyCode: widget.space.currencyCode,
        category: category,
        owner: owner,
        trimZeroDecimals: widget.trimZeroDecimals,
        isLocked: _isReadOnly,
        showFundFromPool: widget.space.kind != SpaceKind.personal,
        canReorder: canReorder,
        reorderIndex: index,
        onTap: () => _openItemSheet(existingEntry: entry),
        onAdvanceStatus: (!_isReadOnly && nextStatus != null)
            ? () => unawaited(_advanceStatus(item, nextStatus))
            : null,
        nextStatus: nextStatus,
        onRecordExpense: (!_isReadOnly &&
                item.status != PlanItemStatus.cancelled &&
                widget.onRecordExpense != null)
            ? (fromPool) => _handleRecordExpense(item, fromPool: fromPool)
            : null,
      );

      final content = _isReadOnly
          ? card
          : Dismissible(
              key: ValueKey('plan_dismiss_${item.id}'),
              direction: nextStatus != null
                  ? DismissDirection.horizontal
                  : DismissDirection.endToStart,
              confirmDismiss: (direction) async {
                if (direction == DismissDirection.startToEnd &&
                    nextStatus != null) {
                  await _advanceStatus(item, nextStatus);
                  return false;
                }
                if (direction == DismissDirection.endToStart) {
                  return showConfirmDeleteDialog(
                    context,
                    title: 'Delete plan item?',
                    message: 'Delete "${item.title}" from this plan?',
                  );
                }
                return false;
              },
              onDismissed: (direction) {
                if (direction == DismissDirection.endToStart) {
                  unawaited(_handleDelete(item));
                }
              },
              background: nextStatus != null
                  ? _AdvanceSwipeBackground(nextStatus: nextStatus)
                  : const _DeleteSwipeBackground(),
              secondaryBackground: nextStatus != null
                  ? const _DeleteSwipeBackground()
                  : null,
              child: card,
            );

      return Padding(
        key: ValueKey('plan_item_${item.id}'),
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.lg,
          0,
          AppSpacing.lg,
          AppSpacing.md,
        ),
        child: content,
      );
    }

    if (canReorder) {
      return ReorderableListView.builder(
        header: header,
        footer: const SizedBox(height: 96),
        buildDefaultDragHandles: false,
        itemCount: visible.length,
        onReorderStart: (_) => unawaited(AppHaptics.selection()),
        onReorderEnd: (_) => unawaited(AppHaptics.light()),
        onReorderItem: (oldIndex, newIndex) =>
            _handleReorder(visible, oldIndex, newIndex),
        proxyDecorator: (child, index, animation) {
          final palette = context.palette;
          Widget buildProxy(double elevation) {
            return Material(
              color: palette.surface,
              elevation: elevation,
              shadowColor: Colors.black.withValues(alpha: 0.18),
              borderRadius: AppRadii.mdBorder,
              clipBehavior: Clip.antiAlias,
              child: child,
            );
          }

          if (AppMotion.isReduced(context)) {
            return buildProxy(6);
          }
          return AnimatedBuilder(
            animation: animation,
            builder: (context, _) {
              final t = AppMotion.easeOut.transform(animation.value);
              return buildProxy(6 * t);
            },
          );
        },
        itemBuilder: (context, index) => buildRow(index),
      );
    }

    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(child: header),
        SliverList(
          delegate: SliverChildBuilderDelegate(
            (context, index) => buildRow(index),
            childCount: visible.length,
          ),
        ),
        const SliverToBoxAdapter(child: SizedBox(height: 96)),
      ],
    );
  }
}

class _PlanSummaryCard extends StatelessWidget {
  final Space space;
  final List<PlanItemWithActual> items;
  final int memberCount;
  final bool trimZeroDecimals;
  final VoidCallback? onCopySummary;

  const _PlanSummaryCard({
    required this.space,
    required this.items,
    this.memberCount = 0,
    required this.trimZeroDecimals,
    required this.onCopySummary,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);

    var totalEstimatedMinor = 0;
    var totalActualMinor = 0;
    var plannedCount = 0;
    var bookedCount = 0;
    var paidCount = 0;
    var cancelledCount = 0;

    for (final entry in items) {
      switch (entry.item.status) {
        case PlanItemStatus.planned:
          plannedCount++;
        case PlanItemStatus.booked:
          bookedCount++;
        case PlanItemStatus.paid:
          paidCount++;
        case PlanItemStatus.cancelled:
          cancelledCount++;
          continue;
      }
      totalEstimatedMinor += entry.item.estimatedMinor;
      totalActualMinor += entry.actualMinor;
    }

    final varianceMinor = totalEstimatedMinor - totalActualMinor;
    final isUnderOrEven = varianceMinor >= 0;
    final progress = totalEstimatedMinor <= 0
        ? (totalActualMinor > 0 ? 1.0 : 0.0)
        : (totalActualMinor / totalEstimatedMinor).clamp(0.0, 1.0);
    final barColor = totalActualMinor > totalEstimatedMinor
        ? palette.outflow
        : palette.accent;

    final countsParts = <String>[
      '$plannedCount planned',
      '$bookedCount booked',
      '$paidCount paid',
      if (cancelledCount > 0) '$cancelledCount cancelled',
    ];

    return DecoratedBox(
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: AppRadii.mdBorder,
        border: Border.all(color: palette.hairline),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: _SummaryMetric(
                    label: 'Estimated',
                    money: Money(totalEstimatedMinor, space.currencyCode),
                    color: palette.inkPrimary,
                    trimZeroDecimals: trimZeroDecimals,
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: _SummaryMetric(
                    label: 'Actual',
                    money: Money(totalActualMinor, space.currencyCode),
                    color: palette.inkPrimary,
                    trimZeroDecimals: trimZeroDecimals,
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: _SummaryMetric(
                    label: isUnderOrEven ? 'Left' : 'Over',
                    money: Money(varianceMinor.abs(), space.currencyCode),
                    color: isUnderOrEven ? palette.inflow : palette.outflow,
                    trimZeroDecimals: trimZeroDecimals,
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            ClipRRect(
              borderRadius: AppRadii.pillBorder,
              child: TweenAnimationBuilder<double>(
                tween: Tween<double>(begin: 0, end: progress),
                duration: AppMotion.effective(context, AppMotion.emphasized),
                curve: AppMotion.easeOut,
                builder: (context, value, _) {
                  return LinearProgressIndicator(
                    value: value,
                    minHeight: 8,
                    backgroundColor: palette.surfaceRaised,
                    valueColor: AlwaysStoppedAnimation<Color>(barColor),
                  );
                },
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            if (memberCount > 1 && totalEstimatedMinor > 0) ...[
              Text(
                '~${Money((totalEstimatedMinor / memberCount).round(), space.currencyCode).format(trimZeroDecimals: trimZeroDecimals)} / person ($memberCount members)',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: palette.accent,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
            ],
            Row(
              children: [
                Expanded(
                  child: Text(
                    countsParts.join(', '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: palette.inkSecondary,
                    ),
                  ),
                ),
                if (onCopySummary != null)
                  TextButton.icon(
                    onPressed: onCopySummary,
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.sm,
                        vertical: AppSpacing.xs,
                      ),
                    ),
                    icon: const Icon(Icons.copy_rounded, size: 16),
                    label: const Text('Copy summary'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _SummaryMetric extends StatelessWidget {
  final String label;
  final Money money;
  final Color color;
  final bool trimZeroDecimals;

  const _SummaryMetric({
    required this.label,
    required this.money,
    required this.color,
    required this.trimZeroDecimals,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: theme.textTheme.labelMedium?.copyWith(
            color: palette.inkSecondary,
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: AnimatedAmount(
            money: money,
            trimZeroDecimals: trimZeroDecimals,
            style: AppTypography.amountBody(palette),
            color: color,
          ),
        ),
      ],
    );
  }
}

class _StatusFilterRow extends StatelessWidget {
  final List<PlanItemWithActual> items;
  final PlanItemStatus? selected;
  final ValueChanged<PlanItemStatus?> onSelected;

  const _StatusFilterRow({
    required this.items,
    required this.selected,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    final counts = <PlanItemStatus, int>{
      for (final status in PlanItemStatus.values) status: 0,
    };
    for (final entry in items) {
      counts[entry.item.status] = (counts[entry.item.status] ?? 0) + 1;
    }

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        0,
        AppSpacing.lg,
        AppSpacing.sm,
      ),
      child: Row(
        children: [
          ChoiceChip(
            label: Text('All (${items.length})'),
            selected: selected == null,
            onSelected: (_) => onSelected(null),
          ),
          for (final status in PlanItemStatus.values) ...[
            const SizedBox(width: AppSpacing.sm),
            ChoiceChip(
              label: Text(
                '${planItemStatusLabel(status)} (${counts[status] ?? 0})',
              ),
              selected: selected == status,
              onSelected: (_) =>
                  onSelected(selected == status ? null : status),
            ),
          ],
        ],
      ),
    );
  }
}

class _PlanItemCard extends StatelessWidget {
  final PlanItemWithActual entry;
  final String currencyCode;
  final Category? category;
  final Person? owner;
  final bool trimZeroDecimals;
  final bool isLocked;
  final bool showFundFromPool;
  final bool canReorder;
  final int reorderIndex;
  final VoidCallback onTap;
  final VoidCallback? onAdvanceStatus;
  final PlanItemStatus? nextStatus;
  final ValueChanged<bool>? onRecordExpense;

  const _PlanItemCard({
    required this.entry,
    required this.currencyCode,
    required this.category,
    required this.owner,
    required this.trimZeroDecimals,
    required this.isLocked,
    this.showFundFromPool = true,
    required this.canReorder,
    required this.reorderIndex,
    required this.onTap,
    this.onAdvanceStatus,
    this.nextStatus,
    this.onRecordExpense,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final item = entry.item;
    final isCancelled = item.status == PlanItemStatus.cancelled;
    final varianceMinor = entry.varianceMinor;
    final hasNoEstimateAndSpend =
        item.estimatedMinor == 0 && entry.actualMinor == 0;
    final isUnderOrEven = varianceMinor >= 0;
    final varianceLabel = hasNoEstimateAndSpend
        ? 'No estimate'
        : varianceMinor == 0 && entry.actualMinor > 0
            ? 'On budget'
            : isUnderOrEven
                ? '${Money(varianceMinor, currencyCode).format(trimZeroDecimals: trimZeroDecimals)} under'
                : '${Money(-varianceMinor, currencyCode).format(trimZeroDecimals: trimZeroDecimals)} over';

    return TactilePressable(
      onTap: onTap,
      pressedScale: 0.99,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: palette.surface,
          borderRadius: AppRadii.mdBorder,
          border: Border.all(color: palette.hairline),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.all(AppSpacing.lg),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SpaceBadge(
                        iconKey: category?.iconKey ?? 'calendar_today',
                        colorKey: isCancelled
                            ? 'slate'
                            : (category?.colorKey ?? 'slate'),
                        size: 40,
                        iconSize: 20,
                        borderRadius: AppRadii.md,
                      ),
                      const SizedBox(width: AppSpacing.md),
                      Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              item.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleSmall?.copyWith(
                                color: isCancelled
                                    ? palette.inkMuted
                                    : palette.inkPrimary,
                                decoration: isCancelled
                                    ? TextDecoration.lineThrough
                                    : null,
                                decorationColor: palette.inkMuted,
                              ),
                            ),
                            const SizedBox(height: AppSpacing.xs + 2),
                            Wrap(
                              spacing: AppSpacing.sm,
                              runSpacing: AppSpacing.xs,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                _StatusPill(
                                  status: item.status,
                                  nextStatus: nextStatus,
                                  onAdvance: onAdvanceStatus,
                                ),
                                if (owner != null)
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      PersonAvatar(
                                        name: owner!.name,
                                        colorKey: owner!.avatarColorKey,
                                        isSelf: owner!.isSelf,
                                        size: 18,
                                      ),
                                      const SizedBox(width: AppSpacing.xs),
                                      Flexible(
                                        child: Text(
                                          owner!.name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: theme.textTheme.bodySmall
                                              ?.copyWith(
                                            color: palette.inkSecondary,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                if (item.dueAtMs != null)
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.event_outlined,
                                        size: 13,
                                        color: palette.inkMuted,
                                      ),
                                      const SizedBox(width: 3),
                                      Text(
                                        formatShortDate(item.dueAtMs!),
                                        style: theme.textTheme.bodySmall
                                            ?.copyWith(
                                          color: palette.inkSecondary,
                                        ),
                                      ),
                                    ],
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      if (canReorder)
                        ReorderableDragStartListener(
                          index: reorderIndex,
                          child: Semantics(
                            label: 'Reorder ${item.title}',
                            child: Padding(
                              padding: const EdgeInsets.only(
                                left: AppSpacing.xs,
                                top: AppSpacing.xs,
                                bottom: AppSpacing.xs,
                              ),
                              child: Icon(
                                Icons.drag_handle_rounded,
                                size: 22,
                                color: palette.inkMuted,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  if (item.note != null && item.note!.trim().isNotEmpty) ...[
                    const SizedBox(height: AppSpacing.sm),
                    Text(
                      item.note!.trim(),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: palette.inkMuted,
                      ),
                    ),
                  ],
                  const SizedBox(height: AppSpacing.md),
                  Wrap(
                    spacing: AppSpacing.lg,
                    runSpacing: AppSpacing.xs,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      _InlineAmount(
                        label: 'Est',
                        money: Money(item.estimatedMinor, currencyCode),
                        color: isCancelled
                            ? palette.inkMuted
                            : palette.inkSecondary,
                        trimZeroDecimals: trimZeroDecimals,
                      ),
                      _InlineAmount(
                        label: 'Actual',
                        money: Money(entry.actualMinor, currencyCode),
                        color:
                            isCancelled ? palette.inkMuted : palette.inkPrimary,
                        trimZeroDecimals: trimZeroDecimals,
                      ),
                      if (!isCancelled)
                        Text(
                          varianceLabel,
                          style: AppTypography.amountSmall(palette).copyWith(
                            color: hasNoEstimateAndSpend
                                ? palette.inkMuted
                                : isUnderOrEven
                                    ? palette.inflow
                                    : palette.outflow,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            if (onRecordExpense != null) ...[
              Divider(height: 1, thickness: 1, color: palette.hairline),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.sm,
                  vertical: AppSpacing.xs,
                ),
                child: Wrap(
                  spacing: AppSpacing.xs,
                  children: [
                    TextButton.icon(
                      onPressed: () => onRecordExpense!(false),
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.sm,
                          vertical: AppSpacing.xs,
                        ),
                      ),
                      icon: const Icon(Icons.receipt_long_rounded, size: 16),
                      label: const Text('Record expense'),
                    ),
                    if (showFundFromPool)
                      TextButton.icon(
                        onPressed: () => onRecordExpense!(true),
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.sm,
                            vertical: AppSpacing.xs,
                          ),
                        ),
                        icon: const Icon(Icons.savings_outlined, size: 16),
                        label: const Text('Fund from pool'),
                      ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _InlineAmount extends StatelessWidget {
  final String label;
  final Money money;
  final Color color;
  final bool trimZeroDecimals;

  const _InlineAmount({
    required this.label,
    required this.money,
    required this.color,
    required this.trimZeroDecimals,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);

    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Text(
          '$label ',
          style: theme.textTheme.bodySmall?.copyWith(color: palette.inkMuted),
        ),
        AnimatedAmount(
          money: money,
          trimZeroDecimals: trimZeroDecimals,
          style: AppTypography.amountSmall(palette).copyWith(
            fontWeight: FontWeight.w600,
          ),
          color: color,
        ),
      ],
    );
  }
}

class _StatusPill extends StatelessWidget {
  final PlanItemStatus status;
  final PlanItemStatus? nextStatus;
  final VoidCallback? onAdvance;

  const _StatusPill({
    required this.status,
    this.nextStatus,
    this.onAdvance,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final (fg, bg) = switch (status) {
      PlanItemStatus.planned => (palette.planned, palette.plannedSubtle),
      PlanItemStatus.booked => (palette.accent, palette.accentSubtle),
      PlanItemStatus.paid => (palette.inflow, palette.inflowSubtle),
      PlanItemStatus.cancelled => (palette.inkMuted, palette.surfaceRaised),
    };

    final pill = Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm,
        vertical: 2,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: AppRadii.pillBorder,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            planItemStatusLabel(status),
            style: theme.textTheme.labelSmall?.copyWith(
              color: fg,
              fontWeight: FontWeight.w600,
            ),
          ),
          if (onAdvance != null && nextStatus != null) ...[
            const SizedBox(width: 2),
            Icon(Icons.arrow_forward_rounded, size: 11, color: fg),
          ],
        ],
      ),
    );

    if (onAdvance == null || nextStatus == null) {
      return pill;
    }

    return Tooltip(
      message: 'Mark ${planItemStatusLabel(nextStatus!).toLowerCase()}',
      child: InkWell(
        onTap: onAdvance,
        borderRadius: AppRadii.pillBorder,
        child: pill,
      ),
    );
  }
}

class _AdvanceSwipeBackground extends StatelessWidget {
  final PlanItemStatus nextStatus;

  const _AdvanceSwipeBackground({required this.nextStatus});

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final isPaid = nextStatus == PlanItemStatus.paid;
    final fg = isPaid ? palette.inflow : palette.accent;
    final bg = isPaid ? palette.inflowSubtle : palette.accentSubtle;
    final label = isPaid ? 'Mark paid' : 'Mark booked';

    return Container(
      alignment: Alignment.centerLeft,
      padding: const EdgeInsets.only(left: AppSpacing.xl),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: AppRadii.mdBorder,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.check_circle_outline_rounded, color: fg),
          const SizedBox(width: AppSpacing.sm),
          Text(
            label,
            style: theme.textTheme.labelLarge?.copyWith(color: fg),
          ),
        ],
      ),
    );
  }
}

class _DeleteSwipeBackground extends StatelessWidget {
  const _DeleteSwipeBackground();

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);

    return Container(
      alignment: Alignment.centerRight,
      padding: const EdgeInsets.only(right: AppSpacing.xl),
      decoration: BoxDecoration(
        color: palette.outflowSubtle,
        borderRadius: AppRadii.mdBorder,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'Delete',
            style: theme.textTheme.labelLarge?.copyWith(color: palette.outflow),
          ),
          const SizedBox(width: AppSpacing.sm),
          Icon(Icons.delete_outline_rounded, color: palette.outflow),
        ],
      ),
    );
  }
}
