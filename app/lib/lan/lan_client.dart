/// Client for one LAN peer (docs/protocol.md §5). No relay proxy: LAN is direct.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../crypto/mbx_crypto.dart';
import '../protocol/codec.dart';
import '../relay/relay_client.dart';
import '../transfer/item_transport.dart';

class LanHealth {
  LanHealth(this.deviceId, this.alias);
  final String deviceId;
  final String alias;
}

class LanClient implements ItemTransport {
  LanClient(
    this.host,
    this.port, {
    required DeviceIdentity identity,
    HttpClient? http,
  }) : _id = identity,
       _http = http ?? HttpClient() {
    _http.connectionTimeout = connectTimeout;
    _http.findProxy = (_) => 'DIRECT';
  }

  static const connectTimeout = Duration(seconds: 2);
  static const requestTimeout = Duration(seconds: 120);

  final InternetAddress host;
  final int port;
  final DeviceIdentity _id;
  final HttpClient _http;
  String? _token;

  void close() => _http.close(force: true);

  /// GET /lan/v1/health. Null on timeout or a non-200.
  static Future<LanHealth?> probe(
    InternetAddress host,
    int port, {
    Duration timeout = const Duration(milliseconds: 500),
  }) async {
    final http = HttpClient()..connectionTimeout = timeout;
    http.findProxy = (_) => 'DIRECT';
    try {
      final req = await http
          .openUrl('GET', _uri(host, port, '/lan/v1/health'))
          .timeout(timeout);
      req.followRedirects = false;
      final res = await req.close().timeout(timeout);
      final bytes = await _slurp(res, 4096).timeout(timeout);
      if (res.statusCode != 200) return null;
      final j = jsonDecode(utf8.decode(bytes));
      if (j is! Map || j['device'] is! String) return null;
      return LanHealth(j['device'] as String, (j['alias'] as String?) ?? '');
    } on Object {
      return null;
    } finally {
      http.close(force: true);
    }
  }

  static Uri _uri(InternetAddress host, int port, String path) =>
      Uri(scheme: 'http', host: host.address, port: port, path: path);

  Future<void> _ensureToken() async {
    if (_token != null) return;
    final hello = await _send(
      'POST',
      '/lan/v1/session',
      json: {'device_id': _id.deviceId, 'pk': b64uEncode(_id.publicKey)},
      auth: false,
    );
    final nonce = b64uDecode(hello.json['nonce'] as String);
    final sig = await _id.sign(lanAuthMessage(nonce));
    final auth = await _send(
      'POST',
      '/lan/v1/session/auth',
      json: {'device_id': _id.deviceId, 'sig': b64uEncode(sig)},
      auth: false,
    );
    _token = auth.json['token'] as String;
  }

  @override
  Future<(bool, Map<String, dynamic>)> createItem(
    Map<String, Object?> manifest,
  ) async {
    final r = await _send('POST', '/lan/v1/items', json: manifest);
    return (r.status == 201, r.json);
  }

  @override
  Future<int> putChunk(String id, int n, Uint8List ct) async {
    final r = await _send(
      'PUT',
      '/lan/v1/items/$id/chunks/$n',
      body: ct,
      headers: {'X-Chunk-Sha256': hexEncode(sha256Bytes(ct))},
    );
    return r.status;
  }

  @override
  Future<int> commit(String id) async {
    final r = await _send('POST', '/lan/v1/items/$id/commit');
    return ((r.json['seq'] as num?) ?? 0).toInt();
  }

  Future<RelayResponse> _send(
    String method,
    String path, {
    Object? json,
    Uint8List? body,
    Map<String, String>? headers,
    bool auth = true,
  }) async {
    if (auth) await _ensureToken();
    final req = await _http
        .openUrl(method, _uri(host, port, path))
        .timeout(connectTimeout);
    req.followRedirects = false;
    req.headers.set(HttpHeaders.userAgentHeader, 'mbx/1');
    if (auth && _token != null) {
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $_token');
    }
    headers?.forEach(req.headers.set);
    if (json != null) {
      final b = utf8.encode(jsonEncode(json));
      req.headers.contentType = ContentType.json;
      req.contentLength = b.length;
      req.add(b);
    } else if (body != null) {
      req.headers.contentType = ContentType.binary;
      req.contentLength = body.length;
      req.add(body);
    } else {
      req.contentLength = 0;
    }
    final res = await req.close().timeout(requestTimeout);
    final bytes = await _slurp(res, 8 << 20).timeout(requestTimeout);
    Map<String, dynamic> parsed = const {};
    if (bytes.isNotEmpty) {
      try {
        final d = jsonDecode(utf8.decode(bytes));
        if (d is Map<String, dynamic>) parsed = d;
      } on Object {
        parsed = const {};
      }
    }
    if (res.statusCode >= 400) {
      throw RelayException(
        res.statusCode,
        (parsed['error'] as String?) ?? 'http_${res.statusCode}',
        (parsed['message'] as String?) ?? '',
        body: parsed,
      );
    }
    return RelayResponse(res.statusCode, parsed, bytes, res.headers);
  }
}

Future<Uint8List> _slurp(HttpClientResponse res, int max) async {
  final b = BytesBuilder(copy: false);
  await for (final c in res) {
    if (b.length + c.length > max) {
      throw RelayException(0, 'too_large', 'LAN response exceeds $max bytes');
    }
    b.add(c);
  }
  return b.takeBytes();
}
