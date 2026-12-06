import 'package:flutter_test/flutter_test.dart';

import 'package:selfbox/protocol/constants.dart';

void main() {
  test('constants match docs/protocol.md', () {
    expect(kProtoVersion, 1);
    expect(kLanPort, 18764);
    expect(kMulticastGroup.startsWith('224.0.0.'), isTrue);
    expect(kMulticastGroup, isNot('224.0.0.167')); // LocalSend's group
    expect(kDefaultChunkSize, 1048576);
    expect(kRelayMaxChunkBytes, 8 * 1024 * 1024);
    expect(kMaxMetaBytes, 64 * 1024);
  });
}
