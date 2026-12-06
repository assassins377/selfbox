/// Optional proxy for relay traffic only (LAN never uses it): `http://host:port`
/// (HTTP CONNECT) or `socks5://host:port` (RFC 1928, no auth). Useful when the
/// phone runs v2rayN / Hiddify / sing-box with a local inbound instead of a
/// system VPN (PLAN §9).
library;

import 'dart:async';
import 'dart:io';
import 'dart:convert';
import 'dart:typed_data';

import 'relay_client.dart';

class ProxyConfig {
  ProxyConfig(this.scheme, this.host, this.port);
  final String scheme; // http | socks5
  final String host;
  final int port;

  /// null/empty -> no proxy. Throws FormatException for garbage.
  static ProxyConfig? parse(String? s) {
    if (s == null || s.trim().isEmpty) return null;
    final u = Uri.parse(s.trim());
    final scheme = u.scheme.toLowerCase();
    if (!{'http', 'socks5', 'socks5h'}.contains(scheme) ||
        u.host.isEmpty ||
        !u.hasPort) {
      throw FormatException(
        'proxy must be http://host:port or socks5://host:port',
      );
    }
    return ProxyConfig(scheme == 'http' ? 'http' : 'socks5', u.host, u.port);
  }

  @override
  String toString() => '$scheme://$host:$port';
}

/// HttpClient for the relay, honoring [proxy].
HttpClient relayHttpClient(ProxyConfig? proxy) {
  final c = HttpClient()..connectionTimeout = RelayClient.connectTimeout;
  if (proxy == null) return c;
  if (proxy.scheme == 'http') {
    c.findProxy = (_) => 'PROXY ${proxy.host}:${proxy.port}';
    return c;
  }
  c.connectionFactory = (Uri url, String? _, int? _) async {
    final secure = url.scheme == 'https' || url.scheme == 'wss';
    final port = url.hasPort ? url.port : (secure ? 443 : 80);
    final task = await Socket.startConnect(proxy.host, proxy.port);
    final fut = task.socket.then((s) async {
      final raw = await socks5Connect(s, url.host, port);
      if (!secure) return raw;
      return SecureSocket.secure(raw, host: url.host);
    });
    return ConnectionTask.fromSocket(fut, task.cancel);
  };
  return c;
}

/// Minimal SOCKS5 CONNECT (no auth, domain-name address type so DNS is
/// resolved by the proxy). Returns a socket positioned after the handshake.
Future<Socket> socks5Connect(Socket s, String host, int port) async {
  final reader = _Reader(s);
  try {
    s.add([5, 1, 0]); // VER, NMETHODS, NO-AUTH
    final m = await reader.read(2);
    if (m[0] != 5 || m[1] != 0) {
      throw const SocketException('socks5: auth rejected');
    }
    final h = host.codeUnits;
    s.add([5, 1, 0, 3, h.length, ...h, port >> 8, port & 0xff]);
    final r = await reader.read(4);
    if (r[1] != 0) {
      throw SocketException('socks5: connect failed (code ${r[1]})');
    }
    final atyp = r[3];
    final skip = atyp == 1
        ? 4
        : atyp == 4
        ? 16
        : (await reader.read(1))[0];
    await reader.read(skip + 2);
    return reader.detach();
  } catch (_) {
    s.destroy();
    rethrow;
  }
}

/// Reads exact byte counts from a socket, then hands the socket (with any
/// already-buffered bytes) back as a plain Socket.
class _Reader {
  _Reader(this._s) {
    _sub = _s.listen(
      (d) {
        _buf.add(d);
        _wake();
      },
      onError: (Object e) {
        _err = e;
        _wake();
      },
      onDone: () {
        _done = true;
        _wake();
      },
    );
  }
  final Socket _s;
  late final StreamSubscription<Uint8List> _sub;
  final _buf = BytesBuilder();
  Completer<void>? _waiter;
  Object? _err;
  bool _done = false;

  void _wake() {
    _waiter?.complete();
    _waiter = null;
  }

  Future<Uint8List> read(int n) async {
    while (_buf.length < n) {
      if (_err != null) throw _err!;
      if (_done) throw const SocketException('socks5: proxy closed');
      _waiter = Completer<void>();
      await _waiter!.future.timeout(const Duration(seconds: 10));
    }
    final all = _buf.takeBytes();
    _buf.add(all.sublist(n));
    return all.sublist(0, n);
  }

  Socket detach() {
    final rest = _buf.takeBytes();
    _sub.pause();
    return _PrefixedSocket(_s, _sub, rest);
  }
}

/// Socket wrapper re-emitting bytes buffered during the SOCKS handshake.
class _PrefixedSocket extends StreamView<Uint8List> implements Socket {
  _PrefixedSocket(this._s, StreamSubscription<Uint8List> sub, Uint8List prefix)
    : super(_merge(sub, prefix));
  final Socket _s;

  static Stream<Uint8List> _merge(
    StreamSubscription<Uint8List> sub,
    Uint8List prefix,
  ) {
    late StreamController<Uint8List> c;
    c = StreamController<Uint8List>(
      onListen: () {
        if (prefix.isNotEmpty) c.add(prefix);
        sub
          ..onData(c.add)
          ..onError(c.addError)
          ..onDone(c.close)
          ..resume();
      },
      onPause: sub.pause,
      onResume: sub.resume,
      onCancel: sub.cancel,
    );
    return c.stream;
  }

  @override
  Encoding get encoding => _s.encoding;
  @override
  set encoding(Encoding e) => _s.encoding = e;
  @override
  void add(List<int> data) => _s.add(data);
  @override
  void addError(Object error, [StackTrace? st]) => _s.addError(error, st);
  @override
  Future addStream(Stream<List<int>> stream) => _s.addStream(stream);
  @override
  Future close() => _s.close();
  @override
  Future get done => _s.done;
  @override
  Future flush() => _s.flush();
  @override
  void write(Object? obj) => _s.write(obj);
  @override
  void writeAll(Iterable objects, [String sep = '']) =>
      _s.writeAll(objects, sep);
  @override
  void writeCharCode(int c) => _s.writeCharCode(c);
  @override
  void writeln([Object? obj = '']) => _s.writeln(obj);
  @override
  InternetAddress get address => _s.address;
  @override
  void destroy() => _s.destroy();
  @override
  int get port => _s.port;
  @override
  InternetAddress get remoteAddress => _s.remoteAddress;
  @override
  int get remotePort => _s.remotePort;
  @override
  bool setOption(SocketOption option, bool enabled) =>
      _s.setOption(option, enabled);
  @override
  Uint8List getRawOption(RawSocketOption option) => _s.getRawOption(option);
  @override
  void setRawOption(RawSocketOption option) => _s.setRawOption(option);
}
