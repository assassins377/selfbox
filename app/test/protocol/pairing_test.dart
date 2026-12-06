import 'package:flutter_test/flutter_test.dart';
import 'package:selfbox/crypto/mbx_crypto.dart';
import 'package:selfbox/protocol/codec.dart';
import 'package:selfbox/protocol/item_id.dart';
import 'package:selfbox/protocol/pairing.dart';

void main() {
  test('pairing link round trip (with relay)', () async {
    final id = await DeviceIdentity.generate();
    final k = randomBytes(32);
    final link = PairingLink(
      spaceId: await deriveSpaceId(k),
      kSpace: k,
      deviceId: id.deviceId,
      devicePk: id.publicKey,
      alias: 'Мой ПК & co',
      relayUrl: 'https://relay.example.org/mbx/v1',
      inviteToken: 'abc_-123',
    );
    final uri = link.toUri();
    expect(uri, startsWith('lsbox://join?'));
    final p = PairingLink.parse(uri);
    expect(p.spaceId, link.spaceId);
    expect(p.kSpace, k);
    expect(p.deviceId, id.deviceId);
    expect(p.devicePk, id.publicKey);
    expect(p.alias, 'Мой ПК & co');
    expect(p.relayUrl, link.relayUrl);
    expect(p.inviteToken, 'abc_-123');
    expect(p.hasRelay, isTrue);
  });

  test('pairing link without relay and rejects garbage', () async {
    final id = await DeviceIdentity.generate();
    final k = randomBytes(32);
    final p = PairingLink.parse(
      PairingLink(
        spaceId: await deriveSpaceId(k),
        kSpace: k,
        deviceId: id.deviceId,
        devicePk: id.publicKey,
      ).toUri(),
    );
    expect(p.hasRelay, isFalse);
    expect(
      () => PairingLink.parse('https://x/join?v=1'),
      throwsFormatException,
    );
    expect(
      () => PairingLink.parse('lsbox://join?s=zz&v=1'),
      throwsFormatException,
    );
    expect(
      () => PairingLink.parse('lsbox://join?v=2&s=${'0' * 32}'),
      throwsFormatException,
    );
  });

  test('item ids are uuid v7 and round trip', () {
    final id = newItemId();
    expect(id[14], '7');
    final b = itemIdBytes(id);
    expect(b.length, 16);
    expect(itemIdFromBytes(b), id);
    expect(itemIdBytes(hexEncode(b)), b);
    expect(() => itemIdBytes('nope'), throwsFormatException);
  });

  test('b64url codec', () {
    final b = randomBytes(33);
    final s = b64uEncode(b);
    expect(s.contains('='), isFalse);
    expect(b64uDecode(s), b);
    expect(b64uDecode('$s=='), b);
  });
}
