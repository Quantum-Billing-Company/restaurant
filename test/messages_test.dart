import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:restaurant_manager/booking.dart';
import 'package:restaurant_manager/models.dart';
import 'package:restaurant_manager/restaurant.dart';

void main() {
  setUpAll(() => initializeDateFormatting());

  // No settings loaded: Arabic is the default language and the built-in
  // message wording is used.
  test('reservation confirmation and reminder fill every field', () {
    final a = Appointment(
      start: DateTime(2026, 12, 9, 20, 30),
      name: 'Ali',
      phone: '0500000000',
      guests: 6,
      tableName: 'Table 9',
    );
    final confirm = bookingMessage(a);
    final remind = bookingMessage(a, reminder: true);
    for (final m in [confirm, remind]) {
      expect(m, contains('Ali'));
      expect(m, contains('2026/12/09'));
      expect(m, contains('20:30'));
      expect(m, contains('6'));
      expect(m, isNot(contains('{')));
      expect(m, isNot(contains('kind_')));
    }
    expect(confirm, contains('Table 9'));
    expect(confirm, isNot(remind));
  });

  test('a reservation without a table leaves no gaps', () {
    final m = bookingMessage(Appointment(start: DateTime(2026, 1, 2, 9), name: 'Mona'));
    expect(m, isNot(contains('{')));
    expect(m, isNot(contains('  ')));
    expect(m, isNot(endsWith(' ')));
  });

  test('order messages fill every field', () {
    final s = Sale(id: 42, date: DateTime(2026, 12, 9, 10), partyName: 'Huda', subtotal: 30, total: 30, paid: 10, type: 'delivery');
    for (final k in ['ready_msg', 'out_msg', 'link_msg']) {
      final m = orderMessage(s, key: k);
      expect(m, contains('Huda'));
      expect(m, contains('0042'));
      expect(m, isNot(contains('{')));
    }
    expect(orderMessage(s), contains('20'), reason: 'still due');
  });

  test('a reservation round trips, with its guests and table', () {
    final a = Appointment(
        start: DateTime(2026, 12, 9, 23, 30), minutes: 90, name: 'X', staffId: 2, orderId: 4, reminded: true, guests: 5, tableId: 3);
    expect(a.end, DateTime(2026, 12, 10, 1, 0));
    final b = Appointment.fromMap({...a.toMap(), 'id': 5, 'staff_name': 'Sami', 'table_name': 'T3'});
    expect(b.id, 5);
    expect(b.minutes, 90);
    expect(b.staffName, 'Sami');
    expect(b.orderId, 4);
    expect(b.guests, 5);
    expect(b.tableId, 3);
    expect(b.tableName, 'T3');
    expect(b.reminded, isTrue);
    expect(b.status, 'booked');
    expect(b.kind, 'reservation');
    expect(b.open, isTrue);
    expect(Appointment.fromMap({'start': '2026-01-01T08:00:00.000'}).kind, 'reservation');
  });

  test('an order line keeps its note, station, kitchen state, round and staff', () {
    final it = SaleItem(
        name: 'Kebab', qty: 3, price: 45, cost: 10, note: 'no onions', staffId: 3, commissionPct: 12.5,
        station: 'kitchen', kitchen: 'cooking', sentAt: DateTime(2026, 1, 1, 12), round: 2);
    final back = SaleItem.fromMap({...it.toMap(), 'staff_name': 'Sara', 'id': 9});
    expect(back.id, 9);
    expect(back.note, 'no onions');
    expect(back.station, 'kitchen');
    expect(back.kitchen, 'cooking');
    expect(back.inKitchen, isTrue);
    expect(back.sentAt, DateTime(2026, 1, 1, 12));
    expect(back.round, 2);
    expect(back.commissionPct, 12.5);
    expect(back.staffName, 'Sara');
    expect(SaleItem(name: 'Water', qty: 1, price: 3, cost: 0).cooked, isFalse);
  });

  test('a menu item round trips', () {
    final p = Product(name: 'Kunafa', price: 25, description: 'With cheese', station: 'counter', available: false, onlineMenu: false);
    final back = Product.fromMap({...p.toMap(), 'id': 1});
    expect(back.description, 'With cheese');
    expect(back.station, 'counter');
    expect(back.available, isFalse);
    expect(back.canOrder, isFalse);
    expect(back.onlineMenu, isFalse);
    expect(Product(name: 'Water', price: 3, trackStock: true, stock: 0).canOrder, isFalse);
    expect(Product(name: 'X', station: 'oven').toMap()['station'], 'kitchen');
  });

  test('an order moves on by its kind', () {
    Sale o(String st, String type) => Sale(date: DateTime(2026), subtotal: 1, total: 1, paid: 1, status: st, type: type);
    expect(o('pending', 'dine_in').nextStatus, 'open');
    expect(o('open', 'dine_in').nextStatus, isNull, reason: 'a table closes when it is paid');
    expect(o('open', 'takeaway').nextStatus, 'ready');
    expect(o('ready', 'takeaway').nextStatus, 'done');
    expect(o('ready', 'delivery').nextStatus, 'out');
    expect(o('out', 'delivery').nextStatus, 'done');
    expect(o('done', 'delivery').nextStatus, isNull);
    expect(Sale(id: 7, date: DateTime(2026), subtotal: 0, total: 0, paid: 0).ticket, '0007');
    final back = Sale.fromMap({...o('ready', 'delivery').toMap(), 'id': 3, 'table_name': 'T'}, const []);
    expect(back.type, 'delivery');
    expect(back.tableId, isNull, reason: 'only a dine-in order keeps a table');
  });

  test('a table shows what is happening at it', () {
    final t = DiningTable(name: 'T1');
    Sale o({bool bill = false, bool call = false}) =>
        Sale(date: DateTime(2026), subtotal: 1, total: 1, paid: 0, billRequested: bill, waiterCalled: call);
    expect(TableState(t).state, 'free');
    expect(TableState(t, reservation: Appointment(start: DateTime(2026), name: 'A')).state, 'reserved');
    expect(TableState(t, order: o()).state, 'seated');
    expect(TableState(t, order: o(), cooking: 2).state, 'cooking');
    expect(TableState(t, order: o(), cooking: 1, ready: 1).state, 'ready');
    expect(TableState(t, order: o(bill: true), ready: 1).state, 'bill');
    expect(TableState(t, order: o(bill: true, call: true)).state, 'call');
  });
}
