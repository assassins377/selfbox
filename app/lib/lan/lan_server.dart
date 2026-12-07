/// Receiving side of a LAN transfer. Plain HTTP, signature session, ciphertext
/// on disk. The relay never sees these bytes.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../crypto/mbx_crypto.dart';
import '../protocol/codec.dart';
import '../protocol/constants.dart';

class LanCommitted {
  LanCommitted({
    required this.senderId,
    required this.itemId,
    required this.metaB64,
    required this.chunkSize,
    required this.chunkCount,
    required this.cipherSize,
    required this.chunkDir,
  });

  final String senderId;
  final String itemId;
  final String metaB64;
  final int chunkSize;
  final int chunkCount;
  final int cipherSize;
  final Directory chunkDir;
}

class _Fail implements Exception {
  _Fail(this.status, this.code, this.message);
  final int status;
  final String code;
  final String message;
}

class _Nonce {
  _Nonce(this.raw, this.exp);
  final Uint8List raw;
  final DateTime exp;
}

class _Session {
  _Session(this.deviceId, this.exp);
  final String deviceId;
  final DateTime exp;
}

class _Item {
  _Item({
    required this.senderId,
    required this.metaB64,
    required this.chunkSize,
    required this.chunkCount,
    required this.cipherSize,
    required this.touched,
  });

  final String senderId;
  final String metaB64;
  final int chunkSize;
  final int chunkCount;
  final int cipherSize;
  DateTime touched;
  bool committed = false;
  final present = <int>{};
}

/// [pkFor] returns the paired public key, or null when the device is unknown
/// or revoked. Unknown devices get 403.
class LanServer {
  LanServer({
    required this.directory,
    required this.deviceId,
    required this.alias,
    required this.pkFor,
    required this.onCommitted,
    bool Function()? autoAccept,
    this.itemTtl = const Duration(hours: 24),
    DateTime Function()? clock,
  }) : autoAccept = autoAccept ?? _always,
       clock = clock ?? DateTime.now;

  final Directory directory;
  final String deviceId;
  final String Function() alias;
  final Future<Uint8List?> Function(String deviceId) pkFor;
  final Future<void> Function(LanCommitted item) onCommitted;
  final bool Function() autoAccept;

  /// Incomplete items older than this are dropped from memory and disk.
  final Duration itemTtl;
  final DateTime Function() clock;

  HttpServer? _http;
  int get port => _http?.port ?? 0;

  final _nonces = <String, _Nonce>{};
  final _sessions = <String, _Session>{};
  final _items = <String, _Item>{};

  Future<void> start({InternetAddress? address, int port = kLanPort}) async {
    await directory.create(recursive: true);
    await _restore();
    await _gc();
    _http = await HttpServer.bind(address ?? InternetAddress.anyIPv4, port);
    _http!.listen(
      (req) => _handle(req).catchError((Object e, StackTrace st) {
        _json(req, 500, 'internal', 'internal error');
      }),
    );
  }

  Future<void> close() async {
    await _http?.close(force: true);
    _http = null;
  }

  Future<void> _handle(HttpRequest req) async {
    try {
      final path = req.uri.path;
      if (req.method == 'GET' && path == '/lan/v1/health') {
        _jsonOk(req, 200, {'v': 1, 'device': deviceId, 'alias': alias()});
        return;
      }
      await _gc();
      if (req.method == 'POST' && path == '/lan/v1/session') {
        await _session(req);
        return;
      }
      if (req.method == 'POST' && path == '/lan/v1/session/auth') {
        await _auth(req);
        return;
      }
      final who = _bearer(req);
      if (who == null) throw _Fail(401, 'unauthorized', 'session required');
      final chunk = RegExp(r'^/lan/v1/items/([0-9a-f-]{36})/chunks/(\d+)$')
          .firstMatch(path);
      if (chunk != null && req.method == 'PUT') {
        await _putChunk(req, who, chunk.group(1)!, int.parse(chunk.group(2)!));
        return;
      }
      final one = RegExp(r'^/lan/v1/items/([0-9a-f-]{36})$').firstMatch(path);
      if (one != null && req.method == 'GET') {
        _describe(req, one.group(1)!);
        return;
      }
      final commit = RegExp(r'^/lan/v1/items/([0-9a-f-]{36})/commit$')
          .firstMatch(path);
      if (commit != null && req.method == 'POST') {
        await _commit(req, commit.group(1)!);
        return;
      }
      final cancel = RegExp(r'^/lan/v1/items/([0-9a-f-]{36})/cancel$')
          .firstMatch(path);
      if (cancel != null && req.method == 'POST') {
        await _cancel(req, cancel.group(1)!);
        return;
      }
      if (req.method == 'POST' && path == '/lan/v1/items') {
        await _create(req, who);
        return;
      }
      throw _Fail(404, 'not_found', 'unknown path');
    } on _Fail catch (e) {
      _json(req, e.status, e.code, e.message);
    }
  }

