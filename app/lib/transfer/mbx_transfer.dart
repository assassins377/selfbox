/// Chunked, resumable, end-to-end encrypted send/receive over the relay.
/// Pure Dart. Heavy crypto/hashing runs in `Isolate.run` so a UI never freezes;
/// files are streamed chunk by chunk, never loaded whole into memory.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as hash;

import '../crypto/mbx_crypto.dart';
import '../protocol/codec.dart';
import '../protocol/constants.dart';
import '../protocol/item_id.dart';
import '../relay/relay_client.dart';
import 'item_transport.dart';

/// Keys of "all my devices" plus this device's identity.
class SpaceContext {
  SpaceContext({
    required this.kSpace,
    required this.spaceId,
    required this.identity,
  });
  final Uint8List kSpace;
  final String spaceId;
  final DeviceIdentity identity;
}

class TransferProgress {
  TransferProgress(this.done, this.total, this.presentAtStart);
  final int done;
  final int total;
  final int presentAtStart;
}

/// Thrown by the `stopAfterChunks` test hook to simulate a crash.
class SimulatedCrash implements Exception {
  @override
  String toString() => 'SimulatedCrash';
}

class SendResult {
  SendResult(this.itemId, this.seq, {this.resumedChunks = 0, this.total = 0});
  final String itemId;
  final int seq;
  final int resumedChunks;
  final int total;
}

/// The caller asked to stop this upload or download.
class TransferCancelled implements Exception {
  @override
  String toString() => 'cancelled';
}

/// Plaintext does not fit in the encrypted meta envelope ([kMaxMetaBytes]).
class TextTooLarge implements Exception {
  @override
  String toString() => 'text exceeds meta limit';
}

/// Byte length of a meta envelope for a JSON plaintext of [jsonUtf8Length].
int metaEnvelopeSize(int jsonUtf8Length) {
  final padded =
      ((jsonUtf8Length + kMetaPadBlock - 1) ~/ kMetaPadBlock) * kMetaPadBlock;
  return 1 + kAeadNonceBytes + padded + kAeadTagBytes;
}

/// Same JSON object [sendText] seals. Shared so the size check cannot drift.
Map<String, Object?> textMetaJson(
  String text,
  String senderDeviceId,
  int createdAtSeconds,
) {
  final body = utf8.encode(text);
  return {
    'v': 1,
    'kind': 'text',
    'mime': 'text/plain; charset=utf-8',
    'size': body.length,
    'sha256': hexEncode(sha256Bytes(body)),
    'created_at': createdAtSeconds,
    'sender_device_id': senderDeviceId,
    'text': text,
    'chunk_size': 0,
    'chunk_count': 0,
  };
}

/// Whether [text] fits in the relay meta limit once sealed.
bool textFitsInMeta(
  String text, {
  required String senderDeviceId,
  int? createdAtSeconds,
}) {
  final meta = textMetaJson(
    text,
    senderDeviceId,
    createdAtSeconds ?? DateTime.now().millisecondsSinceEpoch ~/ 1000,
  );
  return metaEnvelopeSize(utf8.encode(jsonEncode(meta)).length) <=
      kMaxMetaBytes;
}

void _throwIfCancelled(bool Function()? cancelled) {
  if (cancelled?.call() == true) throw TransferCancelled();
}

// ---- isolate helpers (top-level so closures capture only plain data) ----

Future<Uint8List> _encryptIso(
  Uint8List k,
  Uint8List id,
  int i,
  bool last,
  Uint8List pt,
) => Isolate.run(() => encryptChunk(k, id, i, last, pt));

Future<Uint8List> _decryptIso(
  Uint8List k,
  Uint8List id,
  int i,
  bool last,
  Uint8List ct,
) => Isolate.run(() => decryptChunk(k, id, i, last, ct));

/// Streaming SHA-256 of a file (hex), in a background isolate.
Future<String> sha256File(String path) => Isolate.run(() async {
  final out = AccumulatorSink<hash.Digest>();
  final sink = hash.sha256.startChunkedConversion(out);
  await for (final c in File(path).openRead()) {
    sink.add(c);
  }
  sink.close();
  return out.events.single.toString();
});

class AccumulatorSink<T> implements Sink<T> {
  final events = <T>[];
  @override
  void add(T e) => events.add(e);
  @override
  void close() {}
}

