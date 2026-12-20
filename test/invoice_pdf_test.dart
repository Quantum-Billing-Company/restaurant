import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:restaurant_manager/app_state.dart';
import 'package:restaurant_manager/db.dart';
import 'package:restaurant_manager/escpos.dart';
import 'package:restaurant_manager/models.dart';
import 'package:restaurant_manager/receipt.dart';
import 'package:restaurant_manager/restaurant.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // In the app, Flutter's localizations load the date formats.
  setUpAll(() async {
    await initializeDateFormatting();
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    Db.overridePath = '${Directory.systemTemp.createTempSync('pdf').path}/pdf.db';
  });

  // No customer id: the PDF is built without touching the database.
  Sale sale(int lines, {bool billed = true}) => Sale(
        id: 42,
        date: DateTime(2026, 12, 7, 10, 30),
        partyName: 'Huda Al-Harbi',
        partyPhone: '0551234567',
        subtotal: 100,
        discount: 5,
        service: 9.5,
        tax: 14.25,
        total: 118.75,
        paid: billed ? 118.75 : 0,
        method: 'cash',
        note: 'Birthday: candles with the dessert',
        type: 'dine_in',
        tableName: 'طاولة 4',
        guests: 4,
        billed: billed,
        key: 'abcdefghjkmn',
        items: [
          for (var i = 0; i < lines; i++)
            SaleItem(name: 'Item ${i + 1} — مشاوي', qty: 2, price: 10, cost: 0, station: i.isEven ? 'kitchen' : 'counter', note: 'بدون بصل', round: 1, sentAt: DateTime(2026, 12, 7, 10, 40)),
        ],
      );

  bool isPdf(List<int> b) => latin1.decode(b.sublist(0, 5)) == '%PDF-';

  // The receipt paper is unset in tests, so this is the 80 mm roll.
  test('A4 invoice, the bill, the receipt and the kitchen tickets all build', () async {
    expect(isPdf(await invoiceA4Pdf(sale(3))), isTrue);
    expect(isPdf(await invoiceA4Pdf(sale(3, billed: false))), isTrue);
    expect(isPdf(await receiptPdf(sale(3))), isTrue);
    expect(isPdf(await receiptPdf(sale(3, billed: false))), isTrue);
    expect(isPdf(await receiptPdf(sale(3), copies: 2)), isTrue);
    final s = sale(4);
    expect(isPdf(await kitchenTicketPdf(s, s.items.where((i) => i.station == 'kitchen').toList())), isTrue);
    expect(isPdf(await kitchenTicketPdf(s, s.items, station: 'counter', cancel: true)), isTrue);
  });

  test('the 58 mm roll and the kitchen\'s own paper build too', () async {
    await app.set('paper', '58');
    await app.set('kitchen_paper', '58');
    expect(isPdf(await receiptPdf(sale(2))), isTrue);
    expect(isPdf(await kitchenTicketPdf(sale(2), sale(2).items)), isTrue);
    await app.set('paper', '80');
    await app.set('kitchen_paper', '80');
  });

  test('table QR cards build, six to a page', () async {
    final tables = [for (var i = 1; i <= 13; i++) DiningTable(name: 'Table $i', key: 'key$i-abcdefgh')];
    final pdf = await tableCardsPdf(tables, 'http://192.168.1.20:8787', takeaway: true);
    expect(isPdf(pdf), isTrue);
    expect(tableLink('http://h:1', tables.first), 'http://h:1/t/key1-abcdefgh');
    expect(takeawayLink('http://h:1'), 'http://h:1/m');
  });

  test('a line reads item and note', () {
    final t = itemText(SaleItem(name: 'Kebab', qty: 1, price: 45, cost: 0, note: 'no onions'));
    expect(t, 'Kebab (no onions)');
    expect(orderCode(42), 'ORD42');
  });

  // 120 lines need several pages: MultiPage throws if a row cannot be placed.
  test('A long A4 invoice builds', () async {
    final many = await invoiceA4Pdf(sale(120));
    expect(isPdf(many), isTrue);
    expect(many.length, greaterThan((await invoiceA4Pdf(sale(3))).length));
  });

  test('ESC/POS raster: black pixels become bits, in bands', () {
    // A 16 x 2 image: the first pixel black, the rest white.
    final rgba = List<int>.filled(16 * 2 * 4, 255);
    rgba[0] = rgba[1] = rgba[2] = 0;
    final out = EscPos.raster(Uint8List.fromList(rgba), 16, 2, 16);
    expect(out.sublist(0, 4), [0x1D, 0x76, 0x30, 0x00]);
    expect(out[4], 2, reason: '2 bytes a row');
    expect(out[6], 2, reason: '2 rows');
    expect(out[8], 0x80, reason: 'first pixel black');
    expect(out.sublist(9).every((b) => b == 0), isTrue);
  });
}

