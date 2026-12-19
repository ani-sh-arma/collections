import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:collections/core/domain/exceptions.dart';
import 'package:equatable/equatable.dart';
import 'package:file_picker/file_picker.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

const String _backupFolderName = 'backups';

/// Metadata describing a locally stored JSON backup file.
class LocalBackupFileInfo extends Equatable {
  final String path;
  final String fileName;
  final int sizeBytes;
  final DateTime modifiedAt;

  const LocalBackupFileInfo({
    required this.path,
    required this.fileName,
    required this.sizeBytes,
    required this.modifiedAt,
  });

  @override
  List<Object?> get props => [path, fileName, sizeBytes, modifiedAt];
}

/// Generates a timestamped backup or export filename.
String generateBackupFileName({
  String prefix = 'collections_backup',
  String extension = 'json',
}) {
  final timestamp = DateFormat('yyyy-MM-dd_HH-mm-ss').format(DateTime.now());
  final safePrefix = sanitizeFileSlug(prefix, fallback: 'collections_backup');
  final cleanExt = extension
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), '');
  final resolvedExt = cleanExt.isEmpty ? 'json' : cleanExt;
  return '${safePrefix}_$timestamp.$resolvedExt';
}

/// Converts an arbitrary title or label into a safe lowercase filename slug.
String sanitizeFileSlug(String raw, {String fallback = 'export'}) {
  final cleaned =
      raw
          .trim()
          .toLowerCase()
          .replaceAll(RegExp(r'[^a-z0-9_-]+'), '_')
          .replaceAll(RegExp(r'_+'), '_')
          .replaceAll(RegExp(r'^_+|_+$'), '');
  return cleaned.isEmpty ? fallback : cleaned;
}

/// Writes [jsonContent] to the local backups directory (or [directoryOverride])
/// and returns its [LocalBackupFileInfo].
Future<LocalBackupFileInfo> saveLocalBackup(
  String jsonContent, {
  String? fileName,
  Directory? directoryOverride,
}) async {
  final dir = await _resolveBackupsDirectory(
    directoryOverride: directoryOverride,
  );
  final candidateName =
      fileName != null && fileName.trim().isNotEmpty
          ? p.basename(fileName.trim())
          : '';
  final resolvedName =
      candidateName.isNotEmpty &&
              candidateName != '.' &&
              candidateName != '..' &&
              candidateName != p.separator
          ? candidateName
          : generateBackupFileName();
  final file = File(p.join(dir.path, resolvedName));
  await file.writeAsString(jsonContent);
  final stat = await file.stat();
  return LocalBackupFileInfo(
    path: file.path,
    fileName: p.basename(file.path),
    sizeBytes: stat.size,
    modifiedAt: stat.modified,
  );
}

/// Lists all `.json` files in the local backups directory (or
/// [directoryOverride]), sorted newest first by modification timestamp.
Future<List<LocalBackupFileInfo>> listLocalBackups({
  Directory? directoryOverride,
}) async {
  final dir = await _resolveBackupsDirectory(
    directoryOverride: directoryOverride,
  );
  final entities = await dir.list().toList();
  final backups = <LocalBackupFileInfo>[];

  for (final entity in entities) {
    if (entity is! File) continue;
    if (p.extension(entity.path).toLowerCase() != '.json') continue;
    final stat = await entity.stat();
    backups.add(
      LocalBackupFileInfo(
        path: entity.path,
        fileName: p.basename(entity.path),
        sizeBytes: stat.size,
        modifiedAt: stat.modified,
      ),
    );
  }

  backups.sort((a, b) => b.modifiedAt.compareTo(a.modifiedAt));
  return backups;
}

/// Deletes the local backup file at [path] if it exists.
Future<void> deleteLocalBackup(String path) async {
  final file = File(path);
  if (await file.exists()) {
    await file.delete();
  }
}

/// Deletes older local backup files beyond [keepCount], returning the number of
/// files removed.
Future<int> cleanupOldBackups({
  int keepCount = 15,
  Directory? directoryOverride,
}) async {
  if (keepCount < 0) return 0;
  final backups = await listLocalBackups(directoryOverride: directoryOverride);
  if (backups.length <= keepCount) return 0;

  var deleted = 0;
  for (final info in backups.skip(keepCount)) {
    try {
      await deleteLocalBackup(info.path);
      deleted++;
    } catch (_) {
      // Best-effort cleanup; ignore files that cannot be removed.
    }
  }
  return deleted;
}

/// Reads the full UTF-8 text contents of the file at [path].
Future<String> readTextFile(String path) async {
  try {
    return await File(path).readAsString();
  } on FileSystemException catch (e) {
    throw DomainValidationException('Could not read backup file: ${e.message}');
  } on FormatException {
    throw const DomainValidationException(
      'Backup file is not valid UTF-8 text.',
    );
  }
}

/// Opens the platform file picker for a `.json` backup file and returns its
/// contents as a UTF-8 string, or `null` if the user cancelled.
Future<String?> pickJsonBackupFile() async {
  final result = await FilePicker.platform.pickFiles(
    type: FileType.custom,
    allowedExtensions: const ['json'],
    allowMultiple: false,
    withData: true,
  );
  if (result == null || result.files.isEmpty) {
    return null;
  }

  final picked = result.files.single;
  final bytes = picked.bytes;
  if (bytes != null) {
    try {
      return utf8.decode(bytes);
    } on FormatException {
      throw const DomainValidationException(
        'Backup file is not valid UTF-8 text.',
      );
    }
  }
  final path = picked.path;
  if (path != null) {
    return readTextFile(path);
  }
  return null;
}

/// Writes [content] to a temporary file, invokes the platform share sheet via
/// `share_plus`, and removes the temporary file afterwards.
Future<void> shareTextFile({
  required String content,
  required String fileName,
  String? text,
  String? subject,
  Rect? sharePositionOrigin,
}) async {
  final tempRoot = await getTemporaryDirectory();
  final shareDir = await tempRoot.createTemp('collections_share_');
  final candidate = p.basename(fileName.trim());
  final safeName =
      candidate.isNotEmpty &&
              candidate != '.' &&
              candidate != '..' &&
              candidate != p.separator
          ? candidate
          : generateBackupFileName();
  final file = File(p.join(shareDir.path, safeName));
  await file.writeAsString(content);
  try {
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(file.path)],
        text: text,
        subject: subject,
        sharePositionOrigin: sharePositionOrigin,
      ),
    );
  } finally {
    try {
      if (await shareDir.exists()) {
        await shareDir.delete(recursive: true);
      }
    } catch (_) {
      // OS share target may have already removed or locked the temp file.
    }
  }
}

/// Formats a byte count into a human-readable string (`'512 B'`, `'14.2 KB'`,
/// `'1.4 MB'`).
String formatFileSize(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

Future<Directory> _resolveBackupsDirectory({
  Directory? directoryOverride,
}) async {
  final Directory dir;
  if (directoryOverride != null) {
    dir = directoryOverride;
  } else {
    final appDir = await getApplicationDocumentsDirectory();
    dir = Directory(p.join(appDir.path, _backupFolderName));
  }
  if (!await dir.exists()) {
    await dir.create(recursive: true);
  }
  return dir;
}
