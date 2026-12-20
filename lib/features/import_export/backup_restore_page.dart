import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:collections/core/di/service_locator.dart';
import 'package:collections/core/domain/exceptions.dart';
import 'package:collections/core/repositories/backup_repository.dart';
import 'package:collections/core/utils/share_file_utils.dart';
import 'package:collections/design/design.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

const JsonEncoder _prettyJsonEncoder = JsonEncoder.withIndent('  ');

Future<String> _encodePrettyJsonAsync(Map<String, Object?> json) {
  return Isolate.run(() => _prettyJsonEncoder.convert(json));
}

Future<ParsedBackup> _parseBackupAsync(String rawJson) {
  return Isolate.run(() => parseBackupJson(rawJson));
}

typedef ShareExportFileCallback = Future<void> Function({
  required String content,
  required String fileName,
  String? text,
  String? subject,
  Rect? sharePositionOrigin,
});

enum _ActiveOperation {
  saveLocal,
  exportShare,
  importFile,
  restoreLocal,
  shareLocal,
  deleteLocal,
}

/// Full-screen page for creating local JSON backups, exporting/sharing full v2
/// snapshots, importing v2 backups, and managing local copies.
class BackupRestorePage extends StatefulWidget {
  final BackupRepository? backupRepository;
  final Directory? localBackupsDirectory;
  final Future<String?> Function()? pickBackupJson;
  final ShareExportFileCallback? shareFile;

  const BackupRestorePage({
    super.key,
    this.backupRepository,
    this.localBackupsDirectory,
    this.pickBackupJson,
    this.shareFile,
  });

  @override
  State<BackupRestorePage> createState() => _BackupRestorePageState();
}

class _BackupRestorePageState extends State<BackupRestorePage> {
  static const int _localBackupKeepCount = 15;

  late BackupRepository _backupRepo;
  late Future<String?> Function() _pickBackupJson;
  late ShareExportFileCallback _shareFile;

  final GlobalKey _exportShareButtonKey = GlobalKey();
  final DateFormat _backupDateFormat = DateFormat('d MMM yyyy, h:mm a');

  List<LocalBackupFileInfo> _localBackups = const [];
  bool _loadingBackups = true;
  Object? _backupsError;

  _ActiveOperation? _activeOp;
  String? _activeBackupPath;
  bool _awaitingSheet = false;
  bool _confirmingDialog = false;
  int _loadGeneration = 0;

  bool get _busy => _activeOp != null || _confirmingDialog;

  @override
  void initState() {
    super.initState();
    _resolveDependencies();
    _loadLocalBackups();
  }

  @override
  void didUpdateWidget(covariant BackupRestorePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final dirChanged =
        oldWidget.localBackupsDirectory?.path !=
        widget.localBackupsDirectory?.path;
    final depsChanged =
        oldWidget.backupRepository != widget.backupRepository ||
        oldWidget.pickBackupJson != widget.pickBackupJson ||
        oldWidget.shareFile != widget.shareFile;
    if (depsChanged) {
      _resolveDependencies();
    }
    if (dirChanged || oldWidget.backupRepository != widget.backupRepository) {
      _loadLocalBackups();
    }
  }

  void _resolveDependencies() {
    _backupRepo = widget.backupRepository ?? sl<BackupRepository>();
    _pickBackupJson = widget.pickBackupJson ?? pickJsonBackupFile;
    _shareFile = widget.shareFile ?? shareTextFile;
  }

