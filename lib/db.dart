import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import 'app_state.dart';
import 'device.dart';
import 'models.dart';
import 'server/remote_db.dart';

double r2(num v) => (v * 100).roundToDouble() / 100;

/// All data lives in one SQLite file: on this device, or on the restaurant's
/// PC when this device is connected to its server (see lib/server/).
class Db {
  Db._();
  static Database? _db;
  static const _name = 'quantum_restaurant.db';

  /// Set at start-up on Windows (lib/windows_data.dart) and in tests; null uses sqflite's folder.
  static String? overridePath;

  static Future<String> path() async => overridePath ?? p.join(await getDatabasesPath(), _name);

  static Future<Database> get db async => _db ??= await _open();

  /// True when the data is on another device's server.
  static bool get remote => Device.isClient;

  static Future<Database> _open() async {
    if (Device.isClient) return RemoteDatabase(Device.serverUrl, Device.serverToken);
    return openDatabase(await path(), version: 1, onCreate: (d, v) async {
      final b = d.batch();
      for (final sql in schema) {
        b.execute(sql);
      }
      await b.commit(noResult: true);
    });
  }

  /// The whole database, version 1.
  static const schema = [
    'CREATE TABLE settings(key TEXT PRIMARY KEY, value TEXT)',
    'CREATE TABLE categories(id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL UNIQUE)',
    // The menu, and supplies kept in stock.
    '''CREATE TABLE products(
        id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, barcode TEXT, category TEXT,
        price REAL NOT NULL DEFAULT 0, cost REAL NOT NULL DEFAULT 0, stock REAL NOT NULL DEFAULT 0,
        unit TEXT, low_stock REAL NOT NULL DEFAULT 0, track_stock INTEGER NOT NULL DEFAULT 0,
        description TEXT, station TEXT NOT NULL DEFAULT 'kitchen', available INTEGER NOT NULL DEFAULT 1,
        online INTEGER NOT NULL DEFAULT 1, active INTEGER NOT NULL DEFAULT 1)''',
    'CREATE INDEX idx_products_barcode ON products(barcode)',
    // The dining room. qr_key: the key in the table's QR code.
    '''CREATE TABLE dining_tables(
        id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, area TEXT, seats INTEGER NOT NULL DEFAULT 4,
        sort INTEGER NOT NULL DEFAULT 0, qr_key TEXT NOT NULL, active INTEGER NOT NULL DEFAULT 1)''',
    'CREATE INDEX idx_tables_key ON dining_tables(qr_key)',
    // Customers (C) and suppliers (S).
    '''CREATE TABLE parties(
        id INTEGER PRIMARY KEY AUTOINCREMENT, kind TEXT NOT NULL, name TEXT NOT NULL,
        phone TEXT, email TEXT, address TEXT, note TEXT, balance REAL NOT NULL DEFAULT 0,
        code TEXT, cr_no TEXT, vat_no TEXT, contact TEXT, discount_pct REAL NOT NULL DEFAULT 0)''',
    'CREATE INDEX idx_parties_kind ON parties(kind, name)',
    'CREATE INDEX idx_parties_phone ON parties(phone)',
    // Orders and their bills. billed: the bill is final (paid or on account).
    '''CREATE TABLE sales(
        id INTEGER PRIMARY KEY AUTOINCREMENT, date TEXT NOT NULL, party_id INTEGER,
        subtotal REAL NOT NULL, discount REAL NOT NULL DEFAULT 0, tax REAL NOT NULL DEFAULT 0,
        total REAL NOT NULL, paid REAL NOT NULL, method TEXT, note TEXT,
        voided INTEGER NOT NULL DEFAULT 0, service REAL NOT NULL DEFAULT 0, staff_id INTEGER,
        order_type TEXT NOT NULL DEFAULT 'dine_in', table_id INTEGER, guests INTEGER NOT NULL DEFAULT 0,
        status TEXT NOT NULL DEFAULT 'open', source TEXT NOT NULL DEFAULT 'pos', guest_name TEXT,
        address TEXT, delivery_fee REAL NOT NULL DEFAULT 0, driver_id INTEGER,
        discount_pct REAL NOT NULL DEFAULT 0, service_pct REAL NOT NULL DEFAULT 0,
        billed INTEGER NOT NULL DEFAULT 0, bill_requested INTEGER NOT NULL DEFAULT 0,
        waiter_called INTEGER NOT NULL DEFAULT 0, qr_key TEXT, ready_at TEXT, done_at TEXT)''',
    'CREATE INDEX idx_sales_date ON sales(date)',
    'CREATE INDEX idx_sales_status ON sales(status, order_type)',
    'CREATE INDEX idx_sales_table ON sales(table_id, status)',
    'CREATE INDEX idx_sales_party ON sales(party_id)',
    'CREATE INDEX idx_sales_key ON sales(qr_key)',
    // Order lines. kitchen: held, pending, new, cooking, ready or served.
    '''CREATE TABLE sale_items(
        id INTEGER PRIMARY KEY AUTOINCREMENT, sale_id INTEGER NOT NULL, product_id INTEGER,
        name TEXT NOT NULL, qty REAL NOT NULL, price REAL NOT NULL, cost REAL NOT NULL,
        note TEXT, staff_id INTEGER, commission_pct REAL NOT NULL DEFAULT 0,
        station TEXT NOT NULL DEFAULT 'none', kitchen TEXT NOT NULL DEFAULT 'held', sent_at TEXT,
        round INTEGER NOT NULL DEFAULT 0)''',
    'CREATE INDEX idx_items_sale ON sale_items(sale_id)',
    'CREATE INDEX idx_items_kitchen ON sale_items(kitchen)',
    // Signed ZATCA documents: the invoice (388) of a sale, and the credit
    // note (381) issued when a signed sale is voided.
    '''CREATE TABLE zatca_docs(
        id INTEGER PRIMARY KEY AUTOINCREMENT, sale_id INTEGER NOT NULL, type TEXT NOT NULL,
        uuid TEXT NOT NULL, icv INTEGER NOT NULL, hash TEXT NOT NULL, qr TEXT NOT NULL,
        xml TEXT NOT NULL, status TEXT NOT NULL DEFAULT 'pending', message TEXT, created TEXT NOT NULL)''',
    '''CREATE TABLE staff(
        id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, phone TEXT,
        commission REAL NOT NULL DEFAULT 0, active INTEGER NOT NULL DEFAULT 1,
        role TEXT NOT NULL DEFAULT 'waiter', salary REAL NOT NULL DEFAULT 0,
        days TEXT, hours_from TEXT, hours_to TEXT)''',
    // Table reservations and catering orders.
    '''CREATE TABLE appointments(
        id INTEGER PRIMARY KEY AUTOINCREMENT, start TEXT NOT NULL, minutes INTEGER NOT NULL DEFAULT 90,
        party_id INTEGER, name TEXT NOT NULL, phone TEXT, email TEXT, address TEXT, staff_id INTEGER,
        order_id INTEGER, status TEXT NOT NULL DEFAULT 'booked', note TEXT, reminded INTEGER NOT NULL DEFAULT 0,
        kind TEXT NOT NULL DEFAULT 'reservation', guests INTEGER NOT NULL DEFAULT 2, table_id INTEGER)''',
    'CREATE INDEX idx_appointments_start ON appointments(start)',
    '''CREATE TABLE purchases(
        id INTEGER PRIMARY KEY AUTOINCREMENT, date TEXT NOT NULL, party_id INTEGER,
        total REAL NOT NULL, paid REAL NOT NULL, note TEXT)''',
    '''CREATE TABLE purchase_items(
        id INTEGER PRIMARY KEY AUTOINCREMENT, purchase_id INTEGER NOT NULL, product_id INTEGER,
        name TEXT NOT NULL, qty REAL NOT NULL, cost REAL NOT NULL)''',
    '''CREATE TABLE expenses(
        id INTEGER PRIMARY KEY AUTOINCREMENT, date TEXT NOT NULL, category TEXT,
        amount REAL NOT NULL, note TEXT)''',
    // Money received from (or paid to) a party. sale_id: paid on that order
    // (party_id 0 for a guest without a customer file). kind: payment, or
    // topup / bonus for prepaid credit.
    '''CREATE TABLE payments(
        id INTEGER PRIMARY KEY AUTOINCREMENT, date TEXT NOT NULL, party_id INTEGER NOT NULL,
        amount REAL NOT NULL, note TEXT, sale_id INTEGER, method TEXT, kind TEXT NOT NULL DEFAULT 'payment')''',
  ];

