import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:selfbox/crypto/mbx_crypto.dart';

void main() {
  const rid = 'k7q29x';
  const secret = 'abcdefghjk';

  late DeviceIdentity id;
  late PairEphemeral eph;
  late Uint8List req;

  setUp(() async {
    id = await DeviceIdentity.generate();
    eph = await PairEphemeral.generate();
    req = await sealPairRequest(
      rid: rid,
      secret: secret,
      devicePk: id.publicKey,
      ephPk: eph.publicKey,
      alias: 'ПК Ubuntu',
      deviceType: 'linux',
    );
  });

  test('request: only the secret opens it; ids/aad are bound', () async {
    final d = await openPairRequest(rid: rid, secret: secret, envelope: req);
    expect(d.alias, 'ПК Ubuntu');
    expect(d.deviceType, 'linux');
    expect(d.devicePk, id.publicKey);
    expect(d.ephPk, eph.publicKey);
    expect(d.deviceId, id.deviceId);
    for (final (r, s) in [(rid, 'abcdefghjm'), ('k7q29y', secret)]) {
      await expectLater(
        openPairRequest(rid: r, secret: s, envelope: req),
        throwsA(isA<MbxDecryptError>()),
      );
    }
    final bad = Uint8List.fromList(req)..[40] ^= 1;
    await expectLater(
      openPairRequest(rid: rid, secret: secret, envelope: bad),
      throwsA(isA<MbxDecryptError>()),
    );
  });

  test('response: delivers K_space to the ephemeral key only', () async {
    final d = await openPairRequest(rid: rid, secret: secret, envelope: req);
    final payload = {'v': 1, 'k_space': 'KKK', 'invite': 'iii'};
    final wire = await sealPairResponse(
      rid: rid,
      secret: secret,
      request: d,
      payload: payload,
    );
    final got = await openPairResponse(
      rid: rid,
      secret: secret,
      devicePk: id.publicKey,
      mine: eph,
      wire: wire,
    );
    expect(got, payload);

    // another ephemeral key (eavesdropper / relay) cannot open it
    final other = await PairEphemeral.generate();
    await expectLater(
      openPairResponse(
        rid: rid,
        secret: secret,
        devicePk: id.publicKey,
        mine: other,
        wire: wire,
      ),
      throwsA(isA<MbxDecryptError>()),
    );
    // even with the right ephemeral key the secret is required
    await expectLater(
      openPairResponse(
        rid: rid,
        secret: 'abcdefghjm',
        devicePk: id.publicKey,
        mine: eph,
        wire: wire,
      ),
      throwsA(isA<MbxDecryptError>()),
    );
    // bound to the device key and the request id
    final id2 = await DeviceIdentity.generate();
    await expectLater(
      openPairResponse(
        rid: rid,
        secret: secret,
        devicePk: id2.publicKey,
        mine: eph,
        wire: wire,
      ),
      throwsA(isA<MbxDecryptError>()),
    );
    await expectLater(
      openPairResponse(
        rid: 'k7q29y',
        secret: secret,
        devicePk: id.publicKey,
        mine: eph,
        wire: wire,
      ),
      throwsA(isA<MbxDecryptError>()),
    );
    // tampering / truncation
    for (final i in [0, 31, 33, wire.length - 1]) {
      final t = Uint8List.fromList(wire)..[i] ^= 0x80;
      await expectLater(
        openPairResponse(
          rid: rid,
          secret: secret,
          devicePk: id.publicKey,
          mine: eph,
          wire: t,
        ),
        throwsA(isA<MbxDecryptError>()),
        reason: 'byte $i',
      );
    }
    await expectLater(
      openPairResponse(
        rid: rid,
        secret: secret,
        devicePk: id.publicKey,
        mine: eph,
        wire: Uint8List.sublistView(wire, 0, 40),
      ),
      throwsA(isA<MbxDecryptError>()),
    );
    // plaintext never appears on the wire
    expect(String.fromCharCodes(wire).contains('KKK'), false);
  });

  test('low-order ephemeral key is rejected', () async {
    final d = await openPairRequest(rid: rid, secret: secret, envelope: req);
    final evil = PairRequestData(
      devicePk: d.devicePk,
      ephPk: Uint8List(32), // the all-zero point: shared secret would be 0
      alias: 'x',
      deviceType: 'x',
    );
    await expectLater(
      sealPairResponse(rid: rid, secret: secret, request: evil, payload: {}),
      throwsA(isA<MbxDecryptError>()),
    );
  });

  test('verification code: 6 digits, binds keys, rid and secret', () async {
    String code({
      String r = rid,
      String s = secret,
      Uint8List? pk,
      Uint8List? e,
    }) => pairVerificationCode(
      rid: r,
      secret: s,
      devicePk: pk ?? id.publicKey,
      ephPk: e ?? eph.publicKey,
    );
    final c = code();
    expect(RegExp(r'^\d{3} \d{3}$').hasMatch(c), true);
    expect(code(), c);
    final id2 = await DeviceIdentity.generate();
    final eph2 = await PairEphemeral.generate();
    final others = {
      code(pk: id2.publicKey),
      code(e: eph2.publicKey),
      code(r: 'k7q29y'),
      code(s: 'abcdefghjm'),
    };
    // 10^6 space: all four differing from c is overwhelmingly likely
    expect(others.contains(c), false);
  });
}
