import 'dart:async';

import 'package:collections/core/di/service_locator.dart';
import 'package:collections/core/domain/exceptions.dart';
import 'package:collections/core/domain/money.dart';
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/repositories/preferences_repository.dart';
import 'package:collections/core/repositories/space_repository.dart';
import 'package:collections/core/repositories/transaction_repository.dart';
import 'package:collections/design/design.dart';
import 'package:collections/features/common/date_labels.dart';
import 'package:collections/features/common/enum_labels.dart';
import 'package:flutter/material.dart';

/// Displays soft-deleted spaces and entries so users can restore or permanently
/// remove them.
class TrashPage extends StatefulWidget {
  final SpaceRepository? spaceRepository;
  final TransactionRepository? transactionRepository;
  final PreferencesRepository? preferencesRepository;

  const TrashPage({
    super.key,
    this.spaceRepository,
    this.transactionRepository,
    this.preferencesRepository,
  });

  @override
  State<TrashPage> createState() => _TrashPageState();
}

class _TrashPageState extends State<TrashPage> {
  static const _spacesErrorKey = 'trashedSpaces';
  static const _transactionsErrorKey = 'trashedTransactions';
  static const _activeSpacesErrorKey = 'activeSpaces';

  late SpaceRepository _spaceRepo;
  late TransactionRepository _transactionRepo;
  late PreferencesRepository _prefsRepo;

  StreamSubscription<List<Space>>? _trashedSpacesSub;
  StreamSubscription<List<LedgerTransaction>>? _trashedTransactionsSub;
  StreamSubscription<List<Space>>? _activeSpacesSub;

  List<Space> _trashedSpaces = const [];
  List<LedgerTransaction> _trashedTransactions = const [];
  Map<String, String> _activeSpaceTitles = const {};

  bool _loadedTrashedSpaces = false;
  bool _loadedTrashedTransactions = false;
  bool _loadedActiveSpaces = false;
  bool _isEmptying = false;
  bool _confirmingDialog = false;

  final Map<String, Object?> _streamErrors = {};
  final Set<String> _busyIds = {};

  bool get _hasItems =>
      _trashedSpaces.isNotEmpty || _trashedTransactions.isNotEmpty;

  @override
  void initState() {
    super.initState();
    _resolveRepositories();
    _subscribe();
  }

