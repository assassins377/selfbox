import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:selfbox/crypto/mbx_crypto.dart';
import 'package:selfbox/lan/lan_bind.dart';
import 'package:selfbox/lan/lan_client.dart';
import 'package:selfbox/lan/lan_discovery.dart';
import 'package:selfbox/lan/lan_files.dart';
import 'package:selfbox/lan/lan_hello.dart';
import 'package:selfbox/lan/lan_route.dart';
import 'package:selfbox/lan/lan_server.dart';
import 'package:selfbox/protocol/codec.dart';
import 'package:selfbox/relay/relay_client.dart';
import 'package:selfbox/transfer/mbx_transfer.dart';

void main() {
  test(
    'hello signature rejects a bad key, another space and a stale clock',
    () async {
      final id = await DeviceIdentity.generate();
      final other = await DeviceIdentity.generate();
      final space = 'ab' * 16;
      final hello = await LanHello.sign(id, space, port: 18764, alias: 'pc');
      final raw = utf8.encode(jsonEncode(hello.toJson()));
      final ok = await readLanHello(
        raw,
        spaceId: space,
        selfId: other.deviceId,
      );
      expect(ok.hello?.deviceId, id.deviceId);

      expect(
        (await readLanHello(raw, spaceId: space, selfId: id.deviceId)).reject,
        LanHelloReject.self,
      );
      expect(
        (await readLanHello(
          raw,
          spaceId: 'cd' * 16,
          selfId: other.deviceId,
        )).reject,
        LanHelloReject.space,
      );
      final later = DateTime.now().add(const Duration(minutes: 10));
      expect(
        (await readLanHello(
          raw,
          spaceId: space,
          selfId: other.deviceId,
          now: later,
        )).reject,
        LanHelloReject.skew,
      );

      final forged = Map<String, Object?>.from(hello.toJson());
      forged['pk'] = b64uEncode(other.publicKey);
      expect(
        (await readLanHello(
          utf8.encode(jsonEncode(forged)),
          spaceId: space,
          selfId: 'ff' * 16,
        )).reject,
        LanHelloReject.pk,
      );
    },
  );

  test('route uses LAN only when every other device is here', () {
    final now = DateTime.utc(2026, 12, 7, 12);
    final live = {'a': now, 'b': now.subtract(const Duration(seconds: 30))};
    expect(
      lanTargets(mode: LanMode.auto, otherPeers: ['a'], live: live, now: now),
      ['a'],
    );
    expect(
      lanTargets(
        mode: LanMode.auto,
        otherPeers: ['a', 'b'],
        live: live,
        now: now,
      ),
      isNull,
    );
    expect(
      lanTargets(
        mode: LanMode.lan,
        otherPeers: ['a', 'b'],
        live: live,
        now: now,
      ),
      ['a'],
    );
    expect(
      lanTargets(mode: LanMode.relay, otherPeers: ['a'], live: live, now: now),
      isNull,
    );
    expect(
      lanTargets(mode: LanMode.lan, otherPeers: ['b'], live: live, now: now),
      isEmpty,
    );
    expect(lanIfaceSkipped('docker0'), isTrue);
    expect(lanIfaceSkipped('lo'), isTrue);
    expect(lanIfaceSkipped('lo0'), isTrue);
    expect(lanIfaceSkipped('vEthernet (WSL)'), isTrue);
    expect(lanIfaceSkipped('vEthernet (Default Switch)'), isTrue);
    expect(lanIfaceSkipped('VMware Network Adapter VMnet1'), isTrue);
    expect(lanIfaceSkipped('VMware Network Adapter VMnet8'), isTrue);
    expect(lanIfaceSkipped('VirtualBox Host-Only Network'), isTrue);
    expect(lanIfaceSkipped('Ethernet 3', ['192.168.56.1']), isTrue);
    expect(lanIfaceSkipped('Ethernet 3', ['192.168.1.20']), isFalse);
    expect(lanIfaceSkipped('Ethernet', ['192.168.56.101']), isFalse);
    expect(lanIfaceSkipped('wlan0'), isFalse);
    expect(lanIfaceSkipped('Ethernet'), isFalse);
    expect(lanIfaceSkipped('Wi-Fi'), isFalse);
    expect(lanIfaceSkipped('Local Area Connection'), isFalse);
  });

  test('windows listens once and does not request reusePort', () {
    expect(lanReusePort('windows'), isFalse);
    expect(lanReusePort('linux'), isTrue);
    expect(lanReusePort('android'), isTrue);
    expect(lanListenAny('windows'), isTrue);
    expect(lanListenAny('linux'), isFalse);
    expect(lanListenAny('android'), isFalse);
    expect(
      windowsMulticastMembership(
        InternetAddress('224.0.0.179').rawAddress,
        InternetAddress('192.168.1.20').rawAddress,
      ),
      [0xE0, 0x00, 0x00, 0xB3, 192, 168, 1, 20],
    );
  });

  test('LAN session carries text and a file, and rejects a stranger', () async {
    final k = randomBytes(32);
    final spaceId = await deriveSpaceId(k);
    final a = await DeviceIdentity.generate();
    final b = await DeviceIdentity.generate();
    final stranger = await DeviceIdentity.generate();
    final spaceA = SpaceContext(kSpace: k, spaceId: spaceId, identity: a);
    final spaceB = SpaceContext(kSpace: k, spaceId: spaceId, identity: b);
    final tmp = await Directory.systemTemp.createTemp('mbx-lan-');
    final inbox = Directory('${tmp.path}/inbox');
    final downloads = Directory('${tmp.path}/in');
    LanCommitted? got;
    File? saved;
    final server = LanServer(
      directory: inbox,
      deviceId: b.deviceId,
      alias: () => 'phone',
      pkFor: (id) async => id == a.deviceId ? a.publicKey : null,
      onCommitted: (item) async {
        got = item;
        if (item.chunkCount == 0) return;
        final opened = await openFeedItem(spaceB, {
          'item_id': item.itemId,
          'sender': item.senderId,
          'state': 'committed',
          'seq': 0,
          'meta': item.metaB64,
          'chunk_count': item.chunkCount,
          'chunk_size': item.chunkSize,
          'cipher_size': item.cipherSize,
        });
        saved = await materializeLanFile(spaceB, item, opened, downloads);
      },
    );
    await server.start(address: InternetAddress.loopbackIPv4, port: 0);
    final client = LanClient(
      InternetAddress.loopbackIPv4,
      server.port,
      identity: a,
    );
    try {
      final sent = await sendText(client, spaceA, 'привет');
      expect(sent.seq, 0);
      final item = got!;
      expect(item.senderId, a.deviceId);
      expect(Directory('${inbox.path}/${item.itemId}').existsSync(), isFalse);
      final opened = await openFeedItem(spaceB, {
        'item_id': item.itemId,
        'sender': item.senderId,
        'state': 'committed',
        'seq': 0,
        'meta': item.metaB64,
        'chunk_count': item.chunkCount,
        'chunk_size': item.chunkSize,
        'cipher_size': item.cipherSize,
      });
      expect(opened.text, 'привет');

      final src = File('${tmp.path}/note.bin');
      await src.writeAsBytes(List<int>.generate(3000, (i) => i % 251));
      got = null;
      saved = null;
      await sendFile(
        client,
        spaceA,
        src,
        stateFile: File('${tmp.path}/state.json'),
        chunkSize: 1024,
      );
      final fileItem = got!;
      expect(fileItem.chunkCount, greaterThan(1));
      expect(saved, isNotNull);
      expect(await saved!.readAsBytes(), await src.readAsBytes());
      expect(
        Directory('${inbox.path}/${fileItem.itemId}').existsSync(),
        isFalse,
      );

      final bad = LanClient(
        InternetAddress.loopbackIPv4,
        server.port,
        identity: stranger,
      );
      await expectLater(
        sendText(bad, spaceA, 'nope'),
        throwsA(isA<RelayException>().having((e) => e.status, 'status', 403)),
      );
      bad.close();
    } finally {
      client.close();
      await server.close();
      await tmp.delete(recursive: true);
    }
  });

  test('LAN receiver restores uploaded chunks after a restart', () async {
    final a = await DeviceIdentity.generate();
    final b = await DeviceIdentity.generate();
    final tmp = await Directory.systemTemp.createTemp('mbx-lan-resume-');
    final inbox = Directory('${tmp.path}/inbox');
    const id = '0190a000-0000-7000-8000-000000000099';
    const manifest = {
      'item_id': id,
      'meta': 'YQ',
      'chunk_size': 16,
      'chunk_count': 2,
      'cipher_size': 32,
    };

    Future<LanServer> boot() async {
      final s = LanServer(
        directory: inbox,
        deviceId: b.deviceId,
        alias: () => 'phone',
        pkFor: (dev) async => dev == a.deviceId ? a.publicKey : null,
        onCommitted: (_) async {},
      );
      await s.start(address: InternetAddress.loopbackIPv4, port: 0);
      return s;
    }

    var server = await boot();
    var client = LanClient(
      InternetAddress.loopbackIPv4,
      server.port,
      identity: a,
    );
    try {
      final (created, _) = await client.createItem(manifest);
      expect(created, isTrue);
      final ct = Uint8List.fromList(List.filled(16, 7));
      expect(await client.putChunk(id, 0, ct), 201);
      expect(File('${inbox.path}/$id/manifest.json').existsSync(), isTrue);
      expect(File('${inbox.path}/$id/chunks/0').existsSync(), isTrue);
      client.close();
      await server.close();

      server = await boot();
      client = LanClient(
        InternetAddress.loopbackIPv4,
        server.port,
        identity: a,
      );
      final (createdAgain, body) = await client.createItem(manifest);
      expect(createdAgain, isFalse);
      expect(body['state'], 'uploading');
      expect(body['chunks_present'], [0]);
    } finally {
      client.close();
      await server.close();
      await tmp.delete(recursive: true);
    }
  });

  test('LAN receiver drops stale items and orphan chunk dirs', () async {
    final a = await DeviceIdentity.generate();
    final b = await DeviceIdentity.generate();
    final tmp = await Directory.systemTemp.createTemp('mbx-lan-ttl-');
    final inbox = Directory('${tmp.path}/inbox');
    var now = DateTime.utc(2026, 12, 8, 12);
    const id = '0190a000-0000-7000-8000-0000000000aa';
    const orphan = '0190a000-0000-7000-8000-0000000000ab';
    const stale = '0190a000-0000-7000-8000-0000000000ac';
    await Directory('${inbox.path}/$orphan/chunks').create(recursive: true);
    await File('${inbox.path}/$orphan/chunks/0').writeAsBytes([1, 2, 3]);
    await Directory('${inbox.path}/$stale/chunks').create(recursive: true);
    await File('${inbox.path}/$stale/chunks/0').writeAsBytes([9]);
    await File('${inbox.path}/$stale/manifest.json').writeAsString(
      jsonEncode({
        'sender_id': a.deviceId,
        'meta': 'YQ',
        'chunk_size': 16,
        'chunk_count': 1,
        'cipher_size': 16,
        'created_ms': now
            .subtract(const Duration(hours: 2))
            .millisecondsSinceEpoch,
      }),
    );
    final server = LanServer(
      directory: inbox,
      deviceId: b.deviceId,
      alias: () => 'phone',
      pkFor: (dev) async => dev == a.deviceId ? a.publicKey : null,
      onCommitted: (_) async {},
      itemTtl: const Duration(hours: 1),
      clock: () => now,
    );
    await server.start(address: InternetAddress.loopbackIPv4, port: 0);
    expect(Directory('${inbox.path}/$orphan').existsSync(), isFalse);
    expect(Directory('${inbox.path}/$stale').existsSync(), isFalse);

    var client = LanClient(
      InternetAddress.loopbackIPv4,
      server.port,
      identity: a,
    );
    try {
      const manifest = {
        'item_id': id,
        'meta': 'YQ',
        'chunk_size': 16,
        'chunk_count': 1,
        'cipher_size': 16,
      };
      expect((await client.createItem(manifest)).$1, isTrue);
      expect(
        await client.putChunk(id, 0, Uint8List.fromList(List.filled(16, 1))),
        201,
      );
      expect(File('${inbox.path}/$id/chunks/0').existsSync(), isTrue);

      now = now.add(const Duration(hours: 2));
      client.close();
      client = LanClient(
        InternetAddress.loopbackIPv4,
        server.port,
        identity: a,
      );
      final (created, _) = await client.createItem(manifest);
      expect(created, isTrue);
      expect(File('${inbox.path}/$id/chunks/0').existsSync(), isFalse);
    } finally {
      client.close();
      await server.close();
      await tmp.delete(recursive: true);
    }
  });

  test('a signed hello on loopback becomes a live peer', () async {
    final a = await DeviceIdentity.generate();
    final b = await DeviceIdentity.generate();
    final space = '11' * 16;
    final probe = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = probe.port;
    probe.close();
    final disc = LanDiscovery(
      identity: b,
      spaceId: space,
      alias: () => 'pc',
      httpPort: 9,
      pkFor: (id) async => id == a.deviceId ? a.publicKey : null,
      requireProbe: false,
    );
    await disc.start(bind: [InternetAddress.loopbackIPv4], udpPort: port);
    final tx = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
    try {
      final hello = await LanHello.sign(a, space, port: 9, alias: 'phone');
      final bytes = utf8.encode(jsonEncode(hello.toJson()));
      tx.send(bytes, InternetAddress.loopbackIPv4, port);
      LanSight? seen;
      for (var i = 0; i < 50 && seen == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        seen = disc.live()[a.deviceId];
      }
      expect(seen, isNotNull);
      expect(seen!.alias, 'phone');
      expect(seen.port, 9);
    } finally {
      tx.close();
      await disc.stop();
    }
  });
}
