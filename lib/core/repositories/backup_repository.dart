import 'dart:convert';

import 'package:collections/core/domain/exceptions.dart';
import 'package:collections/core/models/model_helpers.dart';
import 'package:collections/core/models/v2_models.dart';
import 'package:equatable/equatable.dart';

/// Strategy used when importing a backup snapshot into local storage.
enum BackupImportMode { merge, replaceAll }

/// Summary counts returned after completing a backup import.
class BackupImportSummary extends Equatable {
  final int spacesCount;
  final int peopleCount;
  final int transactionsCount;
  final int settlementsCount;
  final int planItemsCount;
  final int budgetsCount;
  final int sheetRowsCount;
  final String sourceVersion;

  const BackupImportSummary({
    required this.spacesCount,
    required this.peopleCount,
    required this.transactionsCount,
    required this.settlementsCount,
    required this.planItemsCount,
    required this.budgetsCount,
    required this.sheetRowsCount,
    this.sourceVersion = '2.0.0',
  });

  @override
  List<Object?> get props => [
    spacesCount,
    peopleCount,
    transactionsCount,
    settlementsCount,
    planItemsCount,
    budgetsCount,
    sheetRowsCount,
    sourceVersion,
  ];
}

/// Result of parsing a v2.0.0 backup JSON string.
class ParsedBackup extends Equatable {
  final ExportSnapshot snapshot;
  final String sourceVersion;

  const ParsedBackup({
    required this.snapshot,
    required this.sourceVersion,
  });

  @override
  List<Object?> get props => [snapshot, sourceVersion];
}

/// Persistence contract for exporting and importing database snapshots.
abstract interface class BackupRepository {
  /// Exports active (non-deleted) records into an [ExportSnapshot].
  ///
  /// When [spaceIds] is `null`, exports the entire active database.
  /// When [spaceIds] is non-null, exports only those spaces and all referenced
  /// people, categories, members, transactions, payments, splits, settlements,
  /// plan items, budgets, and sheet records.
  Future<ExportSnapshot> exportSnapshot({List<String>? spaceIds});

  /// Imports [snapshot] into local storage using [mode].
  Future<BackupImportSummary> importSnapshot(
    ExportSnapshot snapshot, {
    BackupImportMode mode = BackupImportMode.merge,
    String sourceVersion = '2.0.0',
  });
}

/// Parses a JSON backup string in v2.0.0 (`ExportSnapshot`) format into a
/// normalized [ParsedBackup].
///
/// Strictly requires `"schemaVersion": 2`.
/// Throws [DomainValidationException] if the JSON is malformed or unsupported.
ParsedBackup parseBackupJson(String jsonString) {
  final trimmed = jsonString.trim();
  if (trimmed.isEmpty) {
    throw const DomainValidationException('Backup JSON is empty.');
  }

  final Object? decoded;
  try {
    decoded = jsonDecode(trimmed);
  } on FormatException catch (e) {
    throw DomainValidationException('Backup file is not valid JSON: ${e.message}');
  }

  if (decoded is! Map) {
    throw const DomainValidationException(
      'Backup JSON root must be a JSON object.',
    );
  }

  final root = jsonObjectMap(decoded);
  final rawSchemaVersion = root['schemaVersion'];
  if (rawSchemaVersion == null) {
    throw const DomainValidationException(
      'Missing backup "schemaVersion": expected integer 2.',
    );
  }
  if (rawSchemaVersion is! int) {
    throw const DomainValidationException(
      'Invalid backup "schemaVersion": expected integer 2.',
    );
  }
  if (rawSchemaVersion != 2) {
    throw DomainValidationException(
      'Unsupported backup schemaVersion $rawSchemaVersion: '
      'only schemaVersion 2 is supported.',
    );
  }

  try {
    final snapshot = ExportSnapshot.fromJson(root);
    final sourceVersion =
        snapshot.version.trim().isNotEmpty ? snapshot.version : '2.0.0';
    return ParsedBackup(
      snapshot: snapshot,
      sourceVersion: sourceVersion,
    );
  } on DomainValidationException {
    rethrow;
  } catch (e) {
    throw DomainValidationException('Invalid v2 backup format: $e');
  }
}
