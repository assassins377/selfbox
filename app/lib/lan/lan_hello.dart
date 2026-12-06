/// UDP discovery packet (docs/protocol.md §5, PLAN §5.4).
library;

import 'dart:convert';
import 'dart:typed_data';

import '../crypto/mbx_crypto.dart';
import '../protocol/codec.dart';
import '../protocol/constants.dart';

const int kLanHelloMaxBytes = 1200;
const Duration kLanHelloSkew = Duration(minutes: 5);

class LanHello {
  LanHello({
    required this.spaceId,
    required this.deviceId,
    required this.pk,
    required this.port,
    required this.alias,
    required this.ts,
    required this.sig,
    this.bye = false,
  });

  final String spaceId;
  final String deviceId;
  final Uint8List pk;
  final int port;
  final String alias;
  final int ts;
  final Uint8List sig;
  final bool bye;

  Map<String, Object?> toJson() => {
    'v': kProtoVersion,
    't': bye ? 'bye' : 'hello',
    'space': spaceId,
    'device': deviceId,
    'pk': b64uEncode(pk),
    'port': port,
    'alias': alias,
    'ts': ts,
    'sig': b64uEncode(sig),
  };

  /// Signed hello. [bye] reuses the same signature inputs.
  static Future<LanHello> sign(
    DeviceIdentity id,
    String spaceId, {
    required int port,
    required String alias,
    int? ts,
    bool bye = false,
  }) async {
    final now = ts ?? DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final sig = await id.sign(helloMessage(spaceId, id.deviceId, port, now));
    var name = alias.trim();
    if (name.length > 64) name = name.substring(0, 64);
    return LanHello(
      spaceId: spaceId,
      deviceId: id.deviceId,
      pk: id.publicKey,
      port: port,
      alias: name,
      ts: now,
      sig: sig,
      bye: bye,
    );
  }
}

enum LanHelloReject { malformed, space, self, pk, signature, skew, size }

class LanHelloResult {
  LanHelloResult.ok(this.hello) : reject = null;
  LanHelloResult.bad(this.reject) : hello = null;
  final LanHello? hello;
  final LanHelloReject? reject;
}

/// Parse and check a datagram. Does not check that the device is paired:
/// the caller does that against the peer list.
Future<LanHelloResult> readLanHello(
  List<int> datagram, {
  required String spaceId,
  required String selfId,
  DateTime? now,
}) async {
  if (datagram.length > kLanHelloMaxBytes) {
    return LanHelloResult.bad(LanHelloReject.size);
  }
  Object? decoded;
  try {
    decoded = jsonDecode(utf8.decode(datagram));
  } on Object {
    return LanHelloResult.bad(LanHelloReject.malformed);
  }
  if (decoded is! Map) return LanHelloResult.bad(LanHelloReject.malformed);
  final j = decoded.cast<String, Object?>();
  final t = j['t'];
  if (j['v'] != kProtoVersion || (t != 'hello' && t != 'bye')) {
    return LanHelloResult.bad(LanHelloReject.malformed);
  }
  final space = j['space'];
  final device = j['device'];
  final port = j['port'];
  final ts = j['ts'];
  if (space is! String ||
      device is! String ||
      port is! int ||
      ts is! int ||
      !isId32(space) ||
      !isId32(device) ||
      port <= 0 ||
      port > 65535) {
    return LanHelloResult.bad(LanHelloReject.malformed);
  }
  if (space != spaceId) return LanHelloResult.bad(LanHelloReject.space);
  if (device == selfId) return LanHelloResult.bad(LanHelloReject.self);
  Uint8List pk;
  Uint8List sig;
  try {
    pk = b64uDecode(j['pk'] as String);
    sig = b64uDecode(j['sig'] as String);
  } on Object {
    return LanHelloResult.bad(LanHelloReject.malformed);
  }
  if (pk.length != 32 || sig.length != 64) {
    return LanHelloResult.bad(LanHelloReject.malformed);
  }
  if (DeviceIdentity.deviceIdOf(pk) != device) {
    return LanHelloResult.bad(LanHelloReject.pk);
  }
  final clock = now ?? DateTime.now();
  final when = DateTime.fromMillisecondsSinceEpoch(ts * 1000);
  if (clock.difference(when).abs() > kLanHelloSkew) {
    return LanHelloResult.bad(LanHelloReject.skew);
  }
  final ok = await DeviceIdentity.verify(
    helloMessage(space, device, port, ts),
    sig,
    pk,
  );
  if (!ok) return LanHelloResult.bad(LanHelloReject.signature);
  final alias = j['alias'];
  return LanHelloResult.ok(
    LanHello(
      spaceId: space,
      deviceId: device,
      pk: pk,
      port: port,
      alias: alias is String ? alias : '',
      ts: ts,
      sig: sig,
      bye: t == 'bye',
    ),
  );
}
