/// XDG autostart entry for the Linux build. Other platforms ignore it.
library;

import 'dart:io';

import 'background_policy.dart';

Future<void> applyAutostart({
  required bool enabled,
  required String appId,
  required String name,
}) async {
  if (!Platform.isLinux) return;
  final home = Platform.environment['HOME'];
  if (home == null || home.isEmpty) return;
  final file = File(autostartFilePath(home, appId));
  if (!enabled) {
    if (await file.exists()) await file.delete();
    return;
  }
  await file.parent.create(recursive: true);
  await file.writeAsString(
    autostartDesktop(name: name, execPath: Platform.resolvedExecutable),
  );
}