  static Future<void> close() async {
    await _db?.close();
    _db = null;
  }

  /// Opens the database again, e.g. after connecting to a server.
  static Future<void> reopen() async {
    await close();
    await db;
  }

  /// Replaces the database with [file] (a backup). Returns false if it is not one.
  static Future<bool> restore(String file) async {
    try {
      final test = await openReadOnlyDatabase(file);
      final t = await test.rawQuery(
          "SELECT name FROM sqlite_master WHERE type='table' AND name IN ('sales','sale_items','products','parties')");
      final cols = await test.rawQuery('PRAGMA table_info(sales)');
      await test.close();
      if (t.length < 4 || !cols.any((c) => c['name'] == 'order_type')) return false;
    } catch (_) {
      return false;
    }
    await close();
    await File(file).copy(await path());
    return true;
  }

  // ---------- settings ----------
  static Future<Map<String, String>> settings() async {
    final rows = await (await db).query('settings');
    return {for (final r in rows) r['key'] as String: (r['value'] ?? '') as String};
  }

  static Future<void> setSetting(String key, String value) async {
    await (await db).insert('settings', {'key': key, 'value': value},
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  // ---------- categories ----------
  static Future<List<String>> categories() async {
    final rows = await (await db).query('categories', orderBy: 'id');
    return rows.map((r) => r['name'] as String).toList();
  }

  static Future<void> addCategory(String name) async {
    await (await db).insert('categories', {'name': name}, conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  static Future<void> deleteCategory(String name) async {
    await (await db).delete('categories', where: 'name=?', whereArgs: [name]);
  }

  // ---------- products ----------
  /// The menu. [supplies]: true for stock only; [available]: only what can be ordered now.
  static Future<List<Product>> products(
      {String q = '', String? category, bool lowOnly = false, bool? supplies, bool? available, bool online = false}) async {
    final where = <String>['active=1'];
    if (available == true) where.add('available=1 AND (track_stock=0 OR stock>0)');
    if (online) where.add('online=1');
    final args = <Object?>[];
    if (q.isNotEmpty) {
      where.add('(name LIKE ? OR barcode = ?)');
      args.addAll(['%$q%', q]);
    }
    if (category != null) {
      where.add('category=?');
      args.add(category);
    }
    if (supplies != null) where.add('track_stock=${supplies ? 1 : 0}');
    if (lowOnly) where.add('track_stock=1 AND stock<=low_stock');
    final rows = await (await db).query('products', where: where.join(' AND '), whereArgs: args, orderBy: 'category IS NULL, category, id');
    return rows.map(Product.fromMap).toList();
  }

  static Future<Product?> product(int id) async {
    final rows = await (await db).query('products', where: 'id=?', whereArgs: [id]);
    return rows.isEmpty ? null : Product.fromMap(rows.first);
  }

  /// Marks a dish sold out, or back on.
  static Future<void> setAvailable(int id, bool on) async {
    await (await db).update('products', {'available': on ? 1 : 0}, where: 'id=?', whereArgs: [id]);
    productsChanged.value++;
  }

  static Future<Product?> productByBarcode(String code) async {
    final rows = await (await db).query('products', where: 'barcode=? AND active=1', whereArgs: [code], limit: 1);
    return rows.isEmpty ? null : Product.fromMap(rows.first);
  }

  /// Ticks when products change outside the products screen.
  static final productsChanged = ValueNotifier<int>(0);

  static Future<void> saveProduct(Product pr) async {
    final d = await db;
    if (pr.id == null) {
      pr.id = await d.insert('products', pr.toMap());
    } else {
      await d.update('products', pr.toMap(), where: 'id=?', whereArgs: [pr.id]);
    }
    if ((pr.category ?? '').isNotEmpty) await addCategory(pr.category!);
  }

  /// Products are hidden, not deleted, so old orders keep their lines.
  static Future<void> deleteProduct(int id) async {
    await (await db).update('products', {'active': 0}, where: 'id=?', whereArgs: [id]);
  }

  static Future<void> adjustStock(int id, double delta) async {
    await (await db).rawUpdate('UPDATE products SET stock=stock+? WHERE id=?', [delta, id]);
  }

  // ---------- parties (customers, suppliers) ----------
  /// Customers are found by name, phone, customer number, CR or VAT number.
  static Future<List<Party>> parties(String kind, {String q = '', int limit = 500}) async {
    final rows = await (await db).rawQuery(
        'SELECT * FROM parties WHERE kind=?'
        '${q.isEmpty ? '' : ' AND (name LIKE ? OR phone LIKE ? OR code=? OR cr_no LIKE ? OR vat_no LIKE ?)'}'
        ' ORDER BY name LIMIT $limit',
        q.isEmpty ? [kind] : [kind, '%$q%', '%$q%', q, '$q%', '$q%']);
    return rows.map(Party.fromMap).toList();
  }

  static Future<Party?> party(int id) async {
    final rows = await (await db).query('parties', where: 'id=?', whereArgs: [id]);
    return rows.isEmpty ? null : Party.fromMap(rows.first);
  }

  /// A customer with this phone number (digits compared), if any.
  static Future<Party?> customerByPhone(String phone, {int? except}) async {
    final digits = phone.replaceAll(RegExp(r'\D'), '');
    if (digits.length < 6) return null;
    final tail = digits.substring(digits.length - 9 < 0 ? 0 : digits.length - 9);
    final rows = await (await db).query('parties',
        where: "kind='C' AND phone LIKE ? AND id<>?", whereArgs: ['%$tail', except ?? -1], limit: 1);
    return rows.isEmpty ? null : Party.fromMap(rows.first);
  }

  /// The next customer number: one more than the largest so far.
  static Future<String> nextClientNo() async {
    final r = (await (await db).rawQuery(
            "SELECT MAX(CAST(code AS INTEGER)) m FROM parties WHERE kind='C' AND code GLOB '[0-9]*'"))
        .first;
    return '${((r['m'] as num?)?.toInt() ?? 0) + 1}';
  }

  static Future<int> saveParty(Party pa) async {
    final d = await db;
    if (pa.isClient && (pa.code ?? '').trim().isEmpty) pa.code = await nextClientNo();
    final m = pa.toMap()..remove('balance');
    if (pa.id == null) return pa.id = await d.insert('parties', m);
    await d.update('parties', m, where: 'id=?', whereArgs: [pa.id]);
    return pa.id!;
  }

  /// Deletes a party with no balance and nothing recorded against it.
  static Future<bool> deleteParty(int id) async {
    final d = await db;
    final p = await party(id);
    if (p == null) return true;
    if (p.balance.abs() > 0.004) return false;
    for (final t in ['sales', 'purchases', 'payments']) {
      final n = await d.rawQuery('SELECT 1 FROM $t WHERE party_id=? LIMIT 1', [id]);
      if (n.isNotEmpty) return false;
    }
    await d.delete('parties', where: 'id=?', whereArgs: [id]);
    return true;
  }

  /// A payment on account. Positive balance = the customer owes us / we owe
  /// a supplier.
  static Future<void> addPayment(int partyId, double amount, String note, {String method = 'cash'}) async {
    final d = await db;
    await d.transaction((t) async {
      await t.insert('payments', {
        'date': DateTime.now().toIso8601String(),
        'party_id': partyId,
        'amount': amount,
        'note': note,
        'method': method,
      });
      await t.rawUpdate('UPDATE parties SET balance=balance-? WHERE id=?', [amount, partyId]);
    });
  }

  /// Prepaid credit: the customer pays [amount] and gets [bonus] on top
  /// (e.g. pay 100, get 120 to spend). Their balance goes down by both.
  static Future<void> topUp(int partyId, double amount, double bonus, {String method = 'cash'}) async {
    final d = await db;
    final now = DateTime.now().toIso8601String();
    await d.transaction((t) async {
      await t.insert('payments',
          {'date': now, 'party_id': partyId, 'amount': amount, 'note': '', 'method': method, 'kind': 'topup'});
      if (bonus > 0) {
        await t.insert('payments',
            {'date': now, 'party_id': partyId, 'amount': bonus, 'note': '', 'method': 'bonus', 'kind': 'bonus'});
      }
      await t.rawUpdate('UPDATE parties SET balance=balance-? WHERE id=?', [amount + bonus, partyId]);
    });
  }

  /// A customer's or supplier's documents and payments, newest first.
  static Future<List<Map<String, Object?>>> partyLedger(Party pa) async {
    final d = await db;
    final docs = pa.kind == 'C'
        ? await d.rawQuery(
            "SELECT 'sale' AS type, id, date, total AS amount, paid, method FROM sales WHERE party_id=? AND voided=0 AND billed=1",
            [pa.id])
        : await d.rawQuery(
            "SELECT 'purchase' AS type, id, date, total AS amount, paid FROM purchases WHERE party_id=?", [pa.id]);
    // Payments made when an order was collected are in that order's paid.
    final pays = await d.rawQuery(
        "SELECT kind AS type, id, date, amount, note, method FROM payments WHERE party_id=? AND sale_id IS NULL",
        [pa.id]);
    final all = [...docs, ...pays];
    all.sort((a, b) => (b['date'] as String).compareTo(a['date'] as String));
    return all;
  }

  // ---------- orders ----------
  static final _rand = Random.secure();

  /// A random key for a table's or an order's QR link.
  static String newKey([int length = 10]) {
    const chars = 'abcdefghjkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    return List.generate(length, (_) => chars[_rand.nextInt(chars.length)]).join();
  }

  /// Ticks when orders change outside the screen showing them.
  static final ordersChanged = ValueNotifier<int>(0);

  static const _saleSelect = 'SELECT s.*, p.name AS party_name, p.phone AS party_phone, st.name AS staff_name, '
      'dr.name AS driver_name, tb.name AS table_name '
      'FROM sales s LEFT JOIN parties p ON p.id=s.party_id LEFT JOIN staff st ON st.id=s.staff_id '
      'LEFT JOIN staff dr ON dr.id=s.driver_id LEFT JOIN dining_tables tb ON tb.id=s.table_id ';

  static const _itemSelect =
      'SELECT i.*, st.name AS staff_name FROM sale_items i LEFT JOIN staff st ON st.id=i.staff_id ';

  /// Opens a new order with its first items (held: not sent to the kitchen
  /// yet; send them with [sendToKitchen]). Returns its id.
  static Future<int> createOrder(Sale s) async {
    final d = await db;
    if (s.key.isEmpty) s.key = newKey(12);
    final id = await d.transaction((t) async {
      final id = await t.insert('sales', s.toMap()..remove('id'));
      for (final it in s.items) {
        await _insertItem(t, id, it);
      }
      await _recalc(t, id);
      return id;
    });
    s.id = id;
    ordersChanged.value++;
    return id;
  }

  static Future<void> _insertItem(DatabaseExecutor t, int saleId, SaleItem it) async {
    it.id = await t.insert('sale_items', {...it.toMap(), 'sale_id': saleId});
    if (it.productId != null) {
      await t.rawUpdate('UPDATE products SET stock=stock-? WHERE id=? AND track_stock=1', [it.qty, it.productId]);
    }
  }

  /// Adds [items] to open order [id] as they are (held, or pending for a
  /// guest's QR order). Refused once the bill is final.
  static Future<void> addItems(int id, List<SaleItem> items) async {
    final d = await db;
    await d.transaction((t) async {
      final r = await t.query('sales', columns: ['billed', 'voided', 'status'], where: 'id=?', whereArgs: [id]);
      if (r.isEmpty || r.first['billed'] == 1 || r.first['voided'] == 1 || r.first['status'] == 'done') {
        throw StateError('closed');
      }
      for (final it in items) {
        await _insertItem(t, id, it);
      }
      // New food: a takeaway that was ready isn't any more.
      if (items.any((i) => i.cooked)) {
        await t.rawUpdate("UPDATE sales SET status='open', ready_at=NULL WHERE id=? AND status='ready'", [id]);
      }
      await _recalc(t, id);
    });
    ordersChanged.value++;
  }

  /// Changes a line's quantity, price or note (held lines; a sent line's
  /// quantity can only go down, which the kitchen gets a ticket for).
  static Future<void> updateItem(SaleItem it) async {
    final d = await db;
    await d.transaction((t) async {
      final old = await t.query('sale_items', where: 'id=?', whereArgs: [it.id]);
      if (old.isEmpty) return;
      final was = SaleItem.fromMap(old.first);
      await t.update('sale_items', {'qty': it.qty, 'price': it.price, 'note': it.note?.trim().isEmpty ?? true ? null : it.note!.trim()},
          where: 'id=?', whereArgs: [it.id]);
      if (was.productId != null && was.qty != it.qty) {
        await t.rawUpdate(
            'UPDATE products SET stock=stock-? WHERE id=? AND track_stock=1', [it.qty - was.qty, was.productId]);
      }
      final sale = (await t.rawQuery('SELECT sale_id FROM sale_items WHERE id=?', [it.id])).first['sale_id'] as int;
      await _recalc(t, sale);
    });
    ordersChanged.value++;
  }

  /// Takes a line off the order and puts its stock back. Returns the line
  /// as it was (to print a cancel ticket when it had been sent).
  static Future<SaleItem?> removeItem(int itemId) async {
    final d = await db;
    final r = await d.transaction((t) async {
      final rows = await t.rawQuery('SELECT * FROM sale_items WHERE id=?', [itemId]);
      if (rows.isEmpty) return null;
      final it = SaleItem.fromMap(rows.first);
      final sale = rows.first['sale_id'] as int;
      final s = await t.query('sales', columns: ['billed'], where: 'id=?', whereArgs: [sale]);
      if (s.isNotEmpty && s.first['billed'] == 1) throw StateError('billed');
      await t.delete('sale_items', where: 'id=?', whereArgs: [itemId]);
      if (it.productId != null) {
        await t.rawUpdate('UPDATE products SET stock=stock+? WHERE id=? AND track_stock=1', [it.qty, it.productId]);
      }
      await _recalc(t, sale);
      await _checkReady(t, sale);
      return it;
    });
    ordersChanged.value++;
    return r;
  }

  /// Works out the bill of order [id] from its lines: the discount (a
  /// percent, or the fixed amount kept), the service charge and the tax.
  static Future<void> _recalc(DatabaseExecutor t, int id) async {
    final s = (await t.query('sales', where: 'id=?', whereArgs: [id])).first;
    final lines = await t.rawQuery('SELECT SUM(qty*price) t FROM sale_items WHERE sale_id=?', [id]);
    final subtotal = r2((lines.first['t'] as num?)?.toDouble() ?? 0);
    final pct = (s['discount_pct'] as num?)?.toDouble() ?? 0;
    final fixed = (s['discount'] as num?)?.toDouble() ?? 0;
    final cap = subtotal * app.maxDiscountPct / 100;
    final discount = r2((pct > 0 ? subtotal * pct / 100 : fixed).clamp(0, cap < 0 ? 0 : cap).toDouble());
    final servicePct = (s['service_pct'] as num?)?.toDouble() ?? 0;
    final service = r2((subtotal - discount).clamp(0, double.infinity) * servicePct / 100);
    final (tax, total) = app.applyTax((subtotal - discount).clamp(0, double.infinity).toDouble() + service);
    await t.update('sales', {'subtotal': subtotal, 'discount': discount, 'service': service, 'tax': tax, 'total': total},
        where: 'id=?', whereArgs: [id]);
  }

  /// Sets the order's discount: a percent, or an amount when [pct] is false.
  static Future<void> setDiscount(int id, double value, {bool pct = false}) async {
    final d = await db;
    await d.transaction((t) async {
      await t.update('sales', {'discount_pct': pct ? value : 0, 'discount': pct ? 0 : value},
          where: 'id=? AND billed=0', whereArgs: [id]);
      await _recalc(t, id);
    });
    ordersChanged.value++;
  }

  static Future<void> setServicePct(int id, double pct) async {
    final d = await db;
    await d.transaction((t) async {
      await t.update('sales', {'service_pct': pct}, where: 'id=? AND billed=0', whereArgs: [id]);
      await _recalc(t, id);
    });
    ordersChanged.value++;
  }

  /// Sends the order's held lines (and a guest's pending ones when
  /// [pending]) to the kitchen as a new round. Lines made nowhere (a bottle
  /// of water, a fee) are served at once. Returns the lines sent, for the
  /// kitchen and counter tickets.
  static Future<List<SaleItem>> sendToKitchen(int id, {bool pending = false}) async {
    final d = await db;
    final now = DateTime.now();
    final sent = await d.transaction((t) async {
      final states = pending ? "'held','pending'" : "'held'";
      final rows = await t.rawQuery('SELECT * FROM sale_items WHERE sale_id=? AND kitchen IN ($states) ORDER BY id', [id]);
      if (rows.isEmpty) return <SaleItem>[];
      final last = (await t.rawQuery('SELECT MAX(round) r FROM sale_items WHERE sale_id=?', [id])).first['r'] as int? ?? 0;
      final items = rows.map(SaleItem.fromMap).toList();
      for (final it in items) {
        it
          ..kitchen = it.cooked ? 'new' : 'served'
          ..sentAt = now
          ..round = last + 1;
        await t.update('sale_items', {'kitchen': it.kitchen, 'sent_at': now.toIso8601String(), 'round': it.round},
            where: 'id=?', whereArgs: [it.id]);
      }
      if (items.any((i) => i.cooked)) {
        await t.rawUpdate("UPDATE sales SET status='open', ready_at=NULL WHERE id=? AND status IN ('ready','pending')", [id]);
      } else {
        await t.rawUpdate("UPDATE sales SET status='open' WHERE id=? AND status='pending'", [id]);
        await _checkReady(t, id);
      }
      return items;
    });
    ordersChanged.value++;
    return sent;
  }

  /// A guest's QR order accepted: it opens and its lines go to the kitchen.
  static Future<List<SaleItem>> acceptOrder(int id) => sendToKitchen(id, pending: true);

  /// Moves lines on in the kitchen: cooking, ready or served (or back).
  static Future<void> setKitchen(List<int> itemIds, String state) async {
    if (itemIds.isEmpty) return;
    final d = await db;
    await d.transaction((t) async {
      final marks = List.filled(itemIds.length, '?').join(',');
      await t.rawUpdate('UPDATE sale_items SET kitchen=? WHERE id IN ($marks)', [state, ...itemIds]);
      final sales = await t.rawQuery('SELECT DISTINCT sale_id FROM sale_items WHERE id IN ($marks)', itemIds);
      for (final r in sales) {
        await _checkReady(t, r['sale_id'] as int);
      }
    });
    ordersChanged.value++;
  }

  /// A takeaway or delivery whose food is all ready is ready to leave.
  static Future<void> _checkReady(DatabaseExecutor t, int id) async {
    final s = await t.query('sales', columns: ['order_type', 'status'], where: 'id=?', whereArgs: [id]);
    if (s.isEmpty || s.first['order_type'] == 'dine_in' || s.first['status'] != 'open') return;
    final open = (await t.rawQuery(
            "SELECT COUNT(*) c FROM sale_items WHERE sale_id=? AND kitchen IN ('held','pending','new','cooking')", [id]))
        .first['c'] as int? ?? 0;
    final any = (await t.rawQuery('SELECT COUNT(*) c FROM sale_items WHERE sale_id=?', [id])).first['c'] as int? ?? 0;
    if (open == 0 && any > 0) {
      await t.update('sales', {'status': 'ready', 'ready_at': DateTime.now().toIso8601String()},
          where: 'id=?', whereArgs: [id]);
    }
  }

  /// Takes a payment on order [id]. Paid in full, the bill becomes final
  /// (returns true: sign it for ZATCA). Paid from prepaid credit ([method]
  /// wallet), the customer's credit goes down by the amount.
  static Future<bool> payOrder(int id, double amount, String method) async {
    final s = await sale(id);
    if (s == null || s.voided || amount <= 0) return false;
    final pay = r2(amount > s.due ? s.due : amount);
    if (pay <= 0) return false;
    final full = pay >= s.due - 0.004;
    final d = await db;
    await d.transaction((t) async {
      await t.rawUpdate('UPDATE sales SET paid=paid+?, method=? WHERE id=?', [pay, method, id]);
      await t.insert('payments', {
        'date': DateTime.now().toIso8601String(),
        'party_id': s.partyId ?? 0,
        'amount': pay,
        'note': '#${s.ticket}',
        'sale_id': id,
        'method': method,
      });
      if (s.partyId != null && method == 'wallet') {
        await t.rawUpdate('UPDATE parties SET balance=balance+? WHERE id=?', [pay, s.partyId]);
      }
      if (full) {
        await t.update('sales', {'billed': 1, 'bill_requested': 0}, where: 'id=?', whereArgs: [id]);
      }
    });
    ordersChanged.value++;
    return full;
  }

  /// Puts what is still due on the customer's account (a company, a
  /// regular) and makes the bill final. Returns false without a customer.
  static Future<bool> billOnAccount(int id) async {
    final s = await sale(id);
    if (s == null || s.voided || s.partyId == null || s.billed) return false;
    final d = await db;
    await d.transaction((t) async {
      await t.update('sales', {'billed': 1, 'method': s.paid > 0 ? s.method : 'credit', 'bill_requested': 0},
          where: 'id=?', whereArgs: [id]);
      if (s.due > 0.004) await t.rawUpdate('UPDATE parties SET balance=balance+? WHERE id=?', [r2(s.due), s.partyId]);
    });
    ordersChanged.value++;
    return true;
  }

  /// The order's effect on its customer's balance: what was put on account
  /// and what was paid from prepaid credit.
  static Future<double> _currentEffect(Sale s) async {
    final rows = await (await db)
        .rawQuery("SELECT SUM(amount) a FROM payments WHERE sale_id=? AND method='wallet'", [s.id]);
    final fromWallet = (rows.first['a'] as num?)?.toDouble() ?? 0;
    return r2((s.billed ? s.due : 0) + fromWallet);
  }

  /// Voids an order: its stock goes back and its effect on the customer's
  /// balance is reversed.
  static Future<void> voidSale(int id) async {
    final d = await db;
    final s = await sale(id);
    if (s == null || s.voided) return;
    final effect = await _currentEffect(s);
    await d.transaction((t) async {
      await t.update('sales', {'voided': 1, 'status': 'done', 'done_at': DateTime.now().toIso8601String()},
          where: 'id=?', whereArgs: [id]);
      for (final it in s.items) {
        if (it.productId != null) {
          await t.rawUpdate('UPDATE products SET stock=stock+? WHERE id=? AND track_stock=1', [it.qty, it.productId]);
        }
      }
      if (s.partyId != null && effect != 0) {
        await t.rawUpdate('UPDATE parties SET balance=balance-? WHERE id=?', [effect, s.partyId]);
      }
    });
    ordersChanged.value++;
  }

  /// Moves order [id] to [status] (see [Sale.statuses]), stamping when it
  /// was ready and done. A finished order frees its table.
  static Future<void> setOrderStatus(int id, String status) async {
    final now = DateTime.now().toIso8601String();
    await (await db).update(
        'sales',
        {
          'status': status,
          if (status == 'ready') 'ready_at': now,
          if (status == 'done') ...{'done_at': now, 'bill_requested': 0, 'waiter_called': 0},
          if (status == 'open') 'done_at': null,
        },
        where: 'id=?',
        whereArgs: [id]);
    ordersChanged.value++;
  }

  /// Sets any of the order's other fields: the customer, the driver, the
  /// guests, the address, the note.
  static Future<void> setOrder(int id, Map<String, Object?> values) async {
    await (await db).update('sales', values, where: 'id=?', whereArgs: [id]);
    ordersChanged.value++;
  }

  /// Moves a dine-in order to another table. False when that table has guests.
  static Future<bool> moveTable(int id, int tableId) async {
    final busy = await (await db).rawQuery(
        "SELECT 1 FROM sales WHERE table_id=? AND voided=0 AND status<>'done' AND order_type='dine_in' AND id<>? LIMIT 1",
        [tableId, id]);
    if (busy.isNotEmpty) return false;
    await setOrder(id, {'table_id': tableId});
    return true;
  }

  /// A guest asked for the bill or for a waiter from their phone (or staff answered).
  static Future<void> setCalls(int id, {bool? bill, bool? waiter}) =>
      setOrder(id, {if (bill != null) 'bill_requested': bill ? 1 : 0, if (waiter != null) 'waiter_called': waiter ? 1 : 0});

  static Future<Sale?> sale(int id) async {
    final d = await db;
    final rows = await d.rawQuery('${_saleSelect}WHERE s.id=?', [id]);
    if (rows.isEmpty) return null;
    final items = await d.rawQuery('${_itemSelect}WHERE i.sale_id=? ORDER BY i.round=0, i.round, i.id', [id]);
    return Sale.fromMap(rows.first, items.map(SaleItem.fromMap).toList());
  }

  /// The order a guest's link points to.
  static Future<Sale?> orderByKey(String key) async {
    if (key.length < 8) return null;
    final rows = await (await db).query('sales', columns: ['id'], where: 'qr_key=?', whereArgs: [key], limit: 1);
    return rows.isEmpty ? null : sale(rows.first['id'] as int);
  }

  /// Final bills in [from]..[to]: the invoices.
  static Future<List<Sale>> sales(DateTime from, DateTime to, {int? partyId}) async {
    final rows = await (await db).rawQuery(
        '${_saleSelect}WHERE s.billed=1 AND s.date>=? AND s.date<?${partyId == null ? '' : ' AND s.party_id=$partyId'}'
        ' ORDER BY s.date DESC',
        [from.toIso8601String(), to.toIso8601String()]);
    return rows.map((r) => Sale.fromMap(r, const [])).toList();
  }

  /// Orders on the boards: [statuses] (all open ones when null) of [type]
  /// (any when null), found by number, customer, phone or table.
  static Future<List<Sale>> orders(
      {List<String>? statuses, String? type, String q = '', int? partyId, int limit = 300, bool items = false}) async {
    final where = <String>['s.voided=0'];
    final args = <Object?>[];
    if (statuses != null) {
      where.add('s.status IN (${List.filled(statuses.length, '?').join(',')})');
      args.addAll(statuses);
    } else {
      where.add("s.status<>'done'");
    }
    if (type != null) {
      where.add('s.order_type=?');
      args.add(type);
    }
    if (partyId != null) {
      where.add('s.party_id=?');
      args.add(partyId);
    }
    if (q.isNotEmpty) {
      final n = int.tryParse(q.replaceAll(RegExp(r'^[#A-Za-z]+'), ''));
      where.add('(s.id=? OR p.name LIKE ? OR p.phone LIKE ? OR s.guest_name LIKE ? OR tb.name=?)');
      args.addAll([n ?? -1, '%$q%', '%$q%', '%$q%', q]);
    }
    final done = statuses != null && statuses.contains('done');
    final d = await db;
    final rows = await d.rawQuery(
        '${_saleSelect}WHERE ${where.join(' AND ')} '
        "ORDER BY ${done ? 'COALESCE(s.done_at, s.date) DESC' : "CASE s.status WHEN 'pending' THEN 0 WHEN 'ready' THEN 1 ELSE 2 END, s.date"}"
        ' LIMIT $limit',
        args);
    final list = <Sale>[];
    for (final r in rows) {
      final lines = items
          ? (await d.rawQuery('${_itemSelect}WHERE i.sale_id=? ORDER BY i.round=0, i.round, i.id', [r['id']]))
              .map(SaleItem.fromMap)
              .toList()
          : const <SaleItem>[];
      list.add(Sale.fromMap(r, lines));
    }
    return list;
  }

  /// The kitchen screen: open orders with lines sent and not served yet,
  /// oldest first, with only those lines. [station] keeps one station's lines.
  static Future<List<Sale>> kitchenOrders({String? station, bool withReady = true}) async {
    final d = await db;
    final states = withReady ? "'new','cooking','ready'" : "'new','cooking'";
    final rows = await d.rawQuery(
        '$_itemSelect JOIN sales s ON s.id=i.sale_id WHERE s.voided=0 AND s.status<>\'done\' '
        "AND i.kitchen IN ($states) AND i.station<>'none'${station == null ? '' : ' AND i.station=?'} "
        'ORDER BY i.sent_at, i.id',
        [if (station != null) station]);
    final bySale = <int, List<SaleItem>>{};
    for (final r in rows) {
      bySale.putIfAbsent(r['sale_id'] as int, () => []).add(SaleItem.fromMap(r));
    }
    if (bySale.isEmpty) return [];
    final ids = bySale.keys.toList();
    final sales = await d.rawQuery('${_saleSelect}WHERE s.id IN (${List.filled(ids.length, '?').join(',')})', ids);
    final list = [for (final r in sales) Sale.fromMap(r, bySale[r['id'] as int]!)];
    list.sort((a, b) => a.items.first.sentAt!.compareTo(b.items.first.sentAt!));
    return list;
  }

  /// The order with this number (barcode "ORD42", "0042" or "42").
  static Future<Sale?> orderByCode(String code) async {
    final c = code.trim().toUpperCase();
    final n = int.tryParse(c.replaceAll(RegExp(r'^(ORD|INV|#)'), '').split('-').first);
    if (n == null) return null;
    return sale(n);
  }

  /// The counts on the home screen.
  static Future<BoardCounts> board() async {
    final d = await db;
    final now = DateTime.now();
    final from = DateTime(now.year, now.month, now.day).toIso8601String();
    final to = DateTime(now.year, now.month, now.day + 1).toIso8601String();
    int n(List<Map<String, Object?>> r) => (r.first['c'] as num?)?.toInt() ?? 0;
    final rows = await d.rawQuery("SELECT status s, COUNT(*) c FROM sales WHERE voided=0 AND status<>'done' GROUP BY status");
    int c(String s) => (rows.where((r) => r['s'] == s).firstOrNull?['c'] as int?) ?? 0;
    final kitchen = n(await d.rawQuery(
        "SELECT COUNT(DISTINCT i.sale_id) c FROM sale_items i JOIN sales s ON s.id=i.sale_id "
        "WHERE s.voided=0 AND s.status<>'done' AND i.kitchen IN ('new','cooking')"));
    final busy = await d.rawQuery(
        "SELECT COUNT(DISTINCT table_id) c, SUM(guests) g FROM sales WHERE voided=0 AND status<>'done' "
        "AND order_type='dine_in' AND table_id IS NOT NULL");
    final tables = n(await d.rawQuery('SELECT COUNT(*) c FROM dining_tables WHERE active=1'));
    final res = n(await d.rawQuery(
        "SELECT COUNT(*) c FROM appointments WHERE start>=? AND start<? AND status IN ('booked','confirmed')",
        [now.toIso8601String(), to]));
    final rev =
        (await d.rawQuery('SELECT SUM(total) t FROM sales WHERE voided=0 AND billed=1 AND date>=? AND date<?', [from, to]))
            .first['t'];
    final waiting = n(await d.rawQuery(
        "SELECT COUNT(DISTINCT s.id) c FROM sales s LEFT JOIN sale_items i ON i.sale_id=s.id "
        "WHERE s.voided=0 AND s.status<>'done' AND (s.status='pending' OR i.kitchen='pending')"));
    return BoardCounts(
      pending: waiting,
      open: c('open') + c('pending'),
      kitchen: kitchen,
      ready: c('ready'),
      out: c('out'),
      busyTables: n(busy),
      tables: tables,
      guests: (busy.first['g'] as num?)?.toInt() ?? 0,
      reservationsToday: res,
      revenueToday: (rev as num?)?.toDouble() ?? 0,
    );
  }

  /// A customer's orders, open and billed, newest first.
  static Future<List<Sale>> clientSales(int partyId) async {
    final rows = await (await db).rawQuery('${_saleSelect}WHERE s.party_id=? ORDER BY s.date DESC LIMIT 500', [partyId]);
    return rows.map((r) => Sale.fromMap(r, const [])).toList();
  }

  /// SQL for a sale line's net value (sale_items i JOIN sales s): after the
  /// order discount, with its share of the service charge, without tax.
  static const netLine = 'i.qty*i.price'
      ' * (CASE WHEN s.subtotal>0 THEN (s.subtotal-s.discount)/s.subtotal ELSE 1 END)'
      ' * (CASE WHEN (s.subtotal-s.discount+s.service)>0'
      ' THEN (s.total-s.tax)/(s.subtotal-s.discount+s.service) ELSE 1 END)';

  // ---------- tables ----------
  static Future<List<DiningTable>> tables() async {
    final rows = await (await db).query('dining_tables', where: 'active=1', orderBy: 'sort, id');
    return rows.map(DiningTable.fromMap).toList();
  }

  static Future<DiningTable?> table(int id) async {
    final rows = await (await db).query('dining_tables', where: 'id=?', whereArgs: [id]);
    return rows.isEmpty ? null : DiningTable.fromMap(rows.first);
  }

  /// The table a QR code's key belongs to.
  static Future<DiningTable?> tableByKey(String key) async {
    if (key.length < 8) return null;
    final rows = await (await db).query('dining_tables', where: 'qr_key=? AND active=1', whereArgs: [key], limit: 1);
    return rows.isEmpty ? null : DiningTable.fromMap(rows.first);
  }

  static Future<int> saveTable(DiningTable t) async {
    final d = await db;
    if (t.key.isEmpty) t.key = newKey();
    if (t.id == null) {
      if (t.sort == 0) {
        t.sort = ((await d.rawQuery('SELECT MAX(sort) m FROM dining_tables')).first['m'] as int? ?? 0) + 1;
      }
      return t.id = await d.insert('dining_tables', t.toMap());
    }
    await d.update('dining_tables', t.toMap(), where: 'id=?', whereArgs: [t.id]);
    ordersChanged.value++;
    return t.id!;
  }

  /// Hides a table with no guests (old bills keep its name). False when it is busy.
  static Future<bool> deleteTable(int id) async {
    final d = await db;
    final busy = await d.rawQuery(
        "SELECT 1 FROM sales WHERE table_id=? AND voided=0 AND status<>'done' LIMIT 1", [id]);
    if (busy.isNotEmpty) return false;
    await d.update('dining_tables', {'active': 0}, where: 'id=?', whereArgs: [id]);
    return true;
  }

  /// The open dine-in order at [tableId], if any.
  static Future<Sale?> tableOrder(int tableId) async {
    final rows = await (await db).rawQuery(
        "SELECT id FROM sales WHERE table_id=? AND voided=0 AND status<>'done' AND order_type='dine_in' "
        'ORDER BY id DESC LIMIT 1',
        [tableId]);
    return rows.isEmpty ? null : sale(rows.first['id'] as int);
  }

  /// Every table with its open order and how its food is doing.
  static Future<List<TableState>> tableStates() async {
    final d = await db;
    final tables = await Db.tables();
    final orders = await d.rawQuery(
        "${_saleSelect}WHERE s.voided=0 AND s.status<>'done' AND s.order_type='dine_in' AND s.table_id IS NOT NULL");
    final counts = await d.rawQuery(
        "SELECT i.sale_id id, SUM(CASE WHEN i.kitchen IN ('new','cooking') THEN 1 ELSE 0 END) c, "
        "SUM(CASE WHEN i.kitchen='ready' THEN 1 ELSE 0 END) r, SUM(CASE WHEN i.kitchen='pending' THEN 1 ELSE 0 END) p "
        "FROM sale_items i JOIN sales s ON s.id=i.sale_id WHERE s.voided=0 AND s.status<>'done' GROUP BY i.sale_id");
    final now = DateTime.now();
    final res = await d.rawQuery(
        "SELECT a.*, NULL AS staff_name FROM appointments a WHERE a.table_id IS NOT NULL AND a.status IN ('booked','confirmed') "
        'AND a.start>=? AND a.start<? ORDER BY a.start',
        [now.subtract(const Duration(minutes: 30)).toIso8601String(), now.add(const Duration(hours: 2)).toIso8601String()]);
    final byTable = {for (final r in orders) r['table_id'] as int: Sale.fromMap(r, const [])};
    final byId = {for (final r in counts) r['id'] as int: r};
    int n(Object? v) => (v as num?)?.toInt() ?? 0;
    return [
      for (final t in tables)
        () {
          final o = byTable[t.id];
          final c = o == null ? null : byId[o.id];
          final r = res.where((x) => x['table_id'] == t.id).firstOrNull;
          return TableState(t,
              order: o,
              cooking: n(c?['c']),
              ready: n(c?['r']),
              pending: n(c?['p']),
              reservation: r == null ? null : Appointment.fromMap(r));
        }(),
    ];
  }

  // ---------- staff ----------
  static Future<List<Staff>> staff({bool all = false, bool drivers = false}) async {
    final where = [if (!all) 'active=1', if (drivers) "role='driver'"];
    final rows = await (await db).query('staff', where: where.isEmpty ? null : where.join(' AND '), orderBy: 'name');
    return rows.map(Staff.fromMap).toList();
  }

  /// Drivers, or everyone when the shop has none.
  static Future<List<Staff>> drivers() async {
    final d = await staff(drivers: true);
    return d.isNotEmpty ? d : staff();
  }

  static Future<Staff?> staffMember(int? id) async {
    if (id == null) return null;
    final rows = await (await db).query('staff', where: 'id=?', whereArgs: [id]);
    return rows.isEmpty ? null : Staff.fromMap(rows.first);
  }

  static Future<int> saveStaff(Staff st) async {
    final d = await db;
    if (st.id == null) return st.id = await d.insert('staff', st.toMap());
    await d.update('staff', st.toMap(), where: 'id=?', whereArgs: [st.id]);
    return st.id!;
  }

  /// Staff are hidden, not deleted, so past bills keep their names.
  static Future<void> deleteStaff(int id) async {
    await (await db).update('staff', {'active': 0}, where: 'id=?', whereArgs: [id]);
  }

  /// Each staff member's lines in [from]..[to]: the line after the
  /// order discount and without tax, and the commission at the rate saved
  /// with the sale.
  static Future<List<StaffCommission>> commissions(DateTime from, DateTime to) async {
    final rows = await (await db).rawQuery(
        'SELECT i.staff_id id, COALESCE(st.name, \'#\' || i.staff_id) name, SUM(i.qty) q, SUM($netLine) n, '
        'SUM($netLine * i.commission_pct / 100) c '
        'FROM sale_items i JOIN sales s ON s.id=i.sale_id LEFT JOIN staff st ON st.id=i.staff_id '
        'WHERE s.voided=0 AND s.billed=1 AND i.staff_id IS NOT NULL AND s.date>=? AND s.date<? '
        'GROUP BY i.staff_id ORDER BY c DESC, n DESC',
        [from.toIso8601String(), to.toIso8601String()]);
    double n(Object? v) => (v as num?)?.toDouble() ?? 0;
    return [
      for (final r in rows) StaffCommission(r['id'] as int, r['name'] as String, n(r['q']), r2(n(r['n'])), r2(n(r['c']))),
    ];
  }

  // ---------- reservations ----------
  static const _apptSelect = 'SELECT a.*, st.name AS staff_name, tb.name AS table_name FROM appointments a '
      'LEFT JOIN staff st ON st.id=a.staff_id LEFT JOIN dining_tables tb ON tb.id=a.table_id ';

  static Future<List<Appointment>> appointments(DateTime from, DateTime to, {int? staffId, int? partyId}) async {
    final rows = await (await db).rawQuery(
        '${_apptSelect}WHERE a.start>=? AND a.start<?'
        '${staffId == null ? '' : ' AND a.staff_id=$staffId'}${partyId == null ? '' : ' AND a.party_id=$partyId'}'
        ' ORDER BY a.start',
        [from.toIso8601String(), to.toIso8601String()]);
    return rows.map(Appointment.fromMap).toList();
  }

  /// A customer's reservations, newest first.
  static Future<List<Appointment>> clientAppointments(int partyId) async {
    final rows = await (await db).rawQuery('${_apptSelect}WHERE a.party_id=? ORDER BY a.start DESC', [partyId]);
    return rows.map(Appointment.fromMap).toList();
  }

  /// An order's reservations.
  static Future<List<Appointment>> orderAppointments(int orderId) async {
    final rows = await (await db).rawQuery('${_apptSelect}WHERE a.order_id=? ORDER BY a.start', [orderId]);
    return rows.map(Appointment.fromMap).toList();
  }

  static Future<Appointment?> appointment(int id) async {
    final rows = await (await db).rawQuery('${_apptSelect}WHERE a.id=?', [id]);
    return rows.isEmpty ? null : Appointment.fromMap(rows.first);
  }

  static Future<int> saveAppointment(Appointment a) async {
    final d = await db;
    if (a.id == null) {
      a.id = await d.insert('appointments', a.toMap());
    } else {
      await d.update('appointments', a.toMap(), where: 'id=?', whereArgs: [a.id]);
    }
    appointmentsChanged.value++;
    return a.id!;
  }

  static Future<void> setAppointment(int id, Map<String, Object?> values) async {
    await (await db).update('appointments', values, where: 'id=?', whereArgs: [id]);
  }

  static Future<void> deleteAppointment(int id) async {
    await (await db).delete('appointments', where: 'id=?', whereArgs: [id]);
  }

  /// Another live reservation of the same table overlapping [a].
  static Future<Appointment?> clash(Appointment a) async {
    if (a.tableId == null) return null;
    final rows = await (await db).rawQuery(
        "${_apptSelect}WHERE a.table_id=? AND a.status IN ('booked','confirmed') AND a.id<>? AND a.start<? AND a.start>=?",
        [a.tableId, a.id ?? -1, a.end.toIso8601String(), a.start.subtract(const Duration(days: 1)).toIso8601String()]);
    for (final r in rows) {
      final o = Appointment.fromMap(r);
      if (o.end.isAfter(a.start)) return o;
    }
    return null;
  }

  /// Ticks when reservations change outside the schedule screen.
  static final appointmentsChanged = ValueNotifier<int>(0);

  // ---------- ZATCA documents ----------
  static Future<int> addZatcaDoc(Map<String, Object?> row) async => (await db).insert('zatca_docs', row);

  static Future<Map<String, Object?>?> zatcaDoc(int saleId, String type) async {
    final rows = await (await db).query('zatca_docs',
        where: 'sale_id=? AND type=?', whereArgs: [saleId, type], orderBy: 'id DESC', limit: 1);
    return rows.isEmpty ? null : rows.first;
  }

  /// Documents not yet accepted by ZATCA, oldest first.
  static Future<List<Map<String, Object?>>> zatcaPending() async =>
      (await db).query('zatca_docs', where: "status<>'reported'", orderBy: 'id');

  static Future<void> setZatcaStatus(int id, String status, String message) async {
    await (await db).update('zatca_docs', {'status': status, 'message': message}, where: 'id=?', whereArgs: [id]);
  }

  // ---------- purchases ----------
  static Future<int> savePurchase(Purchase pu, {bool updateCost = true}) async {
    final d = await db;
    return d.transaction((t) async {
      final id = await t.insert('purchases', pu.toMap()..remove('id'));
      for (final it in pu.items) {
        await t.insert('purchase_items', {...it.toMap(), 'purchase_id': id});
        if (it.productId != null) {
          await t.rawUpdate('UPDATE products SET stock=stock+? WHERE id=? AND track_stock=1', [it.qty, it.productId]);
          if (updateCost) {
            await t.rawUpdate('UPDATE products SET cost=? WHERE id=?', [it.cost, it.productId]);
          }
        }
      }
      final due = r2(pu.total - pu.paid);
      if (pu.partyId != null && due != 0) {
        await t.rawUpdate('UPDATE parties SET balance=balance+? WHERE id=?', [due, pu.partyId]);
      }
      return id;
    });
  }

  static const _purchaseSelect =
      'SELECT u.*, p.name AS party_name FROM purchases u LEFT JOIN parties p ON p.id=u.party_id ';

  static Future<List<Purchase>> purchases(DateTime from, DateTime to) async {
    final rows = await (await db).rawQuery(
        '${_purchaseSelect}WHERE u.date>=? AND u.date<? ORDER BY u.date DESC',
        [from.toIso8601String(), to.toIso8601String()]);
    return rows.map((r) => Purchase.fromMap(r, const [])).toList();
  }

  static Future<Purchase?> purchase(int id) async {
    final d = await db;
    final rows = await d.rawQuery('${_purchaseSelect}WHERE u.id=?', [id]);
    if (rows.isEmpty) return null;
    final items = await d.query('purchase_items', where: 'purchase_id=?', whereArgs: [id], orderBy: 'id');
    return Purchase.fromMap(rows.first, items.map(PurchaseItem.fromMap).toList());
  }

  // ---------- expenses ----------
  static Future<void> saveExpense(Expense e) async {
    final d = await db;
    if (e.id == null) {
      e.id = await d.insert('expenses', e.toMap()..remove('id'));
    } else {
      await d.update('expenses', e.toMap(), where: 'id=?', whereArgs: [e.id]);
    }
  }

  static Future<void> deleteExpense(int id) async {
    await (await db).delete('expenses', where: 'id=?', whereArgs: [id]);
  }

  static Future<List<Expense>> expenses(DateTime from, DateTime to) async {
    final rows = await (await db).rawQuery(
        'SELECT * FROM expenses WHERE date>=? AND date<? ORDER BY date DESC',
        [from.toIso8601String(), to.toIso8601String()]);
    return rows.map(Expense.fromMap).toList();
  }

  // ---------- reports ----------
  /// Money received in [from]..[to]: paid on bills (not from prepaid
  /// credit), on account and top-ups. Supplier payments are not counted.
  static Future<double> collected(DateTime from, DateTime to) async {
    final d = await db;
    final a = [from.toIso8601String(), to.toIso8601String()];
    final p = (await d.rawQuery(
            "SELECT SUM(p.amount) t FROM payments p LEFT JOIN parties x ON x.id=p.party_id "
            "LEFT JOIN sales s ON s.id=p.sale_id "
            "WHERE (p.sale_id IS NOT NULL OR x.kind='C') AND COALESCE(s.voided,0)=0 AND p.kind<>'bonus' "
            "AND COALESCE(p.method,'')<>'wallet' AND p.date>=? AND p.date<?",
            a))
        .first['t'];
    return r2((p as num?)?.toDouble() ?? 0);
  }

  static Future<Report> report(DateTime from, DateTime to) async {
    final d = await db;
    final a = [from.toIso8601String(), to.toIso8601String()];
    double n(Object? v) => (v as num?)?.toDouble() ?? 0;
    final s = (await d.rawQuery(
        'SELECT COUNT(*) c, SUM(total) t, SUM(discount) dis, SUM(tax) tax '
        'FROM sales WHERE voided=0 AND billed=1 AND date>=? AND date<?',
        a))
        .first;
    final cogs = (await d.rawQuery(
        'SELECT SUM(i.qty*i.cost) c FROM sale_items i JOIN sales s ON s.id=i.sale_id '
        'WHERE s.voided=0 AND s.billed=1 AND s.date>=? AND s.date<?',
        a))
        .first;
    final exp = (await d.rawQuery('SELECT SUM(amount) t FROM expenses WHERE date>=? AND date<?', a)).first;
    final pur = (await d.rawQuery('SELECT SUM(total) t FROM purchases WHERE date>=? AND date<?', a)).first;
    final top = await d.rawQuery(
        'SELECT i.name, SUM(i.qty) q, SUM(i.qty*i.price) t FROM sale_items i JOIN sales s ON s.id=i.sale_id '
        'WHERE s.voided=0 AND s.billed=1 AND s.date>=? AND s.date<? GROUP BY i.name ORDER BY t DESC LIMIT 10',
        a);
    final byExp = await d.rawQuery(
        "SELECT COALESCE(NULLIF(category,''),'-') c, SUM(amount) t FROM expenses WHERE date>=? AND date<? "
        'GROUP BY c ORDER BY t DESC',
        a);
    final recv = (await d.rawQuery("SELECT SUM(balance) t FROM parties WHERE kind='C' AND balance>0")).first;
    final payable = (await d.rawQuery("SELECT SUM(balance) t FROM parties WHERE kind='S'")).first;
    final stock = (await d.rawQuery(
            'SELECT SUM(stock*cost) c, SUM(stock*price) p FROM products WHERE active=1 AND track_stock=1 AND stock>0'))
        .first;
    // Sales are stored tax-inclusive; revenue excludes tax collected.
    final revenue = n(s['t']) - n(s['tax']);
    return Report(
      count: (s['c'] as int?) ?? 0,
      sales: n(s['t']),
      tax: n(s['tax']),
      discount: n(s['dis']),
      collected: await collected(from, to),
      cogs: n(cogs['c']),
      gross: revenue - n(cogs['c']),
      expenses: n(exp['t']),
      purchases: n(pur['t']),
      receivable: n(recv['t']),
      payable: n(payable['t']),
      stockCost: n(stock['c']),
      stockValue: n(stock['p']),
      top: top.map((r) => (r['name'] as String, n(r['q']), n(r['t']))).toList(),
      expenseByCategory: byExp.map((r) => (r['c'] as String, n(r['t']))).toList(),
    );
  }

  /// Sales totals across [from]..[to] (to exclusive): one bar a day for up to
  /// 62 days, otherwise one a month. Returns (bucket start, total, monthly).
  static Future<(List<(DateTime, double)>, bool)> series(DateTime from, DateTime to) async {
    final monthly = to.difference(from).inDays > 62;
    final len = monthly ? 7 : 10;
    final rows = await (await db).rawQuery(
        'SELECT substr(date,1,$len) d, SUM(total) t FROM sales WHERE voided=0 AND billed=1 AND date>=? AND date<? GROUP BY d',
        [from.toIso8601String(), to.toIso8601String()]);
    final m = {for (final r in rows) r['d'] as String: (r['t'] as num?)?.toDouble() ?? 0};
    final out = <(DateTime, double)>[];
    var d = monthly ? DateTime(from.year, from.month) : DateTime(from.year, from.month, from.day);
    while (d.isBefore(to) && out.length < 400) {
      out.add((d, m[d.toIso8601String().substring(0, len)] ?? 0));
      d = monthly ? DateTime(d.year, d.month + 1) : DateTime(d.year, d.month, d.day + 1);
    }
    return (out, monthly);
  }

  /// Daily totals for the last [days] days (oldest first).
  static Future<List<(DateTime, double)>> daily(int days) async {
    final now = DateTime.now();
    final start = DateTime(now.year, now.month, now.day).subtract(Duration(days: days - 1));
    final rows = await (await db).rawQuery(
        'SELECT substr(date,1,10) d, SUM(total) t FROM sales WHERE voided=0 AND billed=1 AND date>=? GROUP BY d',
        [start.toIso8601String()]);
    final m = {for (final r in rows) r['d'] as String: (r['t'] as num).toDouble()};
    return List.generate(days, (i) {
      final day = start.add(Duration(days: i));
      final k = day.toIso8601String().substring(0, 10);
      return (day, m[k] ?? 0);
    });
  }
}
