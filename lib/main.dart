import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:sqlite3_flutter_libs/sqlite3_flutter_libs.dart';

import 'app/app.dart';
import 'core/di/service_locator.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  if (Platform.isAndroid) {
    await applyWorkaroundToOpenSqlite3OnOldAndroidVersions();
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  }

  await _startApp();
}

Future<void> _startApp({bool reset = false}) async {
  try {
    if (reset) {
      await resetServiceLocator();
    } else {
      await setupServiceLocator();
    }
    runApp(const CollectionsApp());
  } catch (error) {
    runApp(
      CollectionsApp(
        initError: error,
        onRetryInit: () => _startApp(reset: true),
      ),
    );
  }
}