  @override
  void didUpdateWidget(covariant TrashPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.spaceRepository != widget.spaceRepository ||
        oldWidget.transactionRepository != widget.transactionRepository ||
        oldWidget.preferencesRepository != widget.preferencesRepository) {
      _resolveRepositories();
      _subscribe();
    }
  }

  void _resolveRepositories() {
    _spaceRepo = widget.spaceRepository ?? sl<SpaceRepository>();
    _transactionRepo =
        widget.transactionRepository ?? sl<TransactionRepository>();
    _prefsRepo = widget.preferencesRepository ?? sl<PreferencesRepository>();
  }

  void _subscribe() {
    _cancelSubscriptions();
    _streamErrors.clear();

    _trashedSpacesSub = _spaceRepo.watchTrashedSpaces().listen(
      (spaces) {
        if (!mounted) return;
        setState(() {
          _loadedTrashedSpaces = true;
          _streamErrors.remove(_spacesErrorKey);
          _trashedSpaces = spaces;
        });
      },
      onError: (Object error) {
        if (!mounted) return;
        setState(() {
          _streamErrors[_spacesErrorKey] = error;
        });
      },
    );

    _trashedTransactionsSub =
        _transactionRepo.watchTrashedTransactions().listen(
      (transactions) {
        if (!mounted) return;
        setState(() {
          _loadedTrashedTransactions = true;
          _streamErrors.remove(_transactionsErrorKey);
          _trashedTransactions = transactions;
        });
      },
      onError: (Object error) {
        if (!mounted) return;
        setState(() {
          _streamErrors[_transactionsErrorKey] = error;
        });
      },
    );

    _activeSpacesSub = _spaceRepo.watchSpaces(includeArchived: true).listen(
      (spaces) {
        if (!mounted) return;
        setState(() {
          _loadedActiveSpaces = true;
          _streamErrors.remove(_activeSpacesErrorKey);
          _activeSpaceTitles = {
            for (final space in spaces) space.id: space.title,
          };
        });
      },
      onError: (Object error) {
        if (!mounted) return;
        setState(() {
          _streamErrors[_activeSpacesErrorKey] = error;
        });
      },
    );
  }

  void _cancelSubscriptions() {
    _trashedSpacesSub?.cancel();
    _trashedSpacesSub = null;
    _trashedTransactionsSub?.cancel();
    _trashedTransactionsSub = null;
    _activeSpacesSub?.cancel();
    _activeSpacesSub = null;
  }

  @override
  void dispose() {
    _cancelSubscriptions();
    super.dispose();
  }

  String _spaceTitleFor(String spaceId) {
    final activeTitle = _activeSpaceTitles[spaceId];
    if (activeTitle != null && activeTitle.isNotEmpty) {
      return activeTitle;
    }
    for (final space in _trashedSpaces) {
      if (space.id == spaceId && space.title.isNotEmpty) {
        return space.title;
      }
    }
    return 'Deleted space';
  }

  String _deletedLabel(int? deletedAtMs) {
    if (deletedAtMs == null) return 'Deleted';
    final rel = formatRelativeDay(deletedAtMs);
    final display =
        (rel == 'Today' || rel == 'Yesterday' || rel == 'Tomorrow')
            ? rel.toLowerCase()
            : rel;
    return 'Deleted $display';
  }

  bool _isParentSpaceTrashed(String spaceId) {
    return _trashedSpaces.any((space) => space.id == spaceId);
  }

  void _showSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<bool> _confirmPermanentDelete({
    required String title,
    required String message,
    String confirmLabel = 'Delete forever',
  }) async {
    final palette = context.palette;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: TextButton.styleFrom(foregroundColor: palette.outflow),
            child: Text(confirmLabel),
          ),
        ],
      ),
    );
    return confirmed ?? false;
  }

  Future<void> _runItemAction(
    String id,
    Future<void> Function() action,
  ) async {
    if (_isEmptying || _busyIds.contains(id)) return;
    setState(() => _busyIds.add(id));
    try {
      await action();
    } finally {
      if (mounted) {
        setState(() => _busyIds.remove(id));
      }
    }
  }

  Future<void> _restoreSpace(Space space) {
    return _runItemAction(space.id, () async {
      try {
        await _spaceRepo.restoreSpace(space.id);
        await AppHaptics.light();
        _showSnack('Restored "${space.title}".');
      } on DomainValidationException catch (e) {
        _showSnack(e.message);
      } catch (_) {
        _showSnack('Could not restore "${space.title}".');
      }
    });
  }

  Future<void> _deleteSpaceForever(Space space) async {
    if (_isEmptying || _confirmingDialog || _busyIds.contains(space.id)) return;
    _confirmingDialog = true;
    final bool confirmed;
    try {
      confirmed = await _confirmPermanentDelete(
        title: 'Delete space forever?',
        message:
            'Permanently delete "${space.title}" and all its entries? This cannot be undone.',
      );
    } finally {
      _confirmingDialog = false;
    }
    if (!confirmed || !mounted) return;

    await _runItemAction(space.id, () async {
      try {
        await _spaceRepo.permanentlyDeleteSpace(space.id);
        await AppHaptics.medium();
        _showSnack('Deleted "${space.title}" forever.');
      } on SpaceLockedException {
        _showSnack('Unlock this space before deleting it forever.');
      } on DomainValidationException catch (e) {
        _showSnack(e.message);
      } catch (_) {
        _showSnack('Could not delete "${space.title}".');
      }
    });
  }

  Future<void> _restoreTransaction(LedgerTransaction tx) {
    return _runItemAction(tx.id, () async {
      try {
        await _transactionRepo.restoreTransaction(tx.id);
        await AppHaptics.light();
        _showSnack('Restored "${tx.title}".');
      } on SpaceLockedException {
        _showSnack('Unlock the space to restore this entry.');
      } on DomainValidationException catch (e) {
        _showSnack(
          _isParentSpaceTrashed(tx.spaceId)
              ? 'Restore the space first to restore this entry.'
              : e.message,
        );
      } catch (_) {
        _showSnack('Could not restore "${tx.title}".');
      }
    });
  }

  Future<void> _deleteTransactionForever(LedgerTransaction tx) async {
    if (_isEmptying || _confirmingDialog || _busyIds.contains(tx.id)) return;
    _confirmingDialog = true;
    final bool confirmed;
    try {
      confirmed = await _confirmPermanentDelete(
        title: 'Delete entry forever?',
        message: 'Permanently delete "${tx.title}"? This cannot be undone.',
      );
    } finally {
      _confirmingDialog = false;
    }
    if (!confirmed || !mounted) return;

    await _runItemAction(tx.id, () async {
      try {
        await _transactionRepo.permanentlyDeleteTransaction(tx.id);
        await AppHaptics.medium();
        _showSnack('Deleted "${tx.title}" forever.');
      } on SpaceLockedException {
        _showSnack('Unlock the space to delete this entry.');
      } on DomainValidationException catch (e) {
        _showSnack(
          _isParentSpaceTrashed(tx.spaceId)
              ? 'Delete or restore the parent space first.'
              : e.message,
        );
      } catch (_) {
        _showSnack('Could not delete "${tx.title}".');
      }
    });
  }

  Future<void> _confirmEmptyTrash() async {
    if (_isEmptying || _confirmingDialog || !_hasItems) return;
    _confirmingDialog = true;
    final bool confirmed;
    try {
      confirmed = await _confirmPermanentDelete(
        title: 'Empty trash?',
        message:
            'All deleted spaces and entries will be permanently removed. This cannot be undone.',
        confirmLabel: 'Empty trash',
      );
    } finally {
      _confirmingDialog = false;
    }
    if (!confirmed || !mounted) return;

    final spacesSnapshot = List<Space>.of(_trashedSpaces);
    final txSnapshot = List<LedgerTransaction>.of(_trashedTransactions);

    setState(() => _isEmptying = true);
    var skippedLocked = 0;
    var failed = 0;
    final deletedSpaceIds = <String>{};

    try {
      // Delete trashed spaces first so cascaded entries inside them are
      // cleared without hitting parent-space validation errors.
      for (final space in spacesSnapshot) {
        try {
          await _spaceRepo.permanentlyDeleteSpace(space.id);
          deletedSpaceIds.add(space.id);
        } on SpaceLockedException {
          skippedLocked++;
        } catch (_) {
          failed++;
        }
      }

      for (final tx in txSnapshot) {
        if (deletedSpaceIds.contains(tx.spaceId)) continue;
        try {
          await _transactionRepo.permanentlyDeleteTransaction(tx.id);
        } on SpaceLockedException {
          skippedLocked++;
        } catch (_) {
          failed++;
        }
      }

      await AppHaptics.medium();
      if (!mounted) return;
      if (skippedLocked > 0) {
        _showSnack('Emptied trash. Entries in locked spaces were kept.');
      } else if (failed > 0) {
        _showSnack('Could not delete some items in trash.');
      } else {
        _showSnack('Trash emptied.');
      }
    } finally {
      if (mounted) {
        setState(() => _isEmptying = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;

    return Scaffold(
      backgroundColor: palette.canvas,
      appBar: AppBar(
        title: const Text('Trash'),
        actions: [
          if (_hasItems && _streamErrors.isEmpty)
            TextButton(
              onPressed: _isEmptying ? null : _confirmEmptyTrash,
              style: TextButton.styleFrom(foregroundColor: palette.outflow),
              child: const Text('Empty trash'),
            ),
        ],
      ),
      body: _buildBody(palette),
    );
  }

  Widget _buildBody(AppPalette palette) {
    if (_streamErrors.isNotEmpty) {
      return ErrorRecoveryView(
        title: 'Could not load trash',
        message: 'Check local storage and try again.',
        onRetry: () {
          setState(_subscribe);
        },
      );
    }

    if (!_loadedTrashedSpaces ||
        !_loadedTrashedTransactions ||
        !_loadedActiveSpaces) {
      return const Center(child: CircularProgressIndicator());
    }

    if (!_hasItems) {
      return const EmptyStateView(
        icon: Icons.delete_outline_rounded,
        title: 'Trash is empty',
        message:
            'Deleted spaces and entries appear here so you can restore them.',
      );
    }

    final trimZeroDecimals = _prefsRepo.getTrimZeroDecimals();

    return CustomScrollView(
      slivers: [
        if (_trashedSpaces.isNotEmpty) ...[
          const SliverToBoxAdapter(
            child: LedgerSectionHeader(
              title: 'Spaces',
              padding: EdgeInsets.fromLTRB(
                AppSpacing.lg,
                AppSpacing.lg,
                AppSpacing.lg,
                AppSpacing.sm,
              ),
            ),
          ),
          SliverList.separated(
            itemCount: _trashedSpaces.length,
            separatorBuilder: (_, _) => Divider(
              height: 1,
              indent: AppSpacing.lg + 40 + AppSpacing.md,
              endIndent: AppSpacing.lg,
              color: palette.hairline,
            ),
            itemBuilder: (context, index) {
              final space = _trashedSpaces[index];
              final busy = _isEmptying || _busyIds.contains(space.id);
              return _TrashedSpaceRow(
                space: space,
                subtitle:
                    '${space.kind.label}, ${_deletedLabel(space.sync.deletedAt)}',
                busy: busy,
                onRestore: () => _restoreSpace(space),
                onDeleteForever: () => _deleteSpaceForever(space),
              );
            },
          ),
        ],
        if (_trashedTransactions.isNotEmpty) ...[
          SliverToBoxAdapter(
            child: LedgerSectionHeader(
              title: 'Entries',
              padding: EdgeInsets.fromLTRB(
                AppSpacing.lg,
                _trashedSpaces.isNotEmpty ? AppSpacing.xxl : AppSpacing.lg,
                AppSpacing.lg,
                AppSpacing.sm,
              ),
            ),
          ),
          SliverList.separated(
            itemCount: _trashedTransactions.length,
            separatorBuilder: (_, _) => Divider(
              height: 1,
              indent: AppSpacing.lg,
              endIndent: AppSpacing.lg,
              color: palette.hairline,
            ),
            itemBuilder: (context, index) {
              final tx = _trashedTransactions[index];
              final busy = _isEmptying || _busyIds.contains(tx.id);
              return _TrashedEntryRow(
                transaction: tx,
                subtitle:
                    '${_spaceTitleFor(tx.spaceId)}, ${_deletedLabel(tx.sync.deletedAt)}',
                trimZeroDecimals: trimZeroDecimals,
                busy: busy,
                onRestore: () => _restoreTransaction(tx),
                onDeleteForever: () => _deleteTransactionForever(tx),
              );
            },
          ),
        ],
        const SliverToBoxAdapter(
          child: SizedBox(height: AppSpacing.xxxl),
        ),
      ],
    );
  }
}

class _TrashedSpaceRow extends StatelessWidget {
  final Space space;
  final String subtitle;
  final bool busy;
  final VoidCallback onRestore;
  final VoidCallback onDeleteForever;

  const _TrashedSpaceRow({
    required this.space,
    required this.subtitle,
    required this.busy,
    required this.onRestore,
    required this.onDeleteForever,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);

    return ColoredBox(
      color: palette.surface,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.lg,
          AppSpacing.md,
          AppSpacing.xs,
          AppSpacing.md,
        ),
        child: Row(
          children: [
            SpaceBadge(
              iconKey: space.iconKey.isEmpty
                  ? space.kind.defaultIconKey
                  : space.iconKey,
              colorKey: space.colorKey,
              size: 40,
              iconSize: 20,
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    space.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      fontWeight: FontWeight.w500,
                      color: palette.inkPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: palette.inkSecondary,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: AppSpacing.xs),
            TextButton(
              onPressed: busy ? null : onRestore,
              child: const Text('Restore'),
            ),
            IconButton(
              onPressed: busy ? null : onDeleteForever,
              tooltip: 'Delete forever',
              color: palette.outflow,
              icon: const Icon(Icons.delete_forever_outlined),
            ),
          ],
        ),
      ),
    );
  }
}

