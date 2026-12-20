import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

import '../app_state.dart';
import '../db.dart';
import '../device.dart';
import '../models.dart';
import '../receipt.dart';
import '../restaurant.dart';
import '../update_check.dart' show appVersion;
import '../zatca/service.dart';
import 'guest_menu.dart';
import 'protocol.dart';

/// The restaurant server: the PC (or a tablet) at the till shares its
/// database with the restaurant's other devices (waiters' phones, the
/// kitchen screen, the drivers) on the local network, so every device sees
/// the same tables, orders and menu. It also serves the guests' QR menu
/// (see guest_menu.dart) and prints for devices without printers.
///
/// Devices pair with a code shown in Settings › Shop server. Requests are
/// JSON over HTTP (see protocol.dart). A transaction holds the database for
/// the device that opened it until it commits; one that goes quiet for 30
/// seconds is rolled back.
class ShopServer {
  ShopServer._();
  static HttpServer? _http;
  static RawDatagramSocket? _udp;
  static final _txns = <String, _Txn>{};
  static final _rand = Random.secure();

  /// Requests served since the server started, and devices seen.
  static final status = ValueNotifier<String>('');
  static final clients = <String, DateTime>{};

  static bool get running => _http != null;
  static int? get port => _http?.port;

  /// The pairing code; made once and kept in the shop's settings.
  static Future<String> code() async {
    var c = app.get('server_code');
    if (c.length < 6) {
      const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
      c = List.generate(8, (_) => chars[_rand.nextInt(chars.length)]).join();
      await app.set('server_code', c);
    }
    return c;
  }

  /// A new code: devices paired with the old one must pair again.
  static Future<String> newCode() async {
    await app.set('server_code', '');
    return code();
  }

  static Future<void> start({int? port}) async {
    if (running) return;
    final c = await code();
    _http = await HttpServer.bind(InternetAddress.anyIPv4, port ?? Device.port, shared: true);
    _http!.listen((r) => _handle(r, c), onError: (e) => debugPrint('server: $e'));
    try {
      _udp = await RawDatagramSocket.bind(InternetAddress.anyIPv4, discoveryPort, reuseAddress: true);
      _udp!.listen((e) {
        if (e != RawSocketEvent.read) return;
        final d = _udp?.receive();
        if (d == null || utf8.decode(d.data, allowMalformed: true) != discoveryAsk) return;
        final reply = jsonEncode({'app': appTag, 'port': _http?.port, 'store': app.storeName});
        _udp?.send(utf8.encode(reply), d.address, d.port);
      });
    } catch (e) {
      // Another program has the discovery port: devices can still type the address.
      debugPrint('discovery: $e');
    }
    status.value = 'running';
    await refreshMenuBase();
  }

  static Future<void> stop() async {
    for (final t in _txns.values.toList()) {
      t.finish(false);
    }
    _txns.clear();
    await _http?.close(force: true);
    _http = null;
    _udp?.close();
    _udp = null;
    status.value = 'stopped';
  }

