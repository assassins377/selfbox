// Integration test of RelayClient + transfer against a real relayd binary.
// Uses $RELAYD or ../server/bin/relayd; skipped if neither exists
// (build it with: cd server && go build -o bin/relayd ./cmd/relayd).
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:selfbox/crypto/mbx_crypto.dart';
import 'package:selfbox/relay/relay_client.dart';
import 'package:selfbox/transfer/mbx_transfer.dart';

String? _relaydPath() {
  final env = Platform.environment['RELAYD'];
  if (env != null && File(env).existsSync()) return env;
  final local = File('../server/bin/relayd');
  return local.existsSync() ? local.absolute.path : null;
}

void main() {
  final relayd = _relaydPath();
  late Process proc;
  late Directory tmp;
  late Uri base;

  setUpAll(() async {
    if (relayd == null) return;
    tmp = await Directory.systemTemp.createTemp('mbx-relay-test');
    final sock = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = sock.port;
    await sock.close();
    final env = {
      'RELAY_DATA_DIR': '${tmp.path}/relay',
      'RELAY_LISTEN': '127.0.0.1:$port',
      'RATE_AUTH_PER_IP_PER_MIN': '1000',
    };
    proc = await Process.start(relayd, ['serve'], environment: env);
    proc.stderr.drain<void>();
    base = Uri.parse('http://127.0.0.1:$port/mbx/v1');
    final http = HttpClient();
    for (var i = 0; i < 50; i++) {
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
    tmp.childFile('boot').writeAsStringSync((boot.stdout as String).trim());
  });

  tearDownAll(() async {
    if (relayd == null) return;
    proc.kill();
    await proc.exitCode;
    await tmp.delete(recursive: true);
  });

  test(
    'pair, text, resumable file both directions, tamper-free',
    () async {
      final kSpace = randomBytes(32);
      final spaceId = await deriveSpaceId(kSpace);
      final a = await DeviceIdentity.generate();
      final b = await DeviceIdentity.generate();
      final ca = RelayClient(base, identity: a);
      final cb = RelayClient(base, identity: b);
      await ca.createSpace(
        bootstrapToken: tmp.childFile('boot').readAsStringSync(),
        spaceId: spaceId,
        devicePk: a.publicKey,
      );
      final inv = await ca.createInvite();
      await cb.joinDevice(
        spaceId: spaceId,
        inviteToken: inv,
        devicePk: b.publicKey,
      );
      final sa = SpaceContext(kSpace: kSpace, spaceId: spaceId, identity: a);
      final sb = SpaceContext(kSpace: kSpace, spaceId: spaceId, identity: b);

      // long-poll wakes up on text
      final poll = cb.feed(wait: 10);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      await sendText(ca, sa, 'привет, B');
      final page = await poll;
      final t = await openFeedItem(sb, page.items.single);
      expect(t.kind, 'text');
      expect(t.text, 'привет, B');

      // WebSocket gets a hint for the next commit
      final events = await cb.events();
      final firstNew = events.firstWhere((e) => e['t'] == 'new');

      // 3 MiB + odd bytes, 64 KiB chunks, crash after 10 chunks, resume
      final src = tmp.childFile('src file ✓.bin');
      final data = randomBytes(3 * 1024 * 1024 + 1234);
      src.writeAsBytesSync(data);
      final state = tmp.childFile('outbox.json');
      await expectLater(
        sendFile(
          ca,
          sa,
          src,
          stateFile: state,
          chunkSize: 65536,
          stopAfterChunks: 10,
        ),
        throwsA(isA<SimulatedCrash>()),
      );
      expect(state.existsSync(), isTrue);
      final res = await sendFile(
        ca,
        sa,
        src,
        stateFile: state,
        chunkSize: 65536,
      );
      expect(res.resumedChunks, greaterThanOrEqualTo(10));
      expect(state.existsSync(), isFalse);
      final ev = await firstNew.timeout(const Duration(seconds: 5));
      expect(ev['seq'], res.seq);

      final feed = await cb.feed(after: page.nextSeq);
      final item = await openFeedItem(sb, feed.items.single);
      expect(item.name, 'src file ✓.bin');
      final out = Directory('${tmp.path}/inbox')..createSync();
      await expectLater(
        receiveFile(cb, sb, item, out, stopAfterChunks: 5),
        throwsA(isA<SimulatedCrash>()),
      );
      final got = await receiveFile(cb, sb, item, out);
      expect(got.readAsBytesSync(), data);
      await cb.ack(item.itemId);

      // empty file B -> A
      final empty = tmp.childFile('empty.txt')..writeAsBytesSync([]);
      await sendFile(cb, sb, empty, stateFile: tmp.childFile('o2.json'));
      final fa = await ca.feed(after: res.seq);
      final ei = await openFeedItem(sa, fa.items.single);
      final eo = await receiveFile(ca, sa, ei, out);
      expect(eo.lengthSync(), 0);

      // wrong space key cannot read meta
      final wrong = SpaceContext(
        kSpace: randomBytes(32),
        spaceId: spaceId,
        identity: b,
      );
      expect(
        () => openFeedItem(wrong, feed.items.single),
        throwsA(isA<MbxDecryptError>()),
      );

      // relay storage holds no plaintext name / text
      final needles = ['src file', 'привет', 'empty.txt'].map(utf8.encode);
      for (final f in Directory(
        '${tmp.path}/relay',
      ).listSync(recursive: true)) {
        if (f is! File) continue;
        final bytes = f.readAsBytesSync();
        for (final n in needles) {
          expect(_contains(bytes, n), isFalse, reason: '${f.path} leaks');
        }
      }
      ca.close();
      cb.close();
    },
    skip: relayd == null ? 'relayd binary not built' : false,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}

bool _contains(Uint8List hay, List<int> needle) {
  outer:
  for (var i = 0; i + needle.length <= hay.length; i++) {
    for (var j = 0; j < needle.length; j++) {
      if (hay[i + j] != needle[j]) continue outer;
    }
    return true;
  }
  return false;
}

extension on Directory {
  File childFile(String name) => File('$path/$name');
}