  Future<void> _session(HttpRequest req) async {
    final j = await _jsonBody(req, 4096);
    final id = j['device_id'];
    final pkRaw = j['pk'];
    if (id is! String || !isId32(id) || pkRaw is! String) {
      throw _Fail(400, 'bad_request', 'device_id and pk required');
    }
    final known = await pkFor(id);
    Uint8List got;
    try {
      got = b64uDecode(pkRaw);
    } on Object {
      throw _Fail(400, 'bad_request', 'pk');
    }
    if (known == null ||
        !_eq(known, got) ||
        DeviceIdentity.deviceIdOf(got) != id) {
      throw _Fail(403, 'not_paired', 'pair this device before using LAN');
    }
    final nonce = randomBytes(32);
    _nonces[id] = _Nonce(nonce, clock().add(const Duration(seconds: 60)));
    _jsonOk(req, 200, {'nonce': b64uEncode(nonce)});
  }

  Future<void> _auth(HttpRequest req) async {
    final j = await _jsonBody(req, 4096);
    final id = j['device_id'];
    final sigRaw = j['sig'];
    if (id is! String || sigRaw is! String) {
      throw _Fail(400, 'bad_request', 'device_id and sig required');
    }
    final pending = _nonces.remove(id);
    if (pending == null || clock().isAfter(pending.exp)) {
      throw _Fail(401, 'unauthorized', 'nonce expired');
    }
    final known = await pkFor(id);
    if (known == null) throw _Fail(403, 'not_paired', 'pair this device first');
    Uint8List sig;
    try {
      sig = b64uDecode(sigRaw);
    } on Object {
      throw _Fail(400, 'bad_request', 'sig');
    }
    final ok = await DeviceIdentity.verify(
      lanAuthMessage(pending.raw),
      sig,
      known,
    );
    if (!ok) throw _Fail(401, 'bad_signature', 'bad signature');
    final token = hexEncode(randomBytes(32));
    _sessions[token] = _Session(id, clock().add(const Duration(hours: 1)));
    _jsonOk(req, 200, {'token': token, 'expires_in': 3600});
  }

  String? _bearer(HttpRequest req) {
    final h = req.headers.value(HttpHeaders.authorizationHeader);
    if (h == null || !h.startsWith('Bearer ')) return null;
    final token = h.substring(7).trim();
    final s = _sessions[token];
    if (s == null || clock().isAfter(s.exp)) {
      _sessions.remove(token);
      return null;
    }
    return s.deviceId;
  }

  Future<void> _create(HttpRequest req, String sender) async {
    if (!autoAccept()) throw _Fail(409, 'declined', 'auto-accept is off');
    final j = await _jsonBody(req, kMaxMetaBytes + 4096);
    final id = j['item_id'];
    final meta = j['meta'];
    final chunkSize = j['chunk_size'];
    final chunkCount = j['chunk_count'];
    final cipherSize = j['cipher_size'];
    if (id is! String ||
        !_uuid.hasMatch(id) ||
        meta is! String ||
        chunkSize is! int ||
        chunkCount is! int ||
        cipherSize is! int) {
      throw _Fail(400, 'bad_request', 'manifest');
    }
    if (chunkCount < 0 ||
        chunkCount > 100000 ||
        chunkSize < 0 ||
        cipherSize < 0 ||
        meta.length > kMaxMetaBytes * 2) {
      throw _Fail(413, 'item_too_large', 'manifest limits');
    }
    final existing = _items[id];
    if (existing != null) {
      if (existing.metaB64 != meta || existing.senderId != sender) {
        throw _Fail(409, 'item_exists', 'different manifest');
      }
      existing.touched = clock();
      _jsonOk(req, 200, {
        'item_id': id,
        'state': existing.committed ? 'committed' : 'uploading',
        'chunks_present': existing.present.toList()..sort(),
        'seq': 0,
      });
      return;
    }
    final item = _Item(
      senderId: sender,
      metaB64: meta,
      chunkSize: chunkSize,
      chunkCount: chunkCount,
      cipherSize: cipherSize,
      touched: clock(),
    );
    _items[id] = item;
    await Directory('${directory.path}/$id/chunks').create(recursive: true);
    await _writeManifest(id, item);
    _jsonOk(req, 201, {'item_id': id, 'state': 'uploading'});
  }