Future<void> _pool(
  List<int> work,
  int concurrency,
  Future<void> Function(int) f,
) async {
  var next = 0;
  Future<void> worker() async {
    while (next < work.length) {
      await f(work[next++]);
    }
  }

  await Future.wait(List.generate(concurrency, (_) => worker()));
}

Future<T> _retry<T>(Future<T> Function() f, {int attempts = 5}) async {
  for (var a = 1; ; a++) {
    try {
      return await f();
    } on RelayException catch (e) {
      if (e.status < 500 && e.status != 429 && e.status != 0 || a >= attempts) {
        rethrow;
      }
    } on SocketException {
      if (a >= attempts) rethrow;
    } on HttpException {
      if (a >= attempts) rethrow;
    } on TimeoutException {
      if (a >= attempts) rethrow;
    }
    await Future<void>.delayed(Duration(milliseconds: 500 * (1 << (a - 1))));
  }
}

Object _recipientsJson(List<String>? to) => to ?? 'all';

// ---------------------------------------------------------------- sending

/// Short text: lives inside the encrypted meta (`text`), no chunks.
Future<SendResult> sendText(
  ItemTransport client,
  SpaceContext space,
  String text, {
  List<String>? to,
  String? itemId,
  bool Function()? cancelled,
}) async {
  _throwIfCancelled(cancelled);
  final id = itemId ?? newItemId();
  final idb = itemIdBytes(id);
  final keys = await deriveItemKeys(space.kSpace, idb);
  final metaJson = textMetaJson(
    text,
    space.identity.deviceId,
    DateTime.now().millisecondsSinceEpoch ~/ 1000,
  );
  if (metaEnvelopeSize(utf8.encode(jsonEncode(metaJson)).length) >
      kMaxMetaBytes) {
    throw TextTooLarge();
  }
  final meta = await encryptMeta(keys, idb, metaJson);
  _throwIfCancelled(cancelled);
  await client.createItem({
    'item_id': id,
    'recipients': _recipientsJson(to),
    'chunk_size': 0,
    'chunk_count': 0,
    'cipher_size': 0,
    'meta': b64uEncode(meta),
    'ttl_s': 0,
  });
  _throwIfCancelled(cancelled);
  return SendResult(id, await client.commit(id));
}

String _kindFor(String name) {
  final n = name.toLowerCase();
  if (RegExp(r'\.(jpe?g|png|gif|webp|heic)$').hasMatch(n)) return 'image';
  if (RegExp(r'\.(mp4|mkv|mov|webm|avi)$').hasMatch(n)) return 'video';
  if (RegExp(r'\.(mp3|ogg|opus|m4a|flac|wav)$').hasMatch(n)) return 'audio';
  return 'file';
}

