import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'secret_store.dart';

class PlatformSecretStore implements SecretStore {
  PlatformSecretStore._(this._s);
  final FlutterSecureStorage _s;
  @override
  String get kind => 'keystore';

  /// Probes the platform store; falls back to a 0600 file in [dir].
  static Future<SecretStore> open(Directory dir) async {
    final file = FileSecretStore(File('${dir.path}/secrets.json'));
    // The Linux plugin aborts the process (uncaught C++ LibsecretError) when
    // no Secret Service is running, so check for one over D-Bus first.
    if (Platform.environment['SELFBOX_SECRETS'] == 'file') return file;
    if (Platform.isLinux && !await _linuxSecretServiceAvailable()) return file;
    const s = FlutterSecureStorage();
    try {
      await s
          .write(key: 'selfbox.probe', value: '1')
          .timeout(const Duration(seconds: 3));
      if (await s.read(key: 'selfbox.probe') == '1') {
        return PlatformSecretStore._(s);
      }
    } on Object {
      // no keyring (e.g. headless Linux) -> file fallback
    }
    return file;
  }

  static Future<bool> _linuxSecretServiceAvailable() async {
    if ((Platform.environment['DBUS_SESSION_BUS_ADDRESS'] ?? '').isEmpty) {
      return false;
    }
    Future<String> call(String method) async {
      final r = await Process.run('dbus-send', [
        '--session',
        '--dest=org.freedesktop.DBus',
        '--type=method_call',
        '--print-reply',
        '/org/freedesktop/DBus',
        'org.freedesktop.DBus.$method',
      ]).timeout(const Duration(seconds: 3));
      return r.exitCode == 0 ? r.stdout as String : '';
    }

    try {
      final names =
          await call('ListNames') + await call('ListActivatableNames');
      return names.contains('"org.freedesktop.secrets"');
    } on Object {
      return false;
    }
  }

  @override
  Future<String?> read(String key) => _s.read(key: key);
  @override
  Future<void> write(String key, String value) =>
      _s.write(key: key, value: value);
  @override
  Future<void> delete(String key) => _s.delete(key: key);
}
