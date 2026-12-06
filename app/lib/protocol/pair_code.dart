/// Reverse pairing codes and links (docs/protocol.md §2.2).
///
/// The new device shows `lsbox://pair?u=<relay>&c=<code>&v=1` as a QR and the
/// same [PairCode] as text. `rid` (6 chars) names the mailbox on the relay;
/// `secret` (10 chars, 50 bits) never reaches the relay and protects the
/// request/response ciphertexts. Together: 16 Crockford-base32 chars.
library;

import 'dart:math';

import 'codec.dart';
import 'constants.dart';

const int kPairRidLen = 6;
const int kPairSecretLen = 10;

/// Request lifetime on the relay (mirrors `PAIR_TTL_S`, 10 min).
const Duration kPairTtl = Duration(minutes: 10);

final _rnd = Random.secure();

String _randomChars(int n) => String.fromCharCodes([
  for (var i = 0; i < n; i++) kCrockford.codeUnitAt(_rnd.nextInt(32)),
]);

class PairCode {
  PairCode(this.rid, this.secret) {
    if (!_valid(rid, kPairRidLen) || !_valid(secret, kPairSecretLen)) {
      throw const FormatException('bad pairing code');
    }
  }

  factory PairCode.random() =>
      PairCode(_randomChars(kPairRidLen), _randomChars(kPairSecretLen));

  /// Accepts any case, spaces/dashes, and the usual look-alikes (o→0, i/l→1).
  factory PairCode.parse(String input) {
    final t = input
        .toLowerCase()
        .replaceAll(RegExp(r'[\s\-_]'), '')
        .replaceAll('o', '0')
        .replaceAll('i', '1')
        .replaceAll('l', '1');
    if (t.length != kPairRidLen + kPairSecretLen) {
      throw const FormatException('bad pairing code');
    }
    return PairCode(t.substring(0, kPairRidLen), t.substring(kPairRidLen));
  }

  static bool _valid(String s, int len) =>
      s.length == len &&
      s.codeUnits.every((c) => kCrockford.contains(String.fromCharCode(c)));

  final String rid;
  final String secret;

  /// `ABCD-EFGH-JKMN-PQRS` for people.
  String get display {
    final all = '$rid$secret'.toUpperCase();
    return [for (var i = 0; i < all.length; i += 4) all.substring(i, i + 4)]
        .join('-');
  }
}

/// A parsed `lsbox://pair` link or a bare code.
class PairTarget {
  PairTarget(this.code, {this.relayUrl});
  final PairCode code;

  /// Relay the new device registered on (absent for a typed code).
  final String? relayUrl;

  static PairTarget parse(String input) {
    final s = input.trim();
    if (s.toLowerCase().startsWith('$kPairingScheme://')) {
      final uri = Uri.parse(s);
      if (uri.host != 'pair') {
        throw const FormatException('not an lsbox://pair link');
      }
      final q = uri.queryParameters;
      if (q['v'] != '1') {
        throw FormatException('unsupported pairing version ${q['v']}');
      }
      final c =
          q['c'] ?? (throw const FormatException('pairing link misses "c"'));
      return PairTarget(PairCode.parse(c), relayUrl: q['u']);
    }
    return PairTarget(PairCode.parse(s));
  }

  static String toUri(PairCode code, String relayUrl) => Uri(
    scheme: kPairingScheme,
    host: 'pair',
    queryParameters: {'u': relayUrl, 'c': code.display, 'v': '1'},
  ).toString();
}
