/// The ONLY place that calls cryptography_plus (AGENTS.md §3).
/// Scheme: docs/protocol.md §3 — do not change without bumping the format
/// version and the test vectors.
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as hash;
import 'package:cryptography_plus/cryptography_plus.dart';
import 'package:cryptography_plus/dart.dart';

import '../protocol/codec.dart';
import '../protocol/constants.dart';

/// Thrown when an AEAD tag does not verify (tampering, truncation, reordering,
/// wrong key). Never retry with other parameters.
class MbxDecryptError implements Exception {
  MbxDecryptError(this.what);
  final String what;
  @override
  String toString() => 'MbxDecryptError: $what failed to authenticate';
}

const int kAeadTagBytes = 16;
const int kAeadNonceBytes = 12;
const int kMetaFormatVersion = 0x01;
const int kMetaPadBlock = 256;

final _aead = DartChacha20.poly1305Aead();
final _ed = DartEd25519();
final _x25519 = DartX25519();
final _rnd = Random.secure();

Uint8List randomBytes(int n) {
  final b = Uint8List(n);
  for (var i = 0; i < n; i++) {
    b[i] = _rnd.nextInt(256);
  }
  return b;
}

Uint8List sha256Bytes(List<int> data) =>
    Uint8List.fromList(hash.sha256.convert(data).bytes);

Future<Uint8List> hkdfSha256({
  required List<int> ikm,
  List<int> salt = const [],
  required String info,
  int length = 32,
}) async {
  final k = await DartHkdf(hmac: DartHmac.sha256(), outputLength: length)
      .deriveKey(
        secretKey: SecretKey(ikm),
        // RFC 5869: an absent salt is HashLen zero bytes (DartHmac rejects
        // an empty key, so pass the zeros explicitly).
        nonce: salt.isEmpty ? Uint8List(32) : salt,
        info: utf8.encode(info),
      );
  return Uint8List.fromList(await k.extractBytes());
}

/// space_id = hex(HKDF-SHA256(K_space, info="mbx/space-id")[:16]).
Future<String> deriveSpaceId(Uint8List kSpace) async =>
    hexEncode(await hkdfSha256(ikm: kSpace, info: 'mbx/space-id', length: 16));

/// Key for enc_profile: HKDF(K_space, info="mbx/profile").
Future<Uint8List> deriveProfileKey(Uint8List kSpace) =>
    hkdfSha256(ikm: kSpace, info: 'mbx/profile');

/// Per-item keys (raw bytes so they can be sent to isolates).
class ItemKeys {
  const ItemKeys(this.meta, this.chunk);
  final Uint8List meta;
  final Uint8List chunk;
}

/// k_item = HKDF(K_space, salt=item_id(16), info="mbx/item/v1");
/// k_item_meta = HKDF(k_item, info="meta"); k_chunk = HKDF(k_item, info="chunk").
Future<ItemKeys> deriveItemKeys(Uint8List kSpace, Uint8List itemId) async {
  if (itemId.length != 16) throw ArgumentError('item_id must be 16 bytes');
  final kItem = await hkdfSha256(
    ikm: kSpace,
    salt: itemId,
    info: 'mbx/item/v1',
  );
  return ItemKeys(
    await hkdfSha256(ikm: kItem, info: 'meta'),
    await hkdfSha256(ikm: kItem, info: 'chunk'),
  );
}

Future<Uint8List> _seal(
  Uint8List key,
  Uint8List nonce,
  List<int> pt,
  List<int> aad,
) async {
  final box = await _aead.encrypt(
    pt,
    secretKey: SecretKeyData(key),
    nonce: nonce,
    aad: aad,
  );
  return concatBytes([box.cipherText, box.mac.bytes]);
}

Future<Uint8List> _open(
  Uint8List key,
  Uint8List nonce,
  Uint8List ctAndTag,
  List<int> aad,
  String what,
) async {
  if (ctAndTag.length < kAeadTagBytes) throw MbxDecryptError(what);
  final ct = Uint8List.sublistView(
    ctAndTag,
    0,
    ctAndTag.length - kAeadTagBytes,
  );
  final tag = Uint8List.sublistView(ctAndTag, ctAndTag.length - kAeadTagBytes);
  try {
    final pt = await _aead.decrypt(
      SecretBox(ct, nonce: nonce, mac: Mac(tag)),
      secretKey: SecretKeyData(key),
      aad: aad,
    );
    return Uint8List.fromList(pt);
  } on SecretBoxAuthenticationError {
    throw MbxDecryptError(what);
  }
}

