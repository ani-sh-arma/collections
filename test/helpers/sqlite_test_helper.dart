import 'dart:ffi';
import 'dart:io';

import 'package:sqlite3/open.dart';

bool _configured = false;

/// Configures `package:sqlite3` for Linux test environments where only the
/// versioned `libsqlite3.so.0` shared library is installed.
void ensureTestSqliteLoaded() {
  if (_configured || !Platform.isLinux) return;
  _configured = true;
  open.overrideFor(OperatingSystem.linux, _openOnLinux);
}

DynamicLibrary _openOnLinux() {
  try {
    return DynamicLibrary.open('libsqlite3.so');
  } on ArgumentError {
    return DynamicLibrary.open('libsqlite3.so.0');
  }
}
