/// `lsbox://join?...` pairing links (docs/protocol.md §2). Contains K_space:
/// a secret. Show only in person; never log.
library;

import 'dart:typed_data';

import 'codec.dart';
import 'constants.dart';

class PairingLink {
  PairingLink({
    required this.spaceId,
    required this.kSpace,
    required this.deviceId,
    required this.devicePk,
    this.alias,
    this.relayUrl,
    this.inviteToken,
    this.version = 1,
  }) {
    if (!isId32(spaceId) || !isId32(deviceId)) {
      throw const FormatException('bad ids in pairing link');
    }
    if (kSpace.length != 32 || devicePk.length != 32) {
      throw const FormatException('bad key length in pairing link');
    }
  }

  final String spaceId;
  final Uint8List kSpace;
  final String deviceId;
  final Uint8List devicePk;
  final String? alias;
  final String? relayUrl;
  final String? inviteToken;
  final int version;

  bool get hasRelay => relayUrl != null && inviteToken != null;

  String toUri() {
    final q = <String, String>{
      's': spaceId,
      'k': b64uEncode(kSpace),
      'd': deviceId,
      'p': b64uEncode(devicePk),
      'a': ?alias,
      'u': ?relayUrl,
      'i': ?inviteToken,
      'v': '$version',
    };
    return Uri(
      scheme: kPairingScheme,
      host: 'join',
      queryParameters: q,
    ).toString();
  }

  static PairingLink parse(String link) {
    final uri = Uri.parse(link.trim());
    if (uri.scheme != kPairingScheme || uri.host != 'join') {
      throw const FormatException('not an lsbox://join link');
    }
    final q = uri.queryParameters;
    final v = int.tryParse(q['v'] ?? '');
    if (v != 1) throw FormatException('unsupported pairing version ${q['v']}');
    String req(String k) =>
        q[k] ?? (throw FormatException('pairing link misses "$k"'));
    return PairingLink(
      spaceId: req('s'),
      kSpace: b64uDecode(req('k')),
      deviceId: req('d'),
      devicePk: b64uDecode(req('p')),
      alias: q['a'],
      relayUrl: q['u'],
      inviteToken: q['i'],
      version: v!,
    );
  }
}
