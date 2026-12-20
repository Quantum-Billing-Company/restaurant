import 'dart:async';

import 'package:flutter/material.dart';

import '../app_state.dart';
import '../db.dart';
import '../device.dart';
import '../main.dart' show serverError;
import '../models.dart';
import '../server/guest_menu.dart';
import '../server/shop_server.dart';
import '../restaurant.dart';
import '../sound.dart';
import '../update_check.dart' show navKey;
import '../widgets.dart';
import 'appointments.dart';
import 'clients.dart';
import 'expenses.dart';
import 'invoices.dart';
import 'kitchen.dart';
import 'orders.dart';
import 'parties.dart';
import 'products.dart';
import 'purchases.dart';
import 'reports.dart';
import 'sell.dart';
import 'settings.dart';
import 'staff.dart';
import 'tables.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  BoardCounts? _b;
  String? _error = serverError;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    Db.ordersChanged.addListener(_load);
    _load();
    // Guests' QR orders and other devices' changes: look again now and then.
    _timer = Timer.periodic(const Duration(seconds: 20), (_) => _load());
    GuestMenu.onGuest = _guest;
  }

  @override
  void dispose() {
    _timer?.cancel();
    if (GuestMenu.onGuest == _guest) GuestMenu.onGuest = null;
    Db.ordersChanged.removeListener(_load);
    super.dispose();
  }

  /// A guest ordered, asked for the bill or called a waiter from their phone.
  void _guest(String what, Sale s) {
    Sounds.scan();
    Db.ordersChanged.value++;
    final m = ScaffoldMessenger.maybeOf(context);
    m?.showSnackBar(SnackBar(
      duration: const Duration(seconds: 8),
      content: Text('${orderPlace(s)}: ${tr('guest_$what')}'),
      action: SnackBarAction(
        label: tr('open'),
        onPressed: () => navKey.currentState?.push(MaterialPageRoute(builder: (_) => OrderScreen(id: s.id!))),
      ),
    ));
  }

  Future<void> _load() async {
    try {
      final b = await Db.board();
      if (mounted) setState(() => _b = b);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  Future<void> _open(Widget screen) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => screen));
    // Settings may have changed the tiles; the counts may have changed.
    if (mounted) setState(() {});
    _load();
  }

  Widget _stat(IconData icon, Color color, String label, String value, Widget screen) => Expanded(
        child: Card(
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => _open(screen),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
              child: Column(children: [
                Icon(icon, color: color),
                const SizedBox(height: 4),
                FittedBox(
                  child: Text(value, style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: color)),
                ),
                Text(label, textAlign: TextAlign.center, maxLines: 2, style: const TextStyle(fontSize: 11)),
              ]),
            ),
          ),
        ),
      );

  Widget _link() {
    if (Device.isClient) {
      return _chip(Icons.cloud_done_rounded, tr('connected_to').replaceAll('{url}', Device.serverUrl));
    }
    if (ShopServer.running) return _chip(Icons.router_rounded, '${tr('server')}: ${tr('server_running')}');
    return const SizedBox.shrink();
  }

  Widget _chip(IconData icon, String text) => Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(20)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, color: Colors.white, size: 16),
            const SizedBox(width: 6),
            Flexible(child: Text(text, style: const TextStyle(color: Colors.white, fontSize: 12), overflow: TextOverflow.ellipsis)),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) {
    // Each module gets its own colour so the grid is easy to scan.
    final tiles = <(IconData, Color, String, Widget)>[
      (Icons.add_shopping_cart_rounded, const Color(0xFF1B7F4B), 'new_order', const SellScreen()),
      (Icons.table_restaurant_rounded, const Color(0xFF00897B), 'tables', const TablesScreen()),
      (Icons.soup_kitchen_rounded, const Color(0xFFE65100), 'kitchen', const KitchenScreen()),
      (Icons.receipt_long_rounded, const Color(0xFF0277BD), 'orders', const OrdersScreen()),
      (Icons.delivery_dining_rounded, const Color(0xFFEF6C00), 'deliveries', const OrdersScreen(type: 'delivery')),
      (Icons.event_seat_rounded, const Color(0xFF5E35B1), 'schedule', const AppointmentsScreen()),
      (Icons.restaurant_menu_rounded, const Color(0xFFF4A300), 'products', const ProductsScreen()),
      (Icons.groups_rounded, const Color(0xFF8E24AA), 'clients', const ClientsScreen()),
      (Icons.request_quote_rounded, const Color(0xFF3949AB), 'invoices', const InvoicesScreen()),
      (Icons.badge_rounded, const Color(0xFF546E7A), 'staff', const StaffScreen()),
      (Icons.local_shipping_rounded, const Color(0xFF8D6E63), 'suppliers', const PartiesScreen(kind: 'S')),
      (Icons.shopping_cart_checkout_rounded, const Color(0xFF7CB342), 'purchases', const PurchasesScreen()),
      (Icons.account_balance_wallet_rounded, const Color(0xFFD81B60), 'expenses', const ExpensesScreen()),
      (Icons.insights_rounded, const Color(0xFF1B5E20), 'reports', const ReportsScreen()),
      (Icons.tune_rounded, const Color(0xFF455A64), 'settings', const SettingsScreen()),
    ];
    final b = _b;
    final width = MediaQuery.sizeOf(context).width;
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _open(const SellScreen()),
        icon: const Icon(Icons.add_rounded),
        label: Text(tr('new_order')),
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.only(bottom: 96),
          children: [
            // Gradient header with bubbles, the shop's name and the date.
            ClipRRect(
              borderRadius: const BorderRadius.vertical(bottom: Radius.circular(32)),
              child: Container(
                decoration: const BoxDecoration(gradient: blueGradient),
                child: CustomPaint(
                  painter: const Bubbles(),
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(16, MediaQuery.paddingOf(context).top + 18, 16, 22),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        Container(
                          width: 50,
                          height: 50,
                          decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
                          child: const Icon(Icons.restaurant_rounded, color: Color(0xFF1B7F4B), size: 28),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(app.storeName.isEmpty ? tr('app') : app.storeName,
                                style: TextStyle(
                                    color: Colors.white,
                                    fontSize: app.lang == 'ar' ? 24 : 20,
                                    fontFamily: app.lang == 'ar' ? 'Lalezar' : null,
                                    fontWeight: app.lang == 'ar' ? FontWeight.normal : FontWeight.bold)),
                            Text(app.date(DateTime.now()), style: const TextStyle(color: Colors.white70)),
                          ]),
                        ),
                        IconButton.filledTonal(
                          tooltip: tr('scan_ticket'),
                          style: IconButton.styleFrom(backgroundColor: Colors.white24, foregroundColor: Colors.white),
                          icon: const Icon(Icons.qr_code_scanner_rounded),
                          onPressed: () async {
                            await findOrder(context);
                            _load();
                          },
                        ),
                      ]),
                      _link(),
                    ]),
                  ),
                ),
              ),
            ),
            if (_error != null)
              Card(
                margin: const EdgeInsets.fromLTRB(12, 10, 12, 0),
                color: Theme.of(context).colorScheme.errorContainer,
                child: ListTile(
                  leading: const Icon(Icons.cloud_off_rounded),
                  title: Text(tr('server_offline')),
                  subtitle: Text(_error!, maxLines: 2, overflow: TextOverflow.ellipsis),
                  trailing: IconButton(icon: const Icon(Icons.close_rounded), onPressed: () => setState(() => _error = null)),
                ),
              ),
            if (b != null && b.pending > 0)
              Card(
                margin: const EdgeInsets.fromLTRB(12, 10, 12, 0),
                color: const Color(0xFFFFF3D6),
                child: ListTile(
                  leading: const Icon(Icons.qr_code_2_rounded, color: Color(0xFF8A5B00)),
                  title: Text(b.pending == 1 ? tr('qr_waiting_1') : tr('qr_waiting').replaceAll('{n}', '${b.pending}'),
                      style: const TextStyle(color: Color(0xFF6B4A00), fontWeight: FontWeight.bold)),
                  trailing: const Icon(Icons.chevron_right_rounded, color: Color(0xFF6B4A00)),
                  onTap: () => _open(const OrdersScreen()),
                ),
              ),
            if (b != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 10, 8, 0),
                child: Row(children: [
                  _stat(Icons.table_restaurant_rounded, const Color(0xFF1B7F4B), tr('tables_busy'), '${b.busyTables}/${b.tables}',
                      const TablesScreen()),
                  _stat(Icons.soup_kitchen_rounded, const Color(0xFFE65100), tr('in_kitchen'), '${b.kitchen}', const KitchenScreen()),
                  if (b.ready + b.out > 0)
                    _stat(Icons.room_service_rounded, const Color(0xFF0277BD), tr('ready_or_out'), '${b.ready + b.out}',
                        const OrdersScreen(tab: 1))
                  else
                    _stat(Icons.event_seat_rounded, const Color(0xFF5E35B1), tr('reservations_today'), '${b.reservationsToday}',
                        const AppointmentsScreen()),
                  _stat(Icons.payments_rounded, const Color(0xFFF4A300), tr('today_revenue'), app.money(b.revenueToday),
                      const InvoicesScreen()),
                ]),
              ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: GridView.count(
                crossAxisCount: width > 900 ? 6 : (width > 600 ? 4 : 3),
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                children: [
                  for (final t in tiles)
                    Card(
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () => _open(t.$4),
                        // The icon grows with the tile, so wide Windows screens
                        // don't show a small icon in a big empty card.
                        child: LayoutBuilder(builder: (context, c) {
                          final side = c.biggest.shortestSide;
                          final icon = (side * 0.42).clamp(50.0, 92.0);
                          final font = (side * 0.085).clamp(13.0, 18.0);
                          return FittedBox(
                              fit: BoxFit.scaleDown,
                              child: SizedBox(
                                  width: c.maxWidth,
                                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                                    IconBadge(t.$1, t.$2, size: icon),
                                    SizedBox(height: icon * 0.16),
                                    Padding(
                                      padding: const EdgeInsets.symmetric(horizontal: 4),
                                      child: Text(tr(t.$3),
                                          textAlign: TextAlign.center,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(fontWeight: FontWeight.w600, fontSize: font)),
                                    ),
                                  ])));
                        }),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
