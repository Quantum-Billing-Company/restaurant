import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:restaurant_manager/app_state.dart';
import 'package:restaurant_manager/db.dart';
import 'package:restaurant_manager/models.dart';
import 'package:restaurant_manager/server/protocol.dart';
import 'package:restaurant_manager/server/remote_db.dart';
import 'package:restaurant_manager/server/shop_server.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// The restaurant server on this machine, a device using its database over
/// HTTP exactly as a waiter's phone on the restaurant's Wi-Fi does, and a
/// guest's phone ordering from the QR menu.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late RemoteDatabase remote;
  late String url;

  setUpAll(() async {
    // flutter_test answers every HTTP request with 400; this test talks to a real server.
    HttpOverrides.global = null;
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final dir = Directory.systemTemp.createTempSync('server');
    Db.overridePath = '${dir.path}/shop.db';
    await app.load();
    await app.set('store_name', 'Clean & Fresh');
    await ShopServer.start(port: 0);
    url = 'http://127.0.0.1:${ShopServer.port}';
    remote = RemoteDatabase(url, await ShopServer.code());
  });

  tearDownAll(() async {
    await remote.close();
    await ShopServer.stop();
  });

  test('ping answers with the restaurant name, and a wrong code is refused', () async {
    final m = await remote.client.ping();
    expect(m['store'], 'Clean & Fresh');
    final bad = ServerClient(url, 'WRONG');
    await expectLater(() => bad.call('rawQuery', {'sql': 'SELECT 1'}), throwsA(isA<ServerException>()));
    await expectLater(() => bad.ping(), throwsA(isA<ServerException>()));
    bad.close();
  });

  test('inserts, queries, updates and deletes go to the server\'s file', () async {
    final id = await remote.insert('parties', Party(kind: 'C', name: 'Huda', phone: '0551234567').toMap());
    final local = await Db.party(id);
    expect(local?.name, 'Huda', reason: 'the PC sees what the till wrote');
    final rows = await remote.query('parties', where: 'id=?', whereArgs: [id]);
    expect(rows.single['phone'], '0551234567');
    expect(await remote.update('parties', {'balance': 12.5}, where: 'id=?', whereArgs: [id]), 1);
    final raw = await remote.rawQuery('SELECT balance FROM parties WHERE id=?', [id]);
    expect(raw.single['balance'], 12.5);
    expect(await remote.rawUpdate('UPDATE parties SET balance=balance+? WHERE id=?', [1, id]), 1);
    expect((await Db.party(id))!.balance, 13.5);
    expect(await remote.delete('parties', where: 'id=?', whereArgs: [id]), 1);
    expect(await Db.party(id), isNull);
  });

  test('a transaction commits as one, and an error rolls it all back', () async {
    final id = await remote.transaction((t) async {
      final a = await t.insert('expenses', Expense(date: DateTime.now(), amount: 10, category: 'Rent').toMap()..remove('id'));
      await t.insert('expenses', Expense(date: DateTime.now(), amount: 5, category: 'Water').toMap()..remove('id'));
      return a;
    });
    expect((await Db.expenses(DateTime(2000), DateTime(2100))).where((e) => e.id! >= id).length, 2);
    final before = (await Db.expenses(DateTime(2000), DateTime(2100))).length;
    await expectLater(
      remote.transaction((t) async {
        await t.insert('expenses', Expense(date: DateTime.now(), amount: 99).toMap()..remove('id'));
        throw StateError('cashier pressed cancel');
      }),
      throwsStateError,
    );
    expect((await Db.expenses(DateTime(2000), DateTime(2100))).length, before);
  });

  test('a whole order saved through the server keeps balances right', () async {
    final pid = await Db.saveParty(Party(kind: 'C', name: 'Omar'));
    // The same code path the app uses, on the remote database.
    final id = await remote.transaction((t) async {
      final id = await t.insert(
          'sales', Sale(date: DateTime.now(), partyId: pid, subtotal: 20, total: 20, paid: 5, type: 'takeaway').toMap()..remove('id'));
      await t.insert('sale_items', {...SaleItem(name: 'Kebab', qty: 2, price: 10, cost: 0, station: 'kitchen', note: 'no onions').toMap(), 'sale_id': id});
      await t.rawUpdate('UPDATE parties SET balance=balance+? WHERE id=?', [15, pid]);
      return id;
    });
    final s = await Db.sale(id);
    expect(s?.items.single.note, 'no onions');
    expect(s?.type, 'takeaway');
    expect((await Db.party(pid))!.balance, 15);
  });

  group('the guests\' QR menu', () {
    late DiningTable table;
    late Product kebab;

    setUpAll(() async {
      await app.set('lang', 'en');
      await app.set('qr_menu', '1');
      kebab = Product(name: 'Kebab', category: 'Grills', price: 45, description: 'With rice', station: 'kitchen');
      await Db.saveProduct(kebab);
      await Db.saveProduct(Product(name: 'Hidden dish', category: 'Grills', price: 10, onlineMenu: false));
      await Db.saveProduct(Product(name: 'Sold out dish', category: 'Grills', price: 10, available: false));
      table = DiningTable(name: 'Table 7');
      await Db.saveTable(table);
    });

    Future<(int, Map<String, dynamic>)> get(String path) async {
      final r = await http.get(Uri.parse('$url$path'));
      return (r.statusCode, r.headers['content-type']!.contains('json') ? jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic> : <String, dynamic>{'html': utf8.decode(r.bodyBytes)});
    }

    Future<(int, Map<String, dynamic>)> post(String path, Object body) async {
      final r = await http.post(Uri.parse('$url$path'), headers: {'content-type': 'application/json'}, body: jsonEncode(body));
      return (r.statusCode, jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>);
    }

    test('a table\'s QR code opens the menu page, with no pairing code', () async {
      final (code, page) = await get('/t/${table.key}');
      expect(code, 200);
      expect(page['html'], contains('Table 7'));
      expect(page['html'], contains('"mode":"table"'));
      expect((await get('/t/wrongkey123')).$1, 404);
      expect((await get('/m')).$1, 200, reason: 'takeaway menu at the counter');
    });

    test('the menu shows only what can be ordered online now', () async {
      final (code, m) = await get('/g/menu');
      expect(code, 200);
      final names = [for (final c in m['categories'] as List) for (final i in c['items'] as List) i['name']];
      expect(names, contains('Kebab'));
      expect(names, isNot(contains('Hidden dish')));
      expect(names, isNot(contains('Sold out dish')));
    });

    test('a guest orders for the table: prices come from the menu, and staff accept it', () async {
      final (code, r) = await post('/g/order', {
        'table': table.key,
        'name': 'Lina',
        'items': [
          {'id': kebab.id, 'qty': 2, 'note': 'well done', 'price': 0.01},
        ],
      });
      expect(code, 200, reason: '$r');
      final key = r['key'] as String;
      var s = (await Db.orderByKey(key))!;
      expect(s.status, 'pending');
      expect(s.source, 'qr');
      expect(s.tableId, table.id);
      expect(s.total, 90, reason: 'the phone\'s price is ignored');
      expect(s.items.single.kitchen, 'pending');
      expect(s.items.single.note, 'well done');

      // A second round from the same table joins the open order.
      final (_, r2) = await post('/g/order', {
        'table': table.key,
        'items': [
          {'id': kebab.id, 'qty': 1},
        ],
      });
      expect(r2['key'], key);
      expect((await Db.sale(s.id!))!.items.length, 2);

      // The guest's page shows the order and the bill, and can call the waiter.
      final (_, o) = await get('/g/order/$key');
      expect(o['ticket'], s.ticket);
      expect((o['lines'] as List).length, 2);
      expect(o['table'], table.key, reason: 'the guest can order more');
      final (_, called) = await post('/g/order/$key/call', {'what': 'bill'});
      expect(called['billRequested'], isTrue);
      expect((await Db.sale(s.id!))!.billRequested, isTrue);

      await Db.acceptOrder(s.id!);
      s = (await Db.sale(s.id!))!;
      expect(s.status, 'open');
      expect(s.items.every((i) => i.kitchen == 'new'), isTrue);
      expect((await get('/o/$key')).$1, 200);
    });

    test('bad orders are refused', () async {
      expect((await post('/g/order', {'table': table.key, 'items': []})).$1, 400);
      expect((await post('/g/order', {'table': 'nosuchtable1', 'items': [{'id': kebab.id, 'qty': 1}]})).$1, 400);
      expect((await post('/g/order', {'table': table.key, 'items': [{'id': kebab.id, 'qty': 500}]})).$1, 400);
      // A takeaway needs the guest's name and phone.
      expect((await post('/g/order', {'items': [{'id': kebab.id, 'qty': 1}]})).$1, 400);
      final (ok, r) = await post('/g/order', {'name': 'Sara', 'phone': '0551112222', 'items': [{'id': kebab.id, 'qty': 1}]});
      expect(ok, 200);
      expect((await Db.orderByKey(r['key'] as String))!.type, 'takeaway');
      expect((await get('/g/order/nosuchkey123')).$1, 404);
    });

    test('with the QR menu off, nothing is served', () async {
      await app.set('qr_menu', '0');
      expect((await get('/t/${table.key}')).$1, 404);
      await app.set('qr_menu', '1');
    });
  });

  test('blobs and nulls pass unchanged', () async {
    final v = decodeRow(encodeRow({'a': null, 'b': List<int>.generate(5, (i) => i), 'c': 1.5, 'd': 'x'}));
    expect(v['a'], isNull);
    expect(v['b'], [0, 1, 2, 3, 4]);
    expect(v['c'], 1.5);
  });

  test('pairing links and typed addresses', () {
    final link = pairingLink('192.168.1.20', 8787, 'ABCD2345');
    expect(parsePairing(link), ('http://192.168.1.20:8787', 'ABCD2345'));
    expect(parsePairing('https://example.com'), isNull);
    expect(normalizeServerUrl('192.168.1.20', 8787), 'http://192.168.1.20:8787');
    expect(normalizeServerUrl('192.168.1.20:9000', 8787), 'http://192.168.1.20:9000');
    expect(normalizeServerUrl('', 8787), '');
  });
}
