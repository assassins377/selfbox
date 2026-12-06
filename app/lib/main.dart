import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'app.dart';
import 'core/platform_secret_store.dart';
import 'core/sync_engine.dart';
import 'data/app_database.dart';
import 'platform/desktop_shell.dart';
import 'ui/providers.dart';

Future<Directory> _downloadDir(Directory support) async {
  try {
    if (Platform.isAndroid) {
      final ext = await getExternalStorageDirectory();
      if (ext != null) return Directory('${ext.path}/received');
    } else {
      final d = await getDownloadsDirectory();
      if (d != null) return Directory('${d.path}/selfbox');
    }
  } on Object {
    // fall through
  }
  return Directory('${support.path}/received');
}

Future<SyncEngine> openEngine() async {
  final support = await getApplicationSupportDirectory();
  await support.create(recursive: true);
  final db = AppDatabase(
    NativeDatabase.createInBackground(File('${support.path}/selfbox.sqlite')),
  );
  final engine = SyncEngine(
    db: db,
    secrets: await PlatformSecretStore.open(support),
    dataDir: support,
    downloadDir: await _downloadDir(support),
    deviceType: Platform.operatingSystem,
  );
  await engine.load();
  engine.start();
  return engine;
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final engine = await openEngine();
  runApp(
    ProviderScope(
      overrides: [engineProvider.overrideWithValue(engine)],
      child: const DesktopHost(child: SelfboxApp()),
    ),
  );
}
