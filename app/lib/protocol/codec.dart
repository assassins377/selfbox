/// Encoding helpers shared by protocol, crypto and relay code (pure Dart).
library;

import 'dart:convert';
import 'dart:typed_data';

/// Unpadded base64url (the only binary encoding in MBX v1 JSON / links).
String b64uEncode(List<int> bytes) =>
    base64Url.encode(bytes).replaceAll('=', '');

/// Accepts base64url with or without padding.
Uint8List b64uDecode(String s) {
  var t = s.trim().replaceAll('+', '-').replaceAll('/', '_');
  t = t.replaceAll('=', '');
  final pad = (4 - t.length % 4) % 4;
  return base64Url.decode(t + '=' * pad);
}

String hexEncode(List<int> bytes) {
  final sb = StringBuffer();
  for (final b in bytes) {
    sb.write(b.toRadixString(16).padLeft(2, '0'));
  }
  return sb.toString();
}

Uint8List hexDecode(String s) {
  if (s.length.isOdd) throw const FormatException('odd hex length');
  final out = Uint8List(s.length ~/ 2);
  for (var i = 0; i < out.length; i++) {
    out[i] = int.parse(s.substring(i * 2, i * 2 + 2), radix: 16);
  }
  return out;
}

final _hex32 = RegExp(r'^[0-9a-f]{32}$');

/// device_id / space_id: 32 lowercase hex chars.
bool isId32(String s) => _hex32.hasMatch(s);

Uint8List u32be(int v) => Uint8List(4)..buffer.asByteData().setUint32(0, v);

Uint8List u64be(int v) => Uint8List(8)..buffer.asByteData().setUint64(0, v);

Uint8List concatBytes(List<List<int>> parts) {
  final b = BytesBuilder(copy: false);
  for (final p in parts) {
    b.add(p);
  }
  return b.toBytes();
}

Uint8List utf8Bytes(String s) => Uint8List.fromList(utf8.encode(s));

/// Crockford base32 alphabet, lowercase (no i, l, o, u): used for the short
/// reverse-pairing codes that people type or read aloud.
const String kCrockford = '0123456789abcdefghjkmnpqrstvwxyz';