/// Sends a file with resume. [stateFile] persists item_id + encrypted meta so
/// that a restarted process continues the same item (chunks are deterministic,
/// so re-encrypted chunks have identical hashes and PUTs stay idempotent).
Future<SendResult> sendFile(
  ItemTransport client,
  SpaceContext space,
  File file, {
  required File stateFile,
  List<String>? to,
  int chunkSize = kDefaultChunkSize,
  int concurrency = 3,
  void Function(TransferProgress)? onProgress,
  int? stopAfterChunks,
  String? itemId,
  bool Function()? cancelled,
  bool deleteState = true,
}) async {
  final stat = await file.stat();
  final path = file.absolute.path;
  Map<String, dynamic>? st;
  if (await stateFile.exists()) {
    final s =
        jsonDecode(await stateFile.readAsString()) as Map<String, dynamic>;
    if (s['path'] == path &&
        s['size'] == stat.size &&
        s['mtime_ms'] == stat.modified.millisecondsSinceEpoch) {
      st = s;
    }
  }
  if (st == null) {
    final id = itemId ?? newItemId();
    final idb = itemIdBytes(id);
    final keys = await deriveItemKeys(space.kSpace, idb);
    final layout = ChunkLayout(stat.size, chunkSize: chunkSize);
    final name = file.uri.pathSegments.last;
    final meta = await encryptMeta(keys, idb, {
      'v': 1,
      'kind': _kindFor(name),
      'name': name,
      'mime': 'application/octet-stream',
      'size': stat.size,
      'sha256': await sha256File(path),
      'created_at': DateTime.now().millisecondsSinceEpoch ~/ 1000,
      'sender_device_id': space.identity.deviceId,
      'chunk_size': chunkSize,
      'chunk_count': layout.count,
    });
    st = {
      'item_id': id,
      'path': path,
      'size': stat.size,
      'mtime_ms': stat.modified.millisecondsSinceEpoch,
      'chunk_size': chunkSize,
      'recipients': _recipientsJson(to),
      'meta': b64uEncode(meta),
    };
    await stateFile.parent.create(recursive: true);
    await stateFile.writeAsString(jsonEncode(st));
  }
  _throwIfCancelled(cancelled);
  final id = st['item_id'] as String;
  final idb = itemIdBytes(id);
  final keys = await deriveItemKeys(space.kSpace, idb);
  final layout = ChunkLayout(
    st['size'] as int,
    chunkSize: st['chunk_size'] as int,
  );
  final (created, resp) = await _retry(
    () => client.createItem({
      'item_id': id,
      'recipients': st!['recipients'],
      'chunk_size': layout.chunkSize,
      'chunk_count': layout.count,
      'cipher_size': layout.cipherSize,
      'meta': st['meta'],
      'ttl_s': 0,
    }),
  );
  final present = <int>{
    if (!created) ...((resp['chunks_present'] as List?) ?? []).cast<int>(),
  };
  if (!created && resp['state'] == 'committed') {
    if (deleteState) await stateFile.delete();
    return SendResult(
      id,
      (resp['seq'] as num).toInt(),
      resumedChunks: layout.count,
      total: layout.count,
    );
  }
  final missing = [
    for (var i = 0; i < layout.count; i++)
      if (!present.contains(i)) i,
  ];
  var done = present.length;
  var uploadedNow = 0;
  onProgress?.call(TransferProgress(done, layout.count, present.length));
  await _pool(missing, concurrency, (i) async {
    _throwIfCancelled(cancelled);
    if (stopAfterChunks != null && uploadedNow >= stopAfterChunks) {
      throw SimulatedCrash();
    }
    final raf = await file.open();
    final Uint8List pt;
    try {
      await raf.setPosition(layout.plainOffset(i));
      pt = await raf.read(layout.plainLen(i));
    } finally {
      await raf.close();
    }
    final ct = await _encryptIso(keys.chunk, idb, i, i == layout.count - 1, pt);
    await _retry(() => client.putChunk(id, i, ct));
    uploadedNow++;
    done++;
    onProgress?.call(TransferProgress(done, layout.count, present.length));
  });
  _throwIfCancelled(cancelled);
  final seq = await _retry(() => client.commit(id));
  if (deleteState) await stateFile.delete();
  return SendResult(
    id,
    seq,
    resumedChunks: present.length,
    total: layout.count,
  );
}

// -------------------------------------------------------------- receiving

/// A decrypted feed entry.
class IncomingItem {
  IncomingItem(this.json, this.meta);
  final Map<String, dynamic> json;

  /// null for tombstones (deleted items).
  final Map<String, Object?>? meta;

  String get itemId => json['item_id'] as String;
  int get seq => (json['seq'] as num).toInt();
  String get sender => json['sender'] as String;
  bool get deleted => json['state'] == 'deleted';
  String get kind => (meta?['kind'] as String?) ?? 'deleted';
  String? get text => meta?['text'] as String?;
  String? get name => meta?['name'] as String?;
  int get size => (meta?['size'] as num?)?.toInt() ?? 0;
}

Future<IncomingItem> openFeedItem(
  SpaceContext space,
  Map<String, dynamic> json,
) async {
  if (json['state'] == 'deleted') return IncomingItem(json, null);
  final idb = itemIdBytes(json['item_id'] as String);
  final keys = await deriveItemKeys(space.kSpace, idb);
  final meta = await decryptMeta(keys, idb, b64uDecode(json['meta'] as String));
  if (meta['v'] != 1) throw MbxDecryptError('meta version');
  if (meta['sender_device_id'] != json['sender']) {
    throw MbxDecryptError('meta sender mismatch');
  }
  if ((meta['chunk_count'] as num?)?.toInt() != json['chunk_count'] ||
      (meta['chunk_size'] as num?)?.toInt() != json['chunk_size']) {
    throw MbxDecryptError('meta/manifest mismatch');
  }
  return IncomingItem(json, meta);
}

