// Store and website screenshots: fills a demo restaurant and opens the main
// screens. Run by .github/workflows/screenshots.yml with
// --dart-define=SHOT_LANG=en or ar.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:restaurant_manager/app_state.dart';
import 'package:restaurant_manager/db.dart';
import 'package:restaurant_manager/device.dart';
import 'package:restaurant_manager/main.dart';
import 'package:restaurant_manager/models.dart';
import 'package:restaurant_manager/samples.dart';
import 'package:restaurant_manager/update_check.dart';
import 'package:path_provider/path_provider.dart';

const lang = String.fromEnvironment('SHOT_LANG', defaultValue: 'en');
final ar = lang == 'ar';
String s(String en, String a) => ar ? a : en;

Future<void> seed() async {
  await app.set('lang', lang);
  await app.set('store_name', s('Saffron & Basil', 'زعفران وريحان'));
  await app.set('country', 'SA');
  await app.set('currency', s('SAR', 'ر.س'));
  await app.set('tax_mode', 'inclusive');
  await app.set('tax_rate', '15');
  await app.set('sound', '0');
  await app.set('multi_staff', '1');
  await app.set('delivery_fee', '15');
  await app.set('service_pct', '0');
  await addSampleMenu();
  final menu = await Db.products();
  final tables = await Db.tables();
  Product p(String en, String a) => menu.firstWhere((x) => x.name == s(en, a));
  SaleItem l(String en, String a, {double qty = 1, String? note}) {
    final x = p(en, a);
    return SaleItem(productId: x.id, name: x.name, qty: qty, price: x.price, cost: x.cost, station: x.station, note: note);
  }

  final me = Staff(name: s('Huda Al-Harbi', 'هدى الحربي'), role: 'manager');
  final waiter = Staff(name: s('Omar Saleh', 'عمر صالح'), role: 'waiter');
  final driver = Staff(name: s('Sami Ahmed', 'سامي أحمد'), role: 'driver');
  for (final st in [me, waiter, driver, Staff(name: s('Rafiq Islam', 'رفيق إسلام'), role: 'chef')]) {
    await Db.saveStaff(st);
  }
  await app.set('main_staff_id', '${me.id}');

  final clients = <Party>[];
  for (final (name, phone, address, note) in [
    (s('Khalid Al-Qahtani', 'خالد القحطاني'), '0551234567', s('Al Nakheel, Riyadh', 'النخيل، الرياض'), s('No nuts', 'بدون مكسرات')),
    (s('Fatimah Al-Zahrani', 'فاطمة الزهراني'), '0559876543', s('Al Malqa, Riyadh', 'الملقا، الرياض'), null),
    (s('Gulf Tech Co.', 'شركة الخليج للتقنية'), '0503344556', s('Olaya, Riyadh', 'العليا، الرياض'), s('Lunch for the office', 'غداء المكتب')),
    (s('Noura Al-Otaibi', 'نورة العتيبي'), '0567788990', s('Hittin, Riyadh', 'حطين، الرياض'), null),
  ]) {
    final c = Party(kind: 'C', name: name, phone: phone, address: address, note: note);
    await Db.saveParty(c);
    clients.add(c);
  }
  await Db.topUp(clients[0].id!, 200, 20);

  final now = DateTime.now();
  Future<int> table(int t, int guests, int minutes, List<SaleItem> items, {List<SaleItem> more = const [], String? cook}) async {
    final id = await Db.createOrder(Sale(
        date: now.subtract(Duration(minutes: minutes)), subtotal: 0, total: 0, paid: 0, tableId: tables[t].id, guests: guests,
        staffId: waiter.id, items: items));
    await Db.sendToKitchen(id);
    final o = (await Db.sale(id))!;
    if (cook != null) await Db.setKitchen([for (final i in o.items) if (i.inKitchen) i.id!], cook);
    if (more.isNotEmpty) {
      await Db.addItems(id, more);
      await Db.sendToKitchen(id);
    }
    return id;
  }

  await table(0, 4, 42, [l('Hummus', 'حمص'), l('Fattoush', 'فتوش'), l('Mixed grill', 'مشاوي مشكلة', note: s('no onions', 'بدون بصل')), l('Water', 'مياه', qty: 4)],
      more: [l('Kunafa', 'كنافة', qty: 2), l('Arabic coffee', 'قهوة عربية', qty: 4)], cook: 'served');
  await table(1, 2, 18, [l('Chicken kabsa', 'كبسة دجاج'), l('Lamb kebab', 'كباب لحم'), l('Lemon mint', 'ليمون بالنعناع', qty: 2)], cook: 'cooking');
  final t3 = await table(3, 6, 65, [l('Lamb mandi', 'مندي لحم', qty: 2), l('Grilled fish', 'سمك مشوي'), l('Soft drink', 'مشروب غازي', qty: 6)], cook: 'served');
  await Db.setCalls(t3, bill: true);
  await table(4, 3, 9, [l('Beef burger', 'برجر لحم', qty: 2), l('French fries', 'بطاطس مقلية'), l('Fresh orange juice', 'عصير برتقال طازج', qty: 3)], cook: 'ready');
  await table(7, 2, 4, [l('Lentil soup', 'شوربة عدس', qty: 2), l('Shish tawook', 'شيش طاووق', note: s('extra garlic sauce', 'ثومية إضافية'))]);
  // A guest ordered from the QR code on table 10.
  await Db.createOrder(Sale(date: now.subtract(const Duration(minutes: 1)), subtotal: 0, total: 0, paid: 0, tableId: tables[9].id,
      status: 'pending', source: 'qr', guestName: s('Lina', 'لينا'),
      items: [l('Moutabal', 'متبل')..kitchen = 'pending', l('Lamb chops', 'ريش غنم')..kitchen = 'pending']));
  // A delivery on its way and one being prepared, a takeaway ready.
  final d1 = await Db.createOrder(Sale(date: now.subtract(const Duration(minutes: 30)), subtotal: 0, total: 0, paid: 0, type: 'delivery',
      partyId: clients[1].id, address: clients[1].address, driverId: driver.id,
      items: [l('Chicken kabsa', 'كبسة دجاج', qty: 3), SaleItem(name: tr('delivery_fee'), qty: 1, price: 15, cost: 0)]));
  await Db.sendToKitchen(d1);
  final d1s = (await Db.sale(d1))!;
  await Db.setKitchen([for (final i in d1s.items) if (i.inKitchen) i.id!], 'ready');
  await Db.setOrderStatus(d1, 'out');
  final d2 = await Db.createOrder(Sale(date: now.subtract(const Duration(minutes: 12)), subtotal: 0, total: 0, paid: 0, type: 'delivery',
      partyId: clients[2].id, address: clients[2].address,
      items: [l('Mixed grill', 'مشاوي مشكلة', qty: 2), l('Hummus', 'حمص', qty: 2), SaleItem(name: tr('delivery_fee'), qty: 1, price: 15, cost: 0)]));
  await Db.sendToKitchen(d2);
  final ta = await Db.createOrder(Sale(date: now.subtract(const Duration(minutes: 15)), subtotal: 0, total: 0, paid: 0, type: 'takeaway',
      guestName: s('Sara', 'سارة'), items: [l('Chicken shawarma', 'شاورما دجاج', qty: 3), l('Karak tea', 'شاي كرك', qty: 2)]));
  await Db.sendToKitchen(ta);
  final tas = (await Db.sale(ta))!;
  await Db.setKitchen([for (final i in tas.items) if (i.inKitchen) i.id!], 'ready');
  await Db.payOrder(ta, tas.total, 'card');
  // Earlier today: bills already paid, for the revenue.
  for (var i = 0; i < 5; i++) {
    final id = await Db.createOrder(Sale(date: now.subtract(Duration(hours: 3 + i)), subtotal: 0, total: 0, paid: 0, tableId: tables[i + 2].id,
        guests: 2 + i, items: [l('Mixed grill', 'مشاوي مشكلة'), l('Hummus', 'حمص'), l('Cappuccino', 'كابتشينو', qty: 2)]));
    await Db.sendToKitchen(id);
    final o = (await Db.sale(id))!;
    await Db.setKitchen([for (final x in o.items) x.id!], 'served');
    await Db.payOrder(id, o.total, i.isEven ? 'cash' : 'card');
    await Db.setOrderStatus(id, 'done');
  }
  final day = DateTime(now.year, now.month, now.day);
  await Db.saveAppointment(Appointment(start: day.add(const Duration(hours: 20)), name: clients[0].name, partyId: clients[0].id,
      phone: clients[0].phone, guests: 6, tableId: tables[8].id, status: 'confirmed', staffId: me.id));
  await Db.saveAppointment(Appointment(start: day.add(const Duration(hours: 21, minutes: 30)), name: clients[3].name,
      partyId: clients[3].id, phone: clients[3].phone, guests: 2, tableId: tables[10].id));
  await Db.saveAppointment(Appointment(start: day.add(const Duration(hours: 13)), name: clients[2].name, partyId: clients[2].id,
      kind: 'catering', guests: 25, address: clients[2].address, status: 'confirmed'));
  await Db.saveExpense(Expense(date: now.subtract(const Duration(days: 1)), category: s('Food and ingredients', 'مواد غذائية'), amount: 1850));
  await app.set('onboarded', '1');
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('store screens $lang', (t) async {
    final dir = await getTemporaryDirectory();
    final f = File('${dir.path}/store_shots_$lang.db');
    if (f.existsSync()) f.deleteSync();
    Db.overridePath = f.path;
    Device.overrideDir = dir.path;
    await Device.load();
    await app.load();
    await seed();

    await t.pumpWidget(const RestaurantApp());
    await binding.convertFlutterSurfaceToImage();

    Future<void> settle() async {
      for (var i = 0; i < 20; i++) {
        await t.pump(const Duration(milliseconds: 150));
      }
    }

    var n = 0;
    Future<void> shot(String name) async {
      await settle();
      n++;
      await binding.takeScreenshot('${lang}_${n.toString().padLeft(2, '0')}_$name');
    }

    Future<void> home() async {
      navKey.currentState?.popUntil((r) => r.isFirst);
      await settle();
    }

    Future<bool> open(String label) async {
      final f = find.text(label);
      for (var i = 0; i < 20 && f.evaluate().isEmpty; i++) {
        await t.pump(const Duration(milliseconds: 250));
      }
      if (f.evaluate().isEmpty) return false;
      await t.ensureVisible(f.last);
      await t.pump(const Duration(milliseconds: 300));
      await t.tap(f.last);
      await settle();
      return true;
    }

    await shot('home');
    if (await open(tr('tables'))) {
      await shot('tables');
      if (await open(s('Table 1', 'طاولة 1'))) await shot('order');
    }
    await home();
    if (await open(tr('new_order'))) {
      for (final (cat, name) in [
        (s('Grills', 'المشويات'), s('Mixed grill', 'مشاوي مشكلة')),
        (s('Starters', 'المقبلات'), s('Hummus', 'حمص')),
        (s('Starters', 'المقبلات'), s('Fattoush', 'فتوش')),
        (s('Starters', 'المقبلات'), s('Hummus', 'حمص')),
        (s('Cold drinks', 'المشروبات الباردة'), s('Lemon mint', 'ليمون بالنعناع')),
      ]) {
        await open(cat);
        final g = find.text(name);
        if (g.evaluate().isNotEmpty) {
          await t.tap(g.first);
          await settle();
        }
      }
      await shot('new_order');
    }
    await home();
    for (final (k, name) in [
      ('kitchen', 'kitchen'),
      ('orders', 'orders'),
      ('products', 'menu'),
      ('schedule', 'reservations'),
      ('reports', 'reports'),
    ]) {
      if (await open(tr(k))) await shot(name);
      await home();
    }
  });
}
