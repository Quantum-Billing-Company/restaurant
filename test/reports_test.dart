import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:restaurant_manager/app_state.dart';
import 'package:restaurant_manager/db.dart';
import 'package:restaurant_manager/models.dart';
import 'package:restaurant_manager/receipt.dart';
import 'package:restaurant_manager/reports_data.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Every report runs its SQL against a real SQLite file with a little data.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final now = DateTime.now();
  final from = DateTime(now.year, now.month);
  final to = DateTime(now.year, now.month + 1);

  setUpAll(() async {
    await initializeDateFormatting();
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final f = File(await Db.path());
    if (f.existsSync()) f.deleteSync();
    await app.set('lang', 'en');

    await Db.saveProduct(Product(name: 'Kebab', category: 'Grills', price: 6, cost: 2));
    await Db.saveProduct(Product(name: 'Soda', price: 10, cost: 6, stock: 2, lowStock: 5, trackStock: true, station: 'none'));
    await Db.saveProduct(Product(name: 'Never sold', category: 'Grills', price: 9));
    final t1 = await Db.saveTable(DiningTable(name: 'T1'));
    final ali = await Db.saveParty(Party(kind: 'C', name: 'Ali', phone: '0500000000'));
    final supplier = await Db.saveParty(Party(kind: 'S', name: 'Gulf Foods'));
    final staff = await Db.saveStaff(Staff(name: 'Sara', commission: 10, salary: 3000));
    final driver = await Db.saveStaff(Staff(name: 'Sami', role: 'driver'));
    final day = DateTime(now.year, now.month, 1, 13);
    await app.set('tax_mode', 'inclusive');
    await app.set('tax_rate', '15');
    // Tax inclusive at 15 %: 115 total of which 15 tax; Ali pays 100 and owes 15.
    final id = await Db.createOrder(Sale(
      date: day,
      partyId: ali,
      staffId: staff,
      subtotal: 0,
      total: 0,
      paid: 0,
      tableId: t1,
      guests: 4,
      items: [
        SaleItem(productId: 1, name: 'Kebab', qty: 10, price: 6, cost: 2, station: 'kitchen', staffId: staff, commissionPct: 10),
        SaleItem(productId: 1, name: 'Kebab', qty: 3, price: 12, cost: 2, station: 'kitchen'),
        SaleItem(productId: 2, name: 'Soda', qty: 1, price: 19, cost: 6, station: 'none'),
      ],
    ));
    await Db.sendToKitchen(id);
    await Db.payOrder(id, 100, 'card');
    await Db.billOnAccount(id);
    await Db.setOrderStatus(id, 'done');
    final dl = await Db.createOrder(Sale(date: day, subtotal: 0, total: 0, paid: 0, type: 'delivery', driverId: driver, deliveryFee: 10,
        address: 'Olaya', items: [SaleItem(productId: 1, name: 'Kebab', qty: 1, price: 6, cost: 2, station: 'kitchen'),
          SaleItem(name: 'Delivery charge', qty: 1, price: 10, cost: 0)]));
    await Db.payOrder(dl, 16, 'cash');
    // Open (not billed) and voided orders are not sales.
    await Db.createOrder(Sale(date: day, subtotal: 0, total: 0, paid: 0, items: [SaleItem(name: 'Kebab', qty: 1, price: 6, cost: 0)]));
    final voided = await Db.createOrder(Sale(date: day, subtotal: 0, total: 0, paid: 0, items: [
      SaleItem(productId: 2, name: 'Soda', qty: 1, price: 10, cost: 6),
    ]));
    await Db.payOrder(voided, 10, 'cash');
    await Db.voidSale(voided);
    await Db.topUp(ali, 50, 10);
    await Db.saveAppointment(Appointment(start: day, name: 'Ali', status: 'done', staffId: staff, guests: 4, tableId: t1));
    await Db.saveExpense(Expense(date: day, category: 'Rent', amount: 50, note: 'Shop'));
    await Db.savePurchase(
        Purchase(date: day, partyId: supplier, total: 40, paid: 30, items: [PurchaseItem(productId: 2, name: 'Soda', qty: 1, cost: 4)]),
        updateCost: false);
  });

  Map<String, String> rows(List<Section> sections) => {
        for (final s in sections)
          for (final r in s.$2) '${s.$1}/${r.$1}': r.$2,
      };

  test('every report builds, with a PDF', () async {
    for (final kind in ['financial_summary', ...reportKinds]) {
      final s = await reportSections(kind, from, to);
      expect(s, isNotEmpty, reason: kind);
      final pdf = await reportPdf(reportTitle(kind, from, to), s);
      expect(latin1.decode(pdf.sublist(0, 5)), '%PDF-', reason: kind);
    }
  });

  test('sales report counts final bills only', () async {
    final r = rows(await reportSections('sales_report', from, to));
    expect(r['${tr('sales')}/${tr('invoices_count')}'], '2');
    expect(r['${tr('sales')}/${tr('due')}'], contains('15'));
    expect(r.keys, contains('${tr('by_method')}/${tr('card')} (1)'));
    expect(r.keys, contains('${tr('by_customer')}/Ali (1)'));
    expect(r['${tr('voided')}/${tr('invoices_count')}'], '1');
  });

  test('orders, menu, tables, deliveries and customers reports', () async {
    final o = rows(await reportSections('orders_report', from, to));
    expect(o['${tr('orders_report')}/${tr('invoices_count')}'], '2');
    expect(o['${tr('orders_report')}/${tr('guests')}'], '4');
    expect(o.keys.any((k) => k.startsWith('${tr('by_type')}/${tr('type_dine_in')} (1)')), isTrue);
    expect(o.keys.any((k) => k.startsWith('${tr('open_orders')}/#')), isTrue);
    final m = rows(await reportSections('menu_report', from, to));
    expect(m.keys, contains('${tr('best_sellers')}/Kebab (14)'));
    expect(m.keys, contains('${tr('not_sold')}/Never sold'));
    final t = rows(await reportSections('tables_report', from, to));
    expect(t.keys.any((k) => k.startsWith('${tr('tables')}/T1 (1)')), isTrue);
    final d = rows(await reportSections('deliveries_report', from, to));
    expect(d['${tr('deliveries')}/${tr('orders')}'], '1');
    expect(d.keys, contains('${tr('driver')}/Sami (1)'));
    final c = rows(await reportSections('clients_report', from, to));
    expect(c['${tr('clients')}/${tr('topups')}'], contains('50'));
    expect(c['${tr('clients')}/${tr('bonus_given')}'], contains('10'));
    final st = rows(await reportSections('staff_report', from, to));
    expect(st.keys.any((k) => k.startsWith('${tr('served_by')}/Sara (1)')), isTrue);
  });

  test('tax, balances, expenses, purchases and stock', () async {
    final tax = rows(await reportSections('tax_report', from, to));
    expect(tax.values, contains(contains('17.09')), reason: '15 on the table, 2.09 on the delivery');
    // Ali owed 15 and then prepaid 60: no longer a receivable.
    final recv = rows(await reportSections('receivables', from, to));
    expect(recv.keys.any((k) => k.contains('Ali')), isFalse);
    final pay = rows(await reportSections('payables', from, to));
    expect(pay.keys.any((k) => k.contains('Gulf Foods')), isTrue);
    final exp = rows(await reportSections('expense_report', from, to));
    expect(exp.keys.any((k) => k.contains('/Rent (1)')), isTrue);
    final pur = rows(await reportSections('purchase_report', from, to));
    expect(pur.keys.any((k) => k.contains('Gulf Foods (1)')), isTrue);
    final inv = rows(await reportSections('inventory_report', from, to));
    expect(inv.keys.any((k) => k.endsWith('/Soda')), isTrue, reason: 'low stock');
  });
}
