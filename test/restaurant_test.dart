import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:restaurant_manager/app_state.dart';
import 'package:restaurant_manager/db.dart';
import 'package:restaurant_manager/models.dart';
import 'package:restaurant_manager/print_docs.dart';
import 'package:restaurant_manager/restaurant.dart';
import 'package:restaurant_manager/samples.dart';
import 'package:restaurant_manager/screens/sell.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// An order's life on a real SQLite file: a table seated and served in
/// rounds, the kitchen, paying and splitting the bill, takeaway and delivery,
/// prepaid credit, guests' QR lines, voiding, and the cart's sums.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Party huda;
  late List<Product> menu;
  late List<DiningTable> tables;

  setUpAll(() async {
    await initializeDateFormatting();
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final dir = Directory.systemTemp.createTempSync('restaurant');
    Db.overridePath = '${dir.path}/restaurant.db';
    await app.load();
    await app.set('lang', 'en');
    await app.set('sound', '0');
    await addSampleMenu();
    menu = await Db.products();
    tables = await Db.tables();
    huda = Party(kind: 'C', name: 'Huda', phone: '0551234567', address: 'Al Malqa');
    await Db.saveParty(huda);
  });

  Future<Party> customer() async => (await Db.party(huda.id!))!;
  Product dish(String name) => menu.firstWhere((p) => p.name == name);

  SaleItem line(String name, {double qty = 1, String? note}) {
    final p = dish(name);
    return SaleItem(productId: p.id, name: p.name, qty: qty, price: p.price, cost: p.cost, station: p.station, note: note);
  }

  Sale order({String type = 'dine_in', DiningTable? table, int? party, List<SaleItem>? items, double servicePct = 0}) => Sale(
        date: DateTime.now(),
        subtotal: 0,
        total: 0,
        paid: 0,
        type: type,
        tableId: table?.id,
        guests: table == null ? 0 : 2,
        partyId: party,
        servicePct: servicePct,
        items: items ?? [line('Hummus'), line('Mixed grill', note: 'no onions'), line('Water', qty: 2)],
      );

  test('the sample menu has dishes, drinks made at the counter, bottles and tables', () async {
    expect(menu.length, greaterThan(20));
    expect(menu.where((p) => p.station == 'counter'), isNotEmpty);
    expect(menu.where((p) => p.station == 'none').every((p) => p.trackStock), isTrue);
    expect(tables.length, 12);
    expect(tables.map((t) => t.key).toSet().length, 12, reason: 'every table has its own QR key');
    expect(await Db.categories(), contains('Grills'));
  });

  test('a table: seated, two rounds to the kitchen, paid and closed', () async {
    final t = tables.first;
    final id = await Db.createOrder(order(table: t, servicePct: 10));
    var s = (await Db.sale(id))!;
    expect(s.items.every((i) => i.kitchen == 'held'), isTrue);
    expect(s.subtotal, 14 + 79 + 6);
    expect(s.service, 9.9);
    expect(s.total, 108.9);
    expect(s.key.length, 12);
    expect((await Db.tableOrder(t.id!))?.id, id);
    expect((await Db.tableStates()).first.state, 'seated');

    // Round 1: the water needs no cooking and is served at once.
    final sent = await Db.sendToKitchen(id);
    expect(sent.length, 3);
    s = (await Db.sale(id))!;
    expect(s.items.where((i) => i.kitchen == 'new').length, 2);
    expect(s.items.firstWhere((i) => i.name == 'Water').kitchen, 'served');
    expect(s.items.every((i) => i.round == 1), isTrue);
    expect((await Db.tableStates()).first.state, 'cooking');
    final k = await Db.kitchenOrders(station: 'kitchen');
    expect(k.single.id, id);
    expect(k.single.items.length, 2);

    // The kitchen cooks and plates; the waiter serves.
    final ids = [for (final i in s.items) if (i.inKitchen) i.id!];
    await Db.setKitchen(ids, 'cooking');
    await Db.setKitchen(ids, 'ready');
    expect((await Db.tableStates()).first.state, 'ready');
    await Db.setKitchen(ids, 'served');
    expect(await Db.kitchenOrders(), isEmpty);

    // Round 2: dessert, made at the counter.
    await Db.addItems(id, [line('Kunafa', qty: 2)]);
    final r2 = await Db.sendToKitchen(id);
    expect(r2.single.round, 2);
    expect(r2.single.station, 'counter');
    expect((await Db.kitchenOrders(station: 'counter')).single.items.single.name, 'Kunafa');
    expect(await Db.kitchenOrders(station: 'kitchen'), isEmpty);
    s = (await Db.sale(id))!;
    expect(s.subtotal, 99 + 50);

    // The guests ask for the bill from their phone, then split it in two.
    await Db.setCalls(id, bill: true);
    expect((await Db.tableStates()).first.state, 'bill');
    final half = r2v(s.total / 2);
    expect(await Db.payOrder(id, half, 'card'), isFalse);
    expect((await Db.sale(id))!.billed, isFalse);
    expect(await Db.payOrder(id, 1000, 'cash'), isTrue, reason: 'the rest, never more than is due');
    s = (await Db.sale(id))!;
    expect(s.billed, isTrue);
    expect(s.settled, isTrue);
    expect(s.billRequested, isFalse);
    expect(s.editable, isFalse);
    expect(() => Db.addItems(id, [line('Hummus')]), throwsStateError);
    await Db.setOrderStatus(id, 'done');
    expect(await Db.tableOrder(t.id!), isNull, reason: 'the table is free again');
    expect(await Db.collected(DateTime(2000), DateTime(2100)), greaterThanOrEqualTo(s.total - 0.01));
  });

  test('stock goes down with bottles sold, and back when a line is taken off', () async {
    final water = dish('Water');
    final before = (await Db.product(water.id!))!.stock;
    final id = await Db.createOrder(order(table: tables[1], items: [line('Water', qty: 3)]));
    expect((await Db.product(water.id!))!.stock, before - 3);
    final it = (await Db.sale(id))!.items.single;
    await Db.updateItem(it..qty = 1);
    expect((await Db.product(water.id!))!.stock, before - 1);
    expect((await Db.removeItem(it.id!))?.name, 'Water');
    expect((await Db.product(water.id!))!.stock, before);
    await Db.voidSale(id);
  });

  test('a takeaway is ready when its food is, then handed over', () async {
    final id = await Db.createOrder(order(type: 'takeaway', items: [line('Beef burger'), line('Soft drink')]));
    await Db.sendToKitchen(id);
    var s = (await Db.sale(id))!;
    expect(s.status, 'open');
    expect(s.nextStatus, 'ready');
    await Db.setKitchen([for (final i in s.items) if (i.inKitchen) i.id!], 'ready');
    s = (await Db.sale(id))!;
    expect(s.status, 'ready', reason: 'all its food is ready');
    expect(s.readyAt, isNotNull);
    expect(s.nextStatus, 'done');
    // More food: it is not ready any more.
    await Db.addItems(id, [line('French fries')]);
    expect((await Db.sale(id))!.status, 'open');
    await Db.voidSale(id);
  });

  test('a delivery goes out with the driver and is paid on arrival', () async {
    final driver = Staff(name: 'Sami', role: 'driver');
    await Db.saveStaff(driver);
    final s0 = order(type: 'delivery', party: huda.id, items: [line('Chicken kabsa', qty: 2), SaleItem(name: 'Delivery charge', qty: 1, price: 10, cost: 0)]);
    s0
      ..address = 'Al Malqa'
      ..driverId = driver.id;
    final id = await Db.createOrder(s0);
    await Db.sendToKitchen(id);
    var s = (await Db.sale(id))!;
    expect(s.driverName, 'Sami');
    expect(s.total, 80);
    await Db.setKitchen([for (final i in s.items) if (i.inKitchen) i.id!], 'ready');
    expect((await Db.sale(id))!.nextStatus, 'out');
    await Db.setOrderStatus(id, 'out');
    expect((await Db.board()).out, greaterThanOrEqualTo(1));
    expect(await Db.payOrder(id, 80, 'cash'), isTrue);
    await Db.setOrderStatus(id, 'done');
    s = (await Db.sale(id))!;
    expect(s.doneAt, isNotNull);
    expect(s.open, isFalse);
    expect((await customer()).balance, 0, reason: 'paid in full, nothing on account');
  });

  test('on account, prepaid credit, and voiding put balances back', () async {
    final a = await Db.createOrder(order(type: 'takeaway', party: huda.id, items: [line('Lamb mandi')]));
    expect(await Db.billOnAccount(a), isTrue);
    expect((await customer()).balance, 65);
    expect((await Db.sale(a))!.method, 'credit');
    await Db.voidSale(a);
    expect((await customer()).balance, 0);

    await Db.topUp(huda.id!, 100, 20);
    expect((await customer()).credit, 120);
    final b = await Db.createOrder(order(type: 'takeaway', party: huda.id, items: [line('Shish tawook')]));
    expect(await Db.payOrder(b, 39, 'wallet'), isTrue);
    expect((await customer()).credit, 81);
    await Db.voidSale(b);
    expect((await customer()).credit, 120, reason: 'the credit comes back');
    final ledger = await Db.partyLedger(await customer());
    expect(ledger.where((r) => r['type'] == 'topup').length, 1);
  });

  test('a percent discount follows the bill as rounds are added', () async {
    final id = await Db.createOrder(order(table: tables[2], items: [line('Lamb kebab')]));
    await Db.setDiscount(id, 10, pct: true);
    expect((await Db.sale(id))!.discount, 4.5);
    await Db.addItems(id, [line('Lamb kebab')]);
    final s = (await Db.sale(id))!;
    expect(s.discount, 9);
    expect(s.total, 81);
    await Db.setDiscount(id, 5);
    expect((await Db.sale(id))!.discount, 5);
    await Db.voidSale(id);
  });

  test('a guest\'s QR lines wait for staff, then go to the kitchen', () async {
    final t = tables[3];
    final id = await Db.createOrder(Sale(
        date: DateTime.now(),
        subtotal: 0,
        total: 0,
        paid: 0,
        tableId: t.id,
        status: 'pending',
        source: 'qr',
        items: [line('Fattoush')..kitchen = 'pending']));
    expect((await Db.board()).pending, greaterThanOrEqualTo(1));
    expect((await Db.tableStates()).firstWhere((x) => x.table.id == t.id).pending, 1);
    expect(await Db.kitchenOrders(), isNot(contains(predicate<Sale>((s) => s.id == id))));
    final sent = await Db.acceptOrder(id);
    expect(sent.single.kitchen, 'new');
    expect((await Db.sale(id))!.status, 'open');
    expect(await Db.moveTable(id, tables[4].id!), isTrue);
    expect((await Db.sale(id))!.tableName, tables[4].name);
    await Db.voidSale(id);
  });

  test('the board and finding orders', () async {
    final id = await Db.createOrder(order(table: tables[5], party: huda.id));
    final b = await Db.board();
    expect(b.busyTables, greaterThanOrEqualTo(1));
    expect(b.tables, 12);
    expect((await Db.orders(q: '0551234567')).any((s) => s.id == id), isTrue);
    expect((await Db.orders(q: tables[5].name)).single.id, id);
    expect((await Db.orderByCode('ORD$id'))?.id, id);
    expect((await Db.orderByCode(ticketOf(id)))?.id, id);
    expect((await Db.orderByKey((await Db.sale(id))!.key))?.id, id);
    expect(await Db.orderByCode('nothing'), isNull);
    expect(await Db.deleteTable(tables[5].id!), isFalse, reason: 'it has guests');
    await Db.voidSale(id);
  });

  test('a customer is found by phone, whatever its format', () async {
    expect((await Db.customerByPhone('+966 55 123 4567'))?.id, huda.id);
    expect(await Db.customerByPhone('+966 55 123 4567', except: huda.id), isNull);
  });

  test('the cart: merging, delivery charge, service and tax', () async {
    await app.set('tax_mode', 'exclusive');
    await app.set('tax_rate', '15');
    final c = Cart()..type = 'delivery';
    final burger = Product(id: 1, name: 'Burger', price: 30);
    c.add(burger, qty: 2);
    c.add(burger);
    c.add(Product(id: 2, name: 'Water', price: 3, station: 'none'));
    expect(c.lines.length, 2, reason: 'the same dish merges');
    expect(c.count, 4);
    c.deliveryFee = 10;
    expect(c.itemsTotal, 93);
    expect(c.total, r2((93 + 10) * 1.15));
    final items = c.items();
    expect(items.last.name, 'Delivery charge');
    expect(items.first.station, 'kitchen');
    c.type = 'dine_in';
    expect(c.items().length, 2, reason: 'no delivery charge at a table');
    await app.set('tax_mode', 'none');
  });

  test('order places and messages read well', () async {
    final s = Sale(date: DateTime.now(), subtotal: 50, total: 50, paid: 0, tableName: 'Table 4', guests: 3, id: 7, key: 'abcdefghjkmn');
    expect(orderPlace(s), 'Table 4 · 3 guests');
    final t = Sale(date: DateTime.now(), subtotal: 50, total: 50, paid: 20, type: 'takeaway', guestName: 'Sara', id: 8, partyName: 'Sara');
    expect(orderPlace(t), 'Takeaway · Sara');
    final m = orderMessage(t);
    expect(m, contains('0008'));
    expect(m, contains('Sara'));
    expect(m, isNot(contains('{')));
  });

  test('the customer statement builds', () async {
    final pdf = await statementPdf(await customer());
    expect(String.fromCharCodes(pdf.sublist(0, 5)), '%PDF-');
  });
}

double r2v(double v) => (v * 100).roundToDouble() / 100;