/// Envelope used for meta and enc_profile:
/// `0x01 || nonce(12, random) || ChaCha20-Poly1305(pt padded with 0x20 to a
/// multiple of 256 B) || tag(16)`.
Future<Uint8List> sealEnvelope(
  Uint8List key,
  List<int> aad,
  Map<String, Object?> json, {
  Uint8List? nonce,
}) async {
  final raw = utf8.encode(jsonEncode(json));
  final padded = Uint8List(
    ((raw.length + kMetaPadBlock - 1) ~/ kMetaPadBlock) * kMetaPadBlock,
  )..fillRange(0, 0);
  padded.setAll(0, raw);
  padded.fillRange(raw.length, padded.length, 0x20);
  final n = nonce ?? randomBytes(kAeadNonceBytes);
  final sealed = await _seal(key, n, padded, aad);
  return concatBytes([
    [kMetaFormatVersion],
    n,
    sealed,
  ]);
}

Future<Map<String, Object?>> openEnvelope(
  Uint8List key,
  List<int> aad,
  Uint8List env,
  String what,
) async {
  if (env.length < 1 + kAeadNonceBytes + kAeadTagBytes ||
      env[0] != kMetaFormatVersion) {
    throw MbxDecryptError(what);
  }
  final nonce = Uint8List.sublistView(env, 1, 1 + kAeadNonceBytes);
  final body = Uint8List.sublistView(env, 1 + kAeadNonceBytes);
  final pt = await _open(key, nonce, body, aad, what);
  final decoded = jsonDecode(utf8.decode(pt).trimRight());
  if (decoded is! Map<String, Object?>) throw MbxDecryptError(what);
  return decoded;
}

Uint8List metaAad(Uint8List itemId) =>
    concatBytes([utf8Bytes('mbx1/meta'), itemId]);

Uint8List profileAad(String deviceId) =>
    concatBytes([utf8Bytes('mbx1/profile'), utf8Bytes(deviceId)]);

/// Encrypts item metadata (aad = "mbx1/meta" || item_id).
Future<Uint8List> encryptMeta(
  ItemKeys keys,
  Uint8List itemId,
  Map<String, Object?> meta, {
  Uint8List? nonce,
}) => sealEnvelope(keys.meta, metaAad(itemId), meta, nonce: nonce);

Future<Map<String, Object?>> decryptMeta(
  ItemKeys keys,
  Uint8List itemId,
  Uint8List env,
) => openEnvelope(keys.meta, metaAad(itemId), env, 'meta');

Uint8List chunkNonce(int index) => concatBytes([Uint8List(4), u64be(index)]);

Uint8List chunkAad(Uint8List itemId, int index, bool last) => concatBytes([
  utf8Bytes('mbx1/chunk'),
  itemId,
  u32be(index),
  [last ? 1 : 0],
]);

/// ct_i = ChaCha20-Poly1305(k_chunk, 0^4||u64_be(i), pt_i,
///        aad="mbx1/chunk"||item_id||u32_be(i)||last_flag) || tag.
/// Deterministic for a given key: re-encrypting a chunk yields the same bytes,
/// which makes resumed uploads idempotent.
Future<Uint8List> encryptChunk(
  Uint8List kChunk,
  Uint8List itemId,
  int index,
  bool last,
  List<int> plaintext,
) => _seal(kChunk, chunkNonce(index), plaintext, chunkAad(itemId, index, last));

Future<Uint8List> decryptChunk(
  Uint8List kChunk,
  Uint8List itemId,
  int index,
  bool last,
  Uint8List ciphertext,
) => _open(
  kChunk,
  chunkNonce(index),
  ciphertext,
  chunkAad(itemId, index, last),
  'chunk $index',
);

/// Chunk layout for a plaintext of [size] bytes with ciphertext chunk size
/// [chunkSize]: plaintext per chunk = chunkSize - 16; at least one chunk
/// (a 0-byte file is one 16-byte chunk).
class ChunkLayout {
  ChunkLayout(this.size, {this.chunkSize = kDefaultChunkSize}) {
    if (chunkSize <= kAeadTagBytes) throw ArgumentError('chunk too small');
  }
  final int size;
  final int chunkSize;
  int get plainPerChunk => chunkSize - kAeadTagBytes;
  int get count => size == 0 ? 1 : (size + plainPerChunk - 1) ~/ plainPerChunk;
  int get cipherSize => size + count * kAeadTagBytes;
  int plainOffset(int i) => i * plainPerChunk;
  int plainLen(int i) =>
      i < count - 1 ? plainPerChunk : size - (count - 1) * plainPerChunk;
}