/// File-system-safe name from the (untrusted) meta name.
String safeFileName(String? name, String fallback) {
  var n = (name ?? '').split(RegExp(r'[/\\]')).last;
  n = n.replaceAll(RegExp(r'[\x00-\x1f<>:"|?*]'), '_').trim();
  if (n.isEmpty || n == '.' || n == '..') n = fallback;
  if (n.length > 200) n = n.substring(n.length - 200);
  return n;
}

Future<File> _uniqueTarget(Directory dir, String name) async {
  var f = File('${dir.path}/$name');
  final dot = name.lastIndexOf('.');
  final stem = dot > 0 ? name.substring(0, dot) : name;
  final ext = dot > 0 ? name.substring(dot) : '';
  for (var k = 1; await f.exists(); k++) {
    f = File('${dir.path}/$stem ($k)$ext');
  }
  return f;
}

/// Downloads, decrypts, verifies and atomically publishes a file. Resumable:
/// progress lives in `<outDir>/.mbx-part/<item_id>.{part,json}`.
Future<File> receiveFile(
  RelayClient client,
  SpaceContext space,
  IncomingItem item,
  Directory outDir, {
  int concurrency = 3,
  void Function(TransferProgress)? onProgress,
  int? stopAfterChunks,
  bool Function()? cancelled,
}) async {
  final meta = item.meta!;
  final idb = itemIdBytes(item.itemId);
  final keys = await deriveItemKeys(space.kSpace, idb);
  final layout = ChunkLayout(
    (meta['size'] as num).toInt(),
    chunkSize: (meta['chunk_size'] as num).toInt(),
  );
  if (layout.count != item.json['chunk_count'] ||
      layout.cipherSize != item.json['cipher_size']) {
    throw MbxDecryptError('layout mismatch');
  }
  final partDir = Directory('${outDir.path}/.mbx-part');
  await partDir.create(recursive: true);
  final part = File('${partDir.path}/${item.itemId}.part');
  final stateF = File('${partDir.path}/${item.itemId}.json');
  final doneSet = <int>{};
  if (await stateF.exists() && await part.exists()) {
    doneSet.addAll(
      ((jsonDecode(await stateF.readAsString()) as Map)['done'] as List)
          .cast<int>(),
    );
  }
  final raf = await part.open(mode: FileMode.append);
  final presentAtStart = doneSet.length;
  var fetchedNow = 0;
  var lock = Future<void>.value();
  Future<void> serialized(Future<void> Function() f) {
    final next = lock.then((_) => f());
    lock = next.catchError((_) {});
    return next;
  }

  onProgress?.call(
    TransferProgress(doneSet.length, layout.count, presentAtStart),
  );
  try {
    final todo = [
      for (var i = 0; i < layout.count; i++)
        if (!doneSet.contains(i)) i,
    ];
    _throwIfCancelled(cancelled);
    await _pool(todo, concurrency, (i) async {
      _throwIfCancelled(cancelled);
      if (stopAfterChunks != null && fetchedNow >= stopAfterChunks) {
        throw SimulatedCrash();
      }
      final ct = await _retry(() => client.getChunk(item.itemId, i));
      final pt = await _decryptIso(
        keys.chunk,
        idb,
        i,
        i == layout.count - 1,
        ct,
      );
      if (pt.length != layout.plainLen(i)) {
        throw MbxDecryptError('chunk $i length');
      }
      await serialized(() async {
        await raf.setPosition(layout.plainOffset(i));
        await raf.writeFrom(pt);
        await raf.flush();
        doneSet.add(i);
        await stateF.writeAsString(jsonEncode({'done': doneSet.toList()}));
      });
      fetchedNow++;
      onProgress?.call(
        TransferProgress(doneSet.length, layout.count, presentAtStart),
      );
    });
    _throwIfCancelled(cancelled);
    await lock;
    await raf.truncate(layout.size);
  } finally {
    await raf.close();
  }
  final got = await sha256File(part.path);
  if (got != meta['sha256'] || await part.length() != layout.size) {
    await part.delete();
    await stateF.delete();
    throw MbxDecryptError('file sha256 mismatch');
  }
  final target = await _uniqueTarget(
    outDir,
    safeFileName(meta['name'] as String?, item.itemId),
  );
  final out = await part.rename(target.path);
  await stateF.delete();
  return out;
}