  /// This computer's addresses on the shop network, best first.
  static Future<List<String>> addresses() async {
    final out = <String>[];
    try {
      for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
        for (final a in i.addresses) {
          if (!a.isLoopback && !a.isLinkLocal) out.add(a.address);
        }
      }
    } catch (_) {}
    // Home and shop routers usually hand out 192.168.x.x.
    out.sort((a, b) => (b.startsWith('192.168.') ? 1 : 0) - (a.startsWith('192.168.') ? 1 : 0));
    return out;
  }

  static Future<void> _handle(HttpRequest req, String code) async {
    final res = req.response;
    // The guests' menu, orders and bills: no pairing code (see guest_menu.dart).
    if (GuestMenu.handles(req.uri.path)) {
      try {
        await GuestMenu.handle(req);
      } finally {
        await res.close();
      }
      return;
    }
    res.headers.contentType = ContentType.json;
    try {
      if (req.headers.value(tokenHeader) != code) {
        await req.drain<void>();
        res.statusCode = HttpStatus.unauthorized;
        res.write(jsonEncode({'error': 'wrong code'}));
        return;
      }
      clients[req.connectionInfo?.remoteAddress.address ?? '?'] = DateTime.now();
      if (req.method == 'GET' && req.uri.path == '/ping') {
        res.write(jsonEncode({'app': appTag, 'version': await appVersion(), 'store': app.storeName}));
        return;
      }
      if (req.method != 'POST' || req.uri.path != '/rpc') {
        await req.drain<void>();
        res.statusCode = HttpStatus.notFound;
        res.write(jsonEncode({'error': 'not found'}));
        return;
      }
      final body = jsonDecode(await utf8.decodeStream(req)) as Map<String, dynamic>;
      final result = await run(body);
      res.write(jsonEncode({'result': result}));
    } catch (e) {
      res.write(jsonEncode({'error': '$e'}));
    } finally {
      await res.close();
    }
  }

  /// Runs one request: [body] is the decoded JSON. Public for tests.
  static Future<Object?> run(Map<String, dynamic> body) async {
    final op = body['op'] as String;
    switch (op) {
      case 'begin':
        final t = _Txn(await Db.db);
        final id = '${DateTime.now().microsecondsSinceEpoch}${_rand.nextInt(1 << 30)}';
        _txns[id] = t;
        await t.started.future;
        t.onIdle = () => _txns.remove(id)?.finish(false);
        return id;
      case 'commit':
      case 'rollback':
        final t = _txns.remove(body['txn']);
        if (t == null) throw StateError('transaction expired');
        await t.finish(op == 'commit');
        return null;
      case 'zatcaSign':
        final s = await Db.sale(body['sale'] as int);
        if (s == null) return false;
        return Zatca.sign(s, type: body['type'] as String? ?? '388');
      case 'zatcaSend':
        return Zatca.send(body['doc'] as int);
      case 'print':
        // A waiter's phone prints on this PC's printers: the till and the kitchen.
        final s = await Db.sale(body['sale'] as int);
        if (s == null) return false;
        if (body['what'] == 'round') {
          final items = [for (final m in (body['items'] as List)) SaleItem.fromMap(decodeRow(m as Map))];
          await printRound(s, items, cancel: body['cancel'] == true);
        } else {
          await printReceipt(s, direct: true);
        }
        return true;
    }
    final txn = body['txn'] as String?;
    if (txn != null) {
      final t = _txns[txn];
      if (t == null) throw StateError('transaction expired');
      return t.run((e) => _op(e, op, body));
    }
    final r = await _op(await Db.db, op, body);
    // Others' changes: let this PC's open screens refresh.
    if (op != 'query' && op != 'rawQuery') _changed();
    return r;
  }

  static void _changed() {
    Db.ordersChanged.value++;
  }

  static Future<Object?> _op(DatabaseExecutor e, String op, Map<String, dynamic> b) async {
    List<Object?>? args(String k) => decodeList((b[k] as List?)?.cast<Object?>());
    List<Map<String, Object?>> rows(List<Map<String, Object?>> r) => [for (final m in r) encodeRow(m)];
    ConflictAlgorithm? conflict() =>
        ConflictAlgorithm.values.where((c) => c.name == b['conflict']).firstOrNull;
    switch (op) {
      case 'query':
        return rows(await e.query(b['table'] as String,
            distinct: b['distinct'] as bool?,
            columns: (b['columns'] as List?)?.cast<String>(),
            where: b['where'] as String?,
            whereArgs: args('whereArgs'),
            groupBy: b['groupBy'] as String?,
            having: b['having'] as String?,
            orderBy: b['orderBy'] as String?,
            limit: b['limit'] as int?,
            offset: b['offset'] as int?));
      case 'rawQuery':
        return rows(await e.rawQuery(b['sql'] as String, args('args')));
      case 'insert':
        return e.insert(b['table'] as String, decodeRow(b['values'] as Map), conflictAlgorithm: conflict());
      case 'rawInsert':
        return e.rawInsert(b['sql'] as String, args('args'));
      case 'update':
        return e.update(b['table'] as String, decodeRow(b['values'] as Map),
            where: b['where'] as String?, whereArgs: args('whereArgs'), conflictAlgorithm: conflict());
      case 'rawUpdate':
        return e.rawUpdate(b['sql'] as String, args('args'));
      case 'delete':
        return e.delete(b['table'] as String, where: b['where'] as String?, whereArgs: args('whereArgs'));
      case 'rawDelete':
        return e.rawDelete(b['sql'] as String, args('args'));
      case 'execute':
        await e.execute(b['sql'] as String, args('args'));
        return null;
    }
    throw UnsupportedError('unknown operation $op');
  }
}

/// A transaction opened by a device: its operations run one after another
/// inside one sqflite transaction until the device commits or rolls back.
class _Txn {
  _Txn(Database db) {
    _done = db.transaction((t) async {
      started.complete();
      _touch();
      await for (final job in _jobs.stream) {
        if (job == null) break;
        await job(t);
      }
      if (!_commit) throw _Rollback();
    }).catchError((Object e) {
      if (e is! _Rollback) debugPrint('transaction: $e');
    });
  }

  final started = Completer<void>();
  final _jobs = StreamController<Future<void> Function(Transaction)?>();
  late final Future<void> _done;
  bool _commit = false;
  bool _closed = false;
  Timer? _idle;
  void Function()? onIdle;

  void _touch() {
    _idle?.cancel();
    _idle = Timer(const Duration(seconds: 30), () => onIdle?.call());
  }

  Future<Object?> run(Future<Object?> Function(Transaction t) f) {
    if (_closed) throw StateError('transaction closed');
    _touch();
    final c = Completer<Object?>();
    _jobs.add((t) async {
      try {
        c.complete(await f(t));
      } catch (e) {
        c.completeError(e);
      }
    });
    return c.future;
  }

  Future<void> finish(bool commit) async {
    if (_closed) return _done;
    _closed = true;
    _idle?.cancel();
    _commit = commit;
    _jobs.add(null);
    await _jobs.close();
    await _done;
    if (commit) Db.ordersChanged.value++;
  }
}

class _Rollback implements Exception {}