  Future<void> _loadLocalBackups({bool showSpinner = true}) async {
    final generation = ++_loadGeneration;
    if (showSpinner && mounted) {
      setState(() {
        _loadingBackups = true;
        _backupsError = null;
      });
    }
    try {
      final backups = await listLocalBackups(
        directoryOverride: widget.localBackupsDirectory,
      );
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _localBackups = backups;
        _loadingBackups = false;
        _backupsError = null;
      });
    } catch (error) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _loadingBackups = false;
        _backupsError = error;
      });
    }
  }

  void _showSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  Rect? _originForKey(GlobalKey key) {
    final renderObject = key.currentContext?.findRenderObject();
    if (renderObject is RenderBox && renderObject.hasSize) {
      return renderObject.localToGlobal(Offset.zero) & renderObject.size;
    }
    return null;
  }

  Rect? _originForContext(BuildContext itemContext) {
    final renderObject = itemContext.findRenderObject();
    if (renderObject is RenderBox && renderObject.hasSize) {
      return renderObject.localToGlobal(Offset.zero) & renderObject.size;
    }
    return null;
  }

  Future<void> _saveLocalBackup() async {
    if (_busy) return;
    setState(() {
      _activeOp = _ActiveOperation.saveLocal;
      _activeBackupPath = null;
    });

    try {
      final snapshot = await _backupRepo.exportSnapshot();
      if (!mounted) return;
      final jsonMap = snapshot.toJson();
      final json = await _encodePrettyJsonAsync(jsonMap);
      if (!mounted) return;
      final info = await saveLocalBackup(
        json,
        directoryOverride: widget.localBackupsDirectory,
      );
      await cleanupOldBackups(
        keepCount: _localBackupKeepCount,
        directoryOverride: widget.localBackupsDirectory,
      );
      if (!mounted) return;
      await _loadLocalBackups(showSpinner: false);
      if (!mounted) return;
      AppHaptics.medium();
      _showSnack('Saved backup ${info.fileName}');
    } on DomainValidationException catch (e) {
      _showSnack(e.message);
    } catch (_) {
      _showSnack('Could not save local backup.');
    } finally {
      if (mounted) {
        setState(() {
          _activeOp = null;
          _activeBackupPath = null;
        });
      }
    }
  }

  Future<void> _exportAndShare() async {
    if (_busy) return;
    final origin = _originForKey(_exportShareButtonKey);
    setState(() {
      _activeOp = _ActiveOperation.exportShare;
      _activeBackupPath = null;
    });

    try {
      final snapshot = await _backupRepo.exportSnapshot();
      if (!mounted) return;
      final jsonMap = snapshot.toJson();
      final json = await _encodePrettyJsonAsync(jsonMap);
      if (!mounted) return;
      final fileName = generateBackupFileName(
        prefix: 'collections_backup',
        extension: 'json',
      );
      await _shareFile(
        content: json,
        fileName: fileName,
        subject: 'Collections backup',
        sharePositionOrigin: origin,
      );
      if (!mounted) return;
      AppHaptics.selection();
    } on DomainValidationException catch (e) {
      _showSnack(e.message);
    } catch (_) {
      _showSnack('Could not export backup.');
    } finally {
      if (mounted) {
        setState(() {
          _activeOp = null;
          _activeBackupPath = null;
        });
      }
    }
  }

  Future<void> _importFromFile() async {
    if (_busy) return;
    setState(() {
      _activeOp = _ActiveOperation.importFile;
      _activeBackupPath = null;
    });

    try {
      final rawJson = await _pickBackupJson();
      if (!mounted || rawJson == null) return;

      final parsed = await _parseBackupAsync(rawJson);
      if (!mounted) return;
      final mode = await _showImportConfirmSheet(parsed);
      if (!mounted || mode == null) return;
      if (mode == BackupImportMode.replaceAll) {
        final confirmed = await _confirmReplaceAll();
        if (!mounted || !confirmed) return;
      }

      final summary = await _backupRepo.importSnapshot(
        parsed.snapshot,
        mode: mode,
        sourceVersion: parsed.sourceVersion,
      );
      if (!mounted) return;
      AppHaptics.medium();
      _showSnack(_formatImportSummary(summary));
    } on DomainValidationException catch (e) {
      _showSnack(e.message);
    } catch (_) {
      _showSnack('Could not import backup file.');
    } finally {
      if (mounted) {
        setState(() {
          _activeOp = null;
          _activeBackupPath = null;
        });
      }
    }
  }

  Future<void> _restoreLocalBackup(LocalBackupFileInfo info) async {
    if (_busy) return;
    setState(() {
      _activeOp = _ActiveOperation.restoreLocal;
      _activeBackupPath = info.path;
    });

    try {
      final rawJson = await readTextFile(info.path);
      if (!mounted) return;
      final parsed = await _parseBackupAsync(rawJson);
      if (!mounted) return;
      final mode = await _showImportConfirmSheet(
        parsed,
        sourceLabel: info.fileName,
      );
      if (!mounted || mode == null) return;
      if (mode == BackupImportMode.replaceAll) {
        final confirmed = await _confirmReplaceAll();
        if (!mounted || !confirmed) return;
      }

      final summary = await _backupRepo.importSnapshot(
        parsed.snapshot,
        mode: mode,
        sourceVersion: parsed.sourceVersion,
      );
      if (!mounted) return;
      AppHaptics.medium();
      _showSnack(_formatImportSummary(summary));
    } on DomainValidationException catch (e) {
      _showSnack(e.message);
    } catch (_) {
      _showSnack('Could not restore backup file.');
    } finally {
      if (mounted) {
        setState(() {
          _activeOp = null;
          _activeBackupPath = null;
        });
      }
    }
  }

  Future<void> _shareLocalBackup(
    LocalBackupFileInfo info,
    BuildContext buttonContext,
  ) async {
    if (_busy) return;
    final origin = _originForContext(buttonContext);
    setState(() {
      _activeOp = _ActiveOperation.shareLocal;
      _activeBackupPath = info.path;
    });

    try {
      final content = await readTextFile(info.path);
      if (!mounted) return;
      await _shareFile(
        content: content,
        fileName: info.fileName,
        subject: 'Collections backup',
        sharePositionOrigin: origin,
      );
      if (!mounted) return;
      AppHaptics.selection();
    } catch (_) {
      _showSnack('Could not share backup file.');
    } finally {
      if (mounted) {
        setState(() {
          _activeOp = null;
          _activeBackupPath = null;
        });
      }
    }
  }

  Future<bool> _confirmReplaceAll() async {
    if (_confirmingDialog) return false;
    final palette = context.palette;
    setState(() {
      _confirmingDialog = true;
      _awaitingSheet = true;
    });
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Replace all local data?'),
          content: const Text(
            'This will permanently erase all existing spaces, people, '
            'transactions, settlements, plans, budgets, and sheets on this '
            'device and replace them with this backup. This cannot be undone.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              style: TextButton.styleFrom(foregroundColor: palette.outflow),
              child: const Text('Erase & replace'),
            ),
          ],
        ),
      );
      return confirmed == true;
    } finally {
      if (mounted) {
        setState(() {
          _confirmingDialog = false;
          _awaitingSheet = false;
        });
      }
    }
  }

  Future<void> _deleteLocalBackup(LocalBackupFileInfo info) async {
    if (_busy || _confirmingDialog) return;
    final palette = context.palette;
    setState(() => _confirmingDialog = true);
    final bool? confirmed;
    try {
      confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Delete local backup?'),
          content: Text(
            'Remove "${info.fileName}" from this device? This cannot be undone.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              style: TextButton.styleFrom(foregroundColor: palette.outflow),
              child: const Text('Delete'),
            ),
          ],
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _confirmingDialog = false);
      }
    }
    if (confirmed != true || !mounted) return;

    setState(() {
      _activeOp = _ActiveOperation.deleteLocal;
      _activeBackupPath = info.path;
    });

    try {
      await deleteLocalBackup(
        info.path,
        directoryOverride: widget.localBackupsDirectory,
      );
      if (!mounted) return;
      await _loadLocalBackups(showSpinner: false);
      if (!mounted) return;
      AppHaptics.light();
      _showSnack('Deleted ${info.fileName}');
    } catch (_) {
      _showSnack('Could not delete backup file.');
    } finally {
      if (mounted) {
        setState(() {
          _activeOp = null;
          _activeBackupPath = null;
        });
      }
    }
  }

  Future<BackupImportMode?> _showImportConfirmSheet(
    ParsedBackup parsed, {
    String? sourceLabel,
  }) async {
    if (mounted) {
      setState(() => _awaitingSheet = true);
    }
    try {
      return await showModalBottomSheet<BackupImportMode>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (sheetContext) => _ImportPreviewSheet(
          parsed: parsed,
          sourceLabel: sourceLabel,
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _awaitingSheet = false);
      }
    }
  }

  String _formatImportSummary(BackupImportSummary summary) {
    final parts = <String>[
      _pluralize(summary.spacesCount, 'space', 'spaces'),
      _pluralize(summary.transactionsCount, 'transaction', 'transactions'),
      _pluralize(summary.sheetRowsCount, 'sheet row', 'sheet rows'),
    ];
    return 'Imported ${parts.join(', ')}.';
  }

  String _pluralize(int count, String singular, String plural) {
    return '$count ${count == 1 ? singular : plural}';
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;

    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        backgroundColor: palette.canvas,
        appBar: AppBar(title: const Text('Backup & restore')),
        body: ListView(
        padding: const EdgeInsets.only(bottom: AppSpacing.xxxl),
        children: [
          const LedgerSectionHeader(
            title: 'Backup',
            padding: EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.lg,
              AppSpacing.lg,
              AppSpacing.sm,
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
            child: _BackupSectionCard(
              busy: _busy,
              savingLocal: _activeOp == _ActiveOperation.saveLocal,
              exportingShare: _activeOp == _ActiveOperation.exportShare,
              exportShareButtonKey: _exportShareButtonKey,
              onSaveLocal: _saveLocalBackup,
              onExportShare: _exportAndShare,
            ),
          ),
          const LedgerSectionHeader(
            title: 'Import',
            padding: EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.xxl,
              AppSpacing.lg,
              AppSpacing.sm,
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
            child: _ImportSectionCard(
              busy: _busy,
              importing:
                  _activeOp == _ActiveOperation.importFile && !_awaitingSheet,
              onImport: _importFromFile,
            ),
          ),
          const LedgerSectionHeader(
            title: 'Local backups',
            padding: EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.xxl,
              AppSpacing.lg,
              AppSpacing.sm,
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
            child: _buildLocalBackupsSection(palette),
          ),
        ],
      ),
    ),
    );
  }

  Widget _buildLocalBackupsSection(AppPalette palette) {
    if (_backupsError != null) {
      return Card(
        child: ErrorRecoveryView(
          title: 'Could not load backups',
          message: 'Check local storage and try again.',
          onRetry: _loadLocalBackups,
        ),
      );
    }

    if (_loadingBackups) {
      return const Card(
        child: Padding(
          padding: EdgeInsets.all(AppSpacing.xxl),
          child: Center(
            child: SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(strokeWidth: 2.5),
            ),
          ),
        ),
      );
    }

    if (_localBackups.isEmpty) {
      return const Card(
        child: EmptyStateView(
          icon: Icons.backup_outlined,
          title: 'No local backups yet',
          message: 'Save a backup to keep a local copy on this device.',
        ),
      );
    }

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < _localBackups.length; i++) ...[
            if (i > 0)
              Divider(
                height: 1,
                indent: AppSpacing.lg,
                endIndent: AppSpacing.lg,
                color: palette.hairline,
              ),
            _LocalBackupRow(
              info: _localBackups[i],
              formattedDate: _backupDateFormat.format(
                _localBackups[i].modifiedAt,
              ),
              busy: _busy,
              restoring:
                  _activeOp == _ActiveOperation.restoreLocal &&
                  _activeBackupPath == _localBackups[i].path &&
                  !_awaitingSheet,
              sharing:
                  _activeOp == _ActiveOperation.shareLocal &&
                  _activeBackupPath == _localBackups[i].path,
              deleting:
                  _activeOp == _ActiveOperation.deleteLocal &&
                  _activeBackupPath == _localBackups[i].path,
              onRestore: () => _restoreLocalBackup(_localBackups[i]),
              onShare: (btnContext) =>
                  _shareLocalBackup(_localBackups[i], btnContext),
              onDelete: () => _deleteLocalBackup(_localBackups[i]),
            ),
          ],
        ],
      ),
    );
  }
}

