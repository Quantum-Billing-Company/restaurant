import 'dart:convert';
import 'dart:typed_data';

/// The shop server speaks JSON over HTTP on the shop's network. A request
/// names an operation (query, insert, update, delete, the raw SQL forms,
/// execute, and begin/commit/rollback for transactions) with its arguments;
/// the reply holds the result or an error. SQLite values pass as JSON, with
/// blobs as {"\$b": base64}.

const appTag = 'quantum-restaurant';

/// The header that carries the pairing code.
const tokenHeader = 'x-shop-code';

/// UDP port where the server answers "who is the shop server?".
const discoveryPort = 8788;
const discoveryAsk = 'QRESTO?';

Object? encodeValue(Object? v) {
  if (v is Uint8List) return {r'$b': base64.encode(v)};
  if (v is List<int>) return {r'$b': base64.encode(v)};
  if (v is bool) return v ? 1 : 0;
  if (v is DateTime) return v.toIso8601String();
  return v;
}

Object? decodeValue(Object? v) {
  if (v is Map && v.containsKey(r'$b')) return base64.decode(v[r'$b'] as String);
  return v;
}

List<Object?>? encodeList(List<Object?>? l) => l?.map(encodeValue).toList();
List<Object?>? decodeList(List<Object?>? l) => l?.map(decodeValue).toList();

Map<String, Object?> encodeRow(Map<String, Object?> m) => {for (final e in m.entries) e.key: encodeValue(e.value)};
Map<String, Object?> decodeRow(Map m) => {for (final e in m.entries) e.key as String: decodeValue(e.value)};

/// A pairing link shown as a QR code by the server: quantum-restaurant://host:port/code
String pairingLink(String host, int port, String code) => '$appTag://$host:$port/$code';

/// (server url, code) from a pairing link, or null when it is not one.
(String, String)? parsePairing(String text) {
  final t = text.trim();
  final m = RegExp('^$appTag://([^/:]+):(\\d+)/([A-Za-z0-9]+)\$').firstMatch(t);
  if (m == null) return null;
  return ('http://${m[1]}:${m[2]}', m[3]!);
}

/// A server address as typed: "192.168.1.5", "192.168.1.5:8787" or a URL.
String normalizeServerUrl(String text, int defaultPort) {
  var t = text.trim();
  if (t.isEmpty) return '';
  if (!t.startsWith('http://') && !t.startsWith('https://')) t = 'http://$t';
  final u = Uri.tryParse(t);
  if (u == null || u.host.isEmpty) return '';
  return '${u.scheme}://${u.host}:${u.hasPort ? u.port : defaultPort}';
}
