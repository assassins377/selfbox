/// The item API shared by the relay and a LAN peer.
/// [sendText] and [sendFile] talk to either one through this.
library;

import 'dart:typed_data';

abstract interface class ItemTransport {
  /// Returns (created, json). created=false is an idempotent repeat.
  Future<(bool, Map<String, dynamic>)> createItem(
    Map<String, Object?> manifest,
  );

  /// PUT one ciphertext chunk. 201 stored, 200 already present.
  Future<int> putChunk(String id, int n, Uint8List ct);

  /// Commit. The returned seq is the relay sequence, or 0 on LAN.
  Future<int> commit(String id);
}