class _BackupSectionCard extends StatelessWidget {
  final bool busy;
  final bool savingLocal;
  final bool exportingShare;
  final GlobalKey exportShareButtonKey;
  final VoidCallback onSaveLocal;
  final VoidCallback onExportShare;

  const _BackupSectionCard({
    required this.busy,
    required this.savingLocal,
    required this.exportingShare,
    required this.exportShareButtonKey,
    required this.onSaveLocal,
    required this.onExportShare,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final textTheme = Theme.of(context).textTheme;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Export your spaces, people, activity, plans, budgets, and sheets as a portable JSON file.',
              style: textTheme.bodyMedium?.copyWith(color: palette.inkSecondary),
            ),
            const SizedBox(height: AppSpacing.lg),
            FilledButton.icon(
              onPressed: busy ? null : onSaveLocal,
              icon: savingLocal
                  ? _ButtonSpinner(color: palette.inkMuted)
                  : const Icon(Icons.save_outlined, size: 18),
              label: const Text('Save local backup'),
            ),
            const SizedBox(height: AppSpacing.sm),
            OutlinedButton.icon(
              key: exportShareButtonKey,
              onPressed: busy ? null : onExportShare,
              icon: exportingShare
                  ? _ButtonSpinner(color: palette.inkMuted)
                  : const Icon(Icons.ios_share_rounded, size: 18),
              label: const Text('Export & share JSON'),
            ),
          ],
        ),
      ),
    );
  }
}

