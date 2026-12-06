/// Item ids: UUID v7 (RFC 9562), canonical lowercase string on the wire,
/// 16 raw bytes as HKDF salt / AAD.
library;

import 'dart:math';
import 'dart:typed_data';

import 'codec.dart';

final _rnd = Random.secure();
final _uuidRe = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
);

/// New UUID v7 string.
String newItemId({DateTime? now}) {
  final ms = (now ?? DateTime.now()).millisecondsSinceEpoch;
  final b = Uint8List(16);
  for (var i = 0; i < 6; i++) {
    b[i] = (ms >> (8 * (5 - i))) & 0xff;
  }
  for (var i = 6; i < 16; i++) {
    b[i] = _rnd.nextInt(256);
  }
  b[6] = 0x70 | (b[6] & 0x0f); // version 7
  b[8] = 0x80 | (b[8] & 0x3f); // RFC 4122 variant
  return itemIdFromBytes(b);
}

String itemIdFromBytes(List<int> b) {
  final h = hexEncode(b);
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-'
      '${h.substring(16, 20)}-${h.substring(20)}';
}

/// Raw 16 bytes of an item id (UUID form or 32 hex).
Uint8List itemIdBytes(String id) {
  final s = id.toLowerCase();
  if (_uuidRe.hasMatch(s)) return hexDecode(s.replaceAll('-', ''));
  if (isId32(s)) return hexDecode(s);
  throw FormatException('bad item_id: $id');
}