  void _describe(HttpRequest req, String id) {
    final item = _items[id];
    if (item == null) throw _Fail(404, 'not_found', 'no such item');
    item.touched = clock();
    _jsonOk(req, 200, {
      'item_id': id,
      'state': item.committed ? 'committed' : 'uploading',
      'chunks_present': item.present.toList()..sort(),
      'chunk_count': item.chunkCount,
      'seq': 0,
    });
  }

  Future<void> _putChunk(
    HttpRequest req,
    String sender,
    String id,
    int n,
  ) async {
    final item = _items[id];
    if (item == null || item.senderId != sender) {
      throw _Fail(404, 'not_found', 'no such item');
    }
    item.touched = clock();
    if (item.committed) throw _Fail(409, 'item_committed', 'already committed');
    if (n < 0 || n >= item.chunkCount) {
      throw _Fail(404, 'chunk_not_found', 'chunk index');
    }
    final len = req.contentLength;
    if (len < 0 || len > kRelayMaxChunkBytes) {
      throw _Fail(413, 'chunk_too_large', 'chunk too large');
    }
    final body = await _raw(req, kRelayMaxChunkBytes);
    final want = req.headers.value('x-chunk-sha256');
    final got = hexEncode(sha256Bytes(body));
    if (want == null || want.toLowerCase() != got) {
      throw _Fail(422, 'chunk_hash_mismatch', 'chunk hash');
    }
    final f = File('${directory.path}/$id/chunks/$n');
    if (item.present.contains(n) && await f.exists()) {
      final prev = hexEncode(sha256Bytes(await f.readAsBytes()));
      if (prev != got) {
        throw _Fail(409, 'chunk_conflict', 'different ciphertext');
      }
      _jsonOk(req, 200, {'stored': n});
      return;
    }
    await f.writeAsBytes(body, flush: true);
    item.present.add(n);
    _jsonOk(req, 201, {'stored': n});
  }

  Future<void> _commit(HttpRequest req, String id) async {
    final item = _items[id];
    if (item == null) throw _Fail(404, 'not_found', 'no such item');
    if (item.committed) {
      _jsonOk(req, 200, {'seq': 0, 'state': 'committed'});
      return;
    }
    if (item.present.length != item.chunkCount) {
      throw _Fail(409, 'chunks_missing', 'chunks missing');
    }
    item.committed = true;
    item.touched = clock();
    try {
      await onCommitted(
        LanCommitted(
          senderId: item.senderId,
          itemId: id,
          metaB64: item.metaB64,
          chunkSize: item.chunkSize,
          chunkCount: item.chunkCount,
          cipherSize: item.cipherSize,
          chunkDir: Directory('${directory.path}/$id/chunks'),
        ),
      );
    } on Object {
      item.committed = false;
      throw _Fail(500, 'internal', 'receiver failed');
    }
    try {
      await _forgetFiles(id);
    } on Object {
      // The chat row is already written. The next GC drops leftover chunks.
    }
    _jsonOk(req, 200, {'seq': 0, 'state': 'committed'});
  }

  Future<void> _cancel(HttpRequest req, String id) async {
    final item = _items[id];
    if (item == null || item.committed) {
      _jsonOk(req, 200, {'ok': true});
      return;
    }
    await _drop(id);
    _jsonOk(req, 200, {'ok': true});
  }

  Directory _itemDir(String id) => Directory('${directory.path}/$id');

  Future<void> _writeManifest(String id, _Item item) async {
    final f = File('${directory.path}/$id/manifest.json');
    await f.writeAsString(
      jsonEncode({
        'sender_id': item.senderId,
        'meta': item.metaB64,
        'chunk_size': item.chunkSize,
        'chunk_count': item.chunkCount,
        'cipher_size': item.cipherSize,
        'created_ms': item.touched.millisecondsSinceEpoch,
      }),
    );
  }

