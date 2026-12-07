/// Login autostart: XDG desktop file on Linux, Startup folder VBS on Windows.
library;

import 'dart:io';

import 'background_policy.dart';

Future<void> applyAutostart({
  required bool enabled,
  required String appId,
  required String name,
}) async {
  final file = _autostartFile(appId);
  if (file == null) return;
  if (!enabled) {
    if (await file.exists()) await file.delete();
    return;
  }
  await file.parent.create(recursive: true);
  if (Platform.isLinux) {
    await file.writeAsString(
      autostartDesktop(name: name, execPath: Platform.resolvedExecutable),
    );
    return;
  }
  if (Platform.isWindows) {
    await file.writeAsString(autostartVbs(Platform.resolvedExecutable));
  }
}

File? _autostartFile(String appId) {
  if (Platform.isLinux) {
    final home = Platform.environment['HOME'];
    if (home == null || home.isEmpty) return null;
    return File(autostartFilePath(home, appId));
  }
  if (Platform.isWindows) {
    final appData = Platform.environment['APPDATA'];
    if (appData == null || appData.isEmpty) return null;
    return File(autostartVbsPath(appData, appId));
  }
  return null;
}