class _ImportSectionCard extends StatelessWidget {
  final bool busy;
  final bool importing;
  final VoidCallback onImport;

  const _ImportSectionCard({
    required this.busy,
    required this.importing,
    required this.onImport,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final textTheme = Theme.of(context).textTheme;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Import a Collections v2 backup JSON file.',
              style: textTheme.bodyMedium?.copyWith(color: palette.inkSecondary),
            ),
            const SizedBox(height: AppSpacing.lg),
            OutlinedButton.icon(
              onPressed: busy ? null : onImport,
              icon: importing
                  ? _ButtonSpinner(color: palette.inkMuted)
                  : const Icon(Icons.file_open_outlined, size: 18),
              label: const Text('Import JSON file'),
            ),
          ],
        ),
      ),
    );
  }
}

class _LocalBackupRow extends StatelessWidget {
  final LocalBackupFileInfo info;
  final String formattedDate;
  final bool busy;
  final bool restoring;
  final bool sharing;
  final bool deleting;
  final VoidCallback onRestore;
  final void Function(BuildContext buttonContext) onShare;
  final VoidCallback onDelete;

  const _LocalBackupRow({
    required this.info,
    required this.formattedDate,
    required this.busy,
    required this.restoring,
    required this.sharing,
    required this.deleting,
    required this.onRestore,
    required this.onShare,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final textTheme = Theme.of(context).textTheme;

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.md,
        AppSpacing.xs,
        AppSpacing.xs,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.only(right: AppSpacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  info.fileName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w500,
                    color: palette.inkPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '$formattedDate, ${formatFileSize(info.sizeBytes)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodySmall?.copyWith(
                    color: palette.inkSecondary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: busy ? null : onRestore,
                child: restoring
                    ? _ButtonSpinner(color: palette.inkMuted)
                    : const Text('Restore'),
              ),
              Builder(
                builder: (buttonContext) => IconButton(
                  onPressed: busy ? null : () => onShare(buttonContext),
                  tooltip: 'Share backup',
                  color: palette.inkSecondary,
                  icon: sharing
                      ? _ButtonSpinner(color: palette.inkMuted)
                      : const Icon(Icons.share_outlined, size: 20),
                ),
              ),
              IconButton(
                onPressed: busy ? null : onDelete,
                tooltip: 'Delete backup',
                color: palette.outflow,
                icon: deleting
                    ? _ButtonSpinner(color: palette.inkMuted)
                    : const Icon(Icons.delete_outline_rounded, size: 20),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ImportPreviewSheet extends StatefulWidget {
  final ParsedBackup parsed;
  final String? sourceLabel;

  const _ImportPreviewSheet({
    required this.parsed,
    this.sourceLabel,
  });

  @override
  State<_ImportPreviewSheet> createState() => _ImportPreviewSheetState();
}

class _ImportPreviewSheetState extends State<_ImportPreviewSheet> {
  BackupImportMode _mode = BackupImportMode.merge;

  String _versionLabel(String rawVersion) {
    final trimmed = rawVersion.trim();
    if (trimmed.isEmpty) return 'v2.0.0';
    return trimmed.startsWith('v') ? trimmed : 'v$trimmed';
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final textTheme = Theme.of(context).textTheme;
    final parsed = widget.parsed;
    final snapshot = parsed.snapshot;
    final isReplace = _mode == BackupImportMode.replaceAll;
    final versionLabel = _versionLabel(parsed.sourceVersion);
    final formatBadge = 'Collections backup ($versionLabel)';

    final counts = <({String label, int value})>[
      (
        label: 'Spaces',
        value: snapshot.spaces.where((e) => e.sync.deletedAt == null).length,
      ),
      (
        label: 'People',
        value: snapshot.people.where((e) => e.sync.deletedAt == null).length,
      ),
      (
        label: 'Transactions',
        value: snapshot.transactions
            .where((e) => e.sync.deletedAt == null)
            .length,
      ),
      (
        label: 'Settlements',
        value: snapshot.settlements
            .where((e) => e.sync.deletedAt == null)
            .length,
      ),
      (
        label: 'Plan items',
        value: snapshot.planItems
            .where((e) => e.sync.deletedAt == null)
            .length,
      ),
      (
        label: 'Budgets',
        value: snapshot.budgets.where((e) => e.sync.deletedAt == null).length,
      ),
      (
        label: 'Sheet rows',
        value: snapshot.sheetRows
            .where((e) => e.sync.deletedAt == null)
            .length,
      ),
    ];

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        AppSpacing.lg,
        0,
        AppSpacing.lg,
        AppSpacing.lg + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Import backup', style: textTheme.headlineSmall),
          if (widget.sourceLabel != null) ...[
            const SizedBox(height: AppSpacing.xs),
            Text(
              widget.sourceLabel!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: textTheme.bodySmall?.copyWith(color: palette.inkMuted),
            ),
          ],
          const SizedBox(height: AppSpacing.md),
          DecoratedBox(
            decoration: BoxDecoration(
              color: palette.accentSubtle,
              borderRadius: AppRadii.mdBorder,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.md,
                vertical: AppSpacing.sm + 2,
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.verified_outlined,
                    size: 18,
                    color: palette.accent,
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Text(
                      formatBadge,
                      style: textTheme.bodySmall?.copyWith(
                        color: palette.accent,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.lg),
          DecoratedBox(
            decoration: BoxDecoration(
              color: palette.surfaceRaised,
              borderRadius: AppRadii.mdBorder,
              border: Border.all(color: palette.hairline),
            ),
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Wrap(
                spacing: AppSpacing.lg,
                runSpacing: AppSpacing.sm,
                children: [
                  for (final entry in counts)
                    _PreviewCountItem(
                      label: entry.label,
                      value: entry.value,
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.lg),
          Text('Import mode', style: textTheme.titleSmall),
          const SizedBox(height: AppSpacing.sm),
          RadioGroup<BackupImportMode>(
            groupValue: _mode,
            onChanged: (value) {
              if (value != null) {
                setState(() => _mode = value);
              }
            },
            child: Column(
              children: [
                _ImportModeOption(
                  value: BackupImportMode.merge,
                  selected: _mode == BackupImportMode.merge,
                  title: 'Merge with existing data',
                  subtitle:
                      'Keeps your current spaces and updates matching IDs.',
                  danger: false,
                  onTap: () => setState(() => _mode = BackupImportMode.merge),
                ),
                const SizedBox(height: AppSpacing.sm),
                _ImportModeOption(
                  value: BackupImportMode.replaceAll,
                  selected: _mode == BackupImportMode.replaceAll,
                  title: 'Replace all data',
                  subtitle:
                      'Erases all local data before restoring this backup.',
                  danger: true,
                  onTap: () =>
                      setState(() => _mode = BackupImportMode.replaceAll),
                ),
              ],
            ),
          ),
          if (isReplace) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(
              'Current local spaces and entries will be permanently replaced.',
              style: textTheme.bodySmall?.copyWith(
                color: palette.outflow,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
          const SizedBox(height: AppSpacing.xl),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Cancel'),
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: FilledButton(
                  onPressed: () => Navigator.of(context).pop(_mode),
                  style: isReplace
                      ? FilledButton.styleFrom(
                          backgroundColor: palette.outflow,
                          foregroundColor: palette.onOutflow,
                        )
                      : null,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      isReplace ? 'Replace all data' : 'Merge backup',
                      maxLines: 1,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _PreviewCountItem extends StatelessWidget {
  final String label;
  final int value;

  const _PreviewCountItem({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final textTheme = Theme.of(context).textTheme;

    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 88),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            value.toString(),
            style: AppTypography.amountBody(palette),
          ),
          Text(
            label,
            style: textTheme.bodySmall?.copyWith(color: palette.inkSecondary),
          ),
        ],
      ),
    );
  }
}

class _ImportModeOption extends StatelessWidget {
  final BackupImportMode value;
  final bool selected;
  final String title;
  final String subtitle;
  final bool danger;
  final VoidCallback onTap;

  const _ImportModeOption({
    required this.value,
    required this.selected,
    required this.title,
    required this.subtitle,
    required this.danger,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final textTheme = Theme.of(context).textTheme;
    final activeColor = danger ? palette.outflow : palette.accent;
    final activeSubtle = danger ? palette.outflowSubtle : palette.accentSubtle;

    return Material(
      color: selected ? activeSubtle : palette.surface,
      shape: RoundedRectangleBorder(
        borderRadius: AppRadii.mdBorder,
        side: BorderSide(
          color: selected ? activeColor : palette.hairline,
          width: selected ? 1.5 : 1,
        ),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: AppRadii.mdBorder,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.xs,
            AppSpacing.sm,
            AppSpacing.md,
            AppSpacing.sm,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Radio<BackupImportMode>(
                value: value,
                activeColor: activeColor,
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.xs + 2),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: selected && danger
                              ? palette.outflow
                              : palette.inkPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: textTheme.bodySmall?.copyWith(
                          color: palette.inkSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ButtonSpinner extends StatelessWidget {
  final Color color;

  const _ButtonSpinner({required this.color});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 16,
      height: 16,
      child: CircularProgressIndicator(
        strokeWidth: 2,
        color: color,
      ),
    );
  }
}
