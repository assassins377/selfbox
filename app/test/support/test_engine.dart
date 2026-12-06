import 'package:material_ui/material_ui.dart' show Widget;

import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:selfbox/core/secret_store.dart';
import 'package:selfbox/core/sync_engine.dart';
import 'package:selfbox/data/app_database.dart';
import 'package:selfbox/ui/providers.dart';

SyncEngine testEngine() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  final tmp = Directory.systemTemp.createTempSync('selfbox-ui');
  return SyncEngine(
    db: AppDatabase(
      DatabaseConnection(
        NativeDatabase.memory(),
        closeStreamsSynchronously: true,
      ),
    ),
    secrets: MemorySecretStore(),
    dataDir: tmp,
    downloadDir: Directory('${tmp.path}/dl'),
  );
}

ProviderScope scopeWith(SyncEngine e, Widget child) => ProviderScope(
  overrides: [engineProvider.overrideWithValue(e)],
  child: child,
);