/// Ed25519 device identity. `device_id = hex(SHA-256(pk)[:16])`.
class DeviceIdentity {
  DeviceIdentity._(this.seed, this.publicKey, this._kp);

  final Uint8List seed;
  final Uint8List publicKey;
  final SimpleKeyPair _kp;

  String get deviceId => deviceIdOf(publicKey);

  static String deviceIdOf(List<int> pk) =>
      hexEncode(sha256Bytes(pk).sublist(0, 16));

  static Future<DeviceIdentity> fromSeed(Uint8List seed) async {
    final kp = await _ed.newKeyPairFromSeed(seed);
    final pk = await kp.extractPublicKey();
    return DeviceIdentity._(seed, Uint8List.fromList(pk.bytes), kp);
  }

  static Future<DeviceIdentity> generate() => fromSeed(randomBytes(32));

  Future<Uint8List> sign(List<int> message) async {
    final s = await _ed.sign(message, keyPair: _kp);
    return Uint8List.fromList(s.bytes);
  }

  static Future<bool> verify(
    List<int> message,
    List<int> signature,
    List<int> publicKey,
  ) => _ed.verify(
    message,
    signature: Signature(
      signature,
      publicKey: SimplePublicKey(publicKey, type: KeyPairType.ed25519),
    ),
  );
}

/// Auth challenge message: "MBX1-auth" || nonce(raw) || device_id(ASCII hex).
Uint8List authMessage(Uint8List nonce, String deviceId) =>
    concatBytes([utf8Bytes(kSigAuth), nonce, utf8Bytes(deviceId)]);

/// LAN hello: "MBX1-hello" || space || device || port || ts, all ASCII.
/// Port and timestamp are decimal, with no separator of their own: each field
/// has a fixed shape (space and device are 32 hex chars, the prefix is fixed),
/// so the concatenation is unambiguous.
Uint8List helloMessage(String spaceId, String deviceId, int port, int ts) =>
    concatBytes([
      utf8Bytes(kSigHello),
      utf8Bytes(spaceId),
      utf8Bytes(deviceId),
      utf8Bytes('$port'),
      utf8Bytes('$ts'),
    ]);

/// LAN session: "MBX1-lan" || nonce(raw 32 bytes).
Uint8List lanAuthMessage(Uint8List nonce) =>
    concatBytes([utf8Bytes(kSigLan), nonce]);

// ---------------------------------------------------------------------------
// Reverse pairing (docs/protocol.md §2.2). The relay only stores the two
// ciphertexts below; neither can be read or forged without `secret`, which is
// shown out of band (QR / typed code) and never sent to the relay.
// ---------------------------------------------------------------------------

/// Ephemeral X25519 key pair of the new device.
class PairEphemeral {
  PairEphemeral._(this._kp, this.publicKey);
  final SimpleKeyPair _kp;
  final Uint8List publicKey;

  static Future<PairEphemeral> generate() async {
    final kp = await _x25519.newKeyPair();
    final pk = await kp.extractPublicKey();
    return PairEphemeral._(kp, Uint8List.fromList(pk.bytes));
  }
}

Future<Uint8List> _x25519Shared(SimpleKeyPair mine, List<int> remote) async {
  if (remote.length != 32) throw MbxDecryptError('pairing key');
  final k = await _x25519.sharedSecretKey(
    keyPair: mine,
    remotePublicKey: SimplePublicKey(remote, type: KeyPairType.x25519),
  );
  final out = Uint8List.fromList(await k.extractBytes());
  // Low-order remote points give an all-zero secret: never accept those.
  if (out.every((b) => b == 0)) throw MbxDecryptError('pairing key');
  return out;
}

Future<Uint8List> _pairReqKey(String rid, String secret) => hkdfSha256(
  ikm: utf8Bytes(secret),
  salt: utf8Bytes(rid),
  info: 'mbx/pair/req/v1',
);

Uint8List _pairReqAad(String rid) =>
    concatBytes([utf8Bytes('mbx1/pair-req'), utf8Bytes(rid)]);