  Future<void> _forgetFiles(String id) async {
    final dir = _itemDir(id);
    if (await dir.exists()) await dir.delete(recursive: true);
  }

  Future<void> _drop(String id) async {
    _items.remove(id);
    await _forgetFiles(id);
  }

  Future<void> _gc() async {
    final n = clock();
    _nonces.removeWhere((_, x) => n.isAfter(x.exp));
    _sessions.removeWhere((_, x) => n.isAfter(x.exp));
    final stale = [
      for (final e in _items.entries)
        if (n.difference(e.value.touched) >= itemTtl) e.key,
    ];
    for (final id in stale) {
      try {
        await _drop(id);
      } on Object {
        // Keep sweeping the rest.
      }
    }
  }

  Future<void> _restore() async {
    final dirs = <Directory>[];
    await for (final ent in directory.list(followLinks: false)) {
      if (ent is Directory) dirs.add(ent);
    }
    for (final ent in dirs) {
      final id = _base(ent.path);
      if (!_uuid.hasMatch(id)) continue;
      try {
        if (!await _loadItem(id, ent)) {
          await ent.delete(recursive: true);
        }
      } on Object {
        try {
          await ent.delete(recursive: true);
        } on Object {
          // Leave it for the next start.
        }
      }
    }
  }

  Future<bool> _loadItem(String id, Directory dir) async {
    final raw = File('${dir.path}/manifest.json');
    if (!await raw.exists()) return false;
    final j = jsonDecode(await raw.readAsString());
    if (j is! Map) return false;
    final sender = j['sender_id'];
    final meta = j['meta'];
    final createdMs = j['created_ms'];
    final chunkSize = j['chunk_size'];
    final chunkCount = j['chunk_count'];
    final cipherSize = j['cipher_size'];
    if (sender is! String ||
        meta is! String ||
        createdMs is! num ||
        chunkSize is! num ||
        chunkCount is! num ||
        cipherSize is! num) {
      return false;
    }
    final created = DateTime.fromMillisecondsSinceEpoch(createdMs.toInt());
    if (clock().difference(created) >= itemTtl) return false;
    final item = _Item(
      senderId: sender,
      metaB64: meta,
      chunkSize: chunkSize.toInt(),
      chunkCount: chunkCount.toInt(),
      cipherSize: cipherSize.toInt(),
      touched: created,
    );
    final chunks = Directory('${dir.path}/chunks');
    if (await chunks.exists()) {
      await for (final f in chunks.list(followLinks: false)) {
        if (f is! File) continue;
        final n = int.tryParse(_base(f.path));
        if (n != null && n >= 0 && n < item.chunkCount) item.present.add(n);
      }
    } else {
      await chunks.create(recursive: true);
    }
    _items[id] = item;
    return true;
  }

  Future<Map<String, dynamic>> _jsonBody(HttpRequest req, int max) async {
    final raw = await _raw(req, max);
    try {
      final d = jsonDecode(utf8.decode(raw));
      if (d is Map<String, dynamic>) return d;
    } on Object {
      // fall through
    }
    throw _Fail(400, 'bad_request', 'json');
  }

  Future<Uint8List> _raw(HttpRequest req, int max) async {
    final b = BytesBuilder(copy: false);
    await for (final c in req) {
      if (b.length + c.length > max) {
        throw _Fail(413, 'chunk_too_large', 'body too large');
      }
      b.add(c);
    }
    return b.takeBytes();
  }

  void _jsonOk(HttpRequest req, int status, Map<String, Object?> body) {
    final res = req.response;
    res.statusCode = status;
    res.headers.contentType = ContentType.json;
    res.write(jsonEncode(body));
    res.close();
  }

  void _json(HttpRequest req, int status, String code, String message) {
    _jsonOk(req, status, {'error': code, 'message': message});
  }
}

bool _always() => true;

final _uuid = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
);

String _base(String path) {
  var i = path.lastIndexOf('/');
  final j = path.lastIndexOf(r'\');
  if (j > i) i = j;
  return i < 0 ? path : path.substring(i + 1);
}

bool _eq(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
