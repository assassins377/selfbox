// Reverse QR pairing: app engine <-> app engine through a real relayd.
// Skipped when relayd is not built.
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:selfbox/core/secret_store.dart';
import 'package:selfbox/core/sync_engine.dart';
import 'package:selfbox/crypto/mbx_crypto.dart';
import 'package:selfbox/data/app_database.dart';
import 'package:selfbox/protocol/pair_code.dart';
import 'package:selfbox/relay/relay_client.dart';

import '../support/relayd_harness.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  final relayd = relaydPath();
  late RelaydHarness relay;
  late Directory tmp;

  setUpAll(() async {
    if (relayd == null) return;
    relay = await RelaydHarness.start(relayd);
    tmp = await Directory.systemTemp.createTemp('selfbox-pair');
  });
  tearDownAll(() async {
    if (relayd == null) return;
    await relay.stop();
    await tmp.delete(recursive: true);
  });

  SyncEngine newEngine(String name, {String type = 'app'}) => SyncEngine(
    db: AppDatabase(NativeDatabase.memory()),
    secrets: MemorySecretStore(),
    dataDir: Directory('${tmp.path}/$name/data'),
    downloadDir: Directory('${tmp.path}/$name/dl'),
    deviceType: type,
    longPollWait: 2,
  );

  Future<SyncEngine> phone(String name) async {
    final e = newEngine(name, type: 'android');
    await e.createSpace(
      relayUrl: relay.url,
      bootstrapToken: await relay.newBootstrap(),
      alias: 'phone',
    );
    return e;
  }

  Future<void> expectPairing(Future<Object?> f, PairFailure want) async {
    try {
      await f;
    } on PairingException catch (e) {
      expect(e.failure, want);
      return;
    }
    fail('expected PairingException($want)');
  }

  test(
    'QR flow: PC shows QR, phone scans + confirms, PC joins and syncs',
    () async {
      final p = await phone('qr-phone');
      final pc = newEngine('qr-pc', type: 'linux');

      final s = await pc.startPairing(relayUrl: relay.url, alias: 'ПК');
      expect(s.uri, startsWith('lsbox://pair?'));
      expect(s.uri, isNot(contains('k_space')));
      expect(s.verification, matches(RegExp(r'^\d{3} \d{3}$')));

      // PC waits in the background (long-poll), nothing joined yet
      final joined = pc.awaitPairing(s);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(pc.hasAccount, false);

      // phone "scans" the QR: sees the name and the SAME verification code
      final info = await p.pairLookup(s.uri);
      expect(info.alias, 'ПК');
      expect(info.deviceType, 'linux');
      expect(info.verification, s.verification);

      await p.pairApprove(info);
      await joined.timeout(const Duration(seconds: 15));

      // same space, own device identity, relay URL is the one used
      expect(pc.hasAccount, true);
      expect(pc.account!.spaceId, p.account!.spaceId);
      expect(pc.account!.kSpace, p.account!.kSpace);
      expect(pc.account!.deviceId, isNot(p.account!.deviceId));
      expect(pc.account!.deviceId, s.identity.deviceId);
      final devs = await p.devices();
      expect(devs.map((d) => d.alias), containsAll(['phone', 'ПК']));

      // end-to-end: messages flow both ways with the transferred K_space
      await p.queueText('hello PC');
      await p.flushOutbox();
      expect(await pc.syncOnce(), greaterThan(0));
      expect(
        (await pc.db.watchThread('all').first).any((i) => i.body == 'hello PC'),
        true,
      );
      await pc.queueText('hello phone');
      await pc.flushOutbox();
      await p.syncOnce();
      expect(
        (await p.db.watchThread('all').first).any(
          (i) => i.body == 'hello phone',
        ),
        true,
      );
      await p.dispose();
      await pc.dispose();
    },
    skip: relayd == null ? 'relayd not built' : false,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'typed code works without a camera and is case/dash tolerant',
    () async {
      final p = await phone('code-phone');
      final pc = newEngine('code-pc');
      final s = await pc.startPairing(relayUrl: relay.url, alias: 'desk');
      final joined = pc.awaitPairing(s);
      final typed = s.code.display.toLowerCase().replaceAll('-', ' ');
      final info = await p.pairLookup(typed);
      expect(info.verification, s.verification);
      await p.pairApprove(info);
      await joined.timeout(const Duration(seconds: 15));
      expect(pc.account!.spaceId, p.account!.spaceId);
      await p.dispose();
      await pc.dispose();
    },
    skip: relayd == null ? 'relayd not built' : false,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'single use, wrong code, other relay, unknown id, cancel',
    () async {
      final p = await phone('neg-phone');
      final pc = newEngine('neg-pc');
      final s = await pc.startPairing(relayUrl: relay.url, alias: 'x');
      final joined = pc.awaitPairing(s);

      // wrong secret (same rid): indistinguishable from a bad code
      final wrong = PairCode(
        s.code.rid,
        'abcdefghjk' == s.code.secret ? 'abcdefghjm' : 'abcdefghjk',
      );
      await expectPairing(p.pairLookup(wrong.display), PairFailure.badCode);
      // garbage
      await expectPairing(p.pairLookup('hello'), PairFailure.badCode);
      // unknown rid
      await expectPairing(
        p.pairLookup(PairCode.random().display),
        PairFailure.notFound,
      );
      // QR from a different relay
      await expectPairing(
        p.pairLookup(PairTarget.toUri(s.code, 'https://other.example.org')),
        PairFailure.otherRelay,
      );

      // approve once; a second approval of the same request is refused
      final info = await p.pairLookup(s.uri);
      final info2 = await p.pairLookup(s.uri);
      await p.pairApprove(info);
      await expectPairing(p.pairApprove(info2), PairFailure.alreadyAnswered);
      await joined.timeout(const Duration(seconds: 15));
      expect((await p.devices()).length, 2, reason: 'exactly one new device');

      // cancel stops the wait
      final pc2 = newEngine('neg-pc2');
      final s2 = await pc2.startPairing(relayUrl: relay.url, alias: 'y');
      final w = expectPairing(pc2.awaitPairing(s2), PairFailure.cancelled);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      s2.cancel();
      await w.timeout(const Duration(seconds: 5));
      expect(pc2.hasAccount, false);
      await p.dispose();
      await pc.dispose();
      await pc2.dispose();
    },
    skip: relayd == null ? 'relayd not built' : false,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'relay and eavesdroppers see only ciphertext; forged answer is rejected',
    () async {
      final p = await phone('mitm-phone');
      final pc = newEngine('mitm-pc');
      final s = await pc.startPairing(
        relayUrl: relay.url,
        alias: 'secret-name',
      );
      final joined = pc.awaitPairing(s);

      // What the relay stores/serves: no alias, no keys in clear.
      final c = RelayClient(Uri.parse('${relay.url}/mbx/v1'));
      final got = await c.getPairRequest(s.code.rid);
      final raw = String.fromCharCodes(got.req);
      expect(raw.contains('secret-name'), false);
      expect(raw.contains('linux'), false);

      // An attacker who only knows the rid (e.g. from the relay) cannot
      // forge an answer: without the secret it cannot even form the key.
      final attacker = await phone('mitm-attacker'); // own space on same relay
      await expectLater(
        attacker.pairLookup(PairCode(s.code.rid, 'zzzzzzzzzz').display),
        throwsA(isA<PairingException>()),
      );
      // (any authenticated device of ANY space may post to the mailbox)
      final evilId = await DeviceIdentity.generate();
      final boot = RelayClient(Uri.parse('${relay.url}/mbx/v1'));
      await boot.createSpace(
        bootstrapToken: await relay.newBootstrap(),
        spaceId: 'ee' * 16,
        devicePk: evilId.publicKey,
      );
      boot.close();
      final evil = RelayClient(
        Uri.parse('${relay.url}/mbx/v1'),
        identity: evilId,
      );
      await evil.deliverPair(
        s.code.rid,
        Uint8List.fromList(List.filled(200, 7)),
      );
      evil.close();
      // The new device treats a garbage answer as corrupt (and stays unjoined).
      await expectPairing(joined, PairFailure.corrupt);
      expect(pc.hasAccount, false);
      c.close();
      await p.dispose();
      await attacker.dispose();
      await pc.dispose();
    },
    skip: relayd == null ? 'relayd not built' : false,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
