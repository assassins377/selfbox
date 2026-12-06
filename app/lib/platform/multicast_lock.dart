/// Android Wi-Fi multicast lock. Other platforms have no such switch;
/// a missing method channel is ignored.
library;

import 'dart:io';

import 'package:flutter/services.dart';

const _channel = MethodChannel('selfbox/lan');

Future<void> setMulticastLock(bool hold) async {
  if (!Platform.isAndroid) return;
  try {
    await _channel.invokeMethod<void>(hold ? 'acquire' : 'release');
  } on Object {
    // The engine still receives unicast and broadcast without the lock.
  }
}
