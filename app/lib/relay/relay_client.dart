/// HTTP/WebSocket client for the MBX v1 relay (docs/protocol.md §4).
/// Pure Dart (dart:io), usable from the Flutter app and from tool/mbx_cli.dart.
/// Never logs tokens, keys or bodies.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../crypto/mbx_crypto.dart';
import '../protocol/codec.dart';
import '../transfer/item_transport.dart';

class RelayException implements Exception {
  RelayException(this.status, this.code, this.message, {this.body});
  final int status;
  final String code;
  final String message;
  final Map<String, dynamic>? body;

  @override
  String toString() => 'RelayException($status $code: $message)';
}

class RelayResponse {
  RelayResponse(this.status, this.json, this.bytes, this.headers);
  final int status;
  final Map<String, dynamic> json;
  final Uint8List bytes;
  final HttpHeaders headers;
}

class FeedPage {
  FeedPage(this.items, this.nextSeq);
  final List<Map<String, dynamic>> items;
  final int nextSeq;
}

class RelayClient implements ItemTransport {
  RelayClient(this.baseUrl, {this.identity, HttpClient? http})
    : _http = http ?? (HttpClient()..connectionTimeout = connectTimeout);

  static const connectTimeout = Duration(seconds: 10);
  static const requestTimeout = Duration(seconds: 120);

  /// e.g. https://relay.example.org/mbx/v1 (no trailing slash needed).
  final Uri baseUrl;
  final DeviceIdentity? identity;
  final HttpClient _http;
  String? _token;
  DateTime _tokenExp = DateTime.fromMillisecondsSinceEpoch(0);

  /// Current bearer token and expiry (for callers that cache it securely).
  (String, DateTime)? get session =>
      _token == null ? null : (_token!, _tokenExp);

  /// Restores a cached session; it is re-validated by the server (401 -> login).
  void restoreSession(String token, DateTime expires) {
    _token = token;
    _tokenExp = expires;
  }

  void close() => _http.close(force: true);

  Uri _u(String path, [Map<String, String>? query]) {
    final base = baseUrl.toString().replaceAll(RegExp(r'/+$'), '');
    final u = Uri.parse('$base$path');
    return query == null ? u : u.replace(queryParameters: query);
  }

