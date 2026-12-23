import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';

import 'package:collections/core/domain/exceptions.dart';
import 'package:equatable/equatable.dart';
import 'package:file_picker/file_picker.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

const String _backupFolderName = 'backups';
const Duration _staleShareDirMaxAge = Duration(hours: 1);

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

/// Sanitizes an arbitrary filename by stripping directory separators, control
/// characters, and reserved filesystem characters, rejecting empty or dot-only
/// names.
String _sanitizeFileName(String raw, {required String fallback}) {
  var name = raw.replaceAll('\\', '/');
  name = p.basename(name.trim());
  name = name
      .replaceAll(RegExp(r'[\x00-\x1f\x7f/:*?"<>|]+'), '_')
      .trim();
  if (name.isEmpty ||
      name == '.' ||
      name == '..' ||
      RegExp(r'^\.+$').hasMatch(name)) {
    return fallback;
  }
  return name;
}

/// Writes [jsonContent] atomically to the local backups directory (or
/// [directoryOverride]) and returns its [LocalBackupFileInfo].
Future<LocalBackupFileInfo> saveLocalBackup(
  String jsonContent, {
  String? fileName,
  Directory? directoryOverride,
}) async {
  final dir = await _resolveBackupsDirectory(
    directoryOverride: directoryOverride,
  );
  final hasExplicitName = fileName != null && fileName.trim().isNotEmpty;
  var resolvedName = hasExplicitName
      ? _sanitizeFileName(fileName, fallback: generateBackupFileName())
      : generateBackupFileName();

  if (p.extension(resolvedName).toLowerCase() != '.json') {
    resolvedName = '$resolvedName.json';
  }

  // Avoid 1-second timestamp collisions for auto-generated backup names.
  var file = File(p.join(dir.path, resolvedName));
  if (!hasExplicitName && await file.exists()) {
    final base = p.basenameWithoutExtension(resolvedName);
    final ext = p.extension(resolvedName);
    var counter = 1;
    do {
      resolvedName = '${base}_$counter$ext';
      file = File(p.join(dir.path, resolvedName));
      counter++;
    } while (await file.exists());
  }

  final tempFile = File(
    p.join(dir.path, '.$resolvedName.${DateTime.now().microsecondsSinceEpoch}.tmp'),
  );
  try {
    await tempFile.writeAsString(jsonContent, flush: true);
    await tempFile.rename(file.path);
  } catch (_) {
    try {
      if (await tempFile.exists()) {
        await tempFile.delete();
      }
    } catch (_) {
      // Best-effort cleanup of temp file.
    }
    rethrow;
  }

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
    try {
      final stat = await entity.stat();
      if (stat.type == FileSystemEntityType.notFound) continue;
      backups.add(
        LocalBackupFileInfo(
          path: entity.path,
          fileName: p.basename(entity.path),
          sizeBytes: stat.size,
          modifiedAt: stat.modified,
        ),
      );
    } on FileSystemException {
      // File may have been deleted concurrently while listing.
    }
  }

  backups.sort((a, b) => b.modifiedAt.compareTo(a.modifiedAt));
  return backups;
}

/// Deletes the local backup file at [path] if it exists and is contained
/// within the local backups directory (or [directoryOverride]).
Future<void> deleteLocalBackup(
  String path, {
  Directory? directoryOverride,
}) async {
  final dir = await _resolveBackupsDirectory(
    directoryOverride: directoryOverride,
  );
  final canonicalDir = p.normalize(p.absolute(dir.path));
  final canonicalFile = p.normalize(p.absolute(path));
  if (!p.isWithin(canonicalDir, canonicalFile)) {
    throw const DomainValidationException(
      'Cannot delete backup file outside the backups directory.',
    );
  }
  final file = File(canonicalFile);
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
      await deleteLocalBackup(
        info.path,
        directoryOverride: directoryOverride,
      );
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
  // On Android, SAF providers often report `.json` as `application/octet-stream`,
  // causing `FileType.custom` to grey out valid backup files.
  final result = Platform.isAndroid
      ? await FilePicker.platform.pickFiles(
          type: FileType.any,
          allowMultiple: false,
          withData: true,
        )
      : await FilePicker.platform.pickFiles(
          type: FileType.custom,
          allowedExtensions: const ['json'],
          allowMultiple: false,
          withData: true,
        );
  if (result == null || result.files.isEmpty) {
    return null;
  }

  final picked = result.files.single;
  final ext = p.extension(picked.name).toLowerCase();
  if (ext.isNotEmpty && ext != '.json') {
    throw const DomainValidationException('Please select a .json backup file.');
  }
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

/// Writes [content] to a temporary file and invokes the platform share sheet
/// via `share_plus`.
///
/// Stale share directories older than 1 hour are cleaned up at the start of
/// each call rather than immediately after `share()` returns, avoiding race
/// conditions with iOS share extensions and Android receiving apps.
Future<void> shareTextFile({
  required String content,
  required String fileName,
  String? text,
  String? subject,
  Rect? sharePositionOrigin,
}) async {
  final tempRoot = await getTemporaryDirectory();
  await _cleanupStaleShareDirs(tempRoot);

  final shareDir = await tempRoot.createTemp('collections_share_');
  final safeName = _sanitizeFileName(
    fileName,
    fallback: generateBackupFileName(),
  );
  final file = File(p.join(shareDir.path, safeName));
  final normalizedText =
      (text != null && text.trim().isNotEmpty) ? text : null;
  final normalizedSubject =
      (subject != null && subject.trim().isNotEmpty) ? subject : null;

  var shareInvoked = false;
  try {
    await file.writeAsString(content);
    shareInvoked = true;
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(file.path)],
        text: normalizedText,
        subject: normalizedSubject,
        sharePositionOrigin: sharePositionOrigin,
      ),
    );
  } catch (_) {
    if (!shareInvoked) {
      try {
        if (await shareDir.exists()) {
          await shareDir.delete(recursive: true);
        }
      } catch (_) {
        // Best-effort cleanup if writing failed before sharing.
      }
    }
    rethrow;
  }
}

