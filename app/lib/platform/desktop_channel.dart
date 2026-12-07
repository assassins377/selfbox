/// Desktop window and tray channel. The runner owns the icon.
library;

import 'dart:io';

import 'package:flutter/services.dart';

const _channel = MethodChannel('selfbox/desktop');

/// Linux and Windows runners implement the tray and hide-on-close.
bool get desktopShell => Platform.isLinux || Platform.isWindows;

Future<void> setTrayMenu({required String open, required String quit}) async {
  if (!desktopShell) return;
  try {
    await _channel.invokeMethod<void>('setMenu', {'open': open, 'quit': quit});
  } on Object {
    // No tray on this session. Closing the window still quits.
  }
}

/// Returns whether the runner will hide the window instead of quitting.
Future<bool> setHideOnClose(bool hide) async {
  if (!desktopShell) return false;
  try {
    return await _channel.invokeMethod<bool>('hideOnClose', hide) ?? false;
  } on Object {
    return false;
  }
}