  Future<RelayResponse> _send(
    String method,
    String path, {
    Object? json,
    Uint8List? body,
    Map<String, String>? headers,
    Map<String, String>? query,
    bool auth = true,
    Duration? timeout,
    bool retried = false,
  }) async {
    if (auth) await _ensureToken();
    final req = await _http
        .openUrl(method, _u(path, query))
        .timeout(connectTimeout);
    req.headers.set(HttpHeaders.userAgentHeader, 'mbx/1');
    if (auth) {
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
    final res = await req.close().timeout(timeout ?? requestTimeout);
    final bytes = await _readAll(res).timeout(timeout ?? requestTimeout);
    Map<String, dynamic> parsed = const {};
    final ct = res.headers.contentType;
    if (ct != null && ct.mimeType == 'application/json' && bytes.isNotEmpty) {
      final d = jsonDecode(utf8.decode(bytes));
      if (d is Map<String, dynamic>) parsed = d;
    }
    if (res.statusCode == 401 && auth && !retried) {
      _token = null;
      return _send(
        method,
        path,
        json: json,
        body: body,
        headers: headers,
        query: query,
        auth: auth,
        timeout: timeout,
        retried: true,
      );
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

  static Future<Uint8List> _readAll(HttpClientResponse res) async {
    final b = BytesBuilder(copy: false);
    await for (final c in res) {
      b.add(c);
    }
    return b.toBytes();
  }

  Future<void> _ensureToken() async {
    if (_token != null &&
        DateTime.now().isBefore(
          _tokenExp.subtract(const Duration(minutes: 5)),
        )) {
      return;
    }
    await login();
  }

  /// Challenge/response login (docs/protocol.md §4.1).
  Future<void> login() async {
    final id = identity ?? (throw StateError('identity required for login'));
    final ch = await _send(
      'POST',
      '/auth/challenge',
      json: {'device_id': id.deviceId},
      auth: false,
    );
    final nonceB64 = ch.json['nonce'] as String;
    final sig = await id.sign(authMessage(b64uDecode(nonceB64), id.deviceId));
    final tok = await _send(
      'POST',
      '/auth/token',
      json: {
        'device_id': id.deviceId,
        'nonce': nonceB64,
        'sig': b64uEncode(sig),
      },
      auth: false,
    );
    _token = tok.json['token'] as String;
    _tokenExp = DateTime.now().add(
      Duration(seconds: (tok.json['expires_in'] as num).toInt()),
    );
  }

  // --- spaces & devices ---

  Future<String> createSpace({
    required String bootstrapToken,
    required String spaceId,
    required Uint8List devicePk,
    Uint8List? encProfile,
  }) async {
    final r = await _send(
      'POST',
      '/spaces',
      json: {
        'bootstrap_token': bootstrapToken,
        'space_id': spaceId,
        'device_pk': b64uEncode(devicePk),
        if (encProfile != null) 'enc_profile': b64uEncode(encProfile),
      },
      auth: false,
    );
    return r.json['device_id'] as String;
  }

  Future<String> createInvite() async =>
      (await _send('POST', '/invites')).json['invite_token'] as String;

  Future<String> joinDevice({
    required String spaceId,
    required String inviteToken,
    required Uint8List devicePk,
    Uint8List? encProfile,
  }) async {
    final r = await _send(
      'POST',
      '/devices/join',
      json: {
        'space_id': spaceId,
        'invite_token': inviteToken,
        'device_pk': b64uEncode(devicePk),
        if (encProfile != null) 'enc_profile': b64uEncode(encProfile),
      },
      auth: false,
    );
    return r.json['device_id'] as String;
  }

  // --- reverse pairing mailbox (docs/protocol.md §2.2) ---

  /// New device: registers its encrypted request (no auth).
  Future<void> createPairRequest(String rid, Uint8List req) => _send(
    'POST',
    '/pair/requests',
    json: {'rid': rid, 'req': b64uEncode(req)},
    auth: false,
  );

  /// Reads the request and, once the existing device answered, the response.
  /// [wait] > 0 long-polls until a response arrives. 404 = unknown/expired.
  Future<({Uint8List req, Uint8List? resp, int expiresIn})> getPairRequest(
    String rid, {
    int wait = 0,
  }) async {
    final r = await _send(
      'GET',
      '/pair/requests/$rid',
      query: wait > 0 ? {'wait': '$wait'} : null,
      auth: false,
      timeout: Duration(seconds: wait + 30),
    );
    final resp = r.json['resp'] as String?;
    return (
      req: b64uDecode(r.json['req'] as String),
      resp: resp == null ? null : b64uDecode(resp),
      expiresIn: (r.json['expires_in'] as num?)?.toInt() ?? 0,
    );
  }

  /// Existing device: answers once (409 `pair_delivered` afterwards).
  Future<void> deliverPair(String rid, Uint8List resp) => _send(
    'POST',
    '/pair/requests/$rid/deliver',
    json: {'resp': b64uEncode(resp)},
  );

  Future<List<Map<String, dynamic>>> devices() async =>
      ((await _send('GET', '/devices')).json['devices'] as List)
          .cast<Map<String, dynamic>>();

  Future<void> revokeDevice(String deviceId) =>
      _send('DELETE', '/devices/$deviceId');

  // --- items ---

  /// Returns (created, json). created=false means an idempotent repeat.
  @override
  Future<(bool, Map<String, dynamic>)> createItem(
    Map<String, Object?> manifest,
  ) async {
    final r = await _send('POST', '/items', json: manifest);
    return (r.status == 201, r.json);
  }

  Future<Map<String, dynamic>> getItem(String id) async =>
      (await _send('GET', '/items/$id')).json;

  /// PUT one ciphertext chunk; returns HTTP status (201 stored, 200 exists).
  @override
  Future<int> putChunk(String id, int n, Uint8List ct) async {
    final r = await _send(
      'PUT',
      '/items/$id/chunks/$n',
      body: ct,
      headers: {'X-Chunk-Sha256': hexEncode(sha256Bytes(ct))},
    );
    return r.status;
  }

  Future<Uint8List> getChunk(String id, int n) async {
    final r = await _send('GET', '/items/$id/chunks/$n');
    final want = r.headers.value('x-chunk-sha256');
    if (want != null && hexEncode(sha256Bytes(r.bytes)) != want) {
      throw RelayException(
        0,
        'transport_hash',
        'chunk $n corrupted in transit',
      );
    }
    return r.bytes;
  }

  @override
  Future<int> commit(String id) async =>
      ((await _send('POST', '/items/$id/commit')).json['seq'] as num).toInt();

  Future<void> ack(String id) => _send('POST', '/items/$id/ack');

  Future<void> deleteItem(String id) => _send('DELETE', '/items/$id');

  // --- feed & events ---

  /// GET /feed. wait>0 = long-poll (seconds).
  Future<FeedPage> feed({int after = 0, int limit = 100, int wait = 0}) async {
    final r = await _send(
      'GET',
      '/feed',
      query: {'after': '$after', 'limit': '$limit', 'wait': '$wait'},
      timeout: Duration(seconds: wait + 30),
    );
    return FeedPage(
      (r.json['items'] as List).cast<Map<String, dynamic>>(),
      (r.json['next_seq'] as num).toInt(),
    );
  }

  /// WebSocket "alarm clock". Events are hints: always re-read [feed].
  /// Token goes in the Authorization header only.
  Future<Stream<Map<String, dynamic>>> events() async {
    await _ensureToken();
    final http = _u('/events');
    final ws = await WebSocket.connect(
      http.replace(scheme: http.scheme == 'https' ? 'wss' : 'ws').toString(),
      headers: {HttpHeaders.authorizationHeader: 'Bearer $_token'},
      customClient: _http,
    ).timeout(connectTimeout);
    ws.pingInterval = const Duration(seconds: 30);
    return ws
        .where((m) => m is String)
        .map((m) => jsonDecode(m as String) as Map<String, dynamic>);
  }
}