class _TrashedEntryRow extends StatelessWidget {
  final LedgerTransaction transaction;
  final String subtitle;
  final bool trimZeroDecimals;
  final bool busy;
  final VoidCallback onRestore;
  final VoidCallback onDeleteForever;

  const _TrashedEntryRow({
    required this.transaction,
    required this.subtitle,
    required this.trimZeroDecimals,
    required this.busy,
    required this.onRestore,
    required this.onDeleteForever,
  });

  Color _amountColor(AppPalette palette) {
    return switch (transaction.type) {
      TransactionType.income || TransactionType.poolIn => palette.inflow,
      TransactionType.expense || TransactionType.poolOut => palette.inkPrimary,
      TransactionType.iou => palette.planned,
    };
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);

    return ColoredBox(
      color: palette.surface,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.lg,
          AppSpacing.md,
          AppSpacing.xs,
          AppSpacing.xs,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.only(right: AppSpacing.md),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          transaction.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyLarge?.copyWith(
                            fontWeight: FontWeight.w500,
                            color: palette.inkPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: palette.inkSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 132),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerRight,
                      child: AnimatedAmount(
                        money: Money(
                          transaction.amountMinor,
                          transaction.currencyCode,
                        ),
                        trimZeroDecimals: trimZeroDecimals,
                        style: AppTypography.amountBody(palette),
                        color: _amountColor(palette),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: busy ? null : onRestore,
                  child: const Text('Restore'),
                ),
                IconButton(
                  onPressed: busy ? null : onDeleteForever,
                  tooltip: 'Delete forever',
                  color: palette.outflow,
                  icon: const Icon(Icons.delete_forever_outlined),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
