import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:selfbox/crypto/mbx_crypto.dart';
import 'package:selfbox/protocol/codec.dart';
import 'package:selfbox/protocol/item_id.dart';

void main() {
  final v = jsonDecode(
    File('test/crypto/vectors.json').readAsStringSync(),
  ) as Map<String, dynamic>;
  Uint8List hx(String k) => hexDecode(v[k] as String);
  final kSpace = hx('k_space_hex');
  final itemId = itemIdBytes(v['item_id'] as String);

  group('vectors (independent pyca/cryptography reference)', () {
    test('space id and key schedule', () async {
      expect(await deriveSpaceId(kSpace), v['space_id']);
      final keys = await deriveItemKeys(kSpace, itemId);
      expect(hexEncode(keys.meta), v['k_item_meta_hex']);
      expect(hexEncode(keys.chunk), v['k_chunk_hex']);
      expect(hexEncode(await deriveProfileKey(kSpace)), v['k_profile_hex']);
    });

    test('device identity and auth signature', () async {
      final id = await DeviceIdentity.fromSeed(hx('seed_hex'));
      expect(hexEncode(id.publicKey), v['device_pk_hex']);
      expect(id.deviceId, v['device_id']);
      final msg = authMessage(hx('auth_nonce_hex'), id.deviceId);
      expect(hexEncode(await id.sign(msg)), v['auth_sig_hex']);
      expect(
        await DeviceIdentity.verify(msg, hx('auth_sig_hex'), id.publicKey),
        isTrue,
      );
    });

    test('meta and profile envelopes', () async {
      final keys = await deriveItemKeys(kSpace, itemId);
      final env = await encryptMeta(
        keys,
        itemId,
        Map<String, Object?>.from(v['meta'] as Map),
        nonce: hx('meta_nonce_hex'),
      );
      expect(hexEncode(env), v['meta_envelope_hex']);
      expect(env.length % 256, 1 + 12 + 16); // padded to 256-byte blocks
      expect(await decryptMeta(keys, itemId, env), v['meta']);

      final pk = await deriveProfileKey(kSpace);
      final penv = await sealEnvelope(
        pk,
        profileAad(v['device_id'] as String),
        Map<String, Object?>.from(v['profile'] as Map),
        nonce: hx('profile_nonce_hex'),
      );
      expect(hexEncode(penv), v['profile_envelope_hex']);
    });

    test('chunks', () async {
      final keys = await deriveItemKeys(kSpace, itemId);
      final layout = ChunkLayout(
        v['file_size'] as int,
        chunkSize: v['chunk_size'] as int,
      );
      final chunks = v['chunks'] as List;
      expect(layout.count, chunks.length);
      for (final c in chunks.cast<Map<String, dynamic>>()) {
        final i = c['index'] as int;
        final last = c['last'] as bool;
        final pt = hexDecode(c['plaintext_hex'] as String);
        expect(pt.length, layout.plainLen(i));
        final ct = await encryptChunk(keys.chunk, itemId, i, last, pt);
        expect(hexEncode(ct), c['ciphertext_hex']);
        expect(await decryptChunk(keys.chunk, itemId, i, last, ct), pt);
      }
    });
  });

  group('negative', () {
    late ItemKeys keys;
    late List<Uint8List> cts;
    setUp(() async {
      keys = await deriveItemKeys(kSpace, itemId);
      cts = [
        for (final c in (v['chunks'] as List).cast<Map<String, dynamic>>())
          hexDecode(c['ciphertext_hex'] as String),
      ];
    });

    test('tampered chunk byte', () async {
      final bad = Uint8List.fromList(cts[0])..[3] ^= 1;
      expect(
        () => decryptChunk(keys.chunk, itemId, 0, false, bad),
        throwsA(isA<MbxDecryptError>()),
      );
    });

    test('tampered tag', () async {
      final bad = Uint8List.fromList(cts[1])..[cts[1].length - 1] ^= 0x80;
      expect(
        () => decryptChunk(keys.chunk, itemId, 1, true, bad),
        throwsA(isA<MbxDecryptError>()),
      );
    });

    test('truncation: dropping the last chunk is detected', () async {
      // Attacker presents chunk 0 as the final chunk.
      expect(
        () => decryptChunk(keys.chunk, itemId, 0, true, cts[0]),
        throwsA(isA<MbxDecryptError>()),
      );
      // Last chunk claimed as non-last.
      expect(
        () => decryptChunk(keys.chunk, itemId, 1, false, cts[1]),
        throwsA(isA<MbxDecryptError>()),
      );
    });

    test('reordering chunks', () async {
      expect(
        () => decryptChunk(keys.chunk, itemId, 1, true, cts[0]),
        throwsA(isA<MbxDecryptError>()),
      );
      expect(
        () => decryptChunk(keys.chunk, itemId, 0, false, cts[1]),
        throwsA(isA<MbxDecryptError>()),
      );
    });

    test('chunk moved to another item', () async {
      final other = itemIdBytes(newItemId());
      final otherKeys = await deriveItemKeys(kSpace, other);
      expect(
        () => decryptChunk(otherKeys.chunk, other, 0, false, cts[0]),
        throwsA(isA<MbxDecryptError>()),
      );
      // same key but wrong item id in AAD
      expect(
        () => decryptChunk(keys.chunk, other, 0, false, cts[0]),
        throwsA(isA<MbxDecryptError>()),
      );
    });

    test('wrong space key', () async {
      final wrong = await deriveItemKeys(randomBytes(32), itemId);
      expect(
        () => decryptChunk(wrong.chunk, itemId, 0, false, cts[0]),
        throwsA(isA<MbxDecryptError>()),
      );
      expect(
        () => decryptMeta(wrong, itemId, hx('meta_envelope_hex')),
        throwsA(isA<MbxDecryptError>()),
      );
    });

    test('tampered / truncated / wrong-version meta', () async {
      final env = hx('meta_envelope_hex');
      final flipped = Uint8List.fromList(env)..[20] ^= 1;
      expect(
        () => decryptMeta(keys, itemId, flipped),
        throwsA(isA<MbxDecryptError>()),
      );
      expect(
        () => decryptMeta(keys, itemId, Uint8List.sublistView(env, 0, 40)),
        throwsA(isA<MbxDecryptError>()),
      );
      final v2 = Uint8List.fromList(env)..[0] = 2;
      expect(
        () => decryptMeta(keys, itemId, v2),
        throwsA(isA<MbxDecryptError>()),
      );
    });

    test('bad signature', () async {
      final id = await DeviceIdentity.fromSeed(hx('seed_hex'));
      final msg = authMessage(hx('auth_nonce_hex'), id.deviceId);
      final sig = hx('auth_sig_hex')..[0] ^= 1;
      expect(await DeviceIdentity.verify(msg, sig, id.publicKey), isFalse);
    });
  });

  test('chunk layout edge cases', () {
    expect(ChunkLayout(0).count, 1);
    expect(ChunkLayout(0).cipherSize, 16);
    final l = ChunkLayout(3 * (1 << 20));
    expect(l.count, 4); // 1 MiB - 16 plaintext per chunk
    expect(l.cipherSize, 3 * (1 << 20) + 4 * 16);
    final per = l.plainPerChunk;
    expect(ChunkLayout(per).count, 1);
    expect(ChunkLayout(per + 1).count, 2);
  });
}