/// What the existing device learns from a pairing request.
class PairRequestData {
  PairRequestData({
    required this.devicePk,
    required this.ephPk,
    required this.alias,
    required this.deviceType,
  });
  final Uint8List devicePk;
  final Uint8List ephPk;
  final String alias;
  final String deviceType;

  String get deviceId => DeviceIdentity.deviceIdOf(devicePk);
}

/// New device -> relay: AEAD(HKDF(secret, salt=rid), {pk, e, a, t}).
Future<Uint8List> sealPairRequest({
  required String rid,
  required String secret,
  required Uint8List devicePk,
  required Uint8List ephPk,
  required String alias,
  required String deviceType,
}) async => sealEnvelope(await _pairReqKey(rid, secret), _pairReqAad(rid), {
  'v': 1,
  'pk': b64uEncode(devicePk),
  'e': b64uEncode(ephPk),
  'a': alias,
  't': deviceType,
});

Future<PairRequestData> openPairRequest({
  required String rid,
  required String secret,
  required Uint8List envelope,
}) async {
  final j = await openEnvelope(
    await _pairReqKey(rid, secret),
    _pairReqAad(rid),
    envelope,
    'pairing request',
  );
  try {
    final pk = b64uDecode(j['pk']! as String);
    final e = b64uDecode(j['e']! as String);
    if (j['v'] != 1 || pk.length != 32 || e.length != 32) {
      throw MbxDecryptError('pairing request');
    }
    return PairRequestData(
      devicePk: pk,
      ephPk: e,
      alias: (j['a'] as String?) ?? '',
      deviceType: (j['t'] as String?) ?? 'app',
    );
  } on TypeError {
    throw MbxDecryptError('pairing request');
  } on FormatException {
    throw MbxDecryptError('pairing request');
  }
}

/// Short code both screens show (6 digits). Binds the request contents and
/// the secret, so a swapped key or a wrong QR yields a different number.
String pairVerificationCode({
  required String rid,
  required String secret,
  required Uint8List devicePk,
  required Uint8List ephPk,
}) {
  final h = sha256Bytes(
    concatBytes([
      utf8Bytes('mbx1/pair-code'),
      utf8Bytes(rid),
      devicePk,
      ephPk,
      utf8Bytes(secret),
    ]),
  );
  final n = ByteData.sublistView(h).getUint32(0) % 1000000;
  final d = n.toString().padLeft(6, '0');
  return '${d.substring(0, 3)} ${d.substring(3)}';
}

Future<Uint8List> _pairRespKey(Uint8List shared, String rid, String secret) =>
    hkdfSha256(
      ikm: shared,
      salt: utf8Bytes('$rid$secret'),
      info: 'mbx/pair/resp/v1',
    );

Uint8List _pairRespAad(
  String rid,
  Uint8List devicePk,
  Uint8List newEph,
  Uint8List senderEph,
) => concatBytes([
  utf8Bytes('mbx1/pair-resp'),
  utf8Bytes(rid),
  devicePk,
  newEph,
  senderEph,
]);

/// Existing device -> new device: `E_sender(32) || AEAD(HKDF(X25519(e_sender,
/// E_new) || secret), payload)`. The payload carries K_space and an invite.
Future<Uint8List> sealPairResponse({
  required String rid,
  required String secret,
  required PairRequestData request,
  required Map<String, Object?> payload,
}) async {
  final eph = await PairEphemeral.generate();
  final shared = await _x25519Shared(eph._kp, request.ephPk);
  final env = await sealEnvelope(
    await _pairRespKey(shared, rid, secret),
    _pairRespAad(rid, request.devicePk, request.ephPk, eph.publicKey),
    payload,
  );
  return concatBytes([eph.publicKey, env]);
}

Future<Map<String, Object?>> openPairResponse({
  required String rid,
  required String secret,
  required Uint8List devicePk,
  required PairEphemeral mine,
  required Uint8List wire,
}) async {
  if (wire.length < 32 + 1 + kAeadNonceBytes + kAeadTagBytes) {
    throw MbxDecryptError('pairing response');
  }
  final senderEph = Uint8List.sublistView(wire, 0, 32);
  final shared = await _x25519Shared(mine._kp, senderEph);
  return openEnvelope(
    await _pairRespKey(shared, rid, secret),
    _pairRespAad(rid, devicePk, mine.publicKey, senderEph),
    Uint8List.sublistView(wire, 32),
    'pairing response',
  );
}
