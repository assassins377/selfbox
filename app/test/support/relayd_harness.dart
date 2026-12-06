// Starts a real relayd ($RELAYD or ../server/bin/relayd) on a free port.
import 'dart:async';
import 'dart:io';

String? relaydPath() {
  final env = Platform.environment['RELAYD'];
  if (env != null && File(env).existsSync()) return env;
  final local = File('../server/bin/relayd');
  return local.existsSync() ? local.absolute.path : null;
}

class RelaydHarness {
  RelaydHarness._(
    this.proc,
    this.dir,
    this.port,
    this.bootstrap,
    this._relayd,
    this._env,
  );
  final String _relayd;
  final Map<String, String> _env;
  final Process proc;
  final Directory dir;
  final int port;
  final String bootstrap;
  String get url => 'http://127.0.0.1:$port';

  static Future<RelaydHarness> start(String relayd) async {
    final dir = await Directory.systemTemp.createTemp('selfbox-relayd');
    final sock = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = sock.port;
    await sock.close();
    final env = {
      'RELAY_DATA_DIR': '${dir.path}/relay',
      'RELAY_LISTEN': '127.0.0.1:$port',
      'RATE_AUTH_PER_IP_PER_MIN': '1000',
    };
    final proc = await Process.start(relayd, ['serve'], environment: env);
    proc.stderr.drain<void>();
    proc.stdout.drain<void>();
    final http = HttpClient();
    for (var i = 0; i < 100; i++) {
      try {
        final r = await (await http.getUrl(
          Uri.parse('http://127.0.0.1:$port/healthz'),
        )).close();
        await r.drain<void>();
        if (r.statusCode == 200) break;
      } on SocketException {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    }
    http.close();
    final boot = await Process.run(relayd, [
      'bootstrap-token',
    ], environment: env);
    return RelaydHarness._(
      proc,
      dir,
      port,
      (boot.stdout as String).trim(),
      relayd,
      env,
    );
  }

  /// A fresh one-time bootstrap token (each new space consumes one).
  Future<String> newBootstrap() async {
    final r = await Process.run(_relayd, [
      'bootstrap-token',
    ], environment: _env);
    return (r.stdout as String).trim();
  }

  Future<void> stop() async {
    proc.kill();
    await proc.exitCode;
    await dir.delete(recursive: true);
  }
}

/// Minimal SOCKS5 (no-auth, CONNECT) proxy for tests. Counts connections.
class TestSocks5 {
  TestSocks5._(this._server);
  final ServerSocket _server;
  int connections = 0;
  int get port => _server.port;

  static Future<TestSocks5> start() async {
    final s = TestSocks5._(
      await ServerSocket.bind(InternetAddress.loopbackIPv4, 0),
    );
    s._server.listen(s._handle);
    return s;
  }

  Future<void> _handle(Socket c) async {
    final buf = <int>[];
    final waiters = <Completer<void>>[];
    Socket? up;
    var stage = 0;
    c.listen(
      (d) async {
        if (stage == 2) {
          up!.add(d);
          return;
        }
        buf.addAll(d);
        if (stage == 0 && buf.length >= 3) {
          buf.removeRange(0, 2 + buf[1]);
          c.add([5, 0]);
          stage = 1;
        }
        if (stage == 1 && buf.length >= 5 && buf[3] == 3) {
          final n = buf[4];
          if (buf.length < 7 + n) return;
          final host = String.fromCharCodes(buf.sublist(5, 5 + n));
          final port = (buf[5 + n] << 8) | buf[6 + n];
          final rest = buf.sublist(7 + n);
          buf.clear();
          stage = 2;
          connections++;
          up = await Socket.connect(host, port);
          c.add([5, 0, 0, 1, 0, 0, 0, 0, 0, 0]);
          if (rest.isNotEmpty) up!.add(rest);
          up!.listen(c.add, onDone: c.destroy, onError: (_) => c.destroy());
          for (final w in waiters) {
            w.complete();
          }
        }
      },
      onDone: () => up?.destroy(),
      onError: (_) => up?.destroy(),
    );
  }

  Future<void> close() => _server.close();
}
