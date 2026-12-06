/// Turn a committed LAN item into a local chat file. Chunks are decrypted
/// one at a time; the plaintext is never held whole.
library;

import 'dart:io';

import '../crypto/mbx_crypto.dart';
import '../protocol/item_id.dart';
import '../transfer/mbx_transfer.dart';
import 'lan_server.dart';

Future<File> materializeLanFile(
  SpaceContext space,
  LanCommitted item,
  IncomingItem opened,
  Directory outDir,
) async {
  final meta = opened.meta!;
  final idb = itemIdBytes(item.itemId);
  final keys = await deriveItemKeys(space.kSpace, idb);
  final layout = ChunkLayout(
    (meta['size'] as num).toInt(),
    chunkSize: item.chunkSize,
  );
  if (layout.count != item.chunkCount || layout.cipherSize != item.cipherSize) {
    throw MbxDecryptError('layout mismatch');
  }
  await outDir.create(recursive: true);
  final name = safeFileName(opened.name, item.itemId);
  final dest = await _unique(outDir, name);
  final raf = await dest.open(mode: FileMode.write);
  try {
    for (var i = 0; i < layout.count; i++) {
      final ct = await File('${item.chunkDir.path}/$i').readAsBytes();
      final pt = await decryptChunk(
        keys.chunk,
        idb,
        i,
        i == layout.count - 1,
        ct,
      );
      await raf.writeFrom(pt);
    }
  } catch (e) {
    await raf.close();
    if (await dest.exists()) await dest.delete();
    rethrow;
  }
  await raf.close();
  final want = meta['sha256'] as String?;
  if (want != null && want.isNotEmpty) {
    final got = await sha256File(dest.path);
    if (got != want) {
      await dest.delete();
      throw MbxDecryptError('sha256');
    }
  }
  return dest;
}

Future<File> _unique(Directory dir, String name) async {
  var f = File('${dir.path}/$name');
  final dot = name.lastIndexOf('.');
  final stem = dot > 0 ? name.substring(0, dot) : name;
  final ext = dot > 0 ? name.substring(dot) : '';
  for (var k = 1; await f.exists(); k++) {
    f = File('${dir.path}/$stem ($k)$ext');
  }
  return f;
}
