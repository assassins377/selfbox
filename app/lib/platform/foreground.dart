/// Android foreground service. Other platforms ignore it.
library;

import 'dart:io';

import 'package:flutter/services.dart';

const _channel = MethodChannel('selfbox/bg');

/// [status] is `transfer` while a file or text is moving, otherwise `idle`.
Future<void> setAndroidForeground({
  required bool hold,
  required String status,
}) async {
  if (!Platform.isAndroid) return;
  try {
    await _channel.invokeMethod<void>(hold ? 'start' : 'stop', {
      'status': status,
    });
  } on Object {
    // A background start can be rejected. The transfer still runs.
  }
}