/// Writes binary [bytes] to a temporary file and invokes the platform share
/// sheet via `share_plus`.
///
/// Stale share directories older than 1 hour are cleaned up at the start of
/// each call rather than immediately after `share()` returns, avoiding race
/// conditions with iOS share extensions and Android receiving apps.
Future<void> shareBinaryFile({
  required Uint8List bytes,
  required String fileName,
  String? mimeType,
  String? text,
  String? subject,
  Rect? sharePositionOrigin,
}) {
  return shareBinaryFiles(
    files: [(bytes: bytes, fileName: fileName, mimeType: mimeType)],
    text: text,
    subject: subject,
    sharePositionOrigin: sharePositionOrigin,
  );
}

/// Writes multiple binary [files] into a single temporary share directory and
/// invokes the platform share sheet via `share_plus`.
///
/// Stale share directories older than 1 hour are cleaned up at the start of
/// each call rather than immediately after `share()` returns, avoiding race
/// conditions with iOS share extensions and Android receiving apps.
Future<void> shareBinaryFiles({
  required List<({Uint8List bytes, String fileName, String? mimeType})> files,
  String? text,
  String? subject,
  Rect? sharePositionOrigin,
}) async {
  if (files.isEmpty) {
    throw ArgumentError.value(files, 'files', 'Must not be empty');
  }
  final tempRoot = await getTemporaryDirectory();
  await _cleanupStaleShareDirs(tempRoot);

  final shareDir = await tempRoot.createTemp('collections_share_');
  final normalizedText =
      (text != null && text.trim().isNotEmpty) ? text : null;
  final normalizedSubject =
      (subject != null && subject.trim().isNotEmpty) ? subject : null;

  var shareInvoked = false;
  try {
    final usedNames = <String>{};
    final xFiles = <XFile>[];
    for (final entry in files) {
      var safeName = _sanitizeFileName(
        entry.fileName,
        fallback: generateBackupFileName(extension: 'bin'),
      );
      if (!usedNames.add(safeName)) {
        final base = p.basenameWithoutExtension(safeName);
        final ext = p.extension(safeName);
        var counter = 1;
        String candidate;
        do {
          candidate = '${base}_$counter$ext';
          counter++;
        } while (!usedNames.add(candidate));
        safeName = candidate;
      }
      final file = File(p.join(shareDir.path, safeName));
      await file.writeAsBytes(entry.bytes, flush: true);
      final normalizedMimeType =
          (entry.mimeType != null && entry.mimeType!.trim().isNotEmpty)
              ? entry.mimeType!.trim()
              : null;
      xFiles.add(XFile(file.path, mimeType: normalizedMimeType));
    }

    shareInvoked = true;
    await SharePlus.instance.share(
      ShareParams(
        files: xFiles,
        text: normalizedText,
        subject: normalizedSubject,
        sharePositionOrigin: sharePositionOrigin,
      ),
    );
  } catch (_) {
    if (!shareInvoked) {
      try {
        if (await shareDir.exists()) {
          await shareDir.delete(recursive: true);
        }
      } catch (_) {
        // Best-effort cleanup if writing failed before sharing.
      }
    }
    rethrow;
  }
}

/// Invokes the platform share sheet with plain [text] via `share_plus`.
Future<void> sharePlainText({
  required String text,
  String? subject,
  Rect? sharePositionOrigin,
}) async {
  final normalizedSubject =
      (subject != null && subject.trim().isNotEmpty) ? subject : null;
  await SharePlus.instance.share(
    ShareParams(
      text: text,
      subject: normalizedSubject,
      sharePositionOrigin: sharePositionOrigin,
    ),
  );
}

Future<void> _cleanupStaleShareDirs(Directory tempRoot) async {
  try {
    final cutoff = DateTime.now().subtract(_staleShareDirMaxAge);
    await for (final entity in tempRoot.list()) {
      if (entity is! Directory) continue;
      if (!p.basename(entity.path).startsWith('collections_share_')) continue;
      try {
        final stat = await entity.stat();
        if (stat.modified.isBefore(cutoff)) {
          await entity.delete(recursive: true);
        }
      } catch (_) {
        // Best-effort stale directory cleanup.
      }
    }
  } catch (_) {
    // Ignore errors listing temp root.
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
