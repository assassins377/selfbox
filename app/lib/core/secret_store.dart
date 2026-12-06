/// Storage for secrets: K_space, device seed, relay token. Never the DB,
/// never logs. Platform keystore (Android Keystore / libsecret) via
/// flutter_secure_storage, with a 0600 file fallback when no keyring exists
/// (headless Linux).
library;

import 'dart:convert';
import 'dart:io';

abstract class SecretStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
  String get kind;
}

class MemorySecretStore implements SecretStore {
  final Map<String, String> _m = {};
  @override
  String get kind => 'memory';
  @override
  Future<String?> read(String key) async => _m[key];
  @override
  Future<void> write(String key, String value) async => _m[key] = value;
  @override
  Future<void> delete(String key) async => _m.remove(key);
}

/// JSON file, chmod 600, atomic rename.
class FileSecretStore implements SecretStore {
  FileSecretStore(this.file);
  final File file;
  @override
  String get kind => 'file';

  Future<Map<String, dynamic>> _load() async {
    if (!await file.exists()) return {};
    return jsonDecode(await file.readAsString()) as Map<String, dynamic>;
  }

  Future<void> _save(Map<String, dynamic> m) async {
    await file.parent.create(recursive: true);
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString('');
    if (!Platform.isWindows) await Process.run('chmod', ['600', tmp.path]);
    await tmp.writeAsString(jsonEncode(m), flush: true);
    await tmp.rename(file.path);
  }

  @override
  Future<String?> read(String key) async => (await _load())[key] as String?;
  @override
  Future<void> write(String key, String value) async =>
      _save((await _load())..[key] = value);
  @override
  Future<void> delete(String key) async => _save((await _load())..remove(key));
}
