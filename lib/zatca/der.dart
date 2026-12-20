import 'dart:convert';
import 'dart:typed_data';

/// Just enough DER (ASN.1) to build a CSR and read a ZATCA certificate.
class Der {
  static List<int> _len(int n) {
    if (n < 0x80) return [n];
    final b = <int>[];
    for (var v = n; v > 0; v >>= 8) {
      b.insert(0, v & 0xff);
    }
    return [0x80 | b.length, ...b];
  }

  static List<int> tlv(int tag, List<int> body) => [tag, ..._len(body.length), ...body];
  static List<int> seq(List<List<int>> parts) => tlv(0x30, [for (final p in parts) ...p]);
  static List<int> set(List<List<int>> parts) => tlv(0x31, [for (final p in parts) ...p]);
  static List<int> utf8Str(String s) => tlv(0x0c, utf8.encode(s));
  static List<int> printable(String s) => tlv(0x13, ascii.encode(s));
  static List<int> octets(List<int> b) => tlv(0x04, b);
  static List<int> bits(List<int> b) => tlv(0x03, [0, ...b]);

  /// Context-specific constructed tag [n].
  static List<int> ctx(int n, List<int> body) => tlv(0xa0 | n, body);

  static List<int> integer(BigInt v) {
    var hex = v.toRadixString(16);
    if (hex.length.isOdd) hex = '0$hex';
    final b = [for (var i = 0; i < hex.length; i += 2) int.parse(hex.substring(i, i + 2), radix: 16)];
    if (b.isEmpty) b.add(0);
    if (b.first & 0x80 != 0) b.insert(0, 0);
    return tlv(0x02, b);
  }

  static List<int> oid(String dotted) {
    final p = dotted.split('.').map(int.parse).toList();
    final out = <int>[p[0] * 40 + p[1]];
    for (final v in p.skip(2)) {
      final chunk = <int>[v & 0x7f];
      for (var x = v >> 7; x > 0; x >>= 7) {
        chunk.insert(0, (x & 0x7f) | 0x80);
      }
      out.addAll(chunk);
    }
    return tlv(0x06, out);
  }
}

/// One parsed DER element: its tag, the whole encoding and the content.
class DerNode {
  final int tag;
  final Uint8List raw;
  final Uint8List content;
  DerNode(this.tag, this.raw, this.content);

  static DerNode parse(Uint8List b, [int at = 0]) {
    final tag = b[at];
    var i = at + 1;
    var len = b[i++];
    if (len & 0x80 != 0) {
      final n = len & 0x7f;
      len = 0;
      for (var k = 0; k < n; k++) {
        len = (len << 8) | b[i++];
      }
    }
    return DerNode(tag, Uint8List.sublistView(b, at, i + len), Uint8List.sublistView(b, i, i + len));
  }

  List<DerNode> get children {
    final out = <DerNode>[];
    var i = 0;
    while (i < content.length) {
      final n = DerNode.parse(content, i);
      out.add(n);
      i += n.raw.length;
    }
    return out;
  }

  BigInt get bigInt {
    var v = BigInt.zero;
    for (final x in content) {
      v = (v << 8) | BigInt.from(x);
    }
    return v;
  }

  String get oid {
    final p = <int>[content[0] ~/ 40, content[0] % 40];
    var v = 0;
    for (final x in content.skip(1)) {
      v = (v << 7) | (x & 0x7f);
      if (x & 0x80 == 0) {
        p.add(v);
        v = 0;
      }
    }
    return p.join('.');
  }

  String get text => utf8.decode(content, allowMalformed: true);
}
