import 'package:flutter_test/flutter_test.dart';
import 'package:selfbox/transfer/mbx_transfer.dart';

void main() {
  const sender = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';

  test('meta envelope pads to 256 bytes plus the 29-byte header', () {
    expect(metaEnvelopeSize(1), 1 + 12 + 256 + 16);
    expect(metaEnvelopeSize(256), 1 + 12 + 256 + 16);
    expect(metaEnvelopeSize(257), 1 + 12 + 512 + 16);
  });

  test('short text stays inline and a long paste does not', () {
    expect(textFitsInMeta('hello', senderDeviceId: sender), isTrue);
    expect(textFitsInMeta('я' * 40000, senderDeviceId: sender), isFalse);
  });
}
