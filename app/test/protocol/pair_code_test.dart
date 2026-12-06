import 'package:flutter_test/flutter_test.dart';
import 'package:selfbox/protocol/pair_code.dart';

void main() {
  test('random codes: 16 Crockford chars, grouped for people', () {
    final c = PairCode.random();
    expect(c.rid, hasLength(kPairRidLen));
    expect(c.secret, hasLength(kPairSecretLen));
    expect(RegExp(r'^[A-Z0-9]{4}(-[A-Z0-9]{4}){3}$').hasMatch(c.display), true);
    expect(c.display.contains(RegExp('[ILOU]')), false);
    // 50 bits of secret: no repeats in a few thousand draws
    final seen = {for (var i = 0; i < 3000; i++) PairCode.random().secret};
    expect(seen.length, 3000);
  });

  test('parse is forgiving about case, separators and look-alikes', () {
    final c = PairCode('k7q29x', 'abcdefghjk');
    expect(PairCode.parse(c.display).rid, 'k7q29x');
    expect(PairCode.parse(c.display.toLowerCase()).secret, 'abcdefghjk');
    expect(PairCode.parse(' K7Q2 9X ABCD EFGH JK ').rid, 'k7q29x');
    // o -> 0, i/l -> 1
    final d = PairCode.parse('oil0-1100-0000-0000');
    expect(d.rid + d.secret, '0110110000000000');
    for (final bad in [
      '',
      'short',
      'K7Q2-9XAB-CDEF-GHJK-M',
      'UUUU-UUUU-UUUU-UUUU',
    ]) {
      expect(() => PairCode.parse(bad), throwsFormatException, reason: bad);
    }
  });

  test('pairing link round trip; typed code has no relay', () {
    final c = PairCode.random();
    const relay = 'https://relay.example.org:8480/s3cr3t-slug/mbx/v1';
    final uri = PairTarget.toUri(c, relay);
    expect(uri, startsWith('lsbox://pair?'));
    final t = PairTarget.parse(uri);
    expect(t.relayUrl, relay);
    expect(t.code.rid, c.rid);
    expect(t.code.secret, c.secret);
    final typed = PairTarget.parse(c.display);
    expect(typed.relayUrl, isNull);
    expect(typed.code.rid, c.rid);
    expect(
      () => PairTarget.parse('lsbox://join?s=1&v=1'),
      throwsFormatException,
    );
    expect(
      () => PairTarget.parse('lsbox://pair?c=${c.display}&v=2'),
      throwsFormatException,
    );
    expect(() => PairTarget.parse('lsbox://pair?v=1'), throwsFormatException);
  });
}
