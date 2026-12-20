import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:restaurant_manager/app_state.dart';
import 'package:restaurant_manager/db.dart';
import 'package:restaurant_manager/device.dart';
import 'package:restaurant_manager/models.dart';
import 'package:restaurant_manager/samples.dart';
import 'package:restaurant_manager/screens/appointments.dart';
import 'package:restaurant_manager/screens/clients.dart';
import 'package:restaurant_manager/screens/expenses.dart';
import 'package:restaurant_manager/screens/home.dart';
import 'package:restaurant_manager/screens/invoices.dart';
import 'package:restaurant_manager/screens/kitchen.dart';
import 'package:restaurant_manager/screens/onboarding.dart';
import 'package:restaurant_manager/screens/orders.dart';
import 'package:restaurant_manager/screens/parties.dart';
import 'package:restaurant_manager/screens/printers.dart';
import 'package:restaurant_manager/screens/products.dart';
import 'package:restaurant_manager/screens/purchases.dart';
import 'package:restaurant_manager/screens/reports.dart';
import 'package:restaurant_manager/screens/sell.dart';
import 'package:restaurant_manager/screens/server.dart';
import 'package:restaurant_manager/screens/settings.dart';
import 'package:restaurant_manager/screens/staff.dart';
import 'package:restaurant_manager/screens/tables.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Opens every main screen, in English and Arabic, on a phone and a wide
/// screen, with data in the database: a layout overflow or an exception
/// while building fails the test.
void main() {
  late Party client;
  late Staff driver;
  late int tableOrder, deliveryId, takeawayId;
  late DiningTable table;

  setUpAll(() async {
    await initializeDateFormatting();
    PackageInfo.setMockInitialValues(
        appName: 'Quantum Restaurant', packageName: 'restaurant_manager', version: '1.0.0', buildNumber: '1', buildSignature: '');
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final dir = Directory.systemTemp.createTempSync('screens');
    Db.overridePath = '${dir.path}/screens.db';
    Device.overrideDir = dir.path;
    await Device.load();
    await app.load();
    await app.set('lang', 'en');
    await app.set('store_name', 'Saffron & Basil Grill House');
    await app.set('onboarded', '1');
    await app.set('sound', '0');
    await app.set('country', 'SA');
    await app.set('multi_staff', '1');
    await app.set('tax_mode', 'inclusive');
    await app.set('tax_rate', '15');
    await app.set('service_pct', '10');
    await addSampleMenu();
    final me = Staff(name: 'Huda Alharbi', role: 'manager', commission: 5);
    await Db.saveStaff(me);
    driver = Staff(name: 'Sami the driver', role: 'driver');
    await Db.saveStaff(driver);
    await app.set('main_staff_id', '${me.id}');
    client = Party(
      kind: 'C',
      name: 'Al Noor Hotel and Serviced Apartments Company',
      phone: '0500000001',
      crNo: '1010101010',
      vatNo: '300000000000003',
      contact: 'Omar Abdullah Alqahtani',
      address: 'King Fahd Road, Riyadh',
      note: 'Allergic to nuts',
      discountPct: 10,
    );
    await Db.saveParty(client);
    await Db.topUp(client.id!, 200, 20);
    await Db.saveParty(Party(kind: 'S', name: 'Gulf Foods'));
    final menu = await Db.products();
    final tables = await Db.tables();
    table = tables.first;
    SaleItem l(int i, {double qty = 1, String? note}) =>
        SaleItem(productId: menu[i].id, name: menu[i].name, qty: qty, price: menu[i].price, cost: 0, station: menu[i].station, note: note);
    final now = DateTime.now();
    tableOrder = await Db.createOrder(Sale(
        date: now.subtract(const Duration(minutes: 35)), subtotal: 0, total: 0, paid: 0, tableId: table.id, guests: 4, staffId: me.id,
        servicePct: 10, items: [l(0), l(4, qty: 2, note: 'no onions, extra garlic sauce on the side please'), l(20, qty: 4)]));
    await Db.sendToKitchen(tableOrder);
    await Db.addItems(tableOrder, [l(15, qty: 2)]);
    await Db.setCalls(tableOrder, waiter: true);
    deliveryId = await Db.createOrder(Sale(
        date: now, subtotal: 0, total: 0, paid: 0, type: 'delivery', partyId: client.id, address: 'King Fahd Road', driverId: driver.id,
        items: [l(8, qty: 3), SaleItem(name: 'Delivery charge', qty: 1, price: 15, cost: 0)]));
    await Db.sendToKitchen(deliveryId);
    takeawayId = await Db.createOrder(Sale(date: now, subtotal: 0, total: 0, paid: 0, type: 'takeaway', guestName: 'Sara', items: [l(11)]));
    await Db.sendToKitchen(takeawayId);
    final s = (await Db.sale(takeawayId))!;
    await Db.setKitchen([for (final i in s.items) i.id!], 'ready');
    await Db.payOrder(takeawayId, s.total, 'card');
    await Db.createOrder(Sale(date: now, subtotal: 0, total: 0, paid: 0, tableId: tables[2].id, status: 'pending', source: 'qr',
        items: [l(2)..kitchen = 'pending']));
    await Db.saveAppointment(Appointment(
        start: now.add(const Duration(hours: 1)), name: client.name, partyId: client.id, staffId: me.id, guests: 6, tableId: tables[5].id));
    await Db.saveAppointment(Appointment(start: now.add(const Duration(hours: 2)), name: 'Mona', kind: 'catering', address: 'Malqa', guests: 40));
    await Db.savePurchase(
        Purchase(date: now, total: 300, paid: 300, items: [PurchaseItem(name: 'Lamb 10 kg', qty: 4, cost: 75)]),
        updateCost: false);
    await Db.saveExpense(Expense(date: now, category: 'Electricity', amount: 900));
  });

  final screens = <String, Widget Function()>{
    'home': () => const HomeScreen(),
    'onboarding': () => const OnboardingScreen(),
    'new order': () => SellScreen(customer: client),
    'new table order': () => SellScreen(table: table, guests: 4),
    'new delivery': () => SellScreen(customer: client, type: 'delivery'),
    'add items': () => SellScreen(orderId: tableOrder),
    'tables': () => const TablesScreen(),
    'kitchen': () => const KitchenScreen(),
    'orders': () => const OrdersScreen(),
    'ready orders': () => const OrdersScreen(tab: 1),
    'deliveries': () => const OrdersScreen(type: 'delivery'),
    'table order': () => OrderScreen(id: tableOrder),
    'delivery order': () => OrderScreen(id: deliveryId),
    'takeaway order': () => OrderScreen(id: takeawayId),
    'invoices': () => const InvoicesScreen(),
    'clients': () => const ClientsScreen(),
    'client': () => ClientScreen(id: client.id!),
    'client form': () => ClientForm(client: client),
    'menu': () => const ProductsScreen(),
    'product form': () => ProductForm(product: Product(name: 'Kunafa', price: 25, description: 'With cheese', station: 'counter')),
    'reservations': () => const AppointmentsScreen(),
    'reservation form': () => AppointmentForm(day: DateTime.now(), client: client),
    'purchase form': () => const PurchaseForm(),
    'expenses': () => const ExpensesScreen(),
    'staff': () => const StaffScreen(),
    'staff form': () => StaffForm(staff: driver),
    'suppliers': () => const PartiesScreen(kind: 'S'),
    'reports': () => const ReportsScreen(),
    'settings': () => const SettingsScreen(),
    'restaurant server': () => const ServerScreen(),
    'receipt printer': () => const PrinterScreen(printer: 1),
    'kitchen printer': () => const PrinterScreen(printer: 2),
  };

  for (final lang in ['en', 'ar']) {
    for (final size in [const Size(400, 860), const Size(1280, 860)]) {
      for (final e in screens.entries) {
        testWidgets('${e.key} • $lang • ${size.width.toInt()}', (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          await tester.runAsync(() async {
            await app.set('lang', lang);
            await tester.pumpWidget(MaterialApp(
              locale: Locale(lang),
              supportedLocales: const [Locale('en'), Locale('ar')],
              localizationsDelegates: const [
                GlobalMaterialLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate,
              ],
              home: e.value(),
            ));
            // Let the screen's database reads finish.
            for (var i = 0; i < 6; i++) {
              await Future<void>.delayed(const Duration(milliseconds: 60));
              await tester.pump();
            }
          });
          await tester.pump();
          expect(tester.takeException(), isNull);
          expect(find.byType(Scaffold), findsWidgets);
        });
      }
    }
  }

  Future<void> openTabs(WidgetTester tester, Widget screen, int tabs) async {
    tester.view.physicalSize = const Size(400, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await app.set('lang', 'en');
      await tester.pumpWidget(MaterialApp(home: screen));
      for (var i = 0; i < 8; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 60));
        await tester.pump();
      }
    });
    expect(find.byType(Tab), findsNWidgets(tabs));
    for (var tab = 1; tab < tabs; tab++) {
      await tester.ensureVisible(find.byType(Tab).at(tab));
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await tester.tap(find.byType(Tab).at(tab));
        for (var i = 0; i < 8; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 60));
          await tester.pump();
        }
      });
      await tester.pump();
      expect(tester.takeException(), isNull, reason: 'tab $tab');
    }
  }

  testWidgets('the customer opens each tab', (tester) => openTabs(tester, ClientScreen(id: client.id!), 3));
  testWidgets('the orders board opens each tab', (tester) => openTabs(tester, const OrdersScreen(), 4));

  test('every string has English and Arabic', () {
    for (final k in ['os_open', 'type_dine_in', 'station_kitchen', 'k_cooking', 'ts_bill', 'g_send_order', 'server', 'top_up', 'ready_msg']) {
      expect(app.tIn('en', k), isNot(k));
      expect(app.tIn('ar', k), isNot(app.tIn('en', k)));
    }
  });
}
