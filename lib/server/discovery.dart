import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'protocol.dart';

/// A shop server that answered on the network.
class FoundServer {
  final String url;
  final String store;
  const FoundServer(this.url, this.store);
}

/// Asks the shop network for Quantum Restaurant servers and collects the
/// answers for [wait].
Future<List<FoundServer>> findServers({Duration wait = const Duration(seconds: 2)}) async {
  final found = <String, FoundServer>{};
  RawDatagramSocket? s;
  try {
    s = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    s.broadcastEnabled = true;
    s.listen((e) {
      if (e != RawSocketEvent.read) return;
      final d = s?.receive();
      if (d == null) return;
      try {
        final m = jsonDecode(utf8.decode(d.data)) as Map<String, dynamic>;
        if (m['app'] != appTag) return;
        final url = 'http://${d.address.address}:${m['port']}';
        found[url] = FoundServer(url, (m['store'] as String?) ?? '');
      } catch (_) {}
    });
    for (var i = 0; i < 3; i++) {
      s.send(utf8.encode(discoveryAsk), InternetAddress('255.255.255.255'), discoveryPort);
      await Future<void>.delayed(wait ~/ 3);
    }
  } catch (_) {
    // No network: nothing found.
  } finally {
    s?.close();
  }
  return found.values.toList();
}
